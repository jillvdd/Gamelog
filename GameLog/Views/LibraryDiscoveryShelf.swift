import SwiftUI

/// Content-led discovery, using the same artwork and badge rules as the full library.
struct LibraryDiscoveryShelf: View {
    @Environment(\.appLanguageCode) private var language
    let title: String
    let games: [Game]
    var landscape = false
    var onSelect: (Game) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title).font(.title2.bold())
            if landscape, games.count == 1, let game = games.first, game.isLive {
                Button { onSelect(game) } label: {
                    HStack(spacing: 14) {
                        artwork(game).frame(width: 112)
                            .overlay(alignment: .topTrailing) {
                                GameBadge(game: game, style: .glass, onPlaceholder: !hasArtwork(game)).padding(5)
                            }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: game.displayName(for: language))
                                .font(.headline).foregroundStyle(.primary)
                                .lineLimit(2)
                            GamePlatformIcons(platforms: game.platformList, maxCount: 3)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCardSurface()
                }
                .buttonStyle(PressFeedbackButtonStyle())
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(games) { game in
                            if game.isLive {
                                Button { onSelect(game) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        artwork(game)
                                            .overlay(alignment: .topTrailing) {
                                                GameBadge(game: game, style: .glass, onPlaceholder: !hasArtwork(game)).padding(8)
                                            }
                                        Text(verbatim: game.displayName(for: language))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2, reservesSpace: true)
                                        GamePlatformIcons(platforms: game.platformList, maxCount: 3)
                                    }
                                    .frame(width: landscape ? 250 : 136, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressFeedbackButtonStyle())
                            }
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
    }

    private func hasArtwork(_ game: Game) -> Bool {
        landscape
            ? (game.landscapeImage ?? game.heroImage ?? game.coverImage) != nil
            : (game.squareImage ?? game.coverImage) != nil
    }

    private func artwork(_ game: Game) -> some View {
        Color.semantic(.quaternarySystemFill)
            .aspectRatio(landscape ? 1.9 : 1, contentMode: .fit)
            .overlay {
                if let image = landscape
                    ? (game.landscapeImage ?? game.heroImage ?? game.coverImage)
                    : (game.squareImage ?? game.coverImage) {
                    Image(appImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "gamecontroller").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}


/// A master-column row prioritizes the title instead of squeezing a table into a sidebar.
struct LibrarySidebarRow: View {
    @Environment(\.appLanguageCode) private var language
    let game: Game

    var body: some View {
        if game.isLive {
            HStack(alignment: .center, spacing: 12) {
                Color.semantic(.quaternarySystemFill)
                    .frame(width: 40, height: 56)
                    .overlay {
                        if let image = game.coverImage {
                            Image(appImage: image).resizable().scaledToFit()
                        } else {
                            Image(systemName: "gamecontroller").foregroundStyle(.secondary)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(verbatim: game.platformList.map {
                            Presets.display($0, category: .platform, language: language)
                        }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        GameBadge(game: game, style: .plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
    }
}
