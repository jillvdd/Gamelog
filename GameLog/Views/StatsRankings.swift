import SwiftUI
import SwiftData

// MARK: - 排名计算

/// 榜单条目：游戏 + 分数。
struct RankingEntry: Identifiable {
    let game: Game
    /// 展示用分数（平均分榜为取整到 0.1 的值，维度榜为原始均值）。
    let score: Double
    /// 排序用原始值（平均分榜与展示值可不同，实现「按原始值排、显示取整值」）。
    let sortScore: Double
    var id: PersistentIdentifier { game.persistentModelID }
}

/// 排行榜计算：平均分榜 + 六维榜。
/// 口径：平均分按库显示分（`rawLibraryScore` 排序、展示取整到 0.1）、维度按该维度均值（原始值）；
/// `platform` 非 nil 时只按该平台下的通关记录算（统计页榜单恒为整体，完整榜页可切换平台）。
/// 无该维度/无评分的游戏不进入对应榜；同原始值按游戏名升序、名次连续。
enum Rankings {

    static func byAverage(games: [Game], platform: String?) -> [RankingEntry] {
        games.compactMap { game in
            game.rawLibraryScore(platform: platform).map { raw in
                RankingEntry(game: game, score: ScoreMath.roundScore(raw), sortScore: raw)
            }
        }
        .sorted(by: rankLess)
    }

    static func byDimension(_ dimension: Dimension, games: [Game], platform: String?) -> [RankingEntry] {
        games.compactMap { game in
            game.dimensionAverage(for: dimension, platform: platform).map { raw in
                RankingEntry(game: game, score: raw, sortScore: raw)
            }
        }
        .sorted(by: rankLess)
    }

    static func byPlaytime(games: [Game], platform: String?) -> [RankingEntry] {
        let platform = platform.map(Presets.canonicalPlatform)
        return games.compactMap { game in
            let hours: Double? = {
                if let platform {
                    let comps = game.completions.filter { $0.isLive && Presets.canonicalPlatform($0.platform) == platform }
                    let logged = comps.compactMap(\.playtime).reduce(0, +)
                    if logged > 0 { return logged }
                    let extHours = game.externalRecords
                        .filter { $0.isLive && Presets.canonicalPlatform($0.platform) == platform }
                        .compactMap(\.playedHours)
                        .reduce(0, +)
                    return extHours > 0 ? extHours : nil
                } else {
                    return LibraryStats.gamePlaytime(game)
                }
            }()
            guard let hours, hours > 0 else { return nil }
            let rounded = (hours * 10).rounded() / 10
            return RankingEntry(game: game, score: rounded, sortScore: hours)
        }
        .sorted(by: rankLess)
    }

    /// 降序；同原始值按游戏名升序。
    private static func rankLess(_ a: RankingEntry, _ b: RankingEntry) -> Bool {
        if a.sortScore != b.sortScore { return a.sortScore > b.sortScore }
        // 主名可能为空（导入的中日文标题只落语言槽），用解析后的名字做并列裁决。
        return a.game.primaryName.localizedCaseInsensitiveCompare(b.game.primaryName) == .orderedAscending
    }
}

// MARK: - 榜单卡片

/// 排名卡片：标题 + 名次行；游戏名可点进详情。`limit` 为 nil 时显示全部。行背景隔行铺色（斑马纹）。
/// 点击游戏名走 `onSelect` 回调（由父视图决定导航方式，避免推入视图内 NavigationLink 找不到目标）。
struct RankingBoard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguageCode) private var language
    let title: String
    let entries: [RankingEntry]
    var limit: Int? = nil
    var rankOffset: Int = 0
    var totalCount: Int? = nil
    var isPlaytime: Bool = false
    var showCovers: Bool = true
    /// 点击游戏名的回调。
    var onSelect: (Game) -> Void = { _ in }

    private var shown: [RankingEntry] {
        guard let limit else { return entries }
        return Array(entries.prefix(limit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: title)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Spacer()
                if let count = (totalCount ?? entries.count) as Int?, count > 0 {
                    Text(verbatim: "\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if entries.isEmpty {
                LText("stats.noData")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Divider().padding(.leading, 14)
                    }
                    row(rank: rankOffset + index + 1, entry: entry)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface()
        .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius, style: .continuous))
    }

    private func rankBadge(rank: Int) -> some View {
        Text(verbatim: "\(rank)")
            .font(.callout.monospacedDigit().weight(rank <= 3 ? .semibold : .regular))
            .foregroundStyle(rank <= 3 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(width: 24, alignment: .trailing)
    }

    private func row(rank: Int, entry: RankingEntry) -> some View {
        Button {
            onSelect(entry.game)
        } label: {
            HStack(spacing: 10) {
                rankBadge(rank: rank)

                if showCovers {
                    coverThumbnail(for: entry.game)
                }

                Text(verbatim: entry.game.displayName(for: language))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isPlaytime {
                    HStack(spacing: 2) {
                        Text(verbatim: String(format: "%.1f", entry.score))
                            .font(.callout.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: L10n.tr("stats.hoursShort", lang: language))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(verbatim: String(format: "%.1f", entry.score))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            #if !os(macOS)
            .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
    }

    @ViewBuilder
    private func coverThumbnail(for game: Game) -> some View {
        Group {
            if let img = game.coverImage {
                Image(appImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.semantic(.quaternarySystemFill)
                    .overlay {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
            }
        }
        .frame(width: 20, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.semantic(.separator).opacity(0.4), lineWidth: 0.5))
    }
}

// MARK: - 整体排名页

/// 完整排名页：顶部滑块切换榜单（平均分/六维），每页最多 100 条、底部翻页；工具栏可切换平台（分数按该平台记录算）。
// MARK: - 价值排名

/// 价值榜条目：聚合实体（游戏 / 平台 / 分组）的总估值，按当前语言格式化金额展示。
struct ValueRankingEntry: Identifiable {
    /// 稳定身份（实体标识派生）：此前每次重算生成新 UUID，ForEach 全量换身份、失去增量 diff。
    let id: String
    let label: String
    /// 总估值（按当前语言）；nil = 无估值，排末位。
    let value: Double?
    /// 币种展示文本（无估值显示「—」）。
    let valueText: String
    /// 关联游戏（仅「按游戏价值」页有，可点进详情）；机器/分组页为 nil。
    var game: Game?
}

/// 价值榜计算：游戏 / 平台（机器）/ 分组 三种口径的总估值排名。
enum ValueRankings {

    private static func valueSort(_ lhs: ValueRankingEntry, _ rhs: ValueRankingEntry) -> Bool {
        let lv = lhs.value ?? -1
        let rv = rhs.value ?? -1
        if lv != rv { return lv > rv }
        return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
    }

    /// 按游戏价值：每个游戏的总估值排序（无持有/无估值排末）。
    static func byGame(games: [Game], language: String, currency: CollectorCurrency? = nil) -> [ValueRankingEntry] {
        games.map { game in
            let v = game.totalEstimate(for: currency?.legacyLanguage ?? language)
            return ValueRankingEntry(
                id: "game:\(game.localId?.uuidString ?? "\(game.persistentModelID)")",
                label: game.displayName(for: language),
                value: v,
                valueText: (currency.flatMap { PriceFormat.string(v, currency: $0) } ?? PriceFormat.string(v, language: language)) ?? "—",
                game: game
            )
        }
        .sorted(by: valueSort)
    }

    /// 按机器（平台）价值：每份持有版本按自身平台归集总估值，避免多平台游戏重复计入各平台。
    static func byPlatform(games: [Game], language: String, currency: CollectorCurrency? = nil) -> [ValueRankingEntry] {
        let legacyLang = currency?.legacyLanguage ?? language
        var byPlatform: [String: Double] = [:]
        for game in games {
            for copy in game.copies where copy.isLive {
                guard let v = copy.estValue(for: legacyLang) else { continue }
                let platform = Presets.canonicalPlatform(copy.platform.isEmpty ? game.platform : copy.platform)
                guard !platform.isEmpty else { continue }
                byPlatform[platform, default: 0] += v
            }
        }
        return byPlatform.map { (platform, total) in
            ValueRankingEntry(
                id: "platform:\(platform)",
                label: Presets.display(platform, category: .platform, language: language),
                value: total,
                valueText: (currency.flatMap { PriceFormat.string(total, currency: $0) } ?? PriceFormat.string(total, language: language)) ?? "—",
                game: nil
            )
        }
        .sorted(by: valueSort)
    }

    /// 按分组价值：分组下所有在库游戏的总估值求和排序。
    /// 全组都无估值（含空分组）→ value = nil 显示「—」，与按游戏/按机器口径一致（此前空组显示 ¥0）。
    static func byGroup(groups: [GameGroup], language: String, currency: CollectorCurrency? = nil) -> [ValueRankingEntry] {
        groups.map { group in
            let vals = group.games.filter(\.isLive).compactMap { $0.totalEstimate(for: currency?.legacyLanguage ?? language) }
            let total: Double? = vals.isEmpty ? nil : vals.reduce(0, +)
            return ValueRankingEntry(
                id: "group:\(group.persistentModelID)",
                label: group.name,
                value: total,
                valueText: (currency.flatMap { PriceFormat.string(total, currency: $0) } ?? PriceFormat.string(total, language: language)) ?? "—",
                game: nil
            )
        }
        .sorted(by: valueSort)
    }
}

/// 价值榜卡片：标题 + 名次行（名称 + 估值金额）；仅「游戏价值」页的条目可点进详情。
struct ValueRankingBoard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguageCode) private var language
    let title: String
    let entries: [ValueRankingEntry]
    var onSelect: (Game) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: title)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Spacer()
                if !entries.isEmpty {
                    Text(verbatim: "\(entries.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if entries.isEmpty {
                LText("stats.noData")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Divider().padding(.leading, 14)
                    }
                    row(rank: index + 1, entry: entry)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface()
        .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius, style: .continuous))
    }

    @ViewBuilder
    private func row(rank: Int, entry: ValueRankingEntry) -> some View {
        if let game = entry.game {
            Button {
                onSelect(game)
            } label: {
                rowContent(rank: rank, entry: entry, isInteractive: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    #if !os(macOS)
                    .frame(minHeight: 44)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
        } else {
            rowContent(rank: rank, entry: entry, isInteractive: false)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
    }

    private func rowContent(rank: Int, entry: ValueRankingEntry, isInteractive: Bool) -> some View {
        HStack(spacing: 10) {
            rankBadge(rank: rank)
            Text(verbatim: entry.label)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: entry.valueText)
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.accentColor)
            if isInteractive {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func rankBadge(rank: Int) -> some View {
        Text(verbatim: "\(rank)")
            .font(.callout.monospacedDigit().weight(rank <= 3 ? .semibold : .regular))
            .foregroundStyle(rank <= 3 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(width: 24, alignment: .trailing)
    }
}

/// 自适应分段选择：完整字号、选中底色与弹簧动画；窄窗口横向滚动。
/// 与详情页「详情/持有」滑块同款视觉，统计页分数榜/价值榜与分享面板共用。
struct SegmentSlider: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var fittedNamespace
    @Namespace private var scrollNamespace
    let titles: [String]
    @Binding var selection: Int

    private var trackShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SurfaceStyle.segmentTrackRadius, style: .continuous)
    }

    private var thumbShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SurfaceStyle.segmentThumbRadius, style: .continuous)
    }

    private var transitionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : SurfaceStyle.segmentSpring
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            segments(in: fittedNamespace)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    segments(in: scrollNamespace)
                }
                .onChange(of: selection) { _, index in
                    withAnimation(transitionAnimation) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
        .background {
            trackShape.fill(.thinMaterial)
        }
        .overlay {
            trackShape.strokeBorder(Color.semantic(.separator).opacity(0.25), lineWidth: 0.5)
        }
        .clipShape(trackShape)
    }

    private func segments(in namespace: Namespace.ID) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                Button {
                    guard selection != idx else { return }
                    withAnimation(transitionAnimation) {
                        selection = idx
                    }
                } label: {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize()
                        .foregroundStyle(selection == idx ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 12)
                        #if os(macOS)
                        .frame(minHeight: 30)
                        #else
                        .frame(minHeight: 44)
                        #endif
                        .frame(maxWidth: .infinity)
                        .background {
                            if selection == idx {
                                let thumb = thumbShape
                                    .fill(SurfaceStyle.segmentHighlight)
                                    .overlay(thumbShape.strokeBorder(SurfaceStyle.segmentTrack, lineWidth: 1))
                                if reduceMotion {
                                    thumb
                                } else {
                                    thumb.matchedGeometryEffect(id: "thumb", in: namespace)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.94, pressedOpacity: 0.55))
                .accessibilityAddTraits(selection == idx ? [.isSelected] : [])
                .id(idx)
            }
        }
        .padding(SurfaceStyle.segmentInset)
        .animation(transitionAnimation, value: selection)
    }
}

struct OverallRankingView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    #if os(macOS)
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    #endif
    @Query(sort: \Game.createdAt) private var games: [Game]
    @State private var selectedPlatform: String?
    @State private var selectedBoard = 0
    @State private var page = 0
    /// 顶部大类：0 分数榜 / 1 时长榜 / 2 价值榜。
    @State private var category = 0
    /// 价值榜内页：0 游戏 / 1 机器（平台）/ 2 分组。
    @State private var valuePage = 0
    @State private var selectedGame: Game?

    private static let pageSize = 100

    private var liveGames: [Game] { games.filter(\.isLive) }
    private var liveGroups: [GameGroup] { groups.filter(\.isLive) }

    private var platforms: [String] {
        Presets.ordered(liveGames.flatMap { $0.completions.map(\.platform) })
    }

    private var boardTitles: [String] {
        [L10n.tr("group.avgScore", lang: language)] + Dimension.allCases.map { L10n.tr($0.labelKey, lang: language) }
    }

    private func entries(for board: Int) -> [RankingEntry] {
        if board == 0 {
            return Rankings.byAverage(games: liveGames, platform: selectedPlatform)
        }
        return Rankings.byDimension(Dimension.allCases[board - 1], games: liveGames, platform: selectedPlatform)
    }

    private var allBoardEntries: [RankingEntry] {
        if category == 0 {
            return entries(for: selectedBoard)
        } else if category == 1 {
            return Rankings.byPlaytime(games: liveGames, platform: selectedPlatform)
        } else {
            return []
        }
    }

    private var pageCount: Int {
        let total = category == 2 ? 1 : allBoardEntries.count
        return max(1, Int(ceil(Double(total) / Double(Self.pageSize))))
    }

    private func slicedEntries(from all: [RankingEntry]) -> [RankingEntry] {
        let start = page * Self.pageSize
        guard start < all.count else { return [] }
        return Array(all.dropFirst(start).prefix(Self.pageSize))
    }

    private var valueTitles: [String] {
        [L10n.tr("stats.byGameValue", lang: language),
         L10n.tr("stats.byPlatformValue", lang: language),
         L10n.tr("stats.byGroupValue", lang: language)]
    }

    @Query private var groups: [GameGroup]

    private var valueEntries: [ValueRankingEntry] {
        let filteredGames = selectedPlatform.map { p in liveGames.filter { $0.platformList.contains(p) } } ?? liveGames
        switch valuePage {
        case 0: return ValueRankings.byGame(games: filteredGames, language: language, currency: currency)
        case 1: return ValueRankings.byPlatform(games: liveGames, language: language, currency: currency)
        default: return ValueRankings.byGroup(groups: liveGroups, language: language, currency: currency)
        }
    }

    private var supportsPlatformFilter: Bool {
        category != 2 || valuePage == 0
    }

    @ViewBuilder
    private var primarySwitcher: some View {
        let titles = [
            L10n.tr("stats.scoreBoards", lang: language),
            L10n.tr("stats.rankingsPlaytime", lang: language),
            L10n.tr("stats.valueBoards", lang: language)
        ]
        if dynamicTypeSize >= .xxLarge {
            SegmentSlider(titles: titles, selection: $category)
        } else {
            Picker(L10n.tr("stats.overallRanking", lang: language), selection: $category) {
                ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                    Text(verbatim: title).tag(idx)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            #if os(macOS)
            .frame(maxWidth: 420)
            #endif
        }
    }

    private func subBoardChipRow(titles: [String], selection: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                let isSelected = selection.wrappedValue == idx
                Button {
                    guard selection.wrappedValue != idx else { return }
                    selection.wrappedValue = idx
                } label: {
                    Text(verbatim: title)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .fixedSize()
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(isSelected ? Color.accentColor.opacity(0.14) : Color.semantic(.quaternarySystemFill))
                        )
                        #if !os(macOS)
                        .frame(minHeight: 44)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.96))
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .id(idx)
            }
        }
    }

    private func subBoardChips(titles: [String], selection: Binding<Int>, bleedHorizontal: CGFloat = 0) -> some View {
        ViewThatFits(in: .horizontal) {
            subBoardChipRow(titles: titles, selection: selection)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    subBoardChipRow(titles: titles, selection: selection)
                        .padding(.leading, bleedHorizontal)
                        .padding(.trailing, bleedHorizontal + 24)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .padding(.horizontal, -bleedHorizontal)
                .mask(
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1.0)
                    ], startPoint: .leading, endPoint: .trailing)
                )
                .onChange(of: selection.wrappedValue) { _, index in
                    withAnimation(SurfaceStyle.segmentSpring) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
    }

    #if !os(macOS)
    private func activePlatformFilterChip(_ platform: String) -> some View {
        let displayName = Presets.display(platform, category: .platform, language: language)
        return Button {
            selectedPlatform = nil
        } label: {
            HStack(spacing: 6) {
                PlatformIcon(platform: platform, size: 14)
                Text(verbatim: displayName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "xmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(Color.accentColor.opacity(0.14))
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.96))
        .accessibilityLabel("\(L10n.tr("library.clearFilter", lang: language)): \(displayName)")
    }
    #endif

    private var categorySwitcher: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            if category == 1 && !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    primarySwitcher
                    Spacer(minLength: 0)
                    if supportsPlatformFilter {
                        platformMenu
                    }
                }
            } else {
                primarySwitcher
                if category == 0 {
                    if dynamicTypeSize.isAccessibilitySize {
                        subBoardChips(titles: boardTitles, selection: $selectedBoard)
                        if supportsPlatformFilter { platformMenu }
                    } else {
                        HStack(spacing: 12) {
                            subBoardChips(titles: boardTitles, selection: $selectedBoard)
                            if supportsPlatformFilter { platformMenu }
                        }
                    }
                } else if category == 2 {
                    if dynamicTypeSize.isAccessibilitySize {
                        subBoardChips(titles: valueTitles, selection: $valuePage)
                        if supportsPlatformFilter { platformMenu }
                    } else {
                        HStack(spacing: 12) {
                            subBoardChips(titles: valueTitles, selection: $valuePage)
                            if supportsPlatformFilter { platformMenu }
                        }
                    }
                } else if supportsPlatformFilter {
                    platformMenu
                }
            }
            #else
            primarySwitcher
            if supportsPlatformFilter, let platform = selectedPlatform {
                activePlatformFilterChip(platform)
            }
            if category == 0 {
                subBoardChips(titles: boardTitles, selection: $selectedBoard, bleedHorizontal: 16)
            } else if category == 2 {
                subBoardChips(titles: valueTitles, selection: $valuePage, bleedHorizontal: 16)
            }
            #endif
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            categorySwitcher
                #if os(macOS)
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 12)
                #else
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
                #endif
                .frame(maxWidth: 1500, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .onChange(of: selectedBoard) { _, _ in page = 0 }
                .onChange(of: selectedPlatform) { _, _ in page = 0 }
                .onChange(of: category) { _, _ in page = 0 }
                .onChange(of: valuePage) { _, _ in page = 0 }
                .onChange(of: pageCount) { _, newCount in
                    if page >= newCount { page = max(0, newCount - 1) }
                }

            ScrollView {
                let boardEntries = allBoardEntries
                let pageEntries = slicedEntries(from: boardEntries)
                let vals = category == 2 ? valueEntries : []
                VStack(alignment: .leading, spacing: 16) {
                    #if os(macOS)
                    if hideToolbarGlass {
                        HStack(spacing: 8) {
                            LText("stats.overallRanking")
                                .font(.title2.bold())
                            let count = category == 2 ? vals.count : boardEntries.count
                            Text(verbatim: "(\(count))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 8)
                    }
                    #endif
                    if category == 0 {
                        RankingBoard(
                            title: boardTitles[selectedBoard],
                            entries: pageEntries,
                            rankOffset: page * Self.pageSize,
                            totalCount: boardEntries.count,
                            isPlaytime: false,
                            onSelect: { if $0.isLive { selectedGame = $0 } }
                        )
                    } else if category == 1 {
                        RankingBoard(
                            title: L10n.tr("stats.playtimeRankings", lang: language),
                            entries: pageEntries,
                            rankOffset: page * Self.pageSize,
                            totalCount: boardEntries.count,
                            isPlaytime: true,
                            onSelect: { if $0.isLive { selectedGame = $0 } }
                        )
                    } else {
                        ValueRankingBoard(
                            title: valueTitles[valuePage],
                            entries: vals,
                            onSelect: { if $0.isLive { selectedGame = $0 } }
                        )
                    }
                }
                #if os(macOS)
                .padding(.horizontal, 28)
                #else
                .padding(.horizontal, 16)
                #endif
                .padding(.top, 8)
                .padding(.bottom, 20)
                .frame(maxWidth: 1500)
                .frame(maxWidth: .infinity, alignment: .top)
            }

            if (category == 0 || category == 1) && pageCount > 1 {
                Divider()
                HStack(spacing: 20) {
                    Spacer()
                    Button {
                        page = max(0, page - 1)
                    } label: {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: "chevron.left")
                            } else {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                        .accessibilityHidden(true)
                                    Text(verbatim: L10n.tr("stats.prevPage", lang: language))
                                }
                            }
                        }
                        #if !os(macOS)
                        .frame(minWidth: 44, minHeight: 44)
                        #endif
                        .contentShape(Rectangle())
                    }
                    .appStandardButton()
                    .disabled(page == 0)
                    .accessibilityLabel(L10n.tr("stats.prevPage", lang: language))
                    .help(L10n.tr("stats.prevPage", lang: language))

                    Text(verbatim: "\(page + 1) / \(pageCount)")
                        .font(.callout.monospacedDigit())
                        .fixedSize()
                        .foregroundStyle(.secondary)

                    Button {
                        page = min(pageCount - 1, page + 1)
                    } label: {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: "chevron.right")
                            } else {
                                HStack(spacing: 4) {
                                    Text(verbatim: L10n.tr("stats.nextPage", lang: language))
                                    Image(systemName: "chevron.right")
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        #if !os(macOS)
                        .frame(minWidth: 44, minHeight: 44)
                        #endif
                        .contentShape(Rectangle())
                    }
                    .appStandardButton()
                    .disabled(page >= pageCount - 1)
                    .accessibilityLabel(L10n.tr("stats.nextPage", lang: language))
                    .help(L10n.tr("stats.nextPage", lang: language))
                    Spacer()
                }
                .padding(.vertical, 10)
            }
        }
        #if os(macOS)
        .navigationTitle(hideToolbarGlass ? "" : L10n.tr("stats.overallRanking", lang: language))
        #else
        .navigationTitle(L10n.tr("stats.overallRanking", lang: language))
        #endif
        .appToolbar()
        // 点击榜单游戏名 → 编程式 push 详情（本页由 navigationDestination(isPresented:) 推入，
        // 用 item: 在本地注册，避免父级根视图的 Game 目标对本页不可见）。
        // `isLive` 守卫：整库替换的通知与状态清空之间有一帧缝隙（判据见 `Game.isLive`）。
        .navigationDestination(item: Binding(
            get: { selectedGame?.isLive == true ? selectedGame : nil },
            set: { selectedGame = $0 }
        )) { GameDetailView(game: $0) }
        // 整库替换后栈上旧 Game 已 detached：退出详情防悬空访问（2026-09-08）。
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
            selectedGame = nil
        }
        #if os(iOS)
        .toolbar {
            if supportsPlatformFilter {
                ToolbarItem(placement: .topBarTrailing) {
                    platformMenu
                }
                .keepsVisibleWhenPossible()
            }
        }
        #endif
    }

    private var platformMenu: some View {
        Menu {
            Toggle(isOn: Binding(
                get: { selectedPlatform == nil },
                set: { if $0 { selectedPlatform = nil } }
            )) {
                Text(verbatim: L10n.tr("library.allPlatforms", lang: language))
            }
            if !platforms.isEmpty {
                Divider()
                ForEach(platforms, id: \.self) { platform in
                    Toggle(isOn: Binding(
                        get: { selectedPlatform == platform },
                        set: { selectedPlatform = $0 ? platform : nil }
                    )) {
                        Label {
                            Text(verbatim: Presets.display(platform, category: .platform, language: language))
                        } icon: {
                            PlatformIcon(platform: platform, size: 16)
                        }
                    }
                }
            }
        } label: {
            #if os(macOS)
            HStack(spacing: 6) {
                if let selectedPlatform {
                    PlatformIcon(platform: selectedPlatform, size: 14)
                    Text(verbatim: Presets.display(selectedPlatform, category: .platform, language: language))
                } else {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption)
                    Text(verbatim: L10n.tr("library.allPlatforms", lang: language))
                }
            }
            .font(.subheadline)
            #else
            Label(L10n.tr("library.filterPlatform", lang: language), systemImage: "line.3.horizontal.decrease")
                .foregroundStyle(selectedPlatform == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
            #endif
        }
        #if os(macOS)
        .menuStyle(.borderedButton)
        .fixedSize()
        .accessibilityLabel(L10n.tr("library.filterPlatform", lang: language))
        #endif
        .accessibilityValue(
            selectedPlatform.map { Presets.display($0, category: .platform, language: language) }
                ?? L10n.tr("library.allPlatforms", lang: language)
        )
        .help(L10n.tr("library.filterPlatform", lang: language))
    }
}
