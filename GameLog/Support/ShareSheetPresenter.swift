import Foundation
#if !os(macOS)
import UIKit

/// iOS 系统分享单（UIActivityViewController）直接呈现。
/// 规避 SwiftUI sheet 内嵌 ShareLink 在 iOS 26 静默失败的问题（备份导出与分享面板共用此入口）。
@MainActor
@discardableResult
func presentShareSheet(url: URL, sourceRect: CGRect? = nil) -> Bool {
    presentShareSheet(urls: [url], sourceRect: sourceRect)
}

@MainActor
@discardableResult
func presentShareSheet(urls: [URL], sourceRect: CGRect? = nil) -> Bool {
    guard let top = topPresentedViewController(),
          top.view.window != nil,
          !top.isBeingDismissed,
          !top.isBeingPresented,
          top.presentedViewController == nil else { return false }
    let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
    // iPad 上 activity 控制器需 popover 锚点；iPhone 无需。
    if let popover = vc.popoverPresentationController {
        popover.sourceView = top.view
        if let rect = sourceRect, rect != .zero {
            let converted = top.view.convert(rect, from: nil)
            if top.view.bounds.intersects(converted) {
                popover.sourceRect = converted
                popover.permittedArrowDirections = [.up, .down, .left, .right]
            } else {
                popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
        } else {
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
    }
    top.present(vc, animated: true)
    return top.presentedViewController === vc
}

/// 找当前窗口栈最顶层的 presented view controller，作为 UIKit 呈现锚点。
@MainActor
func topPresentedViewController() -> UIViewController? {
    guard let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive }),
        let root = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController
    else { return nil }
    var top = root
    while let presented = top.presentedViewController {
        top = presented
    }
    return top
}
#endif
