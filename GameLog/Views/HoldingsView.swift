import SwiftUI
import SwiftData

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import Quartz
#else
import PhotosUI
import QuickLook
#endif

#if os(macOS)
/// Quick Look 预览协调器：把收藏照片写入临时文件，交给系统 Quick Look 面板显示（原生缩放/平移/旋转/全屏）。
/// 持有强引用直到面板用完；deinit 清理临时文件。
final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let url: URL

    init(url: URL) {
        self.url = url
        super.init()
    }

    deinit {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                detachPanelOnMain()
            }
        }
        try? FileManager.default.removeItem(at: url)
    }

    @MainActor
    func detachPanel() {
        detachPanelOnMain()
    }

    @MainActor
    private func detachPanelOnMain() {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared() else { return }
        if panel.dataSource === self || panel.delegate === self {
            panel.dataSource = nil
            panel.delegate = nil
            panel.orderOut(nil)
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        url as NSURL
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}
#endif

/// 持有记录内联内容（收藏家模式，详情页「持有」滑块下内联铺在信息下方）：
/// 藏品档案：网格 / 列表双视图、顶部总览、单份实体档案（介质 / 版本区分 / 品相 / 来源 / 价格 / 估值 / 购买日 / 备注）。
/// 不再自带 ScrollView（由详情页统一滚动承载），避免嵌套滚动 + §29.9 的 hover 布局递归。
struct HoldingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var overviewValueSize: CGFloat = 20
    #if os(iOS)
    @ScaledMetric(relativeTo: .title2) private var overviewLabelSize: CGFloat = 12
    #endif
    let game: Game

    /// 网格 / 列表双视图（跨会话记忆，同 Library）。
    @AppStorage(UserCustomization.useHoldingsGridViewKey) private var useGridView = true

    @State private var showingAddVersion = false
    /// 正在编辑 / 待删除的那份持有，**存 ID 不存引用**（项目硬规矩：`@State` 永不持有
    /// `@Model`；判据与理由见 `Game.isLive`）。本页所在详情页背后的整库替换 / 「清空该
    /// 账号导入数据」会**级联删掉** `game.copies`，而这两个 sheet 与确认弹窗可能正开着。
    @State private var editingCopyID: PersistentIdentifier?
    @State private var pendingDeleteCopyID: PersistentIdentifier?
    #if os(macOS)
    /// 持有 Quick Look 协调器强引用（防止面板使用期间被释放），换图/视图消失时自动释放并清理临时文件。
    @State private var quickLook: QuickLookCoordinator?
    #else
    /// iOS 照片预览（QLPreviewController sheet）用的临时文件 URL。
    @State private var previewItem: PhotoPreviewItem?
    #endif

    /// 按添加先后排序。
    ///
    /// 先滤掉已销毁的：整库替换 / 清空导入数据会级联删掉 `game.copies`，而 SwiftUI 可能
    /// 拿旧数组再渲染一帧 —— 本页的每个格子都会读 `copy.version` / `copy.images`，
    /// 那是 `Fatal error: This backing data was detached`（判据见 `Game.isLive`）。
    private var sortedCopies: [PhysicalCopy] {
        game.copies.filter(\.isLive).sorted { $0.createdAt < $1.createdAt }
    }

    /// 待删除的那份（按 ID 反查，找不到 = 已经不在了）。
    private var pendingDeleteCopy: PhysicalCopy? {
        guard let id = pendingDeleteCopyID else { return nil }
        return sortedCopies.first { $0.persistentModelID == id }
    }

    /// 四格汇总：唯一归属 LibraryStats（全库/按游戏同一份口径）。
    private var collectorTotals: LibraryStats.CollectorTotals {
        LibraryStats.collectorTotals(sortedCopies, currency: currency)
    }
    private var editionCount: Int { collectorTotals.editionCount }
    private var totalQuantity: Int { collectorTotals.totalQuantity }
    private var totalSpent: Double? { collectorTotals.totalSpent }
    private var totalEstimate: Double? { collectorTotals.totalEstimate }

    /// 用系统 Quick Look 查看一张收藏照片（原生缩放/平移/旋转/全屏）。
    private func showQuickLook(_ data: Data) {
        #if os(macOS)
        quickLook?.detachPanel()
        let url = Self.writeTempImage(data)
        let coordinator = QuickLookCoordinator(url: url)
        quickLook = coordinator
        let panel = QLPreviewPanel.shared()
        panel?.dataSource = coordinator
        panel?.delegate = coordinator
        panel?.reloadData()
        panel?.makeKeyAndOrderFront(nil)
        #else
        // iOS：用 QLPreviewController 全屏查看。
        previewItem = PhotoPreviewItem(url: Self.writeTempImage(data))
        #endif
    }

    /// 图片数据 → 临时文件（按 PNG magic 判断扩展名，其余按 JPEG）。
    private static func writeTempImage(_ data: Data) -> URL {
        let ext: String
        if data.starts(with: Data([0x89, 0x50, 0x4E, 0x47])) { ext = "png" } else { ext = "jpg" }
        let url = AppTemporaryFiles.directory
            .appendingPathComponent("gamelog_preview_\(UUID().uuidString).\(ext)")
        try? data.write(to: url)
        return url
    }

    var body: some View {
        // 内联内容（详情页统一 ScrollView 承载）：标题 + 视图切换 + 总览 + 网格/列表。
        VStack(alignment: .leading, spacing: 14) {
            holdingsHeader

            overviewBar

            if sortedCopies.isEmpty {
                LText("copy.noArchive")
                    .foregroundStyle(.secondary)
            } else if useGridView {
                gridModeContent
            } else {
                listModeContent
            }
        }
        .sheet(isPresented: $showingAddVersion) {
            if game.isLive {
                CopyEditSheet(game: game, copy: nil)
            } else {
                Color.clear
            }
        }
        #if os(macOS)
        .onDisappear {
            quickLook?.detachPanel()
            quickLook = nil
        }
        #endif
        .sheet(item: $editingCopyID) { id in
            // 每帧反查（判据同 `editingCopyID`）：找不到就画空，不碰已销毁对象。
            if let copy = sortedCopies.first(where: { $0.persistentModelID == id }) {
                CopyEditSheet(game: game, copy: copy)
            } else {
                Color.clear
            }
        }
        #if !os(macOS)
        .sheet(item: $previewItem) { item in
            PhotoPreviewController(url: item.url)
                .ignoresSafeArea()
                .onDisappear {
                    try? FileManager.default.removeItem(at: item.url)
                }
        }
        #endif
        // 整库替换（备份导入 / 自动备份恢复 / 「清空该账号导入数据」）后，`game.copies`
        // 会被级联删掉，而本页可能还开着编辑/删除确认。清掉这两个持有旧对象的 state，
        // 与同族消费页（LibraryView / StatsView / RootView）同一条纪律。
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
            editingCopyID = nil
            pendingDeleteCopyID = nil
        }
        .platformConfirmDialog(
            L10n.tr("common.confirmDelete", lang: language),
            isPresented: Binding(
                get: { pendingDeleteCopyID != nil },
                set: { if !$0 { pendingDeleteCopyID = nil } }
            ),
            message: pendingDeleteCopy.map {
                L10n.tr("copy.deleteConfirm", [$0.version], lang: language)
            },
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("common.delete", lang: language),
                    isDestructive: true
                ) {
                let requestedCopyID = pendingDeleteCopyID
                    Persistence.perform {
                        // 用 ID 反查而不是直接删 `pendingDeleteCopy`：确认弹窗可能在整库替换
                        // 之后才被点掉，那一刻旧对象已经是死模型（见 `pendingDeleteCopyID`）。
                        if let id = requestedCopyID,
                            let copy = sortedCopies.first(where: { $0.persistentModelID == id })
                        {
                            context.delete(copy)
                            guard Persistence.commit(context) else { return }
                        }
                        pendingDeleteCopyID = nil

                    }
            }
            ]
        )
    }

    /// 顶栏：标准字号优先单行，宽度不足或辅助大字号时自然拆为标题行 + 操作行，绝不裁切「+ 新增」。
    @ViewBuilder
    private var holdingsHeader: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                headerTitleRow(singleLine: false)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        viewModeToggle
                        Spacer(minLength: 8)
                        addCopyButton(singleLine: true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        viewModeToggle
                        addCopyButton(singleLine: false)
                    }
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    headerTitleRow(singleLine: true)
                    Spacer(minLength: 8)
                    viewModeToggle
                    addCopyButton(singleLine: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    headerTitleRow(singleLine: false)
                    HStack(spacing: 10) {
                        viewModeToggle
                        Spacer(minLength: 8)
                        addCopyButton(singleLine: true)
                    }
                }
            }
        }
    }

    private func headerTitleRow(singleLine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            LText("detail.holdings")
                .font(.title3.bold())
                .lineLimit(singleLine ? 1 : nil)
                .fixedSize(horizontal: singleLine, vertical: !singleLine)
            Text(verbatim: "(\(sortedCopies.count))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// 网格/列表液态玻璃滑块（与详情|持有滑块同视觉：.thinMaterial 底 + accent 滑块 + spring 动画）。
    ///
    /// 选中列**派生自 `useGridView`**，不另存独立状态 —— 照 `DetailStatusPicker`
    /// 那条口径（GameDetailView 里写明了「不另存独立状态」）。旧版另存了一份
    /// `gridSliderIndex` 且只在 onAppear 同步一次：任何绕过这两个按钮的写入
    /// （同步恢复、其他端改同一键、@AppStorage 外部变更）都会让高亮停在错误一侧。
    private var viewModeToggle: some View {
        GeometryReader { geo in
            let sliderIndex = useGridView ? 0 : 1
            let cellWidth = geo.size.width / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(SurfaceStyle.segmentHighlight)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(SurfaceStyle.segmentTrack, lineWidth: 1)
                    )
                    .frame(width: cellWidth, height: geo.size.height)
                    .offset(x: CGFloat(sliderIndex) * cellWidth)
                    .animation(SurfaceStyle.segmentSpring, value: sliderIndex)
                HStack(spacing: 0) {
                    Button {
                        useGridView = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(useGridView ? Color.accentColor : Color.secondary)
                            .frame(width: cellWidth, height: geo.size.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.9, pressedOpacity: 0.55))
                    Button {
                        useGridView = false
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(!useGridView ? Color.accentColor : Color.secondary)
                            .frame(width: cellWidth, height: geo.size.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.9, pressedOpacity: 0.55))
                }
            }
        }
        .frame(width: 90, height: 44)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(.thinMaterial)
        }
    }

    private func addCopyButton(singleLine: Bool) -> some View {
        Button {
            showingAddVersion = true
        } label: {
            Label(L10n.tr("copy.addShort", lang: language), systemImage: "plus.circle")
                .lineLimit(singleLine ? 1 : nil)
                .fixedSize(horizontal: singleLine, vertical: !singleLine)
        }
    }

    /// 顶部总览条：版本数 / 总数量 / 总花费 / 总估值四格。
    private var overviewBar: some View {
        // 四项统计用 spacing 区隔，不画分割条。
        LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 120), spacing: 14, alignment: .top)], alignment: .leading, spacing: 12) {
            overviewCell(value: "\(editionCount)", label: L10n.tr("copy.overviewEditions", lang: language))
            overviewCell(value: "\(totalQuantity)", label: L10n.tr("copy.overviewQuantity", lang: language))
            overviewCell(value: PriceFormat.string(totalSpent, currency: currency) ?? "—", label: L10n.tr("copy.overviewSpent", lang: language))
            overviewCell(value: PriceFormat.string(totalEstimate, currency: currency) ?? "—", label: L10n.tr("copy.overviewEstimate", lang: language))
        }
        .padding(12)
        .appCardSurface()
    }

    private func overviewCell(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: overviewValueSize, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(verbatim: label)
                #if os(iOS)
                .font(.system(size: overviewLabelSize))
                #else
                .font(.caption)
                #endif
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 网格视图：首图当主视觉 + 余下 +N 角标。
    private var gridModeContent: some View {
        let minColumnWidth: CGFloat = dynamicTypeSize.isAccessibilitySize ? 240 : 150
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: minColumnWidth), spacing: 10, alignment: .top)], spacing: 10) {
            ForEach(sortedCopies) { copy in
                CopyGridCellView(
                    copy: copy,
                    onEdit: { editingCopyID = copy.persistentModelID },
                    onDelete: { pendingDeleteCopyID = copy.persistentModelID },
                    onEnlarge: showQuickLook
                )
            }
        }
    }

    /// 列表视图：档案列表。
    private var listModeContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sortedCopies) { copy in
                CopyCardView(
                    copy: copy,
                    onEdit: { editingCopyID = copy.persistentModelID },
                    onDelete: { pendingDeleteCopyID = copy.persistentModelID },
                    onEnlarge: showQuickLook
                )
            }
        }
    }
}

/// 网格单元：首图当主视觉（紧凑横向比例），平台眉标 + 版本名×数量 + 静谧更多菜单 + 表格式档案规格 + 价格/估值页脚。
private struct CopyGridCellView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    @AppStorage(UserCustomization.keepOriginalImagesKey) private var keepOriginal = false
    let copy: PhysicalCopy
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}
    var onEnlarge: (Data) -> Void = { _ in }
    #if !os(macOS)
    @State private var showImageSource = false
    #endif
    /// macOS 照片图库选择器开关（photoLibraryPicker 在 iOS 为 no-op，状态无害）。
    @State private var showPhotoLibrary = false

    private var firstImage: Data? { copy.images.first }

    private var isCompactGrid: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    /// 展柜主图比例：紧凑 iPhone 双列用 4:3（贴合实拍比例），桌面 / iPad 用 3:2。
    private var thumbnailAspect: CGFloat {
        isCompactGrid ? (4.0 / 3.0) : (3.0 / 2.0)
    }

    private var specRows: [CopyArchiveSpecGrid.Row] {
        var rows: [CopyArchiveSpecGrid.Row] = [
            .init(label: L10n.tr("copy.media", lang: language), value: L10n.tr(copy.media.labelKey, lang: language)),
            .init(label: L10n.tr("copy.regional", lang: language), value: L10n.tr(copy.regional.labelKey, lang: language)),
        ]
        if copy.hasCondition {
            rows.append(.init(label: L10n.tr("copy.condition", lang: language), value: L10n.tr(copy.condition.labelKey, lang: language)))
        }
        rows.append(.init(label: L10n.tr("copy.acquisition", lang: language), value: L10n.tr(copy.acquisition.labelKey, lang: language)))
        return rows
    }

    @ViewBuilder
    private var cardMenuActions: some View {
        #if os(macOS)
        CopyCardMenuActions(
            language: language,
            canAddImage: copy.images.count < 6,
            onEdit: onEdit,
            onDelete: onDelete,
            onPhotoLibrary: { showPhotoLibrary = true },
            onPickFiles: pickImages
        )
        #else
        CopyCardMenuActions(
            language: language,
            canAddImage: copy.images.count < 6,
            onEdit: onEdit,
            onDelete: onDelete,
            onAddImage: { showImageSource = true }
        )
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactGrid ? 6 : 8) {
            // 首图主视觉 + 多图计数角标。
            ZStack(alignment: .topTrailing) {
                thumbnailGrid
                if copy.images.count > 1 {
                    Text(verbatim: "+\(copy.images.count - 1)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.thinMaterial))
                        .padding(6)
                }
            }

            // 平台眉标 + 版本名 × 数量 + 更多菜单。
            HStack(alignment: .top, spacing: isCompactGrid ? 4 : 6) {
                VStack(alignment: .leading, spacing: 2) {
                    if !copy.platform.isEmpty {
                        CopyPlatformEyebrow(platform: copy.platform, language: language, compact: isCompactGrid)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: isCompactGrid ? 3 : 5) {
                        Text(verbatim: copy.version)
                            .font(isCompactGrid ? .footnote.weight(.semibold) : .callout.weight(.semibold))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: "×\(copy.count)")
                            .font((isCompactGrid ? Font.caption2 : Font.caption).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                Spacer(minLength: 2)
                CopyCardOverflowMenu(language: language) { cardMenuActions }
            }

            Divider()

            CopyArchiveSpecGrid(
                rows: specRows,
                labelFont: isCompactGrid ? .caption2 : .caption,
                valueFont: isCompactGrid ? .caption2 : .caption,
                compact: true
            )

            CopyValuationFooter(
                price: copy.price(for: currency),
                estValue: copy.estValue(for: currency),
                currency: currency,
                language: language,
                spread: true,
                compact: true
            )
        }
        .padding(isCompactGrid ? 8 : 10)
        .appCardSurface()
        .overlay(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius).stroke(Color.semantic(.separator)))
        .contextMenu { cardMenuActions }
        #if !os(macOS)
        .imageSourcePicker(
            isPresented: $showImageSource,
            maxSelectionCount: max(1, 6 - copy.images.count),
            onImages: processImages
        )
        #endif
        .photoLibraryPicker(
            isPresented: $showPhotoLibrary,
            maxSelectionCount: max(1, 6 - copy.images.count),
            onImages: processImages
        )
    }

    /// 首图主视觉（用 §4.22 的安全图案：Color.clear 占位确定尺寸 + overlay Image 覆盖裁剪，
    /// 避免 Image 自带比例撑高单元格导致与相邻卡片重叠）。
    private var thumbnailGrid: some View {
        let aspect = thumbnailAspect
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let data = firstImage, let image = AppImage(data: data) {
                    // 按钮化：按压反馈（原 onTapGesture 无视觉响应）。
                    Button {
                        onEnlarge(data)
                    } label: {
                        Image(appImage: image)
                            .resizable()
                            .aspectRatio(contentMode: image.letterboxes(inBoxAspect: aspect) ? .fit : .fill)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.96))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(Color.semantic(.quaternarySystemFill))
                        Image(systemName: "photo")
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func pickImages() {
        guard copy.isLive else { return }
        ImageImport.importCollectionPhotos(into: copy, keepOriginal: keepOriginal, context: context)
    }

    private func processImages(_ datas: [Data]) {
        guard copy.isLive else { return }
        ImageImport.appendCollectionPhotos(datas: datas, into: copy, keepOriginal: keepOriginal, context: context)
    }
}

/// 单个版本档案卡片（列表视图）：平台眉标 + 版本名×数量 + 表格式档案规格 + 价格/估值 + 备注 + 照片网格。
private struct CopyCardView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    @AppStorage(UserCustomization.keepOriginalImagesKey) private var keepOriginal = false
    let copy: PhysicalCopy
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}
    var onEnlarge: (Data) -> Void = { _ in }
    @State private var pendingDeleteImage: Int?
    #if !os(macOS)
    @State private var showImageSource = false
    #endif
    /// macOS 照片图库选择器开关（photoLibraryPicker 在 iOS 为 no-op，状态无害）。
    @State private var showPhotoLibrary = false

    private var specRows: [CopyArchiveSpecGrid.Row] {
        var rows: [CopyArchiveSpecGrid.Row] = [
            .init(label: L10n.tr("copy.media", lang: language), value: L10n.tr(copy.media.labelKey, lang: language)),
            .init(label: L10n.tr("copy.regional", lang: language), value: L10n.tr(copy.regional.labelKey, lang: language)),
        ]
        if copy.hasCondition {
            rows.append(.init(label: L10n.tr("copy.condition", lang: language), value: L10n.tr(copy.condition.labelKey, lang: language)))
        }
        rows.append(.init(label: L10n.tr("copy.acquisition", lang: language), value: L10n.tr(copy.acquisition.labelKey, lang: language)))
        if let date = copy.purchaseDate {
            rows.append(.init(
                label: L10n.tr("copy.purchaseDate", lang: language),
                value: L10n.date(date, date: .abbreviated, time: .omitted, language: language),
                monospaced: true
            ))
        }
        return rows
    }

    @ViewBuilder
    private var cardMenuActions: some View {
        #if os(macOS)
        CopyCardMenuActions(
            language: language,
            canAddImage: copy.images.count < 6,
            onEdit: onEdit,
            onDelete: onDelete,
            onPhotoLibrary: { showPhotoLibrary = true },
            onPickFiles: pickImages
        )
        #else
        CopyCardMenuActions(
            language: language,
            canAddImage: copy.images.count < 6,
            onEdit: onEdit,
            onDelete: onDelete,
            onAddImage: { showImageSource = true }
        )
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    if !copy.platform.isEmpty {
                        CopyPlatformEyebrow(platform: copy.platform, language: language)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: copy.version)
                            .font(.headline)
                            #if os(macOS)
                            .lineLimit(1)
                            #else
                            .lineLimit(2)
                            #endif
                        Text(verbatim: "×\(copy.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                CopyCardOverflowMenu(language: language) { cardMenuActions }
            }

            Divider()

            archiveInfoSection

            // 照片网格（含删除 / 放大 / 添加）。
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                // 身份用**数据本身**（`Data` 本来就 Hashable），不用下标 —— 用下标时删掉
                // 第一张，后面所有格子的身份都会平移，`ThumbnailView` 的 `@State hovering`
                // 于是落到错误的格子上（悬停高亮显示在隔壁照片上）。
                ForEach(copy.images, id: \.self) { data in
                    ThumbnailView(
                        data: data,
                        onDelete: { pendingDeleteImage = copy.images.firstIndex(of: data) },
                        onEnlarge: { onEnlarge(data) }
                    )
                }
                if copy.images.count < 6 {
                    addImageButton
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface()
        .overlay(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius).stroke(Color.semantic(.separator)))
        .contextMenu { cardMenuActions }
        .platformConfirmDialog(
            L10n.tr("common.confirmDelete", lang: language),
            isPresented: Binding(
                get: { pendingDeleteImage != nil },
                set: { if !$0 { pendingDeleteImage = nil } }
            ),
            message: L10n.tr("copy.deleteImageConfirm", lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("common.delete", lang: language),
                    isDestructive: true
                ) {
                    if let index = pendingDeleteImage { removeImage(at: index) }
                    pendingDeleteImage = nil
                }
            ]
        )
        #if !os(macOS)
        .imageSourcePicker(
            isPresented: $showImageSource,
            maxSelectionCount: max(1, 6 - copy.images.count),
            onImages: processImages
        )
        #endif
        .photoLibraryPicker(
            isPresented: $showPhotoLibrary,
            maxSelectionCount: max(1, 6 - copy.images.count),
            onImages: processImages
        )
    }

    /// 档案信息区：表格式规格（版本 / 地区 / 状态 / 来源 / 购买日期）+ 价格/估值 + 备注。
    private var archiveInfoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            CopyArchiveSpecGrid(rows: specRows, valueFont: .subheadline)

            CopyValuationFooter(
                price: copy.price(for: currency),
                estValue: copy.estValue(for: currency),
                currency: currency,
                language: language,
                spread: false
            )

            if !copy.notes.isEmpty {
                Divider()
                // 用户自由备注按原样显示；走 LText 会把备注内容当本地化 key 查表，
                // 备注恰好命中某个 key（如 common.cancel）时会显示翻译文案而非原文。
                Text(verbatim: copy.notes)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private var addImageButton: some View {
        #if os(macOS)
        // 加图来源二选一菜单：照片图库 / 文件。borderlessButton 菜单样式让 label（虚线方格）外观不变。
        Menu {
            Button(L10n.tr("image.photoLibrary", lang: language)) { showPhotoLibrary = true }
            Button(L10n.tr("image.fromFiles", lang: language)) { pickImages() }
        } label: {
            addImageLabel
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(copy.images.count >= 6)
        .help(L10n.tr("copy.addImage", lang: language))
        #else
        Button { showImageSource = true } label: { addImageLabel }
            .buttonStyle(.plain)
        #endif
    }

    private var addImageLabel: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                    Text(verbatim: "\(copy.images.count)/6")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.semantic(.quaternarySystemFill)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.tertiary))
    }

    private func pickImages() {
        guard copy.isLive else { return }
        ImageImport.importCollectionPhotos(into: copy, keepOriginal: keepOriginal, context: context)
    }

    private func removeImage(at index: Int) {
        Persistence.perform {
            guard copy.isLive, index < copy.images.count else { return }
            var images = copy.images
            images.remove(at: index)
            copy.images = images
            ImageDecodeCache.bump()
            guard Persistence.commit(context) else { return }

        }
    }

    private func processImages(_ datas: [Data]) {
        guard copy.isLive else { return }
        ImageImport.appendCollectionPhotos(datas: datas, into: copy, keepOriginal: keepOriginal, context: context)
    }
}

/// 单张缩略图：悬停显示 × 可删，点击放大。固定 1:1 方格。
private struct ThumbnailView: View {
    @Environment(\.appLanguageCode) private var language
    let data: Data
    var onDelete: () -> Void = {}
    var onEnlarge: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                onEnlarge()
            } label: {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image = AppImage(data: data) {
                            Image(appImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Rectangle().fill(Color.semantic(.quaternarySystemFill))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.96))
            .help(L10n.tr("copy.viewImage", lang: language))

            #if os(macOS)
            if hovering {
                deleteBadge.transition(.opacity)
            }
            #else
            deleteBadge
            #endif
        }
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
    }

    private var deleteBadge: some View {
        Button(action: onDelete) {
            Image(systemName: "xmark.circle.fill")
                #if os(macOS)
                .font(.system(size: 16))
                .foregroundStyle(.white, .red)
                .padding(4)
                #else
                .font(.system(size: 20))
                .foregroundStyle(.white, .red)
                .padding(4)
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
                #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("common.delete", lang: language))
    }
}

/// 编辑藏品档案弹窗（取代原 RenameCopySheet）：完整档案 + 改名。
struct CopyEditSheet: View {
    @State private var isSaving = false

    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    let game: Game
    /// nil = 新建，非 nil = 编辑。
    let copy: PhysicalCopy?
    private let currency: CollectorCurrency

    @State private var version: String
    @State private var count = 1
    @State private var media: CopyMedia
    @State private var regional: CopyRegional
    @State private var condition: CopyCondition
    @State private var acquisition: CopyAcquisition
    @State private var platform: String
    @State private var priceText: String
    @State private var estValueText: String
    @State private var hasPurchaseDate = false
    @State private var purchaseDate = Date()
    @State private var notes: String

    init(game: Game, copy: PhysicalCopy?) {
        self.game = game
        self.copy = copy
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.chinese.localeCode
        let currency = CollectorCurrency.initialize(language: lang)
        self.currency = currency
        let liveGame = game.isLive ? game : nil
        let liveCopy = copy?.isLive == true ? copy : nil
        let nextIndex = (liveGame?.copies.filter(\.isLive).count ?? 0) + 1
        _version = State(initialValue: liveCopy?.version ?? L10n.tr("copy.versionAuto", [nextIndex], lang: lang))
        _count = State(initialValue: liveCopy?.count ?? 1)
        _media = State(initialValue: liveCopy?.media ?? .physicalStandard)
        _regional = State(initialValue: liveCopy?.regional ?? .jp)
        _condition = State(initialValue: liveCopy?.condition ?? .used)
        _acquisition = State(initialValue: liveCopy?.acquisition ?? .officialChannelOverseas)
        let initialPlatform: String = if let liveCopy {
            liveCopy.platform
        } else if let liveGame, !liveGame.platform.isEmpty {
            liveGame.platform
        } else {
            Presets.platforms[0]
        }
        _platform = State(initialValue: initialPlatform)
        // 回填保留原值精度（%.0f 会把 199.5 四舍五入成 "200"，直接点保存就无声改了库里的价格）。
        _priceText = State(initialValue: liveCopy?.price(for: currency).map(Self.priceText) ?? "")
        _estValueText = State(initialValue: liveCopy?.estValue(for: currency).map(Self.priceText) ?? "")
        _hasPurchaseDate = State(initialValue: liveCopy?.purchaseDate != nil)
        _purchaseDate = State(initialValue: liveCopy?.purchaseDate ?? Date())
        _notes = State(initialValue: liveCopy?.notes ?? "")
    }

    /// 价格回填文本：整数不带小数点，小数保留原值（价格来自用户输入解析，无二进制噪声）。
    private static func priceText(_ value: Double) -> String {
        NumericInput.editableText(value)
    }

    private var trimmed: String { version.trimmingCharacters(in: .whitespaces) }
    private var parsedPrice: Double? {
        let t = priceText.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : NumericInput.parse(t)
    }
    private var parsedEst: Double? {
        let t = estValueText.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : NumericInput.parse(t)
    }

    var body: some View {
        #if os(macOS)
        editorContent.frame(width: 460)
        #else
        NavigationStack {
            editorContent
                .navigationTitle(L10n.tr(copy == nil ? "copy.addArchive" : "copy.editArchive", lang: language))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                            .disabled(isSaving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.tr("common.save", lang: language)) { save() }
                            .disabled(isSaving || trimmed.isEmpty)
                    }
                }
        }
        .interactiveDismissDisabled(isSaving)
        #endif
    }

    private var editorContent: some View {
        VStack(spacing: 16) {
            #if os(macOS)
            LText(copy == nil ? "copy.addArchive" : "copy.editArchive")
                .font(.headline)
            #endif
            Form {
                Section {
                    LabeledContent(L10n.tr("copy.version", lang: language)) {
                        BorderedTextField(text: $version, placeholder: L10n.tr("copy.versionPlaceholder", lang: language))
                            #if os(macOS)
                            .frame(width: 280)
                            #else
                            .frame(maxWidth: .infinity)
                            #endif
                    }
                    Stepper(value: $count, in: 1...999) {
                        HStack {
                            LText("copy.count")
                            Spacer()
                            Text(verbatim: "\(count)").monospacedDigit()
                        }
                    }
                }
                Section {
                    PresetOrCustomPicker(
                        title: L10n.tr("completion.platform", lang: language),
                        presets: Presets.platforms,
                        category: .platform,
                        collapsible: true,
                        value: $platform
                    )
                }
                Section {
                    EnumPickerRow(title: L10n.tr("copy.media", lang: language),
                                  cases: CopyMedia.allCases,
                                  selection: $media,
                                  language: language)
                    if media.isPhysical {
                        EnumPickerRow(title: L10n.tr("copy.condition", lang: language),
                                      cases: CopyCondition.allCases,
                                      selection: $condition,
                                      language: language)
                    }
                }
                Section {
                    EnumPickerRow(title: L10n.tr("copy.regional", lang: language),
                                  cases: CopyRegional.allCases,
                                  selection: $regional,
                                  language: language)
                }
                Section {
                    EnumPickerRow(title: L10n.tr("copy.acquisition", lang: language),
                                  cases: CopyAcquisition.allCases,
                                  selection: $acquisition,
                                  language: language)
                }
                Section {
                    LabeledContent("\(L10n.tr("copy.price", lang: language)) (\(currency.rawValue))") {
                        BorderedTextField(text: $priceText, placeholder: "0")
                            #if os(macOS)
                            .frame(width: 140)
                            #else
                            .frame(maxWidth: .infinity)
                            #endif
                    }
                    LabeledContent("\(L10n.tr("copy.estValue", lang: language)) (\(currency.rawValue))") {
                        BorderedTextField(text: $estValueText, placeholder: "0")
                            #if os(macOS)
                            .frame(width: 140)
                            #else
                            .frame(maxWidth: .infinity)
                            #endif
                    }
                }
                Section {
                    Toggle(L10n.tr("copy.purchaseDate", lang: language), isOn: $hasPurchaseDate)
                    if hasPurchaseDate {
                        DateMenuPicker(title: L10n.tr("copy.purchaseDate", lang: language), selection: $purchaseDate, showsLabel: false)
                    }
                    LabeledContent(L10n.tr("copy.notes", lang: language)) {
                        BorderedTextField(text: $notes, placeholder: L10n.tr("copy.notesPlaceholder", lang: language))
                            #if os(macOS)
                            .frame(width: 280)
                            #else
                            .frame(maxWidth: .infinity)
                            #endif
                    }
                }
            }
            .formStyle(.grouped)
            #if os(macOS)
            HStack {
                Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(L10n.tr("common.save", lang: language)) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving)
                    .disabled(trimmed.isEmpty)
            }
            #endif
        }
        #if os(macOS)
        .padding(24)
        #endif
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Persistence.perform {
            defer { isSaving = false }
            guard game.isLive else { return }
            if let copy, !copy.isLive { return }
            guard NumericInput.isValidOptionalText(priceText), NumericInput.isValidOptionalText(estValueText) else {
                AppErrors.shared.report(BackupValidation.fail("price"), key: "validation.numericInvalid")
                return
            }
            let target = copy ?? PhysicalCopy(version: trimmed, count: max(1, count))
            target.version = trimmed
            target.count = max(1, count)
            target.media = media
            target.regional = regional
            target.condition = condition
            target.acquisition = acquisition
            target.platform = platform
            target.setPrice(parsedPrice, for: currency)
            target.setEstValue(parsedEst, for: currency)
            target.purchaseDate = hasPurchaseDate ? purchaseDate : nil
            target.notes = notes
            if copy == nil {
                target.game = game
                context.insert(target)
            }
            guard Persistence.commit(context) else { return }
            dismiss()

        } onCancelled: { isSaving = false }
    }
}

#if !os(macOS)
/// iOS 照片预览用的临时文件 URL（Identifiable 驱动 sheet）。
struct PhotoPreviewItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// iOS 收藏照片查看：QLPreviewController（原生缩放/分享/全屏）。
struct PhotoPreviewController: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
#endif

/// 静谧平台眉标：平台图标 + 平台名，无胶囊底色、无分隔符。
private struct CopyPlatformEyebrow: View {
    let platform: String
    let language: String
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 4 : 5) {
            PlatformIcon(platform: platform, size: compact ? 11 : 12)
            Text(verbatim: Presets.display(platform, category: .platform, language: language))
                .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// 藏品规格表：SwiftUI Grid 自动对齐三语键宽；辅助大字号下自动退为纵向堆叠。
private struct CopyArchiveSpecGrid: View {
    struct Row {
        let label: String
        let value: String
        var monospaced: Bool = false
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let rows: [Row]
    var labelFont: Font = .caption
    var valueFont: Font = .caption
    var compact: Bool = false

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        valueText(row, isAccessibility: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Grid(alignment: .leadingFirstTextBaseline,
                 horizontalSpacing: compact ? 6 : 12,
                 verticalSpacing: compact ? 2 : 5) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(verbatim: row.label)
                            .font(labelFont)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .gridColumnAlignment(.leading)
                        valueText(row, isAccessibility: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func valueText(_ row: Row, isAccessibility: Bool) -> some View {
        let base = Group {
            if row.monospaced {
                Text(verbatim: row.value)
                    .font(valueFont)
                    .monospacedDigit()
            } else {
                Text(verbatim: row.value)
                    .font(valueFont)
            }
        }
        .foregroundStyle(.primary)

        if compact && !isAccessibility {
            base
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            base
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 藏品价格/估值页脚：网格卡两端对齐，列表卡靠左紧凑排布；无中点分隔符。
private struct CopyValuationFooter: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let price: Double?
    let estValue: Double?
    let currency: CollectorCurrency
    let language: String
    var spread: Bool = true
    var compact: Bool = false

    @ViewBuilder
    var body: some View {
        let priceText = PriceFormat.string(price, currency: currency)
        let estText = PriceFormat.string(estValue, currency: currency)
        if priceText != nil || estText != nil {
            VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                Divider()
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        if let priceText {
                            valuationColumn(
                                label: L10n.tr("copy.price", lang: language),
                                value: priceText,
                                alignment: .leading,
                                secondaryValue: false
                            )
                        }
                        if let estText {
                            valuationColumn(
                                label: L10n.tr("copy.estValue", lang: language),
                                value: estText,
                                alignment: .leading,
                                secondaryValue: priceText != nil
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .top, spacing: spread ? (compact ? 6 : 12) : 28) {
                        if let priceText {
                            valuationColumn(
                                label: L10n.tr("copy.price", lang: language),
                                value: priceText,
                                alignment: .leading,
                                secondaryValue: false
                            )
                        }
                        if spread, priceText != nil, estText != nil {
                            Spacer(minLength: compact ? 4 : 8)
                        }
                        if let estText {
                            valuationColumn(
                                label: L10n.tr("copy.estValue", lang: language),
                                value: estText,
                                alignment: (spread && priceText != nil) ? .trailing : .leading,
                                secondaryValue: priceText != nil
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func valuationColumn(
        label: String,
        value: String,
        alignment: HorizontalAlignment,
        secondaryValue: Bool
    ) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(verbatim: label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            Text(verbatim: value)
                .font((compact ? Font.caption : Font.subheadline).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(secondaryValue ? .secondary : .primary)
                .lineLimit(compact && !dynamicTypeSize.isAccessibilitySize ? 1 : nil)
                .minimumScaleFactor(compact && !dynamicTypeSize.isAccessibilitySize ? 0.8 : 1.0)
        }
    }
}

/// 藏品卡片共用操作项（右上角更多菜单与上下文菜单同源）。
private struct CopyCardMenuActions: View {
    let language: String
    let canAddImage: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void
    #if os(macOS)
    let onPhotoLibrary: () -> Void
    let onPickFiles: () -> Void
    #else
    let onAddImage: () -> Void
    #endif

    var body: some View {
        Button {
            onEdit()
        } label: {
            Label(L10n.tr("copy.editArchive", lang: language), systemImage: "pencil")
        }
        #if os(macOS)
        Menu {
            Button(L10n.tr("image.photoLibrary", lang: language)) { onPhotoLibrary() }
                .disabled(!canAddImage)
            Button(L10n.tr("image.fromFiles", lang: language)) { onPickFiles() }
                .disabled(!canAddImage)
        } label: {
            Label(L10n.tr("copy.addImage", lang: language), systemImage: "photo.badge.plus")
        }
        .disabled(!canAddImage)
        #else
        Button {
            onAddImage()
        } label: {
            Label(L10n.tr("copy.addImage", lang: language), systemImage: "photo.badge.plus")
        }
        .disabled(!canAddImage)
        #endif
        Divider()
        Button(role: .destructive) {
            onDelete()
        } label: {
            Label(L10n.tr("common.delete", lang: language), systemImage: "trash")
        }
    }
}

/// 卡片右上角静谧更多菜单（取代常驻红垃圾桶与底部蓝按钮条）。
private struct CopyCardOverflowMenu<Actions: View>: View {
    let language: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Menu {
            actions()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                #if os(macOS)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                #else
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .padding(10)
                .contentShape(Rectangle())
                .padding(-10)
                #endif
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
        .accessibilityLabel(L10n.tr("copy.editArchive", lang: language))
        .help(L10n.tr("copy.editArchive", lang: language))
    }
}

// MARK: - 自写 WrappingLayout（按内容自适应宽度换行，不用 LazyVGrid(.adaptive) 以免截断长标签）

/// 内容自适应换行布局：子视图按各自固有宽度排布，放不下换到下一行。
/// 取代 `LazyVGrid(.adaptive)`——后者空间不足会压缩单格宽度并截断（`lineLimit(1)` 把「官方渠道海淘」截成「官方渠道…」）。
struct WrappingLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
