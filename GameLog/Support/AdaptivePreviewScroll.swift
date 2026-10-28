import SwiftUI

#if DEBUG

/// Deterministic access to lower sections without changing the user's foreground window.
struct AdaptivePreviewScroll: ViewModifier {
    func body(content: Content) -> some View {
        if AdaptivePreviewLibrary.isEnabled,
           let anchor = AdaptivePreviewLibrary.argument("--gamelog-preview-anchor"), !anchor.isEmpty {
            ScrollViewReader { proxy in
                content.task {
                    try? await Task.sleep(for: .milliseconds(1200))
                    proxy.scrollTo(anchor, anchor: .top)
                }
            }
        } else {
            content
        }
    }
}
#endif

extension View {
    @ViewBuilder func adaptivePreviewAnchor(_ name: String) -> some View {
        #if DEBUG
        if AdaptivePreviewLibrary.isEnabled { self.id(name) } else { self }
        #else
        self
        #endif
    }
}
