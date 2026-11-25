import SwiftUI

// MARK: - 页面顶部工具栏的液态玻璃行为（macOS）
//
// 官方 Liquid Glass 的「长胶囊 + 每钮圆形 hover 高亮」在 iOS 26 由系统交互玻璃渲染；
// macOS 的 SwiftUI 工具条目没有等价 API（`.buttonStyle(.glass)` 会浮在系统共享底玻璃上、
// `.sharedBackgroundVisibility` 在 macOS 不存在——均已实测），Apple 自家 macOS app 走的是
// AppKit NSToolbar 内部实现。因此这里的落地方式：
//   外观 = 系统工具栏自动画的分组玻璃长胶囊（不要自叠 glassEffect，会双层）；
//   行为 = 分段样式内复刻官方悬停形态——悬停分段浮现圆形毛玻璃亮斑 + 按压压缩回弹。
//
// - iOS 全部 no-op：iOS 26 工具栏原生即带交互玻璃。

extension View {
    /// 工具栏按钮的平台样式：macOS = 分段按压/悬停形变 + 圆形毛玻璃 hover 亮斑；
    /// iOS = 系统默认。
    @ViewBuilder
    func toolbarSegmentStyle() -> some View {
        #if os(macOS)
        buttonStyle(LiquidGlassSegmentPressStyle())
        #else
        self
        #endif
    }

    /// 封面徽章的液态玻璃胶囊（macOS/iOS 26+）：`.glassEffect` + 可选染色
    /// （评分徽章深色玻璃、状态徽章品牌色染色玻璃，白字保持可读与颜色语义）。
    /// 26 以下回退指定填充色胶囊（原材质外观）。
    @ViewBuilder
    func glassCapsuleBadge(tint: Color?, fallback: Color, useGlass: Bool = true) -> some View {
        if !useGlass {
            background(fallback, in: .capsule)
        } else if #available(macOS 26.0, iOS 26.0, *) {
            if let tint {
                glassEffect(.regular.tint(tint), in: .capsule)
            } else {
                glassEffect(.regular, in: .capsule)
            }
        } else {
            background(fallback, in: .capsule)
        }
    }
}

/// 系统分组玻璃长胶囊内单个按钮的交互行为（macOS 14–15 分段回退亦复用此样式）：
/// 统一 32×28pt 命中区，悬停时在边界内浮现 28×28pt 轻量圆斑（不叠加第二层毛玻璃、不溢出），
/// 按下克制微缩回弹；状态与环境变量收敛在内部 `View` 中避免 `DynamicProperty` 违规。
struct LiquidGlassSegmentPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LiquidGlassSegmentBody(configuration: configuration)
    }
}

private struct LiquidGlassSegmentBody: View {
    let configuration: ButtonStyle.Configuration

    #if os(macOS)
    @State private var hovering = false
    #endif
    /// 「减弱动态效果」：开启后按压不缩放，过渡走短时长 easeOut。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var isActivePress: Bool {
        configuration.isPressed && isEnabled
    }

    private var isHoverHighlighted: Bool {
        #if os(macOS)
        hovering && isEnabled
        #else
        false
        #endif
    }

    var body: some View {
        configuration.label
            .frame(minWidth: 32, minHeight: 28)
            .background {
                Circle()
                    .fill(Color.primary.opacity(isHoverHighlighted ? 0.08 : 0))
                    .frame(width: 28, height: 28)
                    .allowsHitTesting(false)
            }
            .scaleEffect(isActivePress && !reduceMotion ? 0.94 : 1)
            .opacity(isActivePress ? 0.68 : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.2, dampingFraction: 0.85),
                value: isActivePress
            )
            .animation(.easeOut(duration: 0.14), value: isHoverHighlighted)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            #if os(macOS)
            .onHover { hovering = $0 }
            #endif
    }
}
