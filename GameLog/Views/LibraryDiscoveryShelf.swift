import SwiftUI

/// Content-led discovery, using the same artwork and badge rules as the full library.
struct LibraryDiscoveryShelf: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    let title: String
    let games: [Game]
    var landscape = false
    var onSelect: (Game) -> Void

    private var isCompactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    private var horizontalItemWidth: CGFloat {
        guard landscape else { return 136 }
        if dynamicTypeSize.isAccessibilitySize { return 240 }
        return isCompactHeight ? 184 : 236
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactHeight ? 8 : 12) {
            Text(verbatim: title)
                .font(isCompactHeight ? .title3.bold() : .title2.bold())
            if landscape, games.count == 1, let game = games.first, game.isLive {
                Button { onSelect(game) } label: {
                    singleLandscapeCard(game)
                }
                .buttonStyle(PressFeedbackButtonStyle())
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(games) { game in
                            if game.isLive {
                                Button { onSelect(game) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        artwork(game, cornerRadius: 12)
                                            .overlay(alignment: .topTrailing) {
                                                if !isCompactHeight && !dynamicTypeSize.isAccessibilitySize {
                                                    GameBadge(game: game, style: .glass, onPlaceholder: !hasArtwork(game))
                                                        .padding(8)
                                                }
                                            }
                                        Text(verbatim: game.displayName(for: language))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2,
                                                       reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        GamePlatformIcons(platforms: game.platformList, maxCount: 3)
                                    }
                                    .frame(width: horizontalItemWidth, alignment: .leading)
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

    @ViewBuilder
    private func singleLandscapeCard(_ game: Game) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Stack artwork above text at accessibility sizes so titles keep full width.
            VStack(alignment: .leading, spacing: 10) {
                artwork(game, cornerRadius: 10)
                    .frame(maxWidth: .infinity)
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: game.displayName(for: language))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        GamePlatformIcons(platforms: game.platformList, maxCount: 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCardSurface()
        } else {
            // Compact single-item thumbnail keeps crisp framing without overlaying a 22pt badge.
            HStack(spacing: isCompactHeight ? 12 : 14) {
                artwork(game, cornerRadius: 10)
                    .frame(width: isCompactHeight ? 88 : 108)
                VStack(alignment: .leading, spacing: isCompactHeight ? 4 : 6) {
                    Text(verbatim: game.displayName(for: language))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    GamePlatformIcons(platforms: game.platformList, maxCount: 3)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(isCompactHeight ? 10 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCardSurface()
        }
    }

    private func hasArtwork(_ game: Game) -> Bool {
        landscape
            ? (game.landscapeImage ?? game.heroImage ?? game.coverImage) != nil
            : (game.squareImage ?? game.coverImage) != nil
    }

    private func artwork(_ game: Game, cornerRadius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Color.semantic(.quaternarySystemFill)
            .aspectRatio(landscape ? 1.9 : 1, contentMode: .fit)
            .overlay {
                if let image = landscape
                    ? (game.landscapeImage ?? game.heroImage ?? game.coverImage)
                    : (game.squareImage ?? game.coverImage) {
                    Image(appImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "gamecontroller")
                        .font(isCompactHeight ? .title2 : .largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.quaternary, lineWidth: 0.5))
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
                        }.joined(separator: ", "))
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
