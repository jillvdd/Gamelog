import SwiftUI

enum PressHoverStyle {
    case subtle
    case card
    case none
}

/// 统一按压/悬停反馈。
///
/// 适用两类场景（系统 `.bordered` / `.borderless` 按钮自带按压高亮与悬停效果，**不要**再套用）：
/// 1. 由 `onTapGesture` 改造而来的可点行 / 格子；
/// 2. 自定义分段控件的分段按钮。
///
/// 平台差异：iOS/iPadOS = 按压缩放 + 变淡 + 指针 `.hoverEffect(.automatic)`；
/// macOS = 按压缩放 + 变淡，悬停按 `hoverStyle` 走轻量放大（`.card`）或轻微透明度（`.subtle`），
/// 不再叠灰色矩形蒙层。
struct PressFeedbackButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    var pressedOpacity: Double = 0.65
    var hoverOpacity: Double = 0.88
    var allowsScaling: Bool = true
    var hoverStyle: PressHoverStyle = .subtle

    init(
        pressedScale: CGFloat = 0.97,
        pressedOpacity: Double = 0.65,
        hoverOpacity: Double = 0.88,
        allowsScaling: Bool = true,
        hoverStyle: PressHoverStyle = .subtle
    ) {
        self.pressedScale = pressedScale
        self.pressedOpacity = pressedOpacity
        self.hoverOpacity = hoverOpacity
        self.allowsScaling = allowsScaling
        self.hoverStyle = hoverStyle
    }

    func makeBody(configuration: Configuration) -> some View {
        PressFeedbackBody(
            configuration: configuration,
            pressedScale: pressedScale,
            pressedOpacity: pressedOpacity,
            hoverOpacity: hoverOpacity,
            allowsScaling: allowsScaling,
            hoverStyle: hoverStyle
        )
    }
}

private struct PressFeedbackBody: View {
    let configuration: ButtonStyle.Configuration
    let pressedScale: CGFloat
    let pressedOpacity: Double
    let hoverOpacity: Double
    let allowsScaling: Bool
    let hoverStyle: PressHoverStyle

    #if os(macOS)
    @State private var hovering = false
    #endif

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var isActivePress: Bool {
        configuration.isPressed && isEnabled
    }

    #if os(macOS)
    private var isHoverHighlighted: Bool {
        hovering && isEnabled && !configuration.isPressed
    }

    private var effectiveScale: CGFloat {
        if isActivePress {
            return (allowsScaling && !reduceMotion) ? pressedScale : 1
        }
        if isHoverHighlighted && hoverStyle == .card && !reduceMotion {
            return 1.018
        }
        return 1
    }

    private var effectiveOpacity: Double {
        if isActivePress { return pressedOpacity }
        if isHoverHighlighted && hoverStyle == .subtle { return hoverOpacity }
        return 1
    }
    #else
    private var effectiveScale: CGFloat {
        (allowsScaling && isActivePress && !reduceMotion) ? pressedScale : 1
    }

    private var effectiveOpacity: Double {
        isActivePress ? pressedOpacity : 1
    }
    #endif

    var body: some View {
        configuration.label
            .scaleEffect(effectiveScale)
            .opacity(effectiveOpacity)
            .animation(
                reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.25, dampingFraction: 0.8),
                value: isActivePress
            )
            #if os(macOS)
            .animation(.easeOut(duration: 0.16), value: isHoverHighlighted)
            #endif
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { hovering = $0 }
            #else
            .hoverEffect(.automatic)
            #endif
    }
}
