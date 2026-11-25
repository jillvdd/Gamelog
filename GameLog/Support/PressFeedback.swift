import SwiftUI

/// 统一按压/悬停反馈。
///
/// 适用两类场景（系统 `.bordered` / `.borderless` 按钮自带按压高亮与悬停效果，**不要**再套用）：
/// 1. 由 `onTapGesture` 改造而来的可点行 / 格子（此前点按无任何视觉响应，违背平台
///    「每个可点元素都有触控反馈」的基本预期）；
/// 2. 自定义分段控件（SegmentSlider / DetailStatusPicker 等）的分段按钮——选中滑块
///    已有 spring 动画，分段本体补上按压形变。
///
/// 平台差异：iOS/iPadOS = 按压缩放 + 变淡 + 指针 `.hoverEffect(.automatic)`；
/// macOS = 悬停轻量叠层高亮（不把浅色卡片/封面洗白变灰），禁用态不触发悬停高亮。
/// 状态与环境变量必须放在内部 `View`（`PressFeedbackBody`）上，切勿直接挂在 `ButtonStyle` 结构体上。
struct PressFeedbackButtonStyle: ButtonStyle {
    /// 按压时的缩放（行/格子用默认 0.97，分段等小元素可传 0.94 更明显）。
    var pressedScale: CGFloat = 0.97
    /// 按压时的透明度。
    var pressedOpacity: Double = 0.65
    /// 保留以兼容既有调用点；macOS 悬停已改为轻量叠层高亮，避免把卡片与封面冲淡。
    var hoverOpacity: Double = 0.85
    /// 是否允许按压缩放；`List` 行请传 `false`，避免按压时在静态分割线内横向收缩。
    var allowsScaling: Bool = true

    init(
        pressedScale: CGFloat = 0.97,
        pressedOpacity: Double = 0.65,
        hoverOpacity: Double = 0.85,
        allowsScaling: Bool = true
    ) {
        self.pressedScale = pressedScale
        self.pressedOpacity = pressedOpacity
        self.hoverOpacity = hoverOpacity
        self.allowsScaling = allowsScaling
    }

    func makeBody(configuration: Configuration) -> some View {
        PressFeedbackBody(
            configuration: configuration,
            pressedScale: pressedScale,
            pressedOpacity: pressedOpacity,
            allowsScaling: allowsScaling
        )
    }
}

private struct PressFeedbackBody: View {
    let configuration: ButtonStyle.Configuration
    let pressedScale: CGFloat
    let pressedOpacity: Double
    let allowsScaling: Bool

    #if os(macOS)
    @State private var hovering = false
    #endif
    /// 「减弱动态效果」：开启后按压只变淡、不做缩放，且过渡改为短时长 easeOut。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var isActivePress: Bool {
        configuration.isPressed && isEnabled
    }

    #if os(macOS)
    private var isHoverHighlighted: Bool {
        hovering && isEnabled && !configuration.isPressed
    }
    #endif

    var body: some View {
        configuration.label
            #if os(macOS)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHoverHighlighted ? 0.05 : 0))
                    .allowsHitTesting(false)
            )
            #endif
            .scaleEffect(allowsScaling && isActivePress && !reduceMotion ? pressedScale : 1)
            .opacity(isActivePress ? pressedOpacity : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.25, dampingFraction: 0.8),
                value: isActivePress
            )
            #if os(macOS)
            .animation(.easeOut(duration: 0.14), value: isHoverHighlighted)
            #endif
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { hovering = $0 }
            #else
            .hoverEffect(.automatic)
            #endif
    }
}
