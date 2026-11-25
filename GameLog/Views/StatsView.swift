import SwiftUI
import SwiftData
import Charts

/// 统计页：库概览指标、状态分布、游玩时长分布、通关与成就、平台与厂商分布、收藏总览与排行榜。
struct StatsView: View {
    @Query private var games: [Game]
    @Environment(\.appLanguageCode) private var language
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    private var currency: CollectorCurrency { CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language) }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var metricValueSize: CGFloat = 25
    @ScaledMetric(relativeTo: .title2) private var collectorValueSize: CGFloat = 21
    @ScaledMetric(relativeTo: .caption) private var playtimeChartHeight: CGFloat = 150
    #if os(macOS)
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    #endif
    @AppStorage(UserCustomization.collectorModeKey) private var collectorMode = false
    @State private var showingOverall = false
    @State private var rankingCategory = 0 // 0 = 评分榜, 1 = 时长榜
    @State private var selectedGame: Game?
    @State private var showAllPlatforms = false

    /// 浅色模式下的深琥珀前景色（提升文字与数值对比度）；深色模式沿用品牌暖琥珀。
    private var accentInk: Color {
        colorScheme == .dark
            ? BrandPalette.accent
            : Color(red: 0.72, green: 0.35, blue: 0.03)
    }

    /// 还活着的游戏。本页所有统计、图表、榜单、封面都从这单一入口取。
    private var liveGames: [Game] { games.filter(\.isLive) }
    private var totalGames: Int { liveGames.count }

    // MARK: - 派生统计（唯一归属 = Support/LibraryStats.swift）

    private var clearedCount: Int { LibraryStats.clearedGameCount(liveGames) }
    private var completionRate: Double? { LibraryStats.completionRate(liveGames) }
    private var totalPlaytime: Double { LibraryStats.totalPlaytimeHours(liveGames) }
    private var avgPlaytime: Double? { LibraryStats.averagePlaytimeHours(liveGames) }
    private var avgScore: Double? { LibraryStats.averageScore(liveGames) }
    private var scoredCount: Int { LibraryStats.scoredGameCount(liveGames) }
    private var backlogCount: Int { LibraryStats.backlogCount(liveGames) }
    private var playingCount: Int { LibraryStats.playingCount(liveGames) }

    private var playtimeBuckets: [LibraryStats.PlaytimeBucket] {
        LibraryStats.playtimeBuckets(liveGames)
    }

    private var degreeDistribution: [(degree: String, count: Int)] {
        LibraryStats.completionDegreeDistribution(liveGames)
    }

    private var achievements: (platinumCount: Int, xboxGamerscore: Int) {
        LibraryStats.unifiedAchievements(liveGames)
    }

    private var topDevs: [(name: String, count: Int, avgScore: Double?)] {
        LibraryStats.topDevelopers(liveGames, limit: 5)
    }

    private var platformCounts: [(platform: String, count: Int)] {
        LibraryStats.platformDistribution(liveGames)
    }

    private var maxPlatformCount: Int {
        platformCounts.map(\.count).max() ?? 1
    }

    // MARK: - 收藏家派生

    private var collectorTotals: LibraryStats.CollectorTotals {
        LibraryStats.collectorTotals(liveGames.flatMap { $0.copies.filter(\.isLive) }, currency: currency)
    }
    private var totalCopyCount: Int { collectorTotals.editionCount }
    private var totalCopyQuantity: Int { collectorTotals.totalQuantity }
    private var totalSpent: Double? { collectorTotals.totalSpent }
    private var totalEstimate: Double? { collectorTotals.totalEstimate }

    private var topCopies: [(copy: PhysicalCopy, value: Double)] {
        LibraryStats.topValuedCopies(liveGames.flatMap { $0.copies.filter(\.isLive) }, currency: currency, limit: 3)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                #if os(macOS)
                let contentWidth = max(0, min(1500, geo.size.width) - 48)
                #else
                let contentWidth = max(0, min(1500, geo.size.width) - 28)
                #endif
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if liveGames.isEmpty {
                            ContentUnavailableView {
                                Image(systemName: "chart.bar")
                                    .font(.system(size: 48))
                            } description: {
                                LText("stats.noData")
                            }
                        } else {
                            // 1. 核心概览指标
                            heroMetricGrid(width: contentWidth)

                            // 2. 全库六状态分布
                            statusFlowPills

                            // 3. 游玩体量分布柱状图（Swift Charts）
                            if totalPlaytime > 0 {
                                playtimeTiersSection
                            }

                            // 4. 攻关深度与跨平台成就
                            if !degreeDistribution.isEmpty || achievements.platinumCount > 0 || achievements.xboxGamerscore > 0 {
                                masterySection.adaptivePreviewAnchor("mastery")
                            }

                            // 5. 平台分布与常玩厂商
                            platformsAndStudiosSection(width: contentWidth).adaptivePreviewAnchor("platforms")

                            // 6. 实体收藏金库（仅在收藏家模式且有数据时展示）
                            if collectorMode && totalCopyCount > 0 {
                                collectorVaultSection(width: contentWidth).adaptivePreviewAnchor("collector")
                            }

                            // 7. 排行榜大厅（评分榜 / 时长榜双模式）
                            rankingsSection(width: contentWidth).adaptivePreviewAnchor("rankings")
                        }
                    }
                    #if os(macOS)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    #else
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    #endif
                    .frame(maxWidth: 1500)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                #if DEBUG
                .modifier(AdaptivePreviewScroll())
                #endif
            }
            #if os(macOS)
            .navigationTitle(hideToolbarGlass ? "" : L10n.tr("library.stats", lang: language))
            #else
            .navigationTitle(L10n.tr("library.stats", lang: language))
            #endif
            .appToolbar()
            .navigationDestination(item: Binding(
                get: { selectedGame?.isLive == true ? selectedGame : nil },
                set: { selectedGame = $0 }
            )) { GameDetailView(game: $0) }
            .navigationDestination(isPresented: $showingOverall) { OverallRankingView() }
            .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
                selectedGame = nil
            }
        }
    }

    // MARK: - 1. 核心概览指标

    private func heroMetricGrid(width: CGFloat) -> some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : (width >= 680 ? 4 : (width >= 300 ? 2 : 1))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount)
        let rateText = completionRate.map { String(format: L10n.tr("stats.completionRateFmt", lang: language), $0) }
            ?? String(format: L10n.tr("stats.gamesCountFmt", lang: language), totalGames)
        let avgHoursText = avgPlaytime.map { String(format: L10n.tr("stats.avgHoursPerGame", lang: language), $0) }
        let scoredText = String(format: L10n.tr("stats.scoredCountFmt", lang: language), scoredCount)
        let bpText = String(format: L10n.tr("stats.backlogPlayingFmt", lang: language), backlogCount, playingCount)

        return LazyVGrid(columns: columns, spacing: 10) {
            metricCard(
                title: L10n.tr("stats.clearedCount", lang: language),
                value: "\(clearedCount)",
                unit: nil,
                subtitle: rateText
            )

            metricCard(
                title: L10n.tr("stats.totalPlaytime", lang: language),
                value: totalPlaytime > 0 ? String(format: "%.0f", totalPlaytime) : "—",
                unit: totalPlaytime > 0 ? L10n.tr("stats.hoursShort", lang: language) : nil,
                subtitle: avgHoursText
            )

            metricCard(
                title: L10n.tr("stats.avgScore", lang: language),
                value: avgScore.map { String(format: "%.1f", $0) } ?? "—",
                unit: nil,
                subtitle: scoredText
            )

            metricCard(
                title: L10n.tr("stats.backlogAndPlaying", lang: language),
                value: "\(backlogCount + playingCount)",
                unit: nil,
                subtitle: bpText
            )
        }
    }

    private func metricCard(
        title: String,
        value: String,
        unit: String?,
        subtitle: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value)
                    .font(.system(size: metricValueSize, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let unit {
                    Text(verbatim: unit)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
            }

            if let subtitle, !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .appCardSurface()
        .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
    }

    // MARK: - 2. 全库状态分布

    private static let statusDisplayOrder: [GameStatus] = [
        .completed, .playing, .backlog, .longRunning, .paused, .dropped
    ]

    private var statusFlowPills: some View {
        WrappingLayout(spacing: 6, lineSpacing: 6) {
            ForEach(Self.statusDisplayOrder) { status in
                let count = liveGames.filter { $0.statusValue == status }.count
                HStack(spacing: 4) {
                    Text(verbatim: L10n.tr(status.labelKey, lang: language))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(count)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(count > 0 && status.isCompletedOrLongRunning ? accentInk : (count == 0 ? Color.secondary : Color.primary))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.semantic(.quaternarySystemFill))
                )
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 3. 游玩体量分布图（Swift Charts）

    private var playtimeTiersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                LText("stats.playtimeTiers")
                    .font(.title3.bold())
                Spacer()
            }

            Chart(playtimeBuckets) { bucket in
                BarMark(
                    x: .value("Tier", bucket.rangeLabel),
                    y: .value("Count", bucket.count)
                )
                .cornerRadius(5)
                .foregroundStyle(BrandPalette.accent)
                .annotation(position: .top, alignment: .center) {
                    if bucket.count > 0 {
                        Text(verbatim: "\(bucket.count)")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                        .foregroundStyle(Color.secondary.opacity(0.18))
                    AxisValueLabel()
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let label = value.as(String.self) {
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            .frame(height: playtimeChartHeight)
            .padding(12)
            .appCardSurface()
            .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
        }
    }

    // MARK: - 4. 通关数据统计与跨平台成就

    private var masterySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LText("stats.completionDepth")
                .font(.title3.bold())

            VStack(alignment: .leading, spacing: 10) {
                // 通关程度分布
                if !degreeDistribution.isEmpty {
                    WrappingLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(degreeDistribution.prefix(6), id: \.degree) { item in
                            HStack(spacing: 5) {
                                Text(verbatim: Presets.display(item.degree, category: .degree, language: language))
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Text(verbatim: "\(item.count)")
                                    .font(.subheadline.bold().monospacedDigit())
                                    .foregroundStyle(accentInk)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.semantic(.quaternarySystemFill))
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 跨平台成就聚合行
                if achievements.platinumCount > 0 || achievements.xboxGamerscore > 0 {
                    Divider().opacity(0.5)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            if achievements.platinumCount > 0 {
                                psAchievementBadge
                            }
                            if achievements.xboxGamerscore > 0 {
                                xboxAchievementBadge
                            }
                            Spacer()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            if achievements.platinumCount > 0 {
                                psAchievementBadge
                            }
                            if achievements.xboxGamerscore > 0 {
                                xboxAchievementBadge
                            }
                        }
                    }
                }
            }
            .padding(12)
            .appCardSurface()
            .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
        }
    }

    @ViewBuilder
    private var psAchievementBadge: some View {
        HStack(spacing: 6) {
            Text(verbatim: "PlayStation Network")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Image(systemName: "trophy.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color(red: 0.55, green: 0.82, blue: 0.98))
            Text(verbatim: String(format: L10n.tr("stats.platinumTotal", lang: language), achievements.platinumCount))
                .font(.callout.bold().monospacedDigit())
        }
    }

    @ViewBuilder
    private var xboxAchievementBadge: some View {
        HStack(spacing: 6) {
            Text(verbatim: "XBOX")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Image(systemName: "xbox.logo")
                .font(.system(size: 14))
                .foregroundStyle(Color(red: 0.20, green: 0.78, blue: 0.35))
            Text(verbatim: String(format: L10n.tr("stats.gamerscoreTotal", lang: language), achievements.xboxGamerscore))
                .font(.callout.bold().monospacedDigit())
        }
    }

    // MARK: - 5. 平台生态与常玩厂商

    private func platformsAndStudiosSection(width: CGFloat) -> some View {
        let isWide = width >= 620 && !dynamicTypeSize.isAccessibilitySize
        return Group {
            if isWide {
                HStack(alignment: .top, spacing: 12) {
                    platformsCard
                        .frame(maxWidth: .infinity)
                    topDevsCard
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    platformsCard
                    topDevsCard
                }
            }
        }
    }

    private var platformsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            LText("stats.byPlatform")
                .font(.title3.bold())

            if platformCounts.isEmpty {
                LText("stats.noPlatforms")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .appCardSurface()
                    .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
            } else {
                let shownPlatforms = showAllPlatforms ? platformCounts : Array(platformCounts.prefix(6))
                VStack(spacing: 6) {
                    ForEach(shownPlatforms, id: \.platform) { item in
                        PlatformBarRow(
                            platform: item.platform,
                            count: item.count,
                            maxCount: maxPlatformCount,
                            language: language
                        )
                    }

                    if platformCounts.count > 6 {
                        Divider().opacity(0.5)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAllPlatforms.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: showAllPlatforms
                                    ? L10n.tr("stats.showLessPlatforms", lang: language)
                                    : String(format: L10n.tr("stats.showAllPlatforms", lang: language), platformCounts.count))
                                    .font(.caption.weight(.medium))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                Image(systemName: showAllPlatforms ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(Color.accentColor)
                            #if os(macOS)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .center)
                            #else
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                            #endif
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
                    }
                }
                .padding(12)
                .appCardSurface()
                .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
            }
        }
    }

    private var topDevsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            LText("stats.topDevelopers")
                .font(.title3.bold())

            if topDevs.isEmpty {
                LText("stats.noDevelopers")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .appCardSurface()
                    .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(topDevs.enumerated()), id: \.element.name) { idx, dev in
                        if idx > 0 {
                            Divider().padding(.leading, 12)
                        }
                        HStack(spacing: 10) {
                            Text(verbatim: "\(idx + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 16, alignment: .leading)
                            Text(verbatim: dev.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(verbatim: String(format: L10n.tr("stats.gamesCountFmt", lang: language), dev.count))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)

                            if let avg = dev.avgScore {
                                Text(verbatim: String(format: "%.1f", avg))
                                    .font(.callout.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
                .appCardSurface()
                .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius))
            }
        }
    }

    // MARK: - 6. 实体收藏金库

    private func collectorVaultSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LText("stats.collectorValue")
                .font(.title3.bold())

            VStack(alignment: .leading, spacing: 12) {
                // 4 大总览指标
                collectorTilesGrid(width: width)

                // 最具价值前三名
                if !topCopies.isEmpty {
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        LText("stats.collectorTopValued")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(spacing: 0) {
                            ForEach(Array(topCopies.enumerated()), id: \.offset) { idx, item in
                                if idx > 0 {
                                    Divider()
                                }
                                if let g = item.copy.game, g.isLive {
                                    Button {
                                        selectedGame = g
                                    } label: {
                                        topCopyRowContent(
                                            rank: idx + 1,
                                            title: g.displayName(for: language),
                                            subtitle: L10n.tr(item.copy.media.labelKey, lang: language),
                                            value: item.value,
                                            isInteractive: true
                                        )
                                        #if os(macOS)
                                        .padding(.vertical, 6)
                                        .frame(minHeight: 28)
                                        #else
                                        .padding(.vertical, 6)
                                        .frame(minHeight: 44)
                                        #endif
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
                                } else {
                                    topCopyRowContent(
                                        rank: idx + 1,
                                        title: L10n.tr(item.copy.media.labelKey, lang: language),
                                        subtitle: nil,
                                        value: item.value,
                                        isInteractive: false
                                    )
                                    .padding(.vertical, 6)
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
            .appCardSurface()
            .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius, style: .continuous))
        }
    }

    private func topCopyRowContent(rank: Int, title: String, subtitle: String?, value: Double, isInteractive: Bool) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(rank)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(verbatim: PriceFormat.string(value, currency: currency) ?? "—")
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(accentInk)

            if isInteractive {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func collectorTilesGrid(width: CGFloat) -> some View {
        let isWide = width >= 720 && !dynamicTypeSize.isAccessibilitySize
        if isWide {
            HStack(spacing: 12) {
                collectorTile(value: "\(totalCopyCount)", label: L10n.tr("copy.overviewEditions", lang: language))
                collectorTile(value: "\(totalCopyQuantity)", label: L10n.tr("copy.overviewQuantity", lang: language))
                collectorTile(value: PriceFormat.string(totalSpent, currency: currency) ?? "—", label: L10n.tr("copy.overviewSpent", lang: language))
                collectorTile(value: PriceFormat.string(totalEstimate, currency: currency) ?? "—", label: L10n.tr("copy.overviewEstimate", lang: language))
            }
        } else {
            let columns = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.flexible()), GridItem(.flexible())]
            LazyVGrid(columns: columns, spacing: 10) {
                collectorTile(value: "\(totalCopyCount)", label: L10n.tr("copy.overviewEditions", lang: language))
                collectorTile(value: "\(totalCopyQuantity)", label: L10n.tr("copy.overviewQuantity", lang: language))
                collectorTile(value: PriceFormat.string(totalSpent, currency: currency) ?? "—", label: L10n.tr("copy.overviewSpent", lang: language))
                collectorTile(value: PriceFormat.string(totalEstimate, currency: currency) ?? "—", label: L10n.tr("copy.overviewEstimate", lang: language))
            }
        }
    }

    private func collectorTile(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: collectorValueSize, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(verbatim: label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 7. 排行榜大厅 (评分榜 / 时长榜双模式)

    private var rankingCategoryPicker: some View {
        Picker(L10n.tr("stats.rankings", lang: language), selection: $rankingCategory) {
            Text(verbatim: L10n.tr("stats.rankingsScore", lang: language)).tag(0)
            Text(verbatim: L10n.tr("stats.rankingsPlaytime", lang: language)).tag(1)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func rankingsSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 8) {
                    LText("stats.rankings")
                        .font(.title3.bold())
                    SegmentSlider(
                        titles: [
                            L10n.tr("stats.rankingsScore", lang: language),
                            L10n.tr("stats.rankingsPlaytime", lang: language)
                        ],
                        selection: $rankingCategory
                    )
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        LText("stats.rankings")
                            .font(.title3.bold())
                            .fixedSize()
                        Spacer(minLength: 12)
                        rankingCategoryPicker
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        LText("stats.rankings")
                            .font(.title3.bold())
                        rankingCategoryPicker
                    }
                }
            }

            if rankingCategory == 0 {
                // 评分榜
                RankingBoard(
                    title: L10n.tr("group.avgScore", lang: language),
                    entries: Rankings.byAverage(games: liveGames, platform: nil),
                    limit: 10,
                    isPlaytime: false,
                    showCovers: true,
                    onSelect: { selectedGame = $0 }
                )

                LazyVGrid(columns: rankingColumns(for: width), spacing: 10) {
                    ForEach(Dimension.allCases.filter { !Rankings.byDimension($0, games: liveGames, platform: nil).isEmpty }) { dimension in
                        RankingBoard(
                            title: L10n.tr(dimension.labelKey, lang: language),
                            entries: Rankings.byDimension(dimension, games: liveGames, platform: nil),
                            limit: 5,
                            isPlaytime: false,
                            showCovers: true,
                            onSelect: { selectedGame = $0 }
                        )
                    }
                }
            } else {
                // 时长榜
                RankingBoard(
                    title: L10n.tr("stats.playtimeRankings", lang: language),
                    entries: Rankings.byPlaytime(games: liveGames, platform: nil),
                    limit: 10,
                    isPlaytime: true,
                    showCovers: true,
                    onSelect: { selectedGame = $0 }
                )
            }

            Button {
                showingOverall = true
            } label: {
                HStack {
                    Text(verbatim: L10n.tr("stats.overallRanking", lang: language))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                #if !os(macOS)
                .frame(minHeight: 44)
                #endif
                .appCardSurface()
                .clipShape(RoundedRectangle(cornerRadius: SurfaceStyle.cardRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
        }
    }

    private func rankingColumns(for width: CGFloat) -> [GridItem] {
        if width >= 620 && !dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        }
        return [GridItem(.flexible(), spacing: 10)]
    }
}
