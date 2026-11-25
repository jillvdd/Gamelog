import SwiftUI
#if !os(macOS)
import UIKit
#endif

/// 确认弹窗的单个动作（对应底部 action sheet / confirmationDialog 的按钮）。
struct ConfirmAction {
    var title: String
    var isDestructive: Bool = false
    var action: () -> Void = {}
}

extension View {
    /// 平台化确认弹窗：
    /// - macOS：系统 `confirmationDialog`（弹窗，带取消按钮）。
    /// - iOS/iPadOS：系统 `UIAlertController(.actionSheet)`（自动带液态玻璃外观）。
    ///
    /// 为什么不直接用 SwiftUI `.confirmationDialog`：它在 iOS 26 上呈现为带指向触发元素尖角的浮窗，
    /// 与本 app 的「无源元素」语义不符，改用 UIKit 自行控制呈现锚点。
    ///
    /// ⚠️ iOS 26 起 `.actionSheet` 在 iPhone 上**不再是贴底弹层**，而是浮在下半屏的圆角卡 +
    /// 横排胶囊按钮（系统新原生外观，`modalPresentationStyle = .fullScreen` 也无法改回贴底）。
    /// 这是系统行为，不要为「恢复贴底」而自绘弹层——那会偏离系统观感并需自行处理深色模式、
    /// Dynamic Type、VoiceOver、长文案换行与行数自适应高度（2026-09-30 已评估并否决，见 HANDOVER §90.6）。
    func platformConfirmDialog(
        _ title: String,
        isPresented: Binding<Bool>,
        message: String? = nil,
        cancelTitle: String,
        actions: [ConfirmAction],
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        #if os(macOS)
        return self.confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            ForEach(actions.indices, id: \.self) { index in
                let action = actions[index]
                if action.isDestructive {
                    Button(action.title, role: .destructive, action: action.action)
                } else {
                    Button(action.title, action: action.action)
                }
            }
            Button(cancelTitle, role: .cancel) {}
        } message: {
            if let message { Text(verbatim: message) }
        }
        .onChange(of: isPresented.wrappedValue) { oldValue, newValue in
            if oldValue && !newValue {
                onDismiss?()
            }
        }
        #else
        return self.modifier(
            IOSActionSheetModifier(
                title: title,
                message: message,
                cancelTitle: cancelTitle,
                isPresented: isPresented,
                actions: actions,
                onDismiss: onDismiss
            )
        )
        #endif
    }
}

#if !os(macOS)
/// iOS/iPadOS 确认弹窗：有动作时用 `UIAlertController(.actionSheet)`（系统液态玻璃样式）；
/// 无动作时自动改用 `.alert`，避免 UIKit 在 iPad/Duo popover 中剥离唯一的取消按钮导致无按钮浮窗。
private struct IOSActionSheetModifier: ViewModifier {
    let title: String
    let message: String?
    let cancelTitle: String
    @Binding var isPresented: Bool
    let actions: [ConfirmAction]
    let onDismiss: (() -> Void)?

    /// 重试计数：只为让 `updateUIViewController` 再跑一次（无窗口锚点时延后重挂）。
    @State private var attempt = 0

    func body(content: Content) -> some View {
        content.background {
            Presenter(
                title: title,
                message: message,
                cancelTitle: cancelTitle,
                isPresented: $isPresented,
                actions: actions,
                onDismiss: onDismiss,
                attempt: attempt,
                retry: { attempt += 1 }
            )
            .frame(width: 0, height: 0)
        }
    }

    /// 挂载一个空 UIViewController 作为 present 锚点；`isPresented` 变 true 时弹出 action sheet / alert。
    ///
    /// ⚠️ 绑定只能在「动作/取消执行完之后」才能复位——调用点的动作闭包普遍读取 pending 状态
    /// （如 `pendingDeleteCopy`），而绑定 set(false) 恰恰会清掉它。曾在 present 后立即异步复位，
    /// 导致用户点「删除」时状态已是 nil、删除静默失效（iOS 全部删除确认受影响）。
    private struct Presenter: UIViewControllerRepresentable {
        let title: String
        let message: String?
        let cancelTitle: String
        @Binding var isPresented: Bool
        let actions: [ConfirmAction]
        let onDismiss: (() -> Void)?
        /// 参与相等性：变化即触发一次 `updateUIViewController`，配合 `retry` 实现有界重试。
        let attempt: Int
        let retry: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIViewController(context: Context) -> UIViewController {
            UIViewController()
        }

        func updateUIViewController(_ viewController: UIViewController, context: Context) {
            let coordinator = context.coordinator
            coordinator.dismiss = { isPresented = false }
            coordinator.onDismiss = onDismiss
            coordinator.retry = retry
            if !isPresented {
                if let alert = coordinator.presentedAlert {
                    coordinator.presentedAlert = nil
                    coordinator.isAlertPresented = false
                    alert.dismiss(animated: true) {
                        coordinator.invokeOnDismissIfPending()
                    }
                } else {
                    coordinator.isAlertPresented = false
                }
                coordinator.retryScheduled = false
                coordinator.attemptsLeft = maxAnchoringAttempts
                return
            }
            guard !coordinator.isAlertPresented else { return }
            guard let anchor = Self.anchorViewController(for: viewController),
                  anchor.view.window != nil,
                  !anchor.isBeingDismissed,
                  !anchor.isBeingPresented,
                  anchor.presentedViewController == nil else {
                if coordinator.attemptsLeft > 0 {
                    coordinator.attemptsLeft -= 1
                    coordinator.scheduleRetry()
                } else {
                    DispatchQueue.main.async { isPresented = false }
                }
                return
            }
            let alert = makeAlertController(anchor: anchor, coordinator: coordinator)
            anchor.present(alert, animated: true)
            if anchor.presentedViewController === alert {
                coordinator.presentedAlert = alert
                coordinator.isAlertPresented = true
                coordinator.hasPendingDismiss = true
            } else if coordinator.attemptsLeft > 0 {
                coordinator.attemptsLeft -= 1
                coordinator.scheduleRetry()
            } else {
                DispatchQueue.main.async { isPresented = false }
            }
        }

        private func makeAlertController(anchor: UIViewController, coordinator: Coordinator) -> UIAlertController {
            // 无额外动作时强制使用 `.alert`：UIKit 在 iPad/Duo 的 `.actionSheet` popover 上会剥离
            // `.cancel` 按钮，若没有其他按钮会出现完全无法点击关闭的空白浮窗。
            let preferredStyle: UIAlertController.Style = actions.isEmpty ? .alert : .actionSheet
            let alert = UIAlertController(title: title, message: message, preferredStyle: preferredStyle)
            for action in actions {
                alert.addAction(
                    UIAlertAction(
                        title: action.title,
                        style: action.isDestructive ? .destructive : .default
                    ) { [weak anchor, weak alert] _ in
                        coordinator.presentedAlert = nil
                        coordinator.isAlertPresented = false
                        action.action()
                        isPresented = false
                        coordinator.notifyDismissWhenClear(from: anchor, alert: alert)
                    }
                )
            }
            alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { [weak anchor, weak alert] _ in
                coordinator.presentedAlert = nil
                coordinator.isAlertPresented = false
                isPresented = false
                coordinator.notifyDismissWhenClear(from: anchor, alert: alert)
            })
            // 只要存在 popoverPresentationController 就统一配置锚点与 delegate：
            // 除 iPad（.pad）外，iPhone Duo 展开态虽上报 `.phone` 但处于 regular 宽屏，
            // 同样会走 popover 呈现；不设锚点与 delegate 会导致锚定异常或在点击外部关闭时
            // 漏触发 `presentationControllerDidDismiss`，永久锁死 `isAlertPresented`。
            if let popover = alert.popoverPresentationController {
                popover.sourceView = anchor.view
                popover.sourceRect = CGRect(
                    x: anchor.view.bounds.midX,
                    y: anchor.view.bounds.midY,
                    width: 0,
                    height: 0
                )
                popover.permittedArrowDirections = []
                popover.delegate = coordinator
            }
            return alert
        }

        /// 优先取当前 SwiftUI 视图所在窗口的最顶层 presented controller（兼容 Stage Manager 多窗口），
        /// 尚未挂入窗口时回退全局 `topPresentedViewController()`。
        @MainActor
        private static func anchorViewController(for host: UIViewController) -> UIViewController? {
            if let root = host.view.window?.rootViewController {
                var top = root
                while let presented = top.presentedViewController {
                    top = presented
                }
                return top
            }
            return topPresentedViewController()
        }

        /// 无窗口锚点的容忍次数（× 0.1s ≈ 1s）。首帧转场期足够完成，超时视为真的没有可呈现的场景。
        private let maxAnchoringAttempts = 10

        @MainActor
        final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate {
            var isAlertPresented = false
            var hasPendingDismiss = false
            weak var presentedAlert: UIAlertController?
            var retryScheduled = false
            var dismiss: (() -> Void)?
            var onDismiss: (() -> Void)?
            var retry: (() -> Void)?
            var attemptsLeft = 10

            func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
                presentedAlert = nil
                isAlertPresented = false
                dismiss?()
                invokeOnDismissIfPending()
            }

            func invokeOnDismissIfPending() {
                guard hasPendingDismiss else { return }
                hasPendingDismiss = false
                onDismiss?()
            }

            /// 等 `UIAlertController` 退场转场完全结束且 `anchor.presentedViewController == nil` 后再触发 `onDismiss`，
            /// 让调用方（如 `ImageSourcePicker`）可安全连续弹出下一个系统选择器，无需硬编码 sleep。
            func notifyDismissWhenClear(from anchor: UIViewController?, alert: UIAlertController?) {
                guard hasPendingDismiss else { return }
                guard onDismiss != nil else {
                    hasPendingDismiss = false
                    return
                }
                if let tc = alert?.transitionCoordinator {
                    tc.animate(alongsideTransition: nil) { [weak self, weak anchor] _ in
                        DispatchQueue.main.async {
                            self?.waitUntilClearAndInvoke(anchor: anchor, remainingChecks: 10)
                        }
                    }
                } else {
                    DispatchQueue.main.async { [weak self, weak anchor] in
                        self?.waitUntilClearAndInvoke(anchor: anchor, remainingChecks: 10)
                    }
                }
            }

            private func waitUntilClearAndInvoke(anchor: UIViewController?, remainingChecks: Int) {
                guard hasPendingDismiss else { return }
                let stillTransitioning: Bool
                if let anchor {
                    stillTransitioning = anchor.presentedViewController != nil || anchor.isBeingDismissed
                } else {
                    stillTransitioning = false
                }
                if !stillTransitioning || remainingChecks <= 0 {
                    invokeOnDismissIfPending()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak anchor] in
                        self?.waitUntilClearAndInvoke(anchor: anchor, remainingChecks: remainingChecks - 1)
                    }
                }
            }

            /// 0.1s 后再走一遍 `updateUIViewController`（`attempt` 变了 → SwiftUI 重算 → 重新调用）。
            func scheduleRetry() {
                guard !retryScheduled else { return }
                retryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    guard let self else { return }
                    self.retryScheduled = false
                    self.retry?()
                }
            }
        }
    }
}
#endif
