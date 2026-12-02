import SwiftUI

/// 详情页头部的六维评分条形图：每维度一条，颜色区分，长度按 10 分制比例。
struct DimensionScoreBars: View {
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
struct LocalizedNamesSubtitle: View {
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
struct DetailStatusPicker: View {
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
