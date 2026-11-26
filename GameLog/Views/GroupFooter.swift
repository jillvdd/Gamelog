import SwiftUI
import SwiftData

/// 单行平台条形（分组统计 / 全局统计共用）。
struct PlatformBarRow: View {
    let platform: String
    let count: Int
    let maxCount: Int
    let language: String

    /// 平台名字号：图标放大后（非白底 ×1.5）文字随之放大，视觉协调。
    @ScaledMetric(relativeTo: .body) private var nameFontSize: CGFloat = 14

    /// 条形可视部分的最小宽度（极窄单元格时）。
    private let barMinWidth: CGFloat = 30

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let iconW = PlatformIcon.displayWidth(platform: platform, size: 14)
        let name = Presets.display(platform, category: .platform, language: language)
        PlatformRowLayout(forceStacked: dynamicTypeSize.isAccessibilitySize, barMinWidth: barMinWidth) {
            PlatformIcon(platform: platform, size: 14)
                .frame(width: iconW, alignment: .leading)
            Text(verbatim: name)
                .font(.system(size: nameFontSize))
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.accentColor.opacity(0.15))
                    Capsule().fill(Color.accentColor)
                        .frame(width: proxy.size.width * CGFloat(count) / CGFloat(max(maxCount, 1)))
                }
            }
            .frame(height: 12)
            Text(verbatim: "\(count)")
                .font(.system(size: nameFontSize))
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 32, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Measures the row directly so resizing never writes geometry back into view state.
private struct PlatformRowLayout: Layout {
    let forceStacked: Bool
    let barMinWidth: CGFloat
    private let gap: CGFloat = 12

    private func measurements(_ proposal: ProposedViewSize, _ views: Subviews) -> (CGFloat, CGFloat, CGFloat, CGSize, CGSize, CGSize, Bool) {
        let icon = views[0].sizeThatFits(.unspecified)
        let count = views[3].sizeThatFits(.unspecified)
        let idealName = views[1].sizeThatFits(.unspecified)
        let naturalWidth = max((icon.width + idealName.width + count.width + gap * 3) / 0.62,
                               icon.width + idealName.width + count.width + gap * 3 + barMinWidth)
        let width = proposal.width.flatMap { $0.isFinite ? max($0, 0) : nil } ?? naturalWidth
        let barWidth = max(width * 0.38, barMinWidth)
        let availableNameWidth = max(width - icon.width - barWidth - count.width - gap * 3, 0)
        let stacked = forceStacked || width < 320 || idealName.width > availableNameWidth
        let nameWidth = stacked ? max(width - icon.width - gap, 0) : availableNameWidth
        let name = views[1].sizeThatFits(ProposedViewSize(width: nameWidth, height: nil))
        let firstHeight = max(icon.height, name.height)
        let height = stacked ? firstHeight + 8 + max(12, count.height) : max(firstHeight, 12, count.height)
        return (width, barWidth, height, icon, name, count, stacked)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (width, _, height, _, _, _, _) = measurements(proposal, subviews)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (_, barWidth, _, icon, name, count, stacked) = measurements(ProposedViewSize(width: bounds.width, height: nil), subviews)
        let firstHeight = max(icon.height, name.height)
        let firstCenter = bounds.minY + (stacked ? firstHeight : bounds.height) / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: firstCenter), anchor: .leading, proposal: ProposedViewSize(icon))
        let nameWidth = stacked ? max(bounds.width - icon.width - gap, 0) : max(bounds.width - icon.width - barWidth - count.width - gap * 3, 0)
        subviews[1].place(at: CGPoint(x: bounds.minX + icon.width + gap, y: firstCenter), anchor: .leading, proposal: ProposedViewSize(width: nameWidth, height: name.height))
        let barY = stacked ? bounds.minY + firstHeight + 8 + max(12, count.height) / 2 : firstCenter
        let barX = stacked ? bounds.minX : bounds.maxX - count.width - gap - barWidth
        subviews[2].place(at: CGPoint(x: barX, y: barY), anchor: .leading, proposal: ProposedViewSize(width: min(barWidth, max(bounds.width - count.width - gap, 0)), height: 12))
        subviews[3].place(at: CGPoint(x: bounds.maxX, y: barY), anchor: .trailing, proposal: ProposedViewSize(count))
    }

}

/// 分组视图底部的统计区块：平均分（按游戏聚合）+ 平台分布（按通关记录计数）。
/// 统计始终反映整个分组，不受搜索/平台筛选影响。
/// 真实分组入口；虚拟分组「我的最爱」直接复用内容体 `GroupStatsSectionContent`。
struct GroupStatsSection: View {
    let group: GameGroup
    var body: some View {
        // 纵深守卫：分组可能在整库替换里被删（设置页导入 / 从自动备份恢复），而本区块
        // 会读 `group.games` —— 那是死模型。判据是 `isLive`（见 `Game.isLive`）。
        if group.isLive {
            GroupStatsSectionContent(games: Array(group.games))
        }
    }
}

/// 统计区块内容体：按一组游戏计算（真实分组 / 虚拟分组共用），
/// `GroupStatsSection` 是它的 `GameGroup` 包装。
struct GroupStatsSectionContent: View {
    @Environment(\.appLanguageCode) private var language
    let games: [Game]

    /// 还活着的游戏。本区块读的是**数组本身**（分数、平台、封面），没有卡片那层守卫 ——
    /// 批量删除后 SwiftUI 拿旧数组再渲染一帧，读死模型就是 SwiftData fatal（见 `Game.isLive`）。
    private var liveGames: [Game] { games.filter(\.isLive) }

    /// 组内各游戏的库显示分（按游戏聚合，取整到 0.5）；未评分游戏不计入。
    private var gameScores: [Double] {
        liveGames.compactMap(\.libraryScore)
    }

    /// 平均分：已评分游戏的库分均值，再取整到 0.1；无已评分游戏则 nil。
    private var averageScore: Double? {
        guard !gameScores.isEmpty else { return nil }
        return ScoreMath.roundScore(gameScores.reduce(0, +) / Double(gameScores.count))
    }

    /// 平台分布：按游戏×平台计数（每游戏每平台计 1，含稳定平级裁决）——唯一归属 LibraryStats。
    private var platformCounts: [(platform: String, count: Int)] {
        LibraryStats.platformDistribution(liveGames)
    }

    private var maxPlatformCount: Int {
        platformCounts.map(\.count).max() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LText("group.stats")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)

            // 平均分方块（与全局统计页样式一致）。
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "star")
                        .foregroundStyle(Color.accentColor)
                    LText("group.avgScore")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: averageScore.map { String(format: "%.1f", $0) } ?? "—")
                    .font(.system(size: 44, weight: .bold))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .appPanelSurface()

            if !platformCounts.isEmpty {
                LText("stats.byPlatform")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                VStack(spacing: 8) {
                    ForEach(platformCounts, id: \.platform) { item in
                        PlatformBarRow(
                            platform: item.platform,
                            count: item.count,
                            maxCount: maxPlatformCount,
                            language: language
                        )
                    }
                }
                .padding(14)
                .appCardSurface()
            }
        }
    }
}

/// 分组视图底部的评价区块：展示分组评价，点「编辑」修改。
/// macOS 用与游戏同款的独立写字台窗口（ReviewEditorSession + reviewEditor 窗口）；
/// iOS 弹出纯文本编辑 sheet（与游戏 iOS 编辑一致）。
struct GroupReviewSection: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.libraryReplacing) private var libraryReplacing
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    let group: GameGroup

    @State private var showingEditor = false

    var body: some View {
        // 纵深守卫：分组被整库替换删掉时本区块仍在栈上（判据见 `Game.isLive`）。
        if group.isLive {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                LText("group.review")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    #if os(macOS)
                    ReviewEditorSession.shared.groupID = group.persistentModelID
                    ReviewEditorSession.shared.gameID = nil
                    openWindow(id: "reviewEditor")
                    #else
                    showingEditor = true
                    #endif
                } label: {
                    #if os(macOS)
                    Label(L10n.tr("common.edit", lang: language), systemImage: "square.and.pencil")
                    #else
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                    #endif
                }
                #if os(macOS)
                .appStandardButton()
                .controlSize(.small)
                .help(L10n.tr("review.edit", lang: language))
                #else
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.tr("review.edit", lang: language))
                #endif
            }
            if group.review.isEmpty {
                Text(verbatim: L10n.tr("group.reviewEmpty", lang: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .appCardSurface()
            } else {
                MarkdownReviewView(markdown: group.review)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .appCardSurface()
            }
        }
        .sheet(isPresented: Binding(
            get: { showingEditor && group.isLive && !libraryReplacing },
            set: { showingEditor = $0 }
        )) {
            groupReviewEditSheet
        }
    }

    /// 分组评价编辑 sheet：仅 iOS 使用（macOS 走独立写字台窗口）。
    @ViewBuilder
    private var groupReviewEditSheet: some View {
        #if os(iOS)
        if group.isLive {
            GroupReviewEditSheet(group: group)
        } else {
            Color.clear
        }
        #else
        EmptyView()
        #endif
    }
}

/// iOS 编辑分组评价的 sheet：纯文本 Markdown 输入（与游戏 iOS 编辑一致，无内置预览）。
/// macOS 走独立写字台窗口（ReviewEditorView），不使用此 sheet。
#if os(iOS)
struct GroupReviewEditSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    let group: GameGroup
    @State private var text = ""
    @State private var didLoad = false
    @State private var isSaving = false
    @FocusState private var isEditorFocused: Bool

    init(group: GameGroup) {
        self.group = group
    }

    var body: some View {
        Group {
            if group.isLive {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 0) {
                        TextEditor(text: $text)
                            .font(.body)
                            .padding(4)
                            .focused($isEditorFocused)
                    }
                    .navigationTitle(L10n.tr("group.reviewEdit", lang: language))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                                .keyboardShortcut(.cancelAction)
                                .disabled(isSaving)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.tr("review.save", lang: language)) { save() }
                                .fontWeight(.semibold)
                                .keyboardShortcut("s", modifiers: .command)
                                .disabled(isSaving)
                        }
                    }
                }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .onAppear {
            guard group.isLive else { return }
            if !didLoad {
                didLoad = true
                text = group.review
            }
            isEditorFocused = true
        }
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        guard !isSaving, group.isLive else { return }
        isSaving = true
        Persistence.perform {
            defer { isSaving = false }
            guard group.isLive else { return }
            group.review = text
            guard Persistence.commit(context) else { return }
            dismiss()
        } onCancelled: {
            isSaving = false
        }
    }
}
#endif
