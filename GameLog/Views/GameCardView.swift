import SwiftUI
import SwiftData

/// 五类图解码缓存已抽到 Support/ImageDecodeCache.swift（key = persistentModelID+字段，
/// 不再对整段图片 Data 做 O(n) 哈希）。此处保留清空入口供「清除缓存」调用。
extension GameCardView {
    /// 清空封面解码缓存（「清除缓存」功能调用；NSCache 内存态，正常也会自动清理）。
    static func clearCoverCache() {
        ImageDecodeCache.bump()
    }
}

/// 已销毁模型的占位格：**什么都不读、什么都不画**，只把格子尺寸占住。
///
/// 它不是「装饰」，是防止进程崩溃的最后一格。批量删除后 SwiftUI 可能还会用旧数组
/// 重跑一次卡片 body，而那时模型已经销毁（`!game.isLive`）—— 读它任何一个属性
/// 都是 `Fatal error: This backing data was detached from a context`，整进程崩
/// （详见 `GameCardView.body` 里那段说明）。这里刻意不接收 `Game` 参数：
/// 拿不到模型就无法误读它。
///
/// 尺寸按卡型给足（网格卡 2:3、方形网格卡 1:1、列表行 62、宽卡 100），这样下一帧真数据
/// 刷新时网格/列表不会先塌一下再弹回来。
struct DeletedModelPlaceholder: View {
    enum Style {
        case gridCard
        /// 方形网格卡（1:1）。**必须单独一档**：两种网格的格子高度不同，
        /// 删除那一帧若按 `gridCard` 预留 2:3，方形网格的行高会先塌一截再弹回来。
        case squareGridCard
        case listRow
        case wideCard
    }

    let style: Style

    var body: some View {
        switch style {
        case .gridCard:
            Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
        case .squareGridCard:
            Color.clear.aspectRatio(1.0, contentMode: .fit)
        case .listRow:
            Color.clear.frame(height: 62)
        case .wideCard:
            Color.clear.frame(minHeight: 100)
        }
    }
}

/// 卡片左上角的「我的最爱」爱心角标（网格卡 / iOS 宽卡共用）。
struct FavoriteHeartBadge: View {
    var onPlaceholder: Bool = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 12))
            .foregroundStyle(onPlaceholder ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
            .shadow(color: onPlaceholder ? .clear : .black.opacity(0.45), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// 游戏名右侧的平台图标：最多显示 maxCount 个，超出显示 +N。
/// 仅作为平台符号提示，下方的平台文字行保持不变。
/// 与名字同行时整体垂直居中对齐（不用 firstTextBaseline——图标放大系数随平台不同，
/// 底对齐会让各图标顶部参差；居中后多出的高度上下均分，观感齐平）。
struct GamePlatformIcons: View {
    let platforms: [String]
    var maxCount: Int = 3
    var iconSize: CGFloat = 12

    var body: some View {
        let shown = platforms.prefix(maxCount)
        HStack(alignment: .center, spacing: 3) {
            ForEach(shown, id: \.self) { p in
                PlatformIcon(platform: p, size: iconSize)
            }
            if platforms.count > maxCount {
                Text(verbatim: "+\(platforms.count - maxCount)")
                    .font(.system(size: iconSize * 0.85))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 网格卡的格子形状。库里的两种网格只差这一个参数，其余（徽章位置、信息行、极简模式、
/// 右键菜单）全部共用 —— 所以它是 `GameCardView` 的参数，而不是另写一个卡片视图。
enum CardShape {
    /// 竖版封面网格（2:3）。库的默认网格，也是 iOS 网格。
    case portrait
    /// 方形封面网格（1:1，macOS 第三视图）。
    ///
    /// 语义（用户拍板）：**整格统一 1:1**。填充方式**不看格子形状**，看「这张图放进这个 1:1
    /// 格会不会被裁」—— 由 `AppImage.letterboxes(inBoxAspect:)` 判定：
    /// 方图与竖版封面都比 1:1 格窄 → `fill`（方图满铺；竖图居中裁切填满，格子齐平，
    /// 代价是竖图上下被裁）；**横图比格子宽 → `fit`** 完整显示、上下留空。
    /// 所以 §55 的结论原样成立（方形网格用方图满铺），只是补上了横图这一档。
    case square
}

/// 网格视图中的游戏卡片：封面 + 库显示分徽章 + 名称 + 平台/日期。
/// 极简模式（2026-09-05 用户要求，设置「个性化」开关默认关）：只显示封面 +
/// 右上角胶囊 + 爱心角标，封面下方信息全部隐藏。
struct GameCardView: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 网格极简模式开关（UserCustomization.minimalGridKey，默认关闭）。
    @AppStorage(UserCustomization.minimalGridKey) private var minimalGrid = false
    #if os(macOS)
    @AppStorage(UserCustomization.macCardDensityKey) private var macCardDensity = "detailed"
    #endif
    private var showsCardDates: Bool {
        #if os(macOS)
        macCardDensity != "compact"
        #else
        true
        #endif
    }
    let game: Game
    /// 格子形状。默认竖版 = 既有全部调用点零改动。
    var shape: CardShape = .portrait

    /// 封面锚点比例：竖版 2:3、方形 1:1。
    private var coverAspectRatio: CGFloat {
        shape == .square ? 1.0 : 2.0 / 3.0
    }

    /// 封面填充方式：**由「这张图放进这个格子会不会被裁」决定**，不由格子形状决定。
    ///
    /// 判据只有一处 —— `AppImage.letterboxes(inBoxAspect:)`（`Models/Artwork.swift`）：
    /// 源图比格子更宽（宽出 1.15 一档）就 `fit`（完整显示、上下留空），否则 `fill`（填满、裁边）。
    ///
    /// - 方形网格 + 方图 → 比 1:1 格窄 → `fill`，方图正好满铺（§55 的决策，没变）；
    /// - 方形网格 + 竖版封面 → 更窄 → `fill`，居中裁切填满（格子齐平，代价是竖图上下被裁）；
    /// - 方形网格 + **横图** → 更宽 → `fit`（**新增**：以前方形网格一律 `fill`，
    ///   而横图被裁掉的是左右两侧，正是用户报的"封面被放大然后裁切"）；
    /// - 竖版网格 + 方图 → 更宽 → `fit`（上下留空，§54.6）；
    /// - 竖版网格 + 竖版封面 → 一样宽 → `fill`（照旧）。
    ///
    /// 关键是**看实际要画的那张图**（`preferredArtwork`，方形网格读的是 `squareGridImage`）——
    /// 改造前这里读的是「封面位那一张是不是方形」（旧属性 `Game.coverIsSquare`，已删除），
    /// 那个问法有两个答不出的：方形网格读的是**另一个槽**（方图），横图也不是「非方」两个字
    /// 能概括的（320×176 落进"非方"就一律被裁）。
    ///
    /// 单拆一个属性是因为三元表达式会读不出来（`.fill` 被推成 `CGSize`）。
    private var coverContentMode: ContentMode {
        guard let image = preferredArtwork else { return .fill }
        return image.letterboxes(inBoxAspect: coverAspectRatio) ? .fit : .fill
    }

    /// 内容是否需要自己圆角：`fit` 那一半够不到外层框的四个角，要自己圆（否则是四个直角
    /// 浮在圆角卡片里）。`fill` 那一半由外层 `cover` 的 `clipShape` 裁，这里给 0 = 什么都不做。
    private var coverInnerRadius: CGFloat {
        coverContentMode == .fit ? 8 : 0
    }

    private var cover: some View {
        // 固定比例方格锚点：用 Color.clear 占位确定尺寸，图片覆盖裁剪，
        // 避免 Image 自带比例撑高单元格导致与相邻卡片重叠（参见 §4.22 安全图案）。
        // ⚠️ 锚点**不随图片比例变**：方图与竖图占同样大的格子，网格才不会错位。
        Color.clear
            .aspectRatio(coverAspectRatio, contentMode: .fit)
            .overlay { coverContent }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// 卡片该读哪张图 —— **两种网格各有一套槽位优先级**，都定义在 `Artwork.swift`：
    /// - 竖版网格：`Game.coverImage`（2:3 竖版优先，没有才退方图）；
    /// - 方形网格：`Game.squareGridImage`（**1:1 方图优先**，没有才退竖版封面居中裁切）。
    ///
    /// 分两套的原因是 2026-09-17 用户实测反馈「库内原有游戏的方形网格视图没有用方形封面而是
    /// 竖向封面」：两槽都有的游戏若照 `coverImage` 读，1:1 格子里塞的是竖版封面。
    private var preferredArtwork: AppImage? {
        shape == .square ? game.squareGridImage : game.coverImage
    }

    @ViewBuilder
    private var coverContent: some View {
        if let image = preferredArtwork {
            Image(appImage: image)
                .resizable()
                .aspectRatio(contentMode: coverContentMode)
                // fit 的那一半要自己圆角；fill 的那一半由外层裁，见 `coverInnerRadius`。
                .clipShape(RoundedRectangle(cornerRadius: coverInnerRadius, style: .continuous))
        } else {
            ZStack {
                Rectangle()
                    .fill(Color.semantic(.quaternarySystemFill))
                Image(systemName: "gamecontroller")
                    .font(.system(size: 32))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }

    private var platformText: String {
        let list = game.platformList
        guard !list.isEmpty else { return "" }
        let shown = list.prefix(2).map { Presets.display($0, category: .platform, language: language) }
            .joined(separator: ", ")
        if list.count > 2 {
            return "\(shown), +\(list.count - 2)"
        }
        return shown
    }

    /// 通关日期行（全部记录中最大的通关日期，与库排序同口径；无日期不显示）。
    private var clearDateText: String? {
        game.latestCompletionDate.map {
            L10n.tr("card.cleared", [Self.cardDate($0, language: language)], lang: language)
        }
    }

    /// 发售日期行（有发售日才显示）。
    private var releaseDateText: String? {
        game.releaseDate.map {
            L10n.tr("card.released", [Self.cardDate($0, language: language)], lang: language)
        }
    }

    /// 跟随界面语言的卡片日期格式。此前 `Date.formatted` 跟随系统 locale，
    /// 中文界面会显示英文日期「2 Aug 2026」。
    /// DateFormatter 按 language 缓存——大网格每卡片每次渲染都新建 Formatter
    /// 是已知性能坑（苹果文档明示重 Formatter 创建昂贵，2026-09-05 审计）。
    private static var cardDateFormatters: [String: DateFormatter] = [:]
    static func cardDate(_ date: Date, language: String) -> String {
        let fmt: DateFormatter
        if let cached = cardDateFormatters[language] {
            fmt = cached
        } else {
            let f = DateFormatter()
            f.locale = Locale(identifier: language)
            if language == "zh-Hans" || language == "ja" {
                f.dateFormat = "yyyy年M月d日"
            } else {
                f.dateFormat = "MMM d, yyyy"
            }
            cardDateFormatters[language] = f
            fmt = f
        }
        return fmt.string(from: date)
    }

    var body: some View {
        // ⚠️ 删除守卫必须在最外层，且必须在**读任何属性之前**。
        //
        // 为什么卡片 body 会拿着一个已销毁的模型再跑一遍：批量删除（「清空导入数据」一次
        // 删掉几百个条目、备份导入整库替换）之后，`@Query` 会给出新数组，但 SwiftUI 已经
        // 排队的渲染动作（实测是 `ScrollViewCommitMutation.commit`）仍带着**旧数组**里那个
        // 子视图重新求值 —— 而那一刻删除早已落盘。2026-09-16 真机崩溃现场就是它。
        //
        // 判据用 `Game.isLive`（= `modelContext != nil`），**不是 `isDeleted`** ——
        // 后者在 `save()` 之后会翻回 false，见 `Game.isLive` 的说明。
        if !game.isLive {
            // 方形网格要单独一档占位：1:1 与 2:3 的格子高度不同，用错档会让行高先塌再弹。
            DeletedModelPlaceholder(style: shape == .square ? .squareGridCard : .gridCard)
        } else if minimalGrid {
            // Capture the accessible description while the model is known to be live.
            let platforms = game.platformList.map {
                Presets.display($0, category: .platform, language: language)
            }.joined(separator: ", ")
            let score = game.libraryScore.map {
                "\(L10n.tr("share.field.score", lang: language)): \(GameBadge.formatScore($0))"
            }
            let description = [game.displayName(for: language), platforms,
                               L10n.tr(game.statusValue.labelKey, lang: language),
                               game.version.map { L10n.tr($0.labelKey, lang: language) }, score,
                               game.isFavorite ? L10n.tr("game.favorites", lang: language) : nil]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            // 极简模式：仅封面 + 右上角胶囊 + 爱心角标（无名称/平台/日期信息行）。
            let isPlaceholder = preferredArtwork == nil
            ZStack(alignment: .topTrailing) {
                cover
                GameBadge(game: game, style: .glass, onPlaceholder: isPlaceholder)
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if game.isFavorite {
                    FavoriteHeartBadge(onPlaceholder: isPlaceholder)
                        .padding(8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: description))
        } else {
            fullCard
        }
    }

    /// 完整信息卡（默认）：封面 + 徽章 + 名称/平台 + 日期行。
    private var fullCard: some View {
        let isPlaceholder = preferredArtwork == nil
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                cover
                GameBadge(game: game, style: .glass, onPlaceholder: isPlaceholder)
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if game.isFavorite {
                    FavoriteHeartBadge(onPlaceholder: isPlaceholder)
                        .padding(8)
                }
            }
            #if os(macOS)
            Text(verbatim: game.displayName(for: language))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            HStack(spacing: 4) {
                GamePlatformIcons(platforms: game.platformList, maxCount: 3, iconSize: 12)
                    .accessibilityHidden(true)
                Text(verbatim: platformText)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 15, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: game.platformList.map {
                Presets.display($0, category: .platform, language: language)
            }.joined(separator: ", ")))
            .accessibilityHidden(platformText.isEmpty)
            if showsCardDates {
                Text(verbatim: releaseDateText ?? " ")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityHidden(releaseDateText == nil)
                Text(verbatim: clearDateText ?? " ")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityHidden(clearDateText == nil)
            }
            #else
            // 名字 + 平台图标：一行放得下就并排；放不下（多平台/超宽字标/大字号）图标换到名字下方一行，名字不被挤压省略。
            // 图标行与名字中轴对齐（各平台放大系数不同，基线/底对齐会顶部参差）。
            // 使用语义字号 `.footnote.weight(.semibold)` 随动态字号缩放，确保 AX 下标题始终大于下方 `.caption2` 元数据。
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 4) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    GamePlatformIcons(platforms: game.platformList, maxCount: 3, iconSize: 12)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    GamePlatformIcons(platforms: game.platformList, maxCount: 3, iconSize: 12)
                }
            }
            if !platformText.isEmpty {
                Text(verbatim: platformText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            // 发售日期在上(有才显示),通关日期在下——按时间先后自然排列。
            if showsCardDates, let releaseDateText {
                Text(verbatim: releaseDateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if showsCardDates, let clearDateText {
                Text(verbatim: clearDateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func formatScore(_ score: Double) -> String {
        String(format: "%.1f", score)
    }
}

/// 列表视图中的游戏行。
struct GameRowView: View {
    @Environment(\.appLanguageCode) private var language
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif
    let game: Game

    private var subtitle: String {
        game.platformList
            .map { Presets.display($0, category: .platform, language: language) }
            .joined(separator: ", ")
    }

    var body: some View {
        // 已销毁模型的守卫 —— 同 `GameCardView.body` 的那段说明，必须在读任何属性之前。
        if !game.isLive {
            DeletedModelPlaceholder(style: .listRow)
        } else {
            rowContent
        }
    }

    /// 行内缩略图的框。写成常量是因为**画图的判据与 `frame` 必须用同一个数** ——
    /// 分头写一个 40/54、一个 0.74，改一处漏一处就会变成「按这个比例判断、放进那个框里」。
    private static let thumbSize = CGSize(width: 40, height: 54)
    private static var thumbAspect: CGFloat { thumbSize.width / thumbSize.height }

    private var rowContent: some View {
        HStack(spacing: 12) {
            Group {
                if let image = game.coverImage {
                    Image(appImage: image)
                        .resizable()
                        // 比 40×54 这个框宽的图（方形来源的 1:1 图标、导入的横图）完整显示、
                        // 上下留空；竖版封面同样宽 → 照旧填满裁切。行高不变，列表不会跳。
                        // 见 `AppImage.letterboxes(inBoxAspect:)`（判据只有那一处）。
                        .aspectRatio(contentMode: image.letterboxes(inBoxAspect: Self.thumbAspect) ? .fit : .fill)
                } else {
                    ZStack {
                        Rectangle().fill(Color.semantic(.quaternarySystemFill))
                        Image(systemName: "gamecontroller")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(width: Self.thumbSize.width, height: Self.thumbSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            #if os(iOS)
            if horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
                compactDetails
            } else {
                wideDetails
            }
            #else
            wideDetails
            #endif

            #if os(iOS)
            if horizontalSizeClass == .compact {
                GameBadge(game: game, style: .plain).fixedSize()
            } else {
                GameBadge(game: game, style: .plain)
            }
            #else
            GameBadge(game: game, style: .plain)
            #endif
        }
        .padding(.vertical, 4)
    }

    #if os(iOS)
    private var compactDetails: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: game.displayName(for: language))
                .font(.subheadline.weight(.medium))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 4) {
                GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let developer = game.developer, !developer.isEmpty {
                Text(verbatim: developer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    #endif

    private var wideDetails: some View {
        Group {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(verbatim: game.displayName(for: language))
                        #if os(iOS)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        #else
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        #endif
                    GamePlatformIcons(platforms: game.platformList, maxCount: 4, iconSize: 13)
                }
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let developer = game.developer, !developer.isEmpty {
                Text(verbatim: developer)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: 160, alignment: .trailing)
                    .padding(.trailing, 8)
            }
        }
    }
}

/// iOS 库「单列横向卡」视图（2026-08-28 第五稿）：SwiftUI 卡片形态——玻璃材质圆角卡底
/// （.regularMaterial + 细描边 + 投影，明暗模式自适应）。左列 = **方形封面**满卡高
/// （上下左右全贴边无框，方形空间零裁切；无方图回落竖版封面等高居中透卡底），封面右上角
/// 覆盖液态玻璃评分/状态胶囊（与网格卡同一 glassCapsuleBadge）；右列整块 = 可显示文字区：
/// 标题（词边界断行，同详情页 lineBreakAwareTitle 口径）+ 平台图标行在顶端，元数据面板
/// （发售日期 / 厂商·发行商 / 游戏类型 / 通关日期，裸值带小标题，缺项跳过）贴底。
struct GameWideCardView: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var compactTitleFontSize: CGFloat = 15
    @ScaledMetric(relativeTo: .headline) private var expandedTitleFontSize: CGFloat = 18
    @ScaledMetric(relativeTo: .caption) private var compactMetaFontSize: CGFloat = 12
    @ScaledMetric(relativeTo: .subheadline) private var expandedMetaFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption2) private var compactMetaLabelFontSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption2) private var expandedMetaLabelFontSize: CGFloat = 10
    let game: Game
    /// Grid content width; the parent explicitly selects one or two columns.
    var viewWidth: CGFloat = 0
    var expandedLayout = false

    private var horizontalExpandedCard: Bool {
        AdaptiveLayout.usesHorizontalCards(expanded: expandedLayout, width: viewWidth)
    }

    private var clearDateValue: String? {
        game.latestCompletionDate.map { GameCardView.cardDate($0, language: language) }
    }

    private var releaseDateText: String? {
        game.releaseDate.map { GameCardView.cardDate($0, language: language) }
    }

    private var genreText: String? {
        let genre = game.genre?.trimmingCharacters(in: .whitespaces) ?? ""
        return genre.isEmpty ? nil : genre
    }

    /// 卡内标题：套详情页同款词边界断行（U+2060 禁词内断行；iOS 专属函数，macOS 原样）。
    private var titleText: String {
        #if os(iOS)
        lineBreakAwareTitle(game.displayName(for: language), language: language)
        #else
        game.displayName(for: language)
        #endif
    }

    var body: some View {
        // 已销毁模型的守卫 —— 同 `GameCardView.body` 的那段说明，必须在读任何属性之前。
        if !game.isLive {
            DeletedModelPlaceholder(style: .wideCard)
        } else if dynamicTypeSize.isAccessibilitySize {
            verticalCard
        } else if horizontalExpandedCard {
            horizontalCard
        } else if expandedLayout {
            verticalCard
        } else {
            horizontalCard
        }
    }

    /// Two-column cards stack artwork over text until each column can fit a horizontal row;
    /// accessibility sizes also stack so titles and metadata retain full card width.
    private var verticalCard: some View {
        let coverW = verticalCoverEdge
        let coverH = dynamicTypeSize.isAccessibilitySize ? min(coverW, 220) : coverW
        return VStack(alignment: .leading, spacing: 0) {
            imageArea(width: coverW, height: coverH)
                .overlay(alignment: .topTrailing) {
                    trailingBadge.padding(6)
                }
                .overlay(alignment: .topLeading) {
                    if game.isFavorite {
                        FavoriteHeartBadge(onPlaceholder: !hasArtwork)
                            .padding(8)
                    }
                }

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: titleText)
                        .font(.system(size: titleFontSize, weight: .semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    GamePlatformIcons(platforms: game.platformList, maxCount: 5, iconSize: 15)
                }
                Spacer(minLength: 6)
                metaBlock(twoColumn: !dynamicTypeSize.isAccessibilitySize)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(minHeight: AdaptiveLayout.portraitTextBlockMinimumHeight, alignment: .topLeading)
        }
        .background(.regularMaterial, in: Self.cardShape)
        .overlay(Self.cardShape.strokeBorder(.quaternary, lineWidth: 0.5))
        .clipShape(Self.cardShape)
        .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    /// A square cover exactly matches its measured column; never imposes a minimum overflow.
    private var verticalCoverEdge: CGFloat {
        guard viewWidth > 0 else { return 349 }
        return expandedLayout ? AdaptiveLayout.columnWidth(in: viewWidth) : viewWidth
    }
    private var titleFontSize: CGFloat { horizontalExpandedCard ? expandedTitleFontSize : compactTitleFontSize }
    private var metaFontSize: CGFloat { horizontalExpandedCard ? expandedMetaFontSize : compactMetaFontSize }
    private var metaLabelFontSize: CGFloat { horizontalExpandedCard ? expandedMetaLabelFontSize : compactMetaLabelFontSize }
    private var metaSpacing: CGFloat { horizontalExpandedCard ? 4 : 3 }

    /// 横版卡（iPhone 全部 + Duo/iPad 宽屏）：左方形封面随卡高自适应填满、右列预留标题空间，单列小屏最多三行。
    private var horizontalCard: some View {
        HStack(alignment: .top, spacing: 0) {
            // 左列：占位定宽并随右列自然高度伸展，避免固定高度裁掉标题或底部元数据；
            // 右上角评分/状态胶囊（覆盖在图上，网格卡同款 padding 6）。
            Color.clear
                .frame(width: coverEdge)
                .frame(maxHeight: .infinity)
                .overlay {
                    GeometryReader { proxy in
                        imageArea(
                            width: max(proxy.size.width, coverEdge),
                            height: max(proxy.size.height, cardMinHeight)
                        )
                    }
                }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    trailingBadge.padding(6)
                }
                .overlay(alignment: .topLeading) {
                    if game.isFavorite {
                        FavoriteHeartBadge(onPlaceholder: !hasArtwork)
                            .padding(8)
                    }
                }

            // 右列：整块可显示文字区——标题+平台在顶端（标题优先布局），元数据面板贴底。
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: titleText)
                        .font(.system(size: titleFontSize, weight: .semibold))
                        .lineLimit(horizontalExpandedCard ? 2 : 3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    GamePlatformIcons(platforms: game.platformList, maxCount: 5, iconSize: horizontalExpandedCard ? 15 : 12)
                }
                Spacer(minLength: 6)
                metaBlock(showsCredits: horizontalExpandedCard)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: cardMinHeight, alignment: .topLeading)
            .background(Color.semantic(.quaternarySystemFill).opacity(0.45))
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: Self.cardShape)
        .overlay(Self.cardShape.strokeBorder(.quaternary, lineWidth: 0.5))
        .clipShape(Self.cardShape)
        .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private static let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    /// Compact rows reserve more width for text; large two-column rows use larger type.
    private var cardMinHeight: CGFloat { horizontalExpandedCard ? 260 : 215 }
    private var coverEdge: CGFloat {
        guard viewWidth > 0 else { return cardMinHeight }
        let rowWidth = expandedLayout ? AdaptiveLayout.columnWidth(in: viewWidth) : viewWidth
        return AdaptiveLayout.compactCoverEdge(in: rowWidth) * (horizontalExpandedCard ? 1 : 0.88)
    }

    /// 竖卡以双列展示元数据；横卡保留单列，各缺项整组跳过。
    @ViewBuilder
    private func metaBlock(twoColumn: Bool = false, showsCredits: Bool = true) -> some View {
        if twoColumn {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 10, alignment: .topLeading),
                GridItem(.flexible(), spacing: 10, alignment: .topLeading)
            ], alignment: .leading, spacing: 6) {
                metaItems(showsCredits: showsCredits)
            }
        } else {
            VStack(alignment: .leading, spacing: metaSpacing) {
                metaItems(showsCredits: showsCredits)
            }
        }
    }

    @ViewBuilder
    private func metaItems(showsCredits: Bool) -> some View {
        if let releaseDateText {
            metaItem(titleKey: "game.releaseDate", value: releaseDateText, valueLimit: 1)
        }
        if let clearDateValue {
            metaItem(titleKey: "card.clearedDate", value: clearDateValue, valueLimit: 1)
        }
        if showsCredits, let developerText {
            metaItem(titleKey: "game.developer", value: developerText, valueLimit: 2)
        }
        if showsCredits, let publisherText {
            metaItem(titleKey: "game.publisher", value: publisherText, valueLimit: 2)
        }
        if let genreText {
            metaItem(titleKey: "game.genre", value: genreText, valueLimit: 1)
        }
    }

    private var developerText: String? {
        let s = game.developer?.trimmingCharacters(in: .whitespaces) ?? ""
        return s.isEmpty ? nil : s
    }

    private var publisherText: String? {
        let s = game.publisher?.trimmingCharacters(in: .whitespaces) ?? ""
        return s.isEmpty ? nil : s
    }

    /// 一条元数据：小号次要色标题 + 值（长值在词边界处截断省略）。字号随 iPad 档升档。
    @ViewBuilder
    private func metaItem(titleKey: String, value: String, valueLimit: Int) -> some View {
        #if os(iOS)
        let valueText = lineBreakAwareTitle(value, language: language)
        #else
        let valueText = value
        #endif
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: L10n.tr(titleKey, lang: language))
                .font(.system(size: metaLabelFontSize, weight: .medium))
                .foregroundStyle(.tertiary)
                .textCase(.uppercase)
                .lineLimit(1)
            Text(verbatim: valueText)
                .font(.system(size: metaFontSize))
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : valueLimit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 横卡按实际宽高填满图区；竖卡保留正方形封面。
    @ViewBuilder
    private func imageArea(edge: CGFloat) -> some View {
        imageArea(width: edge, height: edge)
    }

    @ViewBuilder
    private func imageArea(width: CGFloat, height: CGFloat) -> some View {
        let boxAspect = width / max(height, 1)
        if let image = game.squareImage {
            ZStack {
                Image(appImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .blur(radius: 18)
                    .overlay(Color.black.opacity(0.22))
                    .clipped()
                Image(appImage: image)
                    .resizable()
                    .aspectRatio(contentMode: image.letterboxes(inBoxAspect: boxAspect) ? .fit : .fill)
                    .frame(width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
        } else if let image = game.coverImage ?? game.landscapeImage {
            ZStack {
                Image(appImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .blur(radius: 20)
                    .overlay(Color.black.opacity(0.25))
                    .clipped()
                Image(appImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
        } else {
            ZStack {
                Rectangle().fill(Color.semantic(.quaternarySystemFill))
                Image(systemName: "gamecontroller")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(width: width, height: height)
        }
    }

    private var hasArtwork: Bool {
        game.squareImage != nil || game.coverImage != nil || game.landscapeImage != nil
    }

    /// 右上角徽章：GameBadge(.glass) 统一入口（规则与样式单一归属 Support/StatusStyle.swift）。
    private var trailingBadge: some View {
        GameBadge(game: game, style: .glass, onPlaceholder: !hasArtwork)
    }
}

/// 新建分组的弹窗。空名或重名不允许保存。
struct NewGroupSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GameGroup.name) private var groups: [GameGroup]
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private var isDuplicate: Bool {
        !trimmed.isEmpty && groups.contains { $0.isLive && $0.name == trimmed }
    }
    private var canCreate: Bool { !trimmed.isEmpty && !isDuplicate }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            LText("group.newGroup")
                .font(.headline)
            BorderedTextField(
                text: $name,
                placeholder: L10n.tr("group.name", lang: language),
                onSubmit: {
                    if canCreate { createGroup() }
                }
            )
            .focused($isFocused)
            .frame(maxWidth: .infinity)
            // 固定高度占位，避免错误出现时窗口跳动
            Text(verbatim: isDuplicate ? L10n.tr("group.nameExists", lang: language) : " ")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
            HStack(spacing: 12) {
                Spacer()
                Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("common.create", lang: language)) { createGroup() }
                    .keyboardShortcut(.defaultAction)
                    .appPrimaryButton()
                    .disabled(!canCreate)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { isFocused = true }
        #else
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.tr("group.name", lang: language), text: $name)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            if canCreate { createGroup() }
                        }
                } footer: {
                    if isDuplicate {
                        Text(verbatim: L10n.tr("group.nameExists", lang: language))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(L10n.tr("group.newGroup", lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.create", lang: language)) { createGroup() }
                        .fontWeight(.semibold)
                        .disabled(!canCreate)
                }
            }
            .onAppear { isFocused = true }
        }
        #endif
    }

    private func createGroup() {
        Persistence.perform {
            guard Persistence.createGroup(trimmed, in: context) else { return }
            dismiss()
        }
    }
}
