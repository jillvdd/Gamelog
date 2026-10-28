#if DEBUG && os(iOS)
import SwiftUI
import SwiftData
import UIKit

/// Reproducible visual inspection of the production views, using only the simulator fixture.
/// Auxiliary pages receive a navigation/sheet harness for inspection; production content is reused.
/// No network actions are invoked.
struct AdaptivePreviewScreens: ViewModifier {
    func body(content: Content) -> some View {
        if AdaptivePreviewLibrary.isEnabled {
            content.modifier(AdaptivePreviewDestinations())
        } else {
            content
        }
    }
}

private struct AdaptivePreviewDestinations: ViewModifier {
    @Environment(\.appLanguageCode) private var language
    @Query(sort: \Game.createdAt, order: .reverse) private var games: [Game]
    @Query private var accounts: [LinkedAccount]
    @State private var presented = false

    private let sheetPages = ["new-game", "edit-game", "completion", "review", "share", "holdings",
                              "copy", "groups", "group-picker", "rankings", "account", "add-account", "add-nintendo", "add-xbox", "crop", "about"]

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presented) { destination }
            .task {
                guard AdaptivePreviewLibrary.isEnabled,
                      sheetPages.contains(AdaptivePreviewLibrary.page) else { return }
                try? await Task.sleep(for: .milliseconds(600))
                presented = true
            }
    }

    @ViewBuilder private var destination: some View {
        if let game = games.first {
            switch AdaptivePreviewLibrary.page {
            case "new-game": NavigationStack { GameEditView(game: nil) }
            case "edit-game": NavigationStack { GameEditView(game: game) }
            case "completion": NavigationStack { CompletionEditView(game: game, completion: game.sortedCompletions.first) }
            case "review": ReviewEditSheet(game: game)
            case "share": SharePanelView(preselected: [game])
            case "holdings":
                NavigationStack {
                    ScrollView { HoldingsView(game: game).padding(16) }
                        .navigationTitle(L10n.tr("detail.holdings", lang: language))
                }
            case "copy": CopyEditSheet(game: game, copy: game.copies.first)
            case "groups": iOSGroupManagerSheet()
            case "group-picker": GroupPickerSheet(game: game)
            case "rankings": NavigationStack { OverallRankingView() }
            case "account":
                if let account = accounts.first(where: { $0.provider.rawValue == (AdaptivePreviewLibrary.argument("--gamelog-preview-provider") ?? "nintendo") }) { NavigationStack { ExternalAccountDetailView(account: account) } }
            case "add-account": AddExternalAccountView(initialProvider: .playstation)
            case "add-nintendo": AddExternalAccountView(initialProvider: .nintendo)
            case "add-xbox": AddExternalAccountView(initialProvider: .xbox)
            case "crop":
                if let data = game.coverData, let image = UIImage(data: data) {
                    ImageCropSheet(kind: .avatar, sourceImage: image, onCancel: { presented = false }, onConfirm: { _ in presented = false })
                }
            case "about": AboutView()
            default: EmptyView()
            }
        }
    }
}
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
