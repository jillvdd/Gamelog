import SwiftUI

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
