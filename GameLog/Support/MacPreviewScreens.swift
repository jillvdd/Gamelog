#if DEBUG && os(macOS)
import SwiftUI
import SwiftData

/// Explicit, isolated macOS review routes; production views and window scenes are reused.
struct MacPreviewScreens: ViewModifier {
    func body(content: Content) -> some View {
        if AdaptivePreviewLibrary.isEnabled {
            content.modifier(MacPreviewDestinations())
        } else {
            content
        }
    }
}

private struct MacPreviewDestinations: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \Game.createdAt, order: .reverse) private var games: [Game]
    @Query private var accounts: [LinkedAccount]
    @Query private var records: [ExternalGameRecord]
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presented) { destination }
            .task {
                guard AdaptivePreviewLibrary.isEnabled else { return }
                NSApplication.shared.appearance = NSAppearance(named:
                    AdaptivePreviewLibrary.argument("--gamelog-preview-appearance") == "dark" ? .darkAqua : .aqua)
                try? await Task.sleep(for: .milliseconds(900))
                switch AdaptivePreviewLibrary.page {
                case "settings": openSettings()
                case "links": openWindow(id: "linkSettings")
                case "about": openWindow(id: "about")
                case "review":
                    ReviewEditorSession.shared.gameID = games.first?.persistentModelID
                    openWindow(id: "reviewEditor")
                case "library", "detail", "stats", "favorites", "group-library", "status": break
                default: presented = true
                }
            }
    }

    @ViewBuilder private var destination: some View {
        if let game = games.first {
            switch AdaptivePreviewLibrary.page {
            case "cover-search": CoverSearchSheet(kind: .poster, imageData: .constant(nil))
            case "banner-search": BannerSearchSheet()
            case "merge": GameMergeSheet(sourceID: game.persistentModelID)
            case "external-link": if let record = records.first { ExternalRecordLinkSheet(record: record) }
            case "crop", "icon-crop", "banner-crop":
                if let data = game.artwork(.poster), let image = AppImage(data: data) {
                    if AdaptivePreviewLibrary.page == "banner-crop" {
                        BannerCropSheet(sourceImage: image, onCancel: { presented = false }, onConfirm: { _ in presented = false })
                    } else {
                        ImageCropSheet(kind: AdaptivePreviewLibrary.page == "crop" ? .avatar : .icon,
                            sourceImage: image, onCancel: { presented = false }, onConfirm: { _ in presented = false })
                    }
                }
            case "new-game": GameEditView(game: nil)
            case "edit-game": GameEditView(game: game)
            case "completion": CompletionEditView(game: game, completion: game.sortedCompletions.first)
            case "share", "share-style", "share-groups", "share-stats": SharePanelView(preselected: [game])
            case "share-overview": SharePanelView(preselected: games)
            case "holdings": ScrollView { HoldingsView(game: game).padding(16) }.frame(width: 720, height: 560)
            case "copy": CopyEditSheet(game: game, copy: game.copies.first)
            case "groups": NewGroupSheet()
            case "rename-group": if let group = game.groups.first { RenameGroupSheet(group: group) }
            case "group-picker": GroupPickerSheet(game: game)
            case "group-games": if let group = game.groups.first { GroupGamePickerView(group: group) }
            case "rankings": OverallRankingView()
            case "account":
                if let account = accounts.first(where: { $0.provider.rawValue == (AdaptivePreviewLibrary.argument("--gamelog-preview-provider") ?? "nintendo") }) {
                    NavigationStack { ExternalAccountDetailView(account: account) }.frame(width: 560, height: 640)
                }
            case "add-account": AddExternalAccountView(initialProvider: .playstation)
            case "add-nintendo": AddExternalAccountView(initialProvider: .nintendo)
            case "add-xbox": AddExternalAccountView(initialProvider: .xbox)
            default: EmptyView()
            }
        }
    }
}
#endif
