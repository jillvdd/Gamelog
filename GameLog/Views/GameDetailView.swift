import SwiftUI
import SwiftData

#if os(macOS)
import AppKit
#endif

#if os(iOS)
import NaturalLanguage
#endif

/// iOS 详情页大标题的词边界断行排版：NLTokenizer 按当前语言分词，词内字符间插入
/// U+2060（WORD JOINER，Unicode 断行算法的禁断点）——换行只允许落在词边界，
/// 修掉「死神的遺|言」「戰役|進化」这类 CJK 大标题无视词语的硬折行（用户定稿 2026-08-27）。
/// 实现注记：NLTokenizer 的 token 是 Range<String.Index>，拼串时用 range 映射保词序与空白原样。
#if os(iOS)
func lineBreakAwareTitle(_ raw: String, language: String) -> String {
    guard !raw.isEmpty else { return raw }
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.setLanguage(NLLanguage(language))
    tokenizer.string = raw
    var out = ""
    var cursor = raw.startIndex
    tokenizer.enumerateTokens(in: raw.startIndex..<raw.endIndex) { range, _ in
        out += raw[cursor..<range.lowerBound]
        let word = String(raw[range])
        out += word.map { String($0) }.joined(separator: "\u{2060}")
        cursor = range.upperBound
        return true
    }
    out += raw[cursor...]
    return out
}
#endif

/// 一条通关记录的卡片（详情页内）。
struct CompletionCardView: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var scoreColumnMinimumWidth: CGFloat = 90
    let completion: Completion
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    accessibleHeader
                } else {
                    #if os(macOS)
                    // 头部自适应：整行放得下就单行（原样式）；放不下（窄列如宽窗评价右栏）
                    // 信息项走流式换行、分数与按钮独立成行靠右——避免无谓溢出把卡片内容挤出右边。
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            headerInfoItems
                            Spacer()
                            scoreView
                            editButton
                            deleteButton
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            WrappingLayout(spacing: 6, lineSpacing: 6) {
                                headerInfoItems
                            }
                            HStack {
                                Spacer()
                                scoreView
                                editButton
                                deleteButton
                            }
                        }
                    }
                    #else
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                if let date = completion.date {
                                    Text(verbatim: L10n.date(date, date: .abbreviated, time: .omitted, language: language))
                                        .font(.caption.weight(.semibold))
                                        .fixedSize()
                                }
                                if let playtime = completion.playtime {
                                    Text(verbatim: L10n.tr("completion.playtimeFormat", [playtime], lang: language))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                }
                                Spacer(minLength: 4)
                                scoreView
                                HStack(spacing: 8) {
                                    editButton
                                    deleteButton
                                }
                            }
                            HStack(alignment: .center, spacing: 8) {
                                if completion.date != nil || completion.playtime != nil {
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let date = completion.date {
                                            Text(verbatim: L10n.date(date, date: .abbreviated, time: .omitted, language: language))
                                                .font(.caption.weight(.semibold))
                                                .fixedSize()
                                        }
                                        if let playtime = completion.playtime {
                                            Text(verbatim: L10n.tr("completion.playtimeFormat", [playtime], lang: language))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .fixedSize()
                                        }
                                    }
                                }
                                Spacer(minLength: 4)
                                scoreView
                                HStack(spacing: 8) {
                                    editButton
                                    deleteButton
                                }
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                if completion.date != nil || completion.playtime != nil {
                                    HStack(spacing: 8) {
                                        if let date = completion.date {
                                            Text(verbatim: L10n.date(date, date: .abbreviated, time: .omitted, language: language))
                                                .font(.caption.weight(.semibold))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        if let playtime = completion.playtime {
                                            Text(verbatim: L10n.tr("completion.playtimeFormat", [playtime], lang: language))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                                HStack(spacing: 8) {
                                    scoreView
                                    Spacer(minLength: 4)
                                    HStack(spacing: 8) {
                                        editButton
                                        deleteButton
                                    }
                                }
                            }
                        }
                        if !completion.platform.isEmpty || !completion.degree.isEmpty {
                            WrappingLayout(spacing: 6, lineSpacing: 6) {
                                if !completion.platform.isEmpty {
                                    chip(Presets.display(completion.platform, category: .platform, language: language))
                                }
                                if !completion.degree.isEmpty {
                                    chip(Presets.display(completion.degree, category: .degree, language: language))
                                }
                            }
                        }
                    }
                    #endif
                }
            }

            if completion.hasScores {
                subScores
                    .adaptivePreviewAnchor("completion-scores")
            }

            if !completion.notes.isEmpty {
                Text(verbatim: completion.notes)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface()
        // 描边半径必须跟着 `cardRadius` 走，否则改圆角时边框会错位。
        .overlay(
            RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius, style: .continuous)
                .stroke(Color.semantic(.separator))
        )
    }

    /// At accessibility sizes, metadata and actions get their own rows instead of competing for width.
    private var accessibleHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let date = completion.date {
                Text(verbatim: L10n.date(date, date: .abbreviated, time: .omitted, language: language))
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let playtime = completion.playtime {
                Text(verbatim: L10n.tr("completion.playtimeFormat", [playtime], lang: language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !completion.platform.isEmpty {
                chip(Presets.display(completion.platform, category: .platform, language: language))
            }
            if !completion.degree.isEmpty {
                chip(Presets.display(completion.degree, category: .degree, language: language))
            }
            HStack(spacing: 12) {
                scoreView
                Spacer(minLength: 0)
                editButton
                deleteButton
            }
        }
    }

    @ViewBuilder
    private var subScores: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Dimension.allCases.filter { completion.score(for: $0) != nil }) { dimension in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        LText(dimension.labelKey)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        dimensionScoreValue(dimension)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            // Try the compact six-score row first, then wrap into readable columns in narrow cards.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 6) {
                    dimensionScoreItems
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: scoreColumnMinimumWidth), alignment: .top)], spacing: 10) {
                    dimensionScoreItems
                }
            }
        }
    }

    private var dimensionScoreItems: some View {
        ForEach(Dimension.allCases.filter { completion.score(for: $0) != nil }) { dimension in
            VStack(spacing: 2) {
                LText(dimension.labelKey)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                dimensionScoreValue(dimension)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    private func dimensionScoreValue(_ dimension: Dimension) -> some View {
        Text(verbatim: completion.score(for: dimension).map { String(format: "%.1f", $0) } ?? "—")
            .font(.system(.body, design: .monospaced))
            .fixedSize()
    }

    /// 头部信息项：通关日期 / 平台胶囊 / 通关程度胶囊 / 时长（各缺项跳过）。
    /// macOS 头部单行与流式换行两个分支共用，iOS 分支也用它保持同一样式源。
    @ViewBuilder
    private var headerInfoItems: some View {
        if let date = completion.date {
            Text(verbatim: L10n.date(date, date: .abbreviated, time: .omitted, language: language))
                .font(.system(size: 12, weight: .semibold))
        }
        if !completion.platform.isEmpty {
            chip(Presets.display(completion.platform, category: .platform, language: language))
        }
        if !completion.degree.isEmpty {
            chip(Presets.display(completion.degree, category: .degree, language: language))
        }
        if let playtime = completion.playtime {
            Text(verbatim: L10n.tr("completion.playtimeFormat", [playtime], lang: language))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 平均分显示（已评分显示数字，未评分显示「未评分」）。
    @ViewBuilder
    private var scoreView: some View {
        if let avg = completion.displayAverage {
            Text(verbatim: String(format: "%.1f", avg))
                .font(dynamicTypeSize.isAccessibilitySize ? .title3.bold() : .system(size: 18, weight: .bold))
                .monospacedDigit()
                .fixedSize()
        } else {
            LText("score.unrated")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var editButton: some View {
        Button(action: onEdit) {
            Image(systemName: "pencil")
                #if os(macOS)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                #else
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                #endif
        }
        #if os(macOS)
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.92))
        .help(L10n.tr("common.edit", lang: language))
        #else
        .buttonStyle(.borderless)
        #endif
        .accessibilityLabel(L10n.tr("common.edit", lang: language))
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: onDelete) {
            Image(systemName: "trash")
                #if os(macOS)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                #else
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                #endif
        }
        #if os(macOS)
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.92))
        .help(L10n.tr("common.delete", lang: language))
        #else
        .buttonStyle(.borderless)
        #endif
        .foregroundStyle(.red)
        .accessibilityLabel(L10n.tr("common.delete", lang: language))
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.semantic(.quaternarySystemFill))
            )
    }
}

/// 详情页头部的六维评分条形图：每维度一条，颜色区分，长度按 10 分制比例。
private struct DimensionScoreBars: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let game: Game
    var labelWidth: CGFloat = 96
    var barWidth: CGFloat? = nil
    var columns: Int = 1

    private var ratedDimensions: [Dimension] {
        Dimension.allCases.filter { game.dimensionAverage(for: $0) != nil }
    }

    var body: some View {
        if columns > 1 && !dynamicTypeSize.isAccessibilitySize {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: columns),
                spacing: 10
            ) {
                ForEach(ratedDimensions) { dimension in
                    row(for: dimension)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: dynamicTypeSize.isAccessibilitySize ? 14 : 6) {
                ForEach(ratedDimensions) { dimension in
                    row(for: dimension)
                }
            }
        }
    }

    @ViewBuilder
    private func row(for dimension: Dimension) -> some View {
        let value = game.dimensionAverage(for: dimension)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    LText(dimension.labelKey).font(.caption2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    scoreText(value)
                }
                progress(dimension, value: value)
            }
        } else {
            HStack(spacing: 8) {
                LText(dimension.labelKey)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: labelWidth, alignment: .leading)
                if let barWidth {
                    progress(dimension, value: value).frame(width: barWidth)
                } else {
                    progress(dimension, value: value).frame(maxWidth: .infinity)
                }
                scoreText(value)
            }
        }
    }

    private func scoreText(_ value: Double?) -> some View {
        Text(verbatim: value.map { String(format: "%.1f", $0) } ?? "—")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(minWidth: 28, alignment: .trailing)
    }

    private func progress(_ dimension: Dimension, value: Double?) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.semantic(.quaternarySystemFill))
                if let value {
                    Capsule().fill(dimension.barColor)
                        .frame(width: max(0, geometry.size.width) * min(max(value / 10, 0), 1))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private extension Dimension {
    /// 六维条形图的颜色（详情页用）。
    var barColor: Color {
        switch self {
        case .gameplay: .orange
        case .design: .teal
        case .story: .blue
        case .art: .purple
        case .music: .pink
        case .performance: .green
        }
    }
}

/// 详情页名字下方的其他语言名小字：不带语言标记、上下并排，只显示设置了的，且去掉与主名重复的。
private struct LocalizedNamesSubtitle: View {
    let game: Game
    let currentLanguage: String
    /// 字体：默认 callout（旧单列布局）；宽窗头部传 body 与评分卡平衡。
    var font: Font = .callout

    private var names: [String] {
        let others: [String]
        switch currentLanguage {
        case "zh-Hans": others = [game.name, game.nameJa].compactMap { $0 }
        case "ja": others = [game.nameZh, game.name].compactMap { $0 }
        default: others = [game.nameZh, game.nameJa].compactMap { $0 }
        }
        let display = game.displayName(for: currentLanguage)
        // 空值要滤掉：主名可以为空（见 `Game.name`），不滤会渲染出一行空白。
        return others.filter { !$0.isEmpty && $0 != display }
    }

    var body: some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name)
                        .font(font)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 详情页状态选择器：自定义滑动条（图标 + 文字），无障碍超大字号或极窄宽度回退原生菜单。
private struct DetailStatusPicker: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var status: GameStatus
    var compact: Bool = false

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                nativeMenuPicker
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                GeometryReader { geo in
                    if geo.size.width < CGFloat(GameStatus.allCases.count) * 44 {
                        nativeMenuPicker
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    } else {
                        statusTrack(width: geo.size.width, height: geo.size.height)
                    }
                }
                .frame(height: compact ? 44 : 56)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 12).fill(.thinMaterial)
        }
    }

    private var nativeMenuPicker: some View {
        Picker(L10n.tr("game.status", lang: language), selection: $status) {
            ForEach(GameStatus.allCases) { item in
                Label(L10n.tr(item.labelKey, lang: language), systemImage: item.statusIcon)
                    .tag(item)
            }
        }
        .pickerStyle(.menu)
    }

    private var sliderIndex: Int {
        GameStatus.allCases.firstIndex(of: status) ?? 0
    }

    private func statusCell(_ s: GameStatus, cellWidth: CGFloat, height: CGFloat, compact: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: s.statusIcon)
                .font(.system(size: compact ? 13 : 14, weight: .semibold))
            if !compact {
                Text(verbatim: L10n.tr(s.labelKey, lang: language))
                    .font(.caption2.weight(status == s ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(status == s ? Color.accentColor : Color.secondary)
        .frame(width: cellWidth, height: height)
        .contentShape(Rectangle())
    }

    private func statusTrack(width: CGFloat, height: CGFloat) -> some View {
        let all = GameStatus.allCases
        let cellWidth = width / CGFloat(all.count)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9)
                .fill(SurfaceStyle.segmentHighlight)
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(SurfaceStyle.segmentTrack, lineWidth: 1)
                )
                .frame(width: cellWidth, height: height)
                .offset(x: CGFloat(sliderIndex) * cellWidth)
                .animation(SurfaceStyle.segmentSpring, value: status)
            HStack(spacing: 0) {
                ForEach(all) { s in
                    Button {
                        guard status != s else { return }
                        status = s
                    } label: {
                        statusCell(s, cellWidth: cellWidth, height: height, compact: compact)
                    }
                    .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.94, pressedOpacity: 0.55, hoverStyle: .none))
                    .help(L10n.tr(s.labelKey, lang: language))
                    .accessibilityLabel(L10n.tr(s.labelKey, lang: language))
                    .accessibilityAddTraits(status == s ? .isSelected : [])
                }
            }
        }
    }
}

/// 详情页内部页签（收藏家模式开启时显示分段切换）：详情 = 现有内容，持有 = 收藏记录。
private enum DetailTab: Hashable {
    case details
    case holdings
}

/// 游戏详情页：信息 + 评价 + 通关记录列表（收藏家模式开启时多一个「持有」页签）。
struct GameDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private func usesExpandedLayout(width: CGFloat) -> Bool {
        #if os(iOS)
        AdaptiveLayout.usesExpandedContent(
            regularWidth: horizontalSizeClass == .regular,
            regularHeight: verticalSizeClass == .regular, width: width) && !dynamicTypeSize.isAccessibilitySize
        #else
        false
        #endif
    }

    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(UserCustomization.collectorModeKey) private var collectorMode = false
    /// 隐藏上方毛玻璃（全局开关）：开启 = 无标题 + 无毛玻璃，与 Library / 统计一致。
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    /// 「游戏记录」折叠区是否展开（默认 true = 展开，跨会话记忆）。
    /// 默认展开意味着**加这一节之前长什么样，现在还是什么样**（纯增量）。
    /// 全局一份而不是每个游戏一份，理由见 `externalRecordsSection`。
    @AppStorage(UserCustomization.detailRecordsExpandedKey) private var recordsExpanded = true
    let game: Game

    @State private var detailTab: DetailTab = .details
    @State private var showsGameInformation = false
    @State private var showingEditGame = false
    @State private var showingAddCompletion = false
    @State private var showingAddHolding = false
    @State private var editingCompletion: Completion?
    @State private var pendingDeleteCompletion: Completion?
    @State private var showingDeleteGame = false
    @State private var showingShare = false

    /// 该游戏的**来源记录**（只用来渲染「奖杯」区块）。
    ///
    /// 一律**全量取回再内存过滤**，不读 `game.externalRecords` 这个 inverse ——
    /// 与 `ImportCoordinator` / `ExternalAccountDetailView` 同一条纪律。
    /// 消费前先滤 `isLive`：同步会删记录（`purge` / 换绑），而 `@Query` 结果数组会滞后一帧，
    /// 读已销毁记录的 `titleName` / `account` 就是 SwiftData fatal。
    @Query private var allExternalRecords: [ExternalGameRecord]
    /// 状态机选中值：绑定局部 @State 隔离，避免每次点击时因 game 模型变化导致 Picker 重绘重载。
    /// 初始值在 init 中取自 game.statusValue，确保首帧即正确（不闪一下「已通关」再滑过去）。
    @State private var detailStatus: GameStatus
    @State private var statusSelectionRevision = 0
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    /// iOS 评价编辑 sheet 开关。
    @State private var showingReviewEditor = false
    #if os(iOS)
    @State private var readingAnchor: String?
    #endif
    #endif

    private var platforms: [String] {
        game.platformList
    }

    private var formattedPlatforms: String {
        let separator = (language == "zh-Hans" || language == "ja") ? "、" : ", "
        return platforms
            .map { Presets.display($0, category: .platform, language: language) }
            .joined(separator: separator)
    }

    // MARK: - 奖杯

    /// 这个游戏该显示的奖杯进度（**空数组 = 整块不渲染**）。
    ///
    /// 四条判据，每条都有理由：
    /// - **只认 PlayStation**：奖杯是 PSN 独有的来源事实，任天堂那边没有这个东西
    ///   （`ExternalGameRecord.trophies` 对 Nintendo 恒为 nil，这里再挡一道是纵深）。
    /// - **没有被关联的 PSN 记录、或记录没有奖杯数据 → 那一条不进列表**。留一个空标题
    ///   「奖杯」下面什么都没有，比不显示更糟 —— 用户会以为数据丢了。
    /// - **一条记录一张卡**（2026-09-17 用户要求）。每条来源记录是一个**独立的奖杯套**，
    ///   各有自己的平台与编号。此前这里只取「已获得最多」的那**一条** —— 那会把
    ///   「哪个版本拿了多少」整件事抹掉：港版人中之龙 0 的 PS3/PS4 套与 PS4 套是两套奖杯，
    ///   只显示其中一套，用户就无从知道另一套还剩几个。用户的原话是
    ///   「每个游戏的版本，平台，奖杯一一对应」。
    /// - **排序：已获得降序 → 最近游玩降序 → 编号升序**。第一条因此与旧版的「取最多」
    ///   逐字一致（不制造意外），后两条只为了结果稳定 —— 同分时不会每次刷新换个位置。
    ///
    /// ⚠️ **游玩三项与奖杯取自同一条记录**，不各自去挑「时长最多的那条」——
    /// 那会拼出一份任何单一来源都不存在的组合（奖杯是 PS5 版的、时长是 PS4 版的）。
    /// 宁可每张卡各自同源，也不要一块看起来更丰富、实则拼凑的卡。
    private var trophySources: [TrophySource] {
        let gameID = game.persistentModelID
        let candidates = allExternalRecords.compactMap { record -> TrophySource? in
            guard record.isLive,
                  record.provider == .playstation,
                  record.game?.persistentModelID == gameID,
                  let progress = record.trophies else { return nil }
            // 账号也可能已被解绑（记录随账号级联删除，同样滞后一帧）——
            // 与上面同一条 guard 纪律，读已销毁模型的 `displayName` 同样是 fatal。
            let account = record.account
            return TrophySource(id: record.persistentModelID,
                                titleName: record.titleName,
                                progress: progress,
                                accountName: (account?.isLive == true) ? account?.displayName : nil,
                                platformText: record.psnPlatformDisplay,
                                titleCode: record.titleCodeDisplay,
                                firstPlayedAt: record.firstPlayedAt,
                                lastPlayedAt: record.lastPlayedAt,
                                hours: record.displayHours)
        }
        return candidates.sorted { lhs, rhs in
            if lhs.progress.earnedTotal != rhs.progress.earnedTotal {
                return lhs.progress.earnedTotal > rhs.progress.earnedTotal
            }
            let l = lhs.lastPlayedAt ?? .distantPast
            let r = rhs.lastPlayedAt ?? .distantPast
            if l != r { return l > r }
            return lhs.titleCode < rhs.titleCode
        }
    }

    /// 奖杯区块的来源数据（版式见 `TrophyProgressView`）。
    ///
    /// **值类型，不持有 `@Model`**：记录可能在同步 / 清空时被删掉，而本页还挂在导航栈上，
    /// 持有引用就会在下一帧读已销毁模型（判据见 `Game.isLive`）。`id` 只用来给 `ForEach` 定序。
    private struct TrophySource: Identifiable {
        let id: PersistentIdentifier
        let titleName: String
        let progress: TrophyProgress
        let accountName: String?
        /// 来源给的**平台列表**（`PS3/PS4`）—— 见 `ExternalGameRecord.psnPlatformDisplay`。
        /// 是列表而不是单值：同一个奖杯套可以横跨两个平台，那正是用户要看到的「版本」。
        let platformText: String?
        /// 来源编号的展示写法（`NPWR-08547`）—— 见 `ExternalGameRecord.titleCodeDisplay`。
        let titleCode: String
        let firstPlayedAt: Date?
        let lastPlayedAt: Date?
        let hours: Int?
    }

    // MARK: - 游玩记录（Nintendo）

    /// Nintendo 的游玩记录卡数据（**每条绑定的 Nintendo 记录一张**，版式见 `PlayActivityView`）。
    ///
    /// 入场判据整条交给 `ExternalGameRecord.showsPlayActivityCard`（来源是 Nintendo + 三项至少一项），
    /// 这里只负责取账号名与排序 —— 判定写在视图里的话 DataSmoke 覆盖不到。
    ///
    /// 排序：**最近游玩降序 → 编号升序**。前者是这三项里唯一有先后意义的（用户想看最近在玩的），
    /// 后者只为结果稳定：同一条记录每次刷新都排在同一个位置。奖杯卡那边还多一条「已获得降序」，
    /// 这里没有奖杯可排。
    private var playActivitySources: [PlayActivitySource] {
        let gameID = game.persistentModelID
        let candidates = allExternalRecords.compactMap { record -> PlayActivitySource? in
            guard record.isLive,
                  record.showsPlayActivityCard,
                  record.game?.persistentModelID == gameID else { return nil }
            // 账号也可能已被解绑（记录随账号级联删除，同样滞后一帧）——
            // 与 `trophySources` 同一条 guard 纪律，读已销毁模型的 `displayName` 同样是 fatal。
            let account = record.account
            return PlayActivitySource(id: record.persistentModelID,
                                      titleName: record.titleName,
                                      accountName: (account?.isLive == true) ? account?.displayName : nil,
                                      platformText: record.platform.isEmpty ? nil : record.platform,
                                      titleId: record.titleId,
                                      firstPlayedAt: record.firstPlayedAt,
                                      lastPlayedAt: record.lastPlayedAt,
                                      hours: record.displayHours)
        }
        return candidates.sorted { lhs, rhs in
            let l = lhs.lastPlayedAt ?? .distantPast
            let r = rhs.lastPlayedAt ?? .distantPast
            if l != r { return l > r }
            return lhs.titleId < rhs.titleId
        }
    }

    /// 游玩记录卡的来源数据（版式见 `PlayActivityView`）。值类型、不持有 `@Model`，理由同 `TrophySource`。
    private struct PlayActivitySource: Identifiable {
        let id: PersistentIdentifier
        let titleName: String
        let accountName: String?
        /// 平台名（如「Nintendo Switch」）。
        let platformText: String?
        /// 来源侧标题 ID。**不上屏**（16 位十六进制，用户认不出来），只用于同分时的稳定排序。
        let titleId: String
        let firstPlayedAt: Date?
        let lastPlayedAt: Date?
        let hours: Int?
    }

    // MARK: - 成就（Xbox）

    /// Xbox 成就卡数据（**每条绑定的 Xbox 记录一张**，版式见 `XboxAchievementView`）。
    ///
    /// 入场判据整条交给 `ExternalGameRecord.showsXboxAchievementCard`（来源是 Xbox +
    /// 成就四项或游玩两项至少一项），这里只负责取账号名与排序 —— 判定写在视图里的话
    /// DataSmoke 覆盖不到。
    ///
    /// 排序与 `playActivitySources` 同口径：**最近游玩降序 → titleId 升序**。
    /// 奖杯卡那边多一条「已获得降序」，这里没有对位物 —— 成就数与 Gamerscore 各有各的总数
    /// （52 个成就 / 2000 分），跨游戏比大小没有意义。
    private var xboxSources: [XboxSource] {
        let gameID = game.persistentModelID
        let candidates = allExternalRecords.compactMap { record -> XboxSource? in
            guard record.isLive,
                  record.showsXboxAchievementCard,
                  record.game?.persistentModelID == gameID else { return nil }
            // 账号也可能已被解绑（记录随账号级联删除，同样滞后一帧）——
            // 与 `trophySources` 同一条 guard 纪律，读已销毁模型的 `displayName` 同样是 fatal。
            let account = record.account
            return XboxSource(id: record.persistentModelID,
                              titleName: record.titleName,
                              accountName: (account?.isLive == true) ? account?.displayName : nil,
                              achievements: record.achievements,
                              platformText: record.xboxPlatformDisplay,
                              titleId: record.titleId,
                              lastPlayedAt: record.lastPlayedAt,
                              hours: record.displayHours)
        }
        return candidates.sorted { lhs, rhs in
            let l = lhs.lastPlayedAt ?? .distantPast
            let r = rhs.lastPlayedAt ?? .distantPast
            if l != r { return l > r }
            return lhs.titleId < rhs.titleId
        }
    }

    /// 成就卡的来源数据（版式见 `XboxAchievementView`）。值类型、不持有 `@Model`，理由同 `TrophySource`。
    private struct XboxSource: Identifiable {
        let id: PersistentIdentifier
        let titleName: String
        let accountName: String?
        /// 成就进度。nil = 这条记录没有成就数据（卡片两格显示 `—`）。
        let achievements: AchievementProgress?
        /// 来源给的**可用平台列表**（`Xbox One/Xbox Series X|S`）—— 见 `ExternalGameRecord.xboxPlatformDisplay`。
        let platformText: String?
        /// 来源侧标题 ID。**不上屏**（十进制串，Xbox 自己的界面也不显示它），
        /// 只用于同分时的稳定排序。
        let titleId: String
        let lastPlayedAt: Date?
        let hours: Int?
    }

    /// 「游戏记录」折叠区：一行可点的标题 +（展开时）各来源卡。
    ///
    /// 2026-09-18 用户要求：「给游戏详情页的状态滑块和详情持有滑块中间加一个『游戏记录』…
    /// 点击展开就显示卡片，不展开就收起卡片，另外如果游戏没有绑定游戏记录就不会有这一项」。
    ///
    /// - **一条来源记录都没有 → 整块不渲染**（连标题行也不出现）。判据是
    ///   `externalCardItems.isEmpty`，与卡片本身读的是**同一个数组** —— 两处各判一次的话，
    ///   早晚会出现「标题行在、里面空着」这种自相矛盾的版面。
    /// - **默认展开、且是全局一份**（`UserCustomization.detailRecordsExpandedKey`）而不是
    ///   每个游戏一份：与侧边栏三个分区同一套做法。默认展开 = 纯增量（加这一节之前的版面
    ///   就是现在展开的样子）。代价是「在 A 游戏收起」会让 B 游戏也是收起 —— 用户收起的动机
    ///   通常是「这类信息我暂时不看」，而不是「这个游戏我不看」。
    /// - 展开/收起走 `withAnimation`，与侧边栏同一档 `.easeInOut(duration: 0.2)`。
    ///
    /// ⚠️ 展开时**卡与卡之间仍是页面原有的 28pt 行距**：这里再包一层 `VStack(spacing: 28)`
    /// 正是为了「撑开/收起之外，版面与加这一节之前逐字一致」。`externalActivitySection`
    /// 的单列分支本来靠的就是页面那个 `VStack(spacing: 28)`，现在中间多了本节这一层，
    /// 不补上就变成 12pt —— 那是**顺带改了卡片间距**，不是用户要的改动。
    @ViewBuilder
    private func externalRecordsSection(width: CGFloat) -> some View {
        let items = externalCardItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                recordsHeader(count: items.count)
                if recordsExpanded {
                    VStack(alignment: .leading, spacing: 28) {
                        externalActivitySection(width: width)
                    }
                }
            }
        }
    }

    /// 「游戏记录」那一行：整行可点的折叠开关（chevron + 标题 + 张数）。
    ///
    /// 仿侧边栏的 `SidebarSectionHeader`（`RootView.swift`）：整行可点、`.plain` 按钮样式、
    /// chevron 展开时转 90°。**没有直接复用那个类型** —— 它在 `RootView.swift` 里是 `private`，
    /// 且那份字号/颜色是给侧边栏用的（11pt 全 secondary），拿到详情页会与
    /// `game.completions` 那类区块标题差着两级。
    ///
    /// 标题档位取 `.headline` 而不是 `completionsSection` 的 `.title3.bold()`：这一行既是标题
    /// 也是**开关**，视觉上要比一级区块标题轻，否则页面看起来平白多了一个大区块。
    /// 张数走 `(N)` 的既有写法（同 `game.completions` 旁那个计数），是数字不是句子，不进 L10n。
    ///
    /// ⚠️ `count` 是**卡片数**（`externalCardItems.count`），不是「绑定的来源记录数」——
    /// 两者在真库上并不总相等：**21 条已绑定的 PSN 记录没有奖杯数据**（`trophies == nil`，
    /// PS3 时代没有奖杯套的那些），它们不出卡，于是这类游戏的张数会比绑定记录数少。
    /// 选卡片数的理由：**展开后看到几张就是几**，收起时那一眼给的信息与展开结果自洽；
    /// 写绑定记录数的话，用户展开一数少一张，看起来像丢了一条记录。
    /// （「绑了记录但一张卡都不出」的条目也因此整块不显示 —— 与「没有记录」同样是「没东西可看」。）
    ///
    /// `accessibilityHint` 是这一行专有的：手写的折叠控件不像原生 `DisclosureGroup` 那样
    /// 会被读屏念出「已展开/已折叠」，不给一句说明，读屏用户就不知道这一行点下去会藏起内容。
    private func recordsHeader(count: Int) -> some View {
        Button {
            if reduceMotion {
                recordsExpanded.toggle()
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { recordsExpanded.toggle() }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(recordsExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    // 读屏不该念出「chevron」—— 这一行的语义由标题 + hint 说清。
                    .accessibilityHidden(true)
                LText("game.records")
                    .font(.headline)
                Text(verbatim: "(\(count))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            // 整行可点：`Spacer` 只把内容推到左边，可点区得自己铺满（iPad / iPhone 上尤其要紧）。
            #if !os(macOS)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            #else
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
        .accessibilityValue(L10n.tr(recordsExpanded ? "common.expanded" : "common.collapsed", lang: language))
        .accessibilityHint(L10n.tr("game.records.a11y", lang: language))
    }

    /// 外部账号的事实区：**每条绑定的来源记录一张卡** —— PSN 记录出奖杯卡（`TrophyProgressView`），
    /// Xbox 记录出成就卡（`XboxAchievementView`），Nintendo 记录出游玩记录卡（`PlayActivityView`）。
    ///
    /// ⚠️ **本视图在 `body` 里的 5 个挂载点已收进 `externalRecordsSection` 一处**
    /// （2026-09-18 加「游戏记录」折叠区时改的）：`body` 的 5 个版式分支现在一律调
    /// `externalRecordsSection(width:)`，折叠标题与卡片在那一处一起摆位、一起判空，
    /// 本视图只剩它一个调用点。此前叫 `trophySection`，加了 Nintendo 卡之后改名 ——
    /// 名字得跟着内容走：叫「奖杯」的话，以后往这里加第三个来源时没人会想到来看它。
    ///
    /// **顺序：Xbox 卡 → Nintendo 卡 → PSN 卡**（2026-09-18 用户追加要求：「卡片的排序是
    /// xbox 最优先，其次任天堂，再其次索尼」）。
    ///
    /// ⚠️ 这条**推翻了 §63.6 记的 PSN → Xbox → Nintendo**。那一版的理由是「由重到轻」
    /// （奖杯卡：环 + 四格 + 三项 ＞ 成就卡：环 + 四格 ＞ 游玩卡：三格），推理本身没错，
    /// 但**「哪家的记录更重要」是用户的偏好，不是能从信息密度推出来的结论** ——
    /// 这一版按用户点名的次序排，不再替用户排序。
    ///
    /// 各 `xxxSources` 数组**内部的**排序一个字没动（奖杯卡那条
    /// 「已获得降序 → 最近游玩降序 → 编号升序」仍是 §60 定稿的）—— 改的只是三类之间谁在前。
    /// 空数组天然渲染成空，所以「一条都没有 → 整块不渲染」这条既有语义**靠结构保持**。
    ///
    /// **两张以上 + 窗口够宽 → 两两并排**（2026-09-18 用户要求「一个游戏有多张卡片时
    /// macOS 在窗口尺寸合适的情况下可以有两张卡片并排」）。这只是**摆放方式**变了：
    /// 每张卡的内容、宽度上限（`ExternalCardStyle.maxWidth`）、内部版式都没动 ——
    /// 并排时每列约 412–510pt，仍比卡片自己的上限窄，所以卡看起来是同一种卡。
    /// 并排/堆叠的判据只看宽度、不判平台（理由见 `ExternalCardStyle.twoUpMinWidth`）。
    @ViewBuilder
    private func externalActivitySection(width: CGFloat) -> some View {
        let items = externalCardItems
        let colWidth = ExternalCardStyle.columnWidth(for: width)
        if items.count > 1, width >= ExternalCardStyle.twoUpMinWidth {
            // 外层这个 `VStack(spacing: 28)` 不会改变间距：页面那个
            // `VStack(alignment: .leading, spacing: 28)` 里，卡片本来就是这个间距，
            // 现在换成「一个子视图装着整块」，块内块外的 28 加在一起与原来逐字一致。
            VStack(alignment: .leading, spacing: 28) {
                ForEach(Self.cardRows(items)) { row in
                    HStack(alignment: .top, spacing: ExternalCardStyle.columnSpacing) {
                        ForEach(row.items) { externalCard($0, cardWidth: colWidth) }
                    }
                    // 行**自己**铺满整宽，余量落到右边、卡片保持左对齐 —— 与堆叠版式一致。
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            // 单列堆叠分支：卡片在宽度允许范围内自适应撑开
            ForEach(items) { externalCard($0, cardWidth: colWidth) }
        }
    }

    /// 详情页内容区的宽度：`geo.size.width` 减去页面自己的左右内边距，
    /// 再受页面外层 `.frame(maxWidth: 1500)` 的封顶。
    ///
    /// 只用在「够不够并排」这一件事上（卡片自己的宽度上限比这些都小）——
    /// 所以估得略宽一点点（iPad 那条横幅分支没有 1500 封顶，这里一律按有封顶算）
    /// 不会画错任何东西，最多在极窄的窗口上多试一次并排、再由卡片自身的上限兜住。
    private func contentWidth(_ total: CGFloat, horizontalInset: CGFloat) -> CGFloat {
        max(0, min(total, 1500) - horizontalInset * 2)
    }

    #if os(iOS)
    private struct DivisionAdjustment {
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        var tabletopHeroHeight: CGFloat? = nil
        var postHeaderSpacing: CGFloat = 24
    }

    private func divisionInsets(in geo: GeometryProxy) -> DivisionAdjustment {
        guard #available(iOS 27.1, *) else { return DivisionAdjustment() }
        let regions = geo.reservedRegions(kind: .division)

        // Vertical (book) fold: only apply a side inset when the fold cleanly divides
        // this view into two real panes with comfortable remaining reading width.
        if let vertical = regions.first(where: {
            $0.frame.height > $0.frame.width && $0.frame.width > 0
                && $0.frame.maxX > 0 && $0.frame.minX < geo.size.width
        }) {
            let left = max(0, min(geo.size.width, vertical.frame.minX))
            let right = max(0, min(geo.size.width, vertical.frame.maxX))
            let trailingWidth = max(0, geo.size.width - right)
            let largerPane = max(left, trailingWidth)
            let smallerPane = min(left, trailingWidth)
            if largerPane >= 340 && smallerPane >= 240 {
                return trailingWidth >= left
                    ? DivisionAdjustment(leading: right, trailing: 0)
                    : DivisionAdjustment(leading: 0, trailing: geo.size.width - left)
            }
            return DivisionAdjustment()
        }

        // Horizontal (tabletop) fold: keep full width, avoid slicing the hero banner
        // across the crease, and bridge clearance below the fold when the banner sits
        // right above it.
        if let horizontal = regions.first(where: {
            $0.frame.width > $0.frame.height && $0.frame.height > 0
                && $0.frame.maxY > 0 && $0.frame.minY < geo.size.height
        }) {
            let topPane = max(0, min(geo.size.height, horizontal.frame.minY))
            let foldMaxY = max(0, min(geo.size.height, horizontal.frame.maxY))
            let bottomPane = max(0, geo.size.height - foldMaxY)
            guard topPane >= 160 && bottomPane >= 160 else { return DivisionAdjustment() }
            let clampedHero = min(300, max(140, topPane - 12))
            let clearance = foldMaxY > clampedHero ? max(24, (foldMaxY - clampedHero) + 12) : 24
            let shouldBridgeAfterHero = (topPane - clampedHero) < 80
            return DivisionAdjustment(
                tabletopHeroHeight: clampedHero,
                postHeaderSpacing: shouldBridgeAfterHero ? clearance : 24
            )
        }

        return DivisionAdjustment()
    }
    #endif

    /// 三张卡的来源数据摊平成**一个序列**（顺序：**Xbox → Nintendo → PSN**，见
    /// `externalActivitySection` 的说明）。
    ///
    /// 为什么要有这一步：并排版式是「按第几张两两结对」的，而三张卡出自三个各自排序的
    /// `ForEach` —— 不摊平就没法说清「哪两张是同一行」。
    /// 摊平的次序**同时决定了两件事**：页面上谁先谁后，以及并排时**谁跟谁同一行**
    /// （每行两张）。所以改这个数组的顺序 = 改页面布局，不是纯排序。
    private var externalCardItems: [ExternalCardItem] {
        xboxSources.map(ExternalCardItem.xbox)
            + playActivitySources.map(ExternalCardItem.playActivity)
            + trophySources.map(ExternalCardItem.trophy)
    }

    /// 把卡片按「一行最多两张」切开（并排版式用）。
    ///
    /// 切法保证每段非空，所以下面 `slice[0]` 的下标一定在界内。
    private static func cardRows(_ items: [ExternalCardItem]) -> [ExternalCardRow] {
        var rows: [ExternalCardRow] = []
        var index = 0
        while index < items.count {
            let slice = Array(items[index..<min(index + 2, items.count)])
            rows.append(ExternalCardRow(id: slice[0].id, items: slice))
            index += 2
        }
        return rows
    }

    /// 三张卡里的一页（并排版式的一行）。
    ///
    /// `id` 取首张卡的 —— 一条来源记录只属于一个 provider，所以三张卡之间不会撞 id。
    private struct ExternalCardRow: Identifiable {
        let id: PersistentIdentifier
        let items: [ExternalCardItem]
    }

    /// 详情页上的一张来源卡（三种来源的联合）。
    ///
    /// 值类型、不持有 `@Model`：与 `TrophySource` 那三个数组同一条纪律
    /// （记录可能在同步 / 清空时被删掉，而本页还挂在导航栈上）。
    private enum ExternalCardItem: Identifiable {
        case trophy(TrophySource)
        case xbox(XboxSource)
        case playActivity(PlayActivitySource)

        var id: PersistentIdentifier {
            switch self {
            case .trophy(let source): source.id
            case .xbox(let source): source.id
            case .playActivity(let source): source.id
            }
        }
    }

    /// 画一张卡。三种卡的入参各自取自上面那三个来源数组 —— 这里**只转发、不做判断**，
    /// 入场判据与排序都在各自的 `xxxSources` 里。
    @ViewBuilder
    private func externalCard(_ item: ExternalCardItem, cardWidth: CGFloat? = nil) -> some View {
        switch item {
        case .trophy(let source):
            TrophyProgressView(progress: source.progress,
                               sourceName: source.accountName,
                               titleName: source.titleName,
                               platformText: source.platformText,
                               titleCode: source.titleCode,
                               firstPlayedAt: source.firstPlayedAt,
                               lastPlayedAt: source.lastPlayedAt,
                               hours: source.hours,
                               cardWidth: cardWidth)
        case .xbox(let source):
            XboxAchievementView(achievements: source.achievements,
                                sourceName: source.accountName,
                                titleName: source.titleName,
                                platformText: source.platformText,
                                lastPlayedAt: source.lastPlayedAt,
                                hours: source.hours,
                                cardWidth: cardWidth)
        case .playActivity(let source):
            PlayActivityView(sourceName: source.accountName,
                             titleName: source.titleName,
                             platformText: source.platformText,
                             firstPlayedAt: source.firstPlayedAt,
                             lastPlayedAt: source.lastPlayedAt,
                             hours: source.hours,
                             cardWidth: cardWidth)
        }
    }

    #if os(macOS)
    private func commitMacStatusIfChanged(_ requestedStatus: GameStatus) {
        guard game.isLive, requestedStatus != game.statusValue else { return }
        statusSelectionRevision &+= 1
        let revision = statusSelectionRevision
        Persistence.perform {
            guard revision == statusSelectionRevision, game.isLive else { return }
            guard requestedStatus != game.statusValue else { return }
            game.statusValue = requestedStatus
            guard Persistence.commit(context) else {
                detailStatus = game.statusValue
                return
            }
        }
    }

    private func persistStatusIfChanged() {
        commitMacStatusIfChanged(detailStatus)
    }

    #endif

    #if os(iOS)
    /// Commit a deliberate menu choice without presenting it as saved while the I/O gate is busy.
    private func selectEditorialStatus(_ requested: GameStatus) {
        guard game.isLive else { return }
        statusSelectionRevision &+= 1
        let revision = statusSelectionRevision
        let original = game.statusValue
        Persistence.perform {
            guard revision == statusSelectionRevision, game.isLive,
                  game.statusValue == original else { return }
            guard requested != original else { return }
            game.statusValue = requested
            guard Persistence.commit(context) else { return }
            detailStatus = game.statusValue
        }
    }
    #endif

    /// 构造时即把状态滑块初始值设为游戏当前状态，避免首帧先用默认值画「已通关」再弹簧滑过去。
    init(game: Game) {
        self.game = game
        _detailStatus = State(initialValue: game.isLive ? game.statusValue : .completed)
    }

    var body: some View {
        // 纵深守卫：整库替换后若此页仍被渲染（如通知时序缝隙），game 已 detached，
        // 直接访问属性即 SwiftData fatal——画空视图等导航重置把它弹走（2026-09-08）。
        // 判据用 `isLive` 而非 `isDeleted`：删除落盘后 isDeleted 会翻回 false（见 Game.isLive）。
        if !game.isLive {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
        // 单 ScrollView 内联铺开：游戏信息 → (详情|持有) 滑块 → 详情内容 / 持有档案内联在信息下方。
        // 不再整页替换（§29.9：HoldingsView 已去掉自带 ScrollView，作为内联子视图承载于本 ScrollView）。
        // macOS 已设背景图时走独立分支：heroBanner 提出内边距层外——左右满幅、顶边零间隙贴住
        // 详情页顶端，下方内容保持原 28 边距与原行距；无背景图分支与历史版本逐像素一致。
        GeometryReader { geo in
            #if os(iOS)
            let division = divisionInsets(in: geo)
            let detailWidth = max(0, geo.size.width - division.leading - division.trailing)
            #endif
            ScrollView {
                #if os(macOS)
                if game.heroImage != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        heroBanner(width: geo.size.width)
                            // 横幅与下方内容的距离（2026-08-27 用户反馈逐步收紧：24 → 12 → 6，
                            // 内容区顶部 padding 也从 28 减到 10，合计约 16pt）。
                            .padding(.bottom, 6)
                        VStack(alignment: .leading, spacing: 28) {
                            header(width: geo.size.width - 56, hideCoverBand: true)
                            externalRecordsSection(width: contentWidth(geo.size.width, horizontalInset: 28)).adaptivePreviewAnchor("external-records")
                            if collectorMode {
                                detailTabPicker
                            }
                            if !collectorMode || detailTab == .details {
                                detailsContent(width: geo.size.width - 56).adaptivePreviewAnchor("details")
                            }
                            if collectorMode && detailTab == .holdings {
                                HoldingsView(game: game)
                            }
                        }
                        .padding(.top, 10)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 28)
                    }
                    .frame(maxWidth: 1500)
                    .frame(maxWidth: .infinity, alignment: .top)
                } else {
                    VStack(alignment: .leading, spacing: 28) {
                        header(width: contentWidth(geo.size.width, horizontalInset: 28))
                        externalRecordsSection(width: contentWidth(geo.size.width, horizontalInset: 28)).adaptivePreviewAnchor("external-records")
                        if collectorMode {
                            detailTabPicker
                        }
                        if !collectorMode || detailTab == .details {
                            detailsContent(width: contentWidth(geo.size.width, horizontalInset: 28)).adaptivePreviewAnchor("details")
                        }
                        if collectorMode && detailTab == .holdings {
                            HoldingsView(game: game)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: 1500)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                #else
                let titleBelowBanner = dynamicTypeSize >= .xxLarge || game.logoImage != nil
                VStack(alignment: .leading, spacing: titleBelowBanner ? 24 : division.postHeaderSpacing) {
                    editorialHeader(width: detailWidth, maxHeroHeight: division.tabletopHeroHeight)
                    VStack(alignment: .leading, spacing: 24) {
                        editorialSummary
                        if collectorMode { detailTabPicker }
                        if !collectorMode || detailTab == .details {
                            if usesExpandedLayout(width: detailWidth) && detailWidth >= 700 && game.libraryScore != nil {
                                HStack(alignment: .top, spacing: 24) {
                                    reviewSection
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    iOSDimensionScoreCard(columns: 1)
                                        .frame(width: 320, alignment: .leading)
                                }
                                .id("reading-review")
                            } else {
                                reviewSection.id("reading-review")
                                if game.libraryScore != nil {
                                    iOSDimensionScoreCard(columns: usesExpandedLayout(width: detailWidth) ? 2 : 1)
                                }
                            }
                            externalRecordsSection(width: max(0, detailWidth - 40))
                                .adaptivePreviewAnchor("external-records")
                            completionsSection(twoColumn: usesExpandedLayout(width: detailWidth))
                                .id("reading-completions")
                            if hasGameInformation {
                                DisclosureGroup(isExpanded: $showsGameInformation) {
                                    VStack(alignment: .leading, spacing: 12) {
                                        LocalizedNamesSubtitle(game: game, currentLanguage: language, font: .body)
                                        metadataFlowRow
                                    }
                                    .padding(.top, 8)
                                    .padding(.bottom, 8)
                                } label: {
                                    LText("detail.gameInformation")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .tint(.secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .appPanelSurface()
                                .adaptivePreviewAnchor("details")
                            }
                        }
                        if collectorMode && detailTab == .holdings {
                            HoldingsView(game: game)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.leading, division.leading)
                .padding(.trailing, division.trailing)
                #endif
            }
            #if os(iOS)
            .scrollPosition(id: $readingAnchor)
            #endif
        }
        #if DEBUG
        .modifier(AdaptivePreviewScroll())
        #endif
        #if os(macOS)
        .navigationTitle(hideToolbarGlass ? "" : game.displayName(for: language))
        #else
        // iOS：内容头部已有带平台图标的大名字，导航大标题置空并切 inline，
        // 免得同一名字顶部出现两次（2026-08-27 用户反馈）；顶栏只留返回键与操作钮。
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { detailStatus = game.statusValue }
        // Sync edits from elsewhere. On macOS this also prevents the deferred slider save
        // from overwriting a newer model value when the detail view disappears.
        .onChange(of: game.statusValue) { _, newValue in
            if detailStatus != newValue { detailStatus = newValue }
        }
        #if os(macOS)
        .onChange(of: detailStatus) { _, newValue in commitMacStatusIfChanged(newValue) }
        .onDisappear { persistStatusIfChanged() }
        #endif
        // 全屏毛玻璃下推 + 「隐藏上方毛玻璃」开关由全局 appToolbar() 统一处理。
        .appToolbar()
        .toolbar {
            #if os(macOS)
            if #available(macOS 26.0, *) {
                ToolbarItemGroup(placement: .primaryAction) {
                    toolFavoriteButton
                    toolShareButton
                    if showsToolbarAddButton {
                        toolAddCompletionButton
                    }
                    toolEditButton
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(role: .destructive) {
                            showingDeleteGame = true
                        } label: {
                            Label(L10n.tr("game.deleteGame", lang: language), systemImage: "trash")
                        }
                    } label: {
                        Label(L10n.tr("common.moreActions", lang: language), systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                    }
                    .menuIndicator(.hidden)
                    .accessibilityLabel(L10n.tr("common.moreActions", lang: language))
                    .help(L10n.tr("common.moreActions", lang: language))
                }
            } else {
                ToolbarItem {
                    HStack(spacing: 0) {
                        toolFavoriteButton
                            .toolbarSegmentStyle()
                        toolShareButton
                            .toolbarSegmentStyle()
                        if showsToolbarAddButton {
                            toolAddCompletionButton
                                .toolbarSegmentStyle()
                        }
                        toolEditButton
                            .toolbarSegmentStyle()
                        toolDeleteButton
                            .toolbarSegmentStyle()
                    }
                }
            }
            #else
            // iOS：各钮用相邻的独立 ToolbarItem——系统在 iOS 26+ 自动融进玻璃胶囊，
            // 在 iOS 18–25 各自保持 >= 44×44pt 原生导航栏触控目标。
            if #available(iOS 27.0, *) {
                ToolbarItem(placement: .topBarTrailing) { toolFavoriteButton }
                    .keepsVisibleWhenPossible()
                if showsToolbarAddButton {
                    ToolbarItem(placement: .topBarTrailing) { toolAddCompletionButton }
                        .keepsVisibleWhenPossible()
                }
                ToolbarItem(placement: .topBarTrailing) { toolEditButton }
                    .keepsVisibleWhenPossible()
                ToolbarOverflowMenu {
                    Button {
                        showingShare = true
                    } label: {
                        Label(L10n.tr("library.share", lang: language), systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        showingDeleteGame = true
                    } label: {
                        Label(L10n.tr("game.deleteGame", lang: language), systemImage: "trash")
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) { toolFavoriteButton }
                ToolbarItem(placement: .topBarTrailing) { toolShareButton }
                if showsToolbarAddButton {
                    ToolbarItem(placement: .topBarTrailing) { toolAddCompletionButton }
                }
                ToolbarItem(placement: .topBarTrailing) { toolEditButton }
                ToolbarItem(placement: .topBarTrailing) { toolDeleteButton }
            }
            #endif
        }
        .sheet(isPresented: $showingEditGame) {
            if game.isLive {
                #if os(macOS)
                GameEditView(game: game)
                #else
                NavigationStack { GameEditView(game: game) }
                #endif
            } else {
                Color.clear
            }
        }
        .sheet(isPresented: $showingAddCompletion) {
            if game.isLive {
                #if os(macOS)
                CompletionEditView(game: game, completion: nil)
                #else
                NavigationStack { CompletionEditView(game: game, completion: nil) }
                #endif
            } else {
                Color.clear
            }
        }
        .sheet(isPresented: $showingAddHolding) {
            if game.isLive {
                CopyEditSheet(game: game, copy: nil)
            } else {
                Color.clear
            }
        }
        .sheet(item: $editingCompletion) { completion in
            // 纵深守卫：本条通关记录可能已被删掉（删除游戏会级联删通关记录，而 sheet 由
            // 父视图的 item 绑定撑着）—— 编辑页读它的字段就是 SwiftData fatal（见 `Completion.isLive`）。
            if game.isLive && completion.isLive {
                #if os(macOS)
                CompletionEditView(game: game, completion: completion)
                #else
                NavigationStack { CompletionEditView(game: game, completion: completion) }
                #endif
            } else {
                Color.clear
            }
        }
        .sheet(isPresented: $showingShare) {
            if game.isLive {
                SharePanelView(preselected: [game])
            } else {
                Color.clear
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showingReviewEditor) {
            if game.isLive {
                ReviewEditSheet(game: game)
            } else {
                Color.clear
            }
        }
        #endif
        .platformConfirmDialog(
            L10n.tr("common.confirmDelete", lang: language),
            isPresented: Binding(
                get: { pendingDeleteCompletion != nil },
                set: { if !$0 { pendingDeleteCompletion = nil } }
            ),
            message: L10n.tr("completion.deleteConfirm", lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("common.delete", lang: language),
                    isDestructive: true
                ) {
                let requestedCompletion = pendingDeleteCompletion
                        Persistence.perform {
                            // 纵深守卫：这条记录可能在确认框弹出后被别处删掉（见 `Completion.isLive`）。
                            if let completion = requestedCompletion, completion.isLive {
                                context.delete(completion)
                                guard Persistence.commit(context) else { return }
                            }

                        }
            }
            ]
        )
        .platformConfirmDialog(
            L10n.tr("common.confirmDelete", lang: language),
            isPresented: $showingDeleteGame,
            message: L10n.tr("delete.confirmGame", [game.displayName(for: language)], lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("common.delete", lang: language),
                    isDestructive: true
                ) {
                        Persistence.perform {
                            // 先给这条游戏名下的外部记录打上「别再导入」的标记**再删** ——
                            // 否则下次同步会把它原样建回来，而用户完全不知道发生了什么
                            // （见 `GameMerger.ignoreRecords`）。
                            do { try GameMerger.ignoreRecords(linkedTo: game, in: context) } catch {
                                AppErrors.shared.report(error); return
                            }
                            context.delete(game)
                            guard Persistence.commit(context) else { return }
                            // 缓存 key = persistentModelID+字段，pk 删除后可能被新插入行重用——
                            // 不清缓存旧图会贴到新游戏上（2026-09-05 审计）。
                            ImageDecodeCache.bump()
                            dismiss()

                        }
            }
            ]
        )
        } // else（isLive 纵深守卫）：替换后残留渲染走空分支
    }

    // MARK: - 工具栏按钮

    private var isViewingHoldings: Bool {
        collectorMode && detailTab == .holdings
    }

    private var showsToolbarAddButton: Bool {
        isViewingHoldings || detailStatus.isCompletedOrLongRunning
    }

    private var toolbarAddTitle: String {
        L10n.tr(isViewingHoldings ? "copy.addArchive" : "completion.add", lang: language)
    }

    private var favoriteActionTitle: String {
        L10n.tr(game.isFavorite ? "game.removeFavorite" : "game.addFavorite", lang: language)
    }

    private var toolShareButton: some View {
        Button {
            showingShare = true
        } label: {
            Label(L10n.tr("library.share", lang: language), systemImage: "square.and.arrow.up")
                .labelStyle(.iconOnly)
                .appToolbarIconFont()
        }
        .accessibilityLabel(L10n.tr("library.share", lang: language))
        #if os(macOS)
        .help(L10n.tr("library.share", lang: language))
        #endif
    }

    private var toolAddCompletionButton: some View {
        Button {
            if isViewingHoldings {
                showingAddHolding = true
            } else {
                showingAddCompletion = true
            }
        } label: {
            Label(toolbarAddTitle, systemImage: "plus")
                .labelStyle(.iconOnly)
                .appToolbarIconFont()
        }
        .accessibilityLabel(toolbarAddTitle)
        #if os(macOS)
        .help(toolbarAddTitle)
        #endif
    }

    private var toolEditButton: some View {
        Button {
            showingEditGame = true
        } label: {
            Label(L10n.tr("game.editGame", lang: language), systemImage: "pencil")
                .labelStyle(.iconOnly)
                .appToolbarIconFont()
        }
        .accessibilityLabel(L10n.tr("game.editGame", lang: language))
        #if os(macOS)
        .help(L10n.tr("game.editGame", lang: language))
        #endif
    }

    private var toolDeleteButton: some View {
        Button(role: .destructive) {
            showingDeleteGame = true
        } label: {
            Label(L10n.tr("game.deleteGame", lang: language), systemImage: "trash")
                .labelStyle(.iconOnly)
                .appToolbarIconFont()
                #if !os(macOS)
                .foregroundStyle(.red)
                #endif
        }
        .accessibilityLabel(L10n.tr("game.deleteGame", lang: language))
        #if !os(macOS)
        .tint(.red)
        #endif
        #if os(macOS)
        .help(L10n.tr("game.deleteGame", lang: language))
        #endif
    }

    /// 「我的最爱」爱心开关：标记/取消收藏（库卡片角标、轮播第 2 页、虚拟分组同步）。
    private var toolFavoriteButton: some View {
        Button {
            Persistence.perform {
                guard game.isLive else { return }
                game.isFavorite.toggle()
                _ = Persistence.commit(context)
            }
        } label: {
            Label(favoriteActionTitle,
                  systemImage: game.isFavorite ? "heart.fill" : "heart")
                .labelStyle(.iconOnly)
                .appToolbarIconFont()
                .foregroundStyle(game.isFavorite ? Color.pink : Color.primary)
        }
        .tint(game.isFavorite ? Color.pink : nil)
        .accessibilityLabel(favoriteActionTitle)
        .accessibilityAddTraits(game.isFavorite ? .isSelected : [])
        #if os(macOS)
        .help(favoriteActionTitle)
        #endif
    }

    #if os(iOS)
    /// One content hierarchy at every width: identity, personal experience, scores, history, facts.
    private func editorialHeader(width: CGFloat, maxHeroHeight: CGFloat? = nil) -> some View {
        let baseHeight = AdaptiveLayout.editorialHeroHeight(width: width,
            compactHeight: verticalSizeClass == .compact)
        let height = maxHeroHeight.map { min(baseHeight, $0) } ?? baseHeight
        let separateTitle = dynamicTypeSize >= .xxLarge
        let logo = game.logoImage
        let showsTitleBelowBanner = separateTitle || logo != nil
        let bannerHeight = separateTitle ? min(140, height) : height
        let titleText = lineBreakAwareTitle(game.displayName(for: language), language: language)
        return VStack(alignment: .leading, spacing: 16) {
            Color.clear
                .frame(height: bannerHeight)
                .overlay {
                    if let image = game.heroImage ?? game.landscapeImage ?? game.coverImage {
                        Image(appImage: image).resizable().scaledToFill()
                    } else {
                        LinearGradient(colors: [BrandPalette.gradientTop, BrandPalette.background],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.clear, .black.opacity(showsTitleBelowBanner ? 0.45 : 0.85)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .overlay(alignment: .topLeading) {
                    if let logo {
                        editorialHeroLogo(logo, bannerWidth: width, bannerHeight: bannerHeight)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !showsTitleBelowBanner {
                        HStack(alignment: .bottom, spacing: 16) {
                            coverBlock(height: min(110, bannerHeight * 0.55))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: titleText)
                                    .font(.title2.bold())
                                    .foregroundStyle(.white)
                                    .lineLimit(3)
                                if !platforms.isEmpty {
                                    Text(verbatim: formattedPlatforms)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                            }
                        }
                        .padding(20)
                    }
                }
            if showsTitleBelowBanner {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: titleText)
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    if !platforms.isEmpty {
                        Text(verbatim: formattedPlatforms)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    /// Honor the game's configured logo size and horizontal/vertical alignment in the iOS hero banner.
    private func editorialHeroLogo(_ logo: AppImage, bannerWidth: CGFloat, bannerHeight: CGFloat) -> some View {
        let edgeInset: CGFloat = min(48, max(16, bannerWidth * 0.06))
        let maxLogoWidth = max(0, bannerWidth - edgeInset * 2)
        let scaleBoost: CGFloat = bannerWidth < 500 ? 1.35 : 1.0
        let desiredWidth = min(maxLogoWidth, bannerWidth * game.logoSizeValue.widthRatio * scaleBoost)
        let logoAspect = max(0.25, logo.size.width / max(logo.size.height, 1))
        let maxLogoHeight = bannerHeight * 0.72
        let fittedWidth = min(desiredWidth, maxLogoHeight * logoAspect)
        let fittedHeight = fittedWidth / logoAspect

        let vPad = max(0, bannerHeight - fittedHeight)
        let hPad = max(0, bannerWidth - fittedWidth)
        let topInset: CGFloat = switch game.logoVerticalValue {
        case .top: min(16, vPad * 0.15)
        case .center: vPad / 2
        case .bottom: max(0, vPad - min(20, vPad * 0.25))
        }
        let leadingInset: CGFloat = switch game.logoHorizontalValue {
        case .leading: min(edgeInset, hPad)
        case .center: hPad / 2
        case .trailing: max(0, hPad - edgeInset)
        }

        return Image(appImage: logo)
            .resizable()
            .scaledToFit()
            .frame(width: fittedWidth, height: fittedHeight)
            .shadow(color: .black.opacity(0.35), radius: 7, y: 2)
            .padding(.top, topInset)
            .padding(.leading, leadingInset)
            .frame(width: bannerWidth, height: bannerHeight, alignment: .topLeading)
    }

    private func iOSDimensionScoreCard(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            LText("score.dimensions").font(.headline)
            DimensionScoreBars(game: game, labelWidth: 76, columns: columns)
                .adaptivePreviewAnchor("scores")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appPanelSurface()
    }

    @ViewBuilder
    private var editorialSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                editorialSummaryStack
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        editorialScore
                        completionSummary
                        Spacer(minLength: 16)
                        editorialStatus
                    }
                    editorialSummaryStack
                }
            }
            headerTaglineView
        }
    }

    private var editorialSummaryStack: some View {
        VStack(alignment: .leading, spacing: 12) {
            editorialScore
            completionSummary
            editorialStatus
        }
    }

    private var completionSummary: some View {
        let records = game.completions.filter(\.isLive)
        let count = records.count
        let latest = records.compactMap(\.date).max()
        let countText: String = (language == "en" && count == 1)
            ? "1 completion record"
            : String(format: L10n.tr("completion.summaryCount", lang: language), count)
        let latestText = latest.map {
            L10n.tr("completion.latest", lang: language) + " " + GameCardView.cardDate($0, language: language)
        }
        return Group {
            if let latestText {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: countText)
                        Text(verbatim: latestText)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: countText)
                        Text(verbatim: latestText)
                    }
                }
            } else {
                Text(verbatim: countText)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var editorialScore: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let score = game.libraryScore {
                Text(verbatim: String(format: "%.1f", score))
                    .font(.largeTitle.bold().monospacedDigit())
                LText("score.average").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LText("score.unrated").font(.headline).foregroundStyle(.secondary)
            }
        }
    }

    private var hasGameInformation: Bool {
        let others: [String] = switch language {
        case "zh-Hans": [game.name, game.nameJa].compactMap { $0 }
        case "ja": [game.nameZh, game.name].compactMap { $0 }
        default: [game.nameZh, game.nameJa].compactMap { $0 }
        }
        let display = game.displayName(for: language)
        if others.contains(where: { !$0.isEmpty && $0 != display }) { return true }
        if !platforms.isEmpty || game.releaseDate != nil { return true }
        if let dev = game.developer, !dev.isEmpty { return true }
        if let pub = game.publisher, !pub.isEmpty { return true }
        if let genre = game.genre?.trimmingCharacters(in: .whitespaces), !genre.isEmpty { return true }
        if game.groups.contains(where: \.isLive) { return true }
        return false
    }

    private var editorialStatus: some View {
        Menu {
            ForEach(GameStatus.allCases) { status in
                Toggle(isOn: Binding(
                    get: { status == detailStatus },
                    set: { isSelected in
                        if isSelected { selectEditorialStatus(status) }
                    }
                )) {
                    Label(L10n.tr(status.labelKey, lang: language), systemImage: status.statusIcon)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Label(L10n.tr(detailStatus.labelKey, lang: language), systemImage: detailStatus.statusIcon)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(.thinMaterial, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel(L10n.tr("game.status", lang: language))
        .accessibilityValue(L10n.tr(detailStatus.labelKey, lang: language))
    }

    #endif

    // MARK: - 头部

    /// macOS 头部布局阈值：内容宽 ≥ 此值走「封面顶带 + 信息行 + 评分卡」新布局，低于回落单列。
    /// 窗口 minWidth 980 − 侧边栏最宽 320 − 页面 padding 56 ≈ 604，取 640 留余量。
    private static let wideHeaderThreshold: CGFloat = 640

    private func header(width: CGFloat, hideCoverBand: Bool = false, hideCover: Bool = false) -> some View {
        Group {
            #if os(macOS)
            if hideCoverBand ? width >= Self.wideHeaderThreshold
                : AdaptiveLayout.usesDesktopMediaHeader(width: width, hasScore: game.libraryScore != nil) {
                wideHeader(width: width, hideCoverBand: hideCoverBand)
            } else if hideCoverBand {
                // 有背景图：横幅已在 body 层铺满视口，窄布局这里只出信息列。
                infoBlock
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: 24) {
                    coverBlock
                    infoBlock
                    Spacer()
                }
            }
            #else
            // 常规画布按内容预算排布；紧凑高度或窄分屏始终回落纵向。
            if usesExpandedLayout(width: width), width >= 680, game.libraryScore != nil, !hideCover {
                // 无横幅版式（无横向封面/无背景图）：封面 + 信息 + 评分卡三栏。
                HStack(alignment: .top, spacing: 24) {
                    coverBlock
                    VStack(alignment: .leading, spacing: 12) {
                        nameRow
                        LocalizedNamesSubtitle(game: game, currentLanguage: language, font: .body)
                        metadataFlowRow
                        headerTaglineView
                        DetailStatusPicker(status: $detailStatus)
                            .frame(maxWidth: 640, alignment: .leading)
                    }
                    scoreCard
                    Spacer(minLength: 0)
                }
            } else if usesExpandedLayout(width: width), game.libraryScore != nil {
                // 有横幅（hideCover）或中等宽度：横幅已在 body 层铺满，信息 + 评分卡双栏。
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        nameRow
                        LocalizedNamesSubtitle(game: game, currentLanguage: language, font: .body)
                        metadataFlowRow
                        headerTaglineView
                        DetailStatusPicker(status: $detailStatus)
                            .frame(maxWidth: 640, alignment: .leading)
                    }
                    scoreCard
                    Spacer(minLength: 0)
                }
            } else if hideCover {
                // iOS 横向封面横幅版式：横幅已在 body 层贴屏满宽，这里只出信息列。
                infoBlock
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    coverBlock
                    infoBlock
                }
            }
            #endif
        }
    }

    /// iOS 横向封面横幅（2026-08-27 grill 定稿）：设了 landscapeData 时启用。
    /// 宽度铺满屏幕、顶贴导航栏下方，高 = 屏宽 ÷ 图片宽高比；上限 260pt——超竖长图
    /// 等比缩小居中留透明边，绝不裁切不拉伸。纯图无前景无圆角无描边（贴屏通栏）。
    fileprivate func landscapeBanner(width: CGFloat) -> some View {
        let capHeight: CGFloat = 260
        let imageAspect = game.landscapeImage.map { $0.size.width / max($0.size.height, 1) } ?? (920.0 / 430.0)
        let imageHeight = min(capHeight, width / max(imageAspect, 0.5))
        return Group {
            if let image = game.landscapeImage {
                Image(appImage: image)
                    .resizable()
                    .scaledToFit()
                    // 超竖长图在框内等比缩小、默认居中留透明边（scaledToFit 行为即所需）。
                    .frame(width: width, height: imageHeight)
            }
        }
        .frame(width: width, height: imageHeight)
    }
    /// iPad 横向封面横幅（需求②，2026-09-05）：iPhone 版 landscapeBanner 去掉 260pt
    /// 高度上限——iPad 竖屏宽 744pt，920×430 横图全宽显示高 ~347pt，正合「提升高度、
    /// 占满屏宽不留白边」；上限只在横屏 hero 分支接管后才需要（横屏不再走此函数）。
    /// 横屏无背景图回落此分支时宽 1133 高 530 略高，仍完整显示不裁切，可接受。
    fileprivate func expandedLandscapeBanner(width: CGFloat) -> some View {
        let imageAspect = game.landscapeImage.map { $0.size.width / max($0.size.height, 1) } ?? (920.0 / 430.0)
        let imageHeight = min(560, width / max(imageAspect, 0.5))
        return Group {
            if let image = game.landscapeImage {
                Image(appImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: width, height: imageHeight)
            }
        }
        .frame(width: width, height: imageHeight)
    }

    /// macOS 宽窗头部：
    /// - 无背景图时：左侧竖版封面 + 中间名字/别名/元数据/状态滑块 + 右侧评分卡（经典主机媒体横向看板，不再有孤立顶带）。
    /// - 已设背景图时：heroBanner 已在顶带铺满视口，下方信息列在左、评分卡在右。
    @ViewBuilder
    private func wideHeader(width: CGFloat, hideCoverBand: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 24) {
                if !hideCoverBand {
                    coverBlock
                }

                VStack(alignment: .leading, spacing: 12) {
                    nameRow
                    LocalizedNamesSubtitle(game: game, currentLanguage: language, font: .body)
                    metadataFlowRow
                    headerTaglineView
                    DetailStatusPicker(status: $detailStatus)
                        .frame(maxWidth: 680, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if game.libraryScore != nil {
                    scoreCard
                }
            }
        }
    }

    /// 宽窗头部横幅：已设背景图时启用。2026-08-27 用户定稿口径：
    /// **整幅背景图无裁切显示**——宽度铺满内容区、顶边钉在详情页内容最顶端，
    /// 高度 = 内容宽 ÷ 图片自身宽高比（随窗口联动伸缩）；窄高比之外的超宽图到不了
    /// 预设横幅高度也接受（底部留白不强行拉伸）。仅对病态竖长图按 maxHeight 上限
    /// 整体等比缩小留边，绝不裁切。前景贴左缘 48 缩进、垂直居中于图片实际高度。
    /// Logo 与背景锁死为同一元素：宽度 = 横幅宽度 × 三档尺寸系数（logoSizeValue，默认
    /// medium = 0.195），与背景同源于横幅宽度——缩窗时两者等比联动不脱节。水平/垂直
    /// 位置各三档（logoHorizontalValue/logoVerticalValue）：垂直在剩余空白中锚定
    /// 上/中/下，水平左 48 / 居中 / 右 48。源 logo 尺寸比例各异，用户按游戏微调。
    fileprivate func heroBanner(width: CGFloat) -> some View {
        // 病态竖长图兜底上限：SGDB heroes 正常都 ≥2.3:1 触不到；防手动上传竖图把首屏撑爆。
        let capHeight: CGFloat = 560
        let imageAspect = game.heroImage.map { $0.size.width / max($0.size.height, 1) } ?? 3.1
        let imageHeight = min(capHeight, width / max(imageAspect, 0.5))
        return ZStack(alignment: .leading) {
            Color.clear
                .overlay(alignment: .topLeading) {
                    if let hero = game.heroImage {
                        Image(appImage: hero)
                            .resizable()
                            .scaledToFit()
                            .frame(width: width, height: imageHeight, alignment: .topLeading)
                            .overlay {
                                if game.logoImage == nil {
                                    LinearGradient(
                                        colors: [.black.opacity(0.45), .clear],
                                        startPoint: .leading, endPoint: .center
                                    )
                                }
                            }
                            .overlay(alignment: .bottom) {
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.45)],
                                    startPoint: .top, endPoint: .bottom
                                )
                                .frame(height: imageHeight * 0.45)
                            }
                    }
                }
            heroForeground(bannerHeight: imageHeight, bannerWidth: width)
        }
        .frame(width: width, height: imageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.semantic(.separator), lineWidth: 1)
        )
    }

    /// 横幅前景：背景图 + Logo 同设时用 Logo 取代 2:3 封面——宽度按三档尺寸定比随背景
    /// 等比缩放；水平/垂直按三档选项锚定。无 Logo 时回退 2:3 封面块（矮横幅内等比缩小
    /// 防出界，仍垂直居中）。
    @ViewBuilder
    private func heroForeground(bannerHeight: CGFloat, bannerWidth: CGFloat) -> some View {
        if let logo = game.logoImage {
            let logoWidth = bannerWidth * game.logoSizeValue.widthRatio
            let logoHeight = logo.size.height / max(logo.size.width, 1) * logoWidth
            let vPad = max(0, bannerHeight - logoHeight)
            let hPad = max(0, bannerWidth - logoWidth)
            let topInset: CGFloat = switch game.logoVerticalValue {
            case .top: 0
            case .center: vPad / 2
            case .bottom: vPad * 0.75   // 贴底观感：底部留白 = 顶部 1/3，不真贴死底缘
            }
            let leadingInset: CGFloat = switch game.logoHorizontalValue {
            case .leading: 48
            case .center: hPad / 2
            case .trailing: hPad - 48
            }
            Image(appImage: logo)
                .resizable()
                .scaledToFit()
                .frame(width: logoWidth)
                .shadow(color: .black.opacity(0.35), radius: 7, y: 2)
                .padding(.top, topInset)
                .padding(.leading, leadingInset)
                .frame(width: bannerWidth, height: bannerHeight, alignment: .topLeading)
        } else {
            // 无 Logo：2:3 封面前景。与背景锁死等比联动——高度 = 横幅高度 × 0.85（上下留少量
            // 呼吸边），宽度按封面框比例换算；横幅随窗变窄时封面同步缩小不脱节。左 48 + 垂直居中。
            let coverHeight = bannerHeight * 0.85
            HStack(spacing: 0) {
                coverBlock(height: coverHeight)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                Spacer(minLength: 0)
            }
            .padding(.leading, 48)
            .frame(width: bannerWidth, height: bannerHeight, alignment: .center)
        }
    }

    /// 游戏名 + 平台图标（宽窄两种布局共用的名字行，保留 ViewThatFits 换行）。
    /// 图标行与名字中轴对齐：各平台图标放大系数不同（白底字标原尺寸 / PS 1.2× / 其余 1.5×），
    /// firstTextBaseline 对图片等效底对齐、顶部参差；居中后多出的高度上下均分。
    private var nameRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: game.displayName(for: language))
                    .font(.system(size: 30, weight: .bold))
                GamePlatformIcons(platforms: platforms, maxCount: 10, iconSize: 20)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: game.displayName(for: language))
                    .font(.system(size: 30, weight: .bold))
                GamePlatformIcons(platforms: platforms, maxCount: 10, iconSize: 20)
            }
        }
    }

    /// 元数据区（宽窗）：平台行 → 发售日期行 → 厂商/发行商/游戏类型行，各自缺项跳过。
    @ViewBuilder
    private var metadataFlowRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !platforms.isEmpty {
                Text(verbatim: formattedPlatforms)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            if let date = game.releaseDate {
                Text(verbatim: L10n.date(date, date: .long, time: .omitted, language: language))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            factPieces(font: .body)
            let liveGroups = game.groups.filter(\.isLive)
            if !liveGroups.isEmpty {
                groupPills(liveGroups)
                    .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private func groupPills(_ liveGroups: [GameGroup]) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(liveGroups) { group in
                    groupPill(group.name)
                }
            }
        } else {
            WrappingLayout(spacing: 6, lineSpacing: 6) {
                ForEach(liveGroups) { group in
                    groupPill(group.name)
                }
            }
        }
    }

    private func groupPill(_ name: String) -> some View {
        Text(verbatim: name)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.semantic(.quaternarySystemFill))
            )
    }

    /// 开发商 / 发行商（一段式小字）；游戏类型独立成行。各自缺项跳过，全空整行不占位。
    /// 字体参数：宽窗传 body 与评分卡平衡，窄布局保持 callout。
    @ViewBuilder
    private func factPieces(font: Font = .callout) -> some View {
        let house = [game.developer, game.publisher].compactMap { $0 }.filter { !$0.isEmpty }
        let genre = game.genre?.trimmingCharacters(in: .whitespaces) ?? ""
        if !house.isEmpty {
            Text(verbatim: house.joined(separator: " / "))
                .font(font)
                .foregroundStyle(.secondary)
        }
        if !genre.isEmpty {
            Text(verbatim: genre)
                .font(font)
                .foregroundStyle(.secondary)
        }
    }

    /// 宽窗头部右侧评分卡：库显示分 + 六维条形图，玻璃底 + 描边（与状态滑块同材质语言）。
    /// 未评分（libraryScore == nil，含想玩等轻量状态）时调用方整卡不渲染、右侧留白。
    private var scoreCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: game.libraryScore.map { String(format: "%.1f", $0) } ?? "")
                    .font(.system(size: 44, weight: .bold))
                    .monospacedDigit()
                LText("score.average")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Divider()
            DimensionScoreBars(game: game, labelWidth: 72).adaptivePreviewAnchor("scores")
        }
        .padding(18)
        .frame(width: 310, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.thinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.semantic(.separator), lineWidth: 1))
    }

    /// 封面块：160×213 竖版封面（无封面时占位图标）；height 可调版本供 heroBanner 前景
    /// 在矮横幅里等比缩小使用（宽高比锁定原框比例）。
    fileprivate func coverBlock(height: CGFloat) -> some View {
        let w = height * 160 / 213
        return Group {
            if let image = game.coverImage {
                Image(appImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    Rectangle().fill(Color.semantic(.quaternarySystemFill))
                    Image(systemName: "gamecontroller")
                        .font(.system(size: 40 * height / 213))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: w, height: height)
        .background(Rectangle().fill(Color.semantic(.quaternarySystemFill)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    private var coverBlock: some View {
        coverBlock(height: 213)
    }

    /// 信息块：主名/其他语言名/发售日/平台/分组/评分与条形图。
    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 大标题走词边界断行排版（iOS；U+2060 禁词内断行，见 lineBreakAwareTitle）。
            #if os(iOS)
            let titleText = lineBreakAwareTitle(game.displayName(for: language), language: language)
            #else
            let titleText = game.displayName(for: language)
            #endif
            // 名字 + 平台图标：一行放得下就并排；放不下（尤其多平台+超宽字标）自动换行成两行，避免撑宽整页布局。
            // 图标行与名字中轴对齐（各平台放大系数不同，基线/底对齐会顶部参差，同宽窗 nameRow 口径）。
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 6) {
                    Text(verbatim: titleText)
                        .font(.system(size: 26, weight: .bold))
                    GamePlatformIcons(platforms: platforms, maxCount: 10, iconSize: 18)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: titleText)
                        .font(.system(size: 26, weight: .bold))
                    GamePlatformIcons(platforms: platforms, maxCount: 10, iconSize: 18)
                }
            }
            LocalizedNamesSubtitle(game: game, currentLanguage: language)

            if !platforms.isEmpty {
                Text(verbatim: formattedPlatforms)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let date = game.releaseDate {
                Text(verbatim: L10n.date(date, date: .long, time: .omitted, language: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            factPieces()

            let liveGroups = game.groups.filter(\.isLive)
            if !liveGroups.isEmpty {
                groupPills(liveGroups)
            }

            headerTaglineView

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let score = game.libraryScore {
                        Text(verbatim: String(format: "%.1f", score))
                            .font(.system(size: 44, weight: .bold))
                            .monospacedDigit()
                        LText("score.average")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    } else {
                        LText("score.unrated")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                if game.libraryScore != nil {
                    DimensionScoreBars(game: game, barWidth: 160).adaptivePreviewAnchor("scores")
                }
            }
            .padding(.top, 6)

            // 状态机滑块：全局移到分数区下方（2026-08-27 用户定稿，双平台所有头部布局统一）。
            // 自定义滑动条（offset 滑块），点击即切换本地选中态并即时动画；模型写入延后到
            // 离开详情页（.onDisappear）才持久化，避免点击即同步写 SwiftData 触发整页 body
            // 重算导致的滑块卡顿（§29.14 差异 A）。图标 + 文字同显。
            DetailStatusPicker(status: $detailStatus)
        }
    }

    // MARK: - 评价

    /// 一句话评价（tagline）展示在游戏信息头部，直接随游戏信息一起呈现。
    @ViewBuilder
    private var headerTaglineView: some View {
        if !game.reviewTitle.isEmpty {
            Text(verbatim: game.reviewTitle)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    /// 长评正文：Markdown 渲染（标题 / 加粗 / 斜体 / 列表），像一篇文章；未填写时显示占位引导。
    @ViewBuilder
    private var reviewBodySection: some View {
        if !game.reviewBody.isEmpty {
            MarkdownReviewView(markdown: game.reviewBody)
                .textSelection(.enabled)
        } else {
            LText("review.emptyPlaceholder")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// 「编辑评价」入口：macOS 打开独立编辑窗口（写字台），iOS 弹出编辑 sheet。
    /// iOS 端只留编辑图标（square.and.pencil），不带文字。
    private var reviewEditButton: some View {
        Button {
            openReviewEditor()
        } label: {
            #if os(macOS)
            Label(L10n.tr("review.edit", lang: language), systemImage: "square.and.pencil")
            #else
            Image(systemName: "square.and.pencil")
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            #endif
        }
        #if os(macOS)
        // macOS 分支带文字：使用系统标准 bordered 按钮，与相邻「添加」按钮同高同色。
        .appStandardButton()
        .controlSize(.small)
        .help(L10n.tr("review.edit", lang: language))
        #else
        .buttonStyle(.borderless)
        .foregroundStyle(Color.accentColor)
        #endif
        .accessibilityLabel(L10n.tr("review.edit", lang: language))
    }

    private func openReviewEditor() {
        #if os(macOS)
        // game / group 互斥：GroupFooter 设 groupID 时会清 gameID，这里对称清 groupID——
        // 否则编辑过分组评价后再开任一游戏的写字台，load() 先查 groupID 会载入上次的分组。
        ReviewEditorSession.shared.groupID = nil
        ReviewEditorSession.shared.gameID = game.persistentModelID
        openWindow(id: "reviewEditor")
        #else
        showingReviewEditor = true
        #endif
    }

    /// 评价区（单栏模式）：顶部工具行（含编辑入口）+ Markdown 长评正文（始终显示，未写时显示占位）。
    private var reviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("review.header", lang: language))
                    .font(.title3.bold())
                Spacer()
                reviewEditButton
            }
            reviewBodySection
        }
    }

    // MARK: - 通关记录

    /// 详情页内容（评价 + 通关记录）。收藏家模式关时直接显示；开时在「详情」页签显示。
    @ViewBuilder
    private func detailsContent(width: CGFloat) -> some View {
        if width >= 1000 || (usesExpandedLayout(width: width) && width >= 760) {
            if detailStatus.isCompletedOrLongRunning {
                wideContent(contentWidth: min(1500, width) - 56)
            } else {
                reviewSection
            }
        } else {
            reviewSection
            completionsSection(twoColumn: false)
        }
    }

    /// 收藏家模式的「详情 / 持有」切换：双平台统一使用原生分段控件。
    private var detailTabPicker: some View {
        Picker(L10n.tr("detail.details", lang: language), selection: $detailTab) {
            LText("detail.details").tag(DetailTab.details)
            LText("detail.holdings").tag(DetailTab.holdings)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        #if os(macOS)
        .frame(maxWidth: 280, alignment: .leading)
        #endif
    }

    /// 宽窗口双列：评价标题与正文占约 58% 宽度，通关记录占剩余。
    /// 评价标题与「通关记录」标题同为 title3 粗体，两列顶部天然对齐。
    private func wideContent(contentWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L10n.tr("review.header", lang: language))
                        .font(.title3.bold())
                    Spacer()
                    reviewEditButton
                }
                reviewBodySection
            }
            .frame(width: max(340, contentWidth * 0.58), alignment: .leading)
            completionsSection(twoColumn: false)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func completionsSection(twoColumn: Bool = false) -> some View {
        // 已通关/长线游玩显示通关记录区；想玩等在玩轻量状态隐藏（数据保留，切回已通关恢复显示）。
        // detailStatus follows the committed model on iOS and the local slider on macOS.
        if detailStatus.isCompletedOrLongRunning {
            VStack(alignment: .leading, spacing: 12) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        LText("game.completions")
                            .font(.title3.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            completionCount
                            Spacer(minLength: 0)
                            addCompletionButton
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        LText("game.completions")
                            .font(.title3.bold())
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        completionCount
                        Spacer(minLength: 8)
                        addCompletionButton
                    }
                }

                if game.sortedCompletions.isEmpty {
                    LText("game.noCompletions")
                        .foregroundStyle(.secondary)
                } else if twoColumn && game.sortedCompletions.count > 1 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                        ForEach(game.sortedCompletions) { completion in
                            CompletionCardView(
                                completion: completion,
                                onEdit: { editingCompletion = completion },
                                onDelete: { pendingDeleteCompletion = completion }
                            )
                        }
                    }
                } else {
                    ForEach(game.sortedCompletions) { completion in
                        CompletionCardView(
                            completion: completion,
                            onEdit: { editingCompletion = completion },
                            onDelete: { pendingDeleteCompletion = completion }
                        )
                    }
                }
            }
            .adaptivePreviewAnchor("completions")
        }
    }

    private var completionCount: some View {
        Text(verbatim: "(\(game.completions.filter(\.isLive).count))")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var addCompletionButton: some View {
        Button {
            showingAddCompletion = true
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(L10n.tr("completion.addShort", lang: language), systemImage: "plus.circle")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    #if !os(macOS)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    #endif
                Image(systemName: "plus.circle")
                    #if !os(macOS)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    #endif
            }
        }
        #if os(macOS)
        .appStandardButton()
        .controlSize(.small)
        .help(L10n.tr("completion.add", lang: language))
        #endif
        .accessibilityLabel(L10n.tr("completion.add", lang: language))
    }
}
