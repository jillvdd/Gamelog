import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 工具栏图标字号唯一归属。**新调用点请优先使用 `.appToolbarIconFont()`，别在调用处另起一套数值。**
///
/// 自定义按钮样式在 macOS 14–15 会丢掉系统工具栏的自动图标放大，需要显式给到原生尺寸；
/// iOS/iPadOS/Duo 与 macOS 26+ 原生工具栏由系统托管图标大小与 Dynamic Type，无需手动指定。
enum ToolbarMetrics {
    static let iconPt: CGFloat = 15
}

/// macOS 全屏工具栏毛玻璃处理 + 「隐藏上方毛玻璃」开关（全局应用，各顶层页面共用）。
///
/// - 默认（开关关）：工具栏玻璃 + 标题恒在；全屏下玻璃比工具栏布局（contentLayoutRect/safeArea 都返回 52）
///   多延伸约一行（24pt）盖住内容顶端——这是系统渲染行为，无法用 API 压缩，故全屏时把内容
///   `.safeAreaPadding(.top, 24)` 下推到玻璃下沿之下（Library / 详情 / 统计等页面同一套处理）。
/// - 开关开启：隐藏工具栏玻璃（macOS 15+ 用 `toolbarBackgroundVisibility`；14 尽力透明），全屏也不下推。
///
/// 全屏状态变更必须包 `DispatchQueue.main.async`（在 `.onReceive` 回调里同步改 @State 会踩「视图更新期间发布变更」，
/// 曾导致 UI 挂死），详见 HANDOVER §6.28。多窗口场景下通过 `HostingWindowAccessor` 绑定宿主 `NSWindow`，
/// 只响应本窗口的全屏通知，避免另一窗口进出全屏误伤当前窗口。iOS 无窗口全屏毛玻璃问题，本 modifier 在 iOS 为 no-op。
struct AppToolbarModifier: ViewModifier {
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    #if os(macOS)
    @State private var isFullScreen = false
    @State private var windowBox = WeakWindowBox()
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        return content
            .modifier(ToolbarGlassModifier(hidden: hideToolbarGlass))
            .background {
                HostingWindowAccessor { window in
                    windowBox.window = window
                    setFullScreen(window?.styleMask.contains(.fullScreen) ?? false)
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
            .onAppear {
                if let window = windowBox.window {
                    setFullScreen(window.styleMask.contains(.fullScreen))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { notification in
                guard isOwnWindowNotification(notification) else { return }
                setFullScreen(true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { notification in
                guard isOwnWindowNotification(notification) else { return }
                setFullScreen(false)
            }
            .safeAreaPadding(.top, (!hideToolbarGlass && isFullScreen) ? 24 : 0)
        #else
        return content
        #endif
    }

    #if os(macOS)
    private func isOwnWindowNotification(_ notification: Notification) -> Bool {
        guard let target = notification.object as? NSWindow,
              let ownWindow = windowBox.window else { return false }
        return target === ownWindow
    }

    private func setFullScreen(_ value: Bool) {
        DispatchQueue.main.async {
            guard isFullScreen != value else { return }
            isFullScreen = value
        }
    }
    #endif
}

#if os(macOS)
/// 弱持有宿主 `NSWindow`，避免 SwiftUI `@State` 延长已关闭窗口的生命周期。
private final class WeakWindowBox {
    weak var window: NSWindow?
}

/// 捕获当前视图所在的宿主 `NSWindow`（含窗口首次挂载与标签页跨窗口拖拽）。
private struct HostingWindowAccessor: NSViewRepresentable {
    var onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        view.onWindowChange = onWindowChange
        return view
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {
        nsView.onWindowChange = onWindowChange
        if let window = nsView.window, nsView.lastReportedWindow !== window {
            nsView.lastReportedWindow = window
            onWindowChange(window)
        }
    }

    final class WindowObserverView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        weak var lastReportedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let current = window
            guard lastReportedWindow !== current else { return }
            lastReportedWindow = current
            onWindowChange?(current)
        }
    }
}

/// 隐藏窗口工具栏毛玻璃（「隐藏上方毛玻璃」开关）。
/// macOS 15+ 用 `.toolbarBackgroundVisibility`（能真正隐藏）；macOS 14 无对应 API，尽力用透明背景。
private struct ToolbarGlassModifier: ViewModifier {
    let hidden: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(hidden ? .hidden : .automatic, for: .windowToolbar)
        } else if hidden {
            content.toolbarBackground(Color.clear, for: .windowToolbar)
        } else {
            content
        }
    }
}
#endif

extension View {
    /// 全局应用全屏工具栏毛玻璃处理与「隐藏上方毛玻璃」开关。
    /// 应用到所有带工具栏的顶层页面（库 / 详情 / 统计 / 整体排名）。
    func appToolbar() -> some View {
        modifier(AppToolbarModifier())
    }

    /// 仅在 macOS 14–15 自定义分段工具栏按钮上补回原生图标字号；
    /// iOS/iPadOS/Duo 与 macOS 26+ 原生工具栏由系统管理图标尺寸与 Dynamic Type，保持 no-op。
    @ViewBuilder
    func appToolbarIconFont() -> some View {
        #if os(macOS)
        if #available(macOS 26.0, *) {
            self
        } else {
            font(.system(size: ToolbarMetrics.iconPt))
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
extension ToolbarContent {
    /// Let native vertical bars keep frequent actions ahead of secondary items.
    @ToolbarContentBuilder
    func keepsVisibleWhenPossible() -> some ToolbarContent {
        if #available(iOS 27.0, *) {
            self.visibilityPriority(.high)
        } else {
            self
        }
    }
}
#endif
