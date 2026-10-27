import Foundation

/// Layout budgets refer to the available content, never to a device model or orientation.
/// Size classes select the experience; measured width keeps split windows from squeezing it.
enum AdaptiveLayout {
    static let cardSpacing: CGFloat = 14
    static let minimumColumnWidth: CGFloat = 280
    static let portraitTextBlockMinimumHeight: CGFloat = 240
    // Two horizontal cards each need a square cover and a readable metadata column.
    static let horizontalCardsMinimumWidth: CGFloat = 1_000
    // A banner header needs room for artwork, metadata and a score card.
    static let wideBannerMinimumWidth: CGFloat = 760

    static func usesExpandedContent(regularWidth: Bool, regularHeight: Bool, width: CGFloat) -> Bool {
        regularWidth && regularHeight && width >= minimumColumnWidth * 2 + cardSpacing
    }

    static func usesWideBanner(expanded: Bool, width: CGFloat) -> Bool {
        expanded && width >= wideBannerMinimumWidth
    }

    static func usesHorizontalCards(expanded: Bool, width: CGFloat) -> Bool {
        expanded && width >= horizontalCardsMinimumWidth
    }

    static func columnWidth(in width: CGFloat) -> CGFloat {
        max(0, (width - cardSpacing) / 2)
    }

    static func compactCoverEdge(in width: CGFloat) -> CGFloat {
        // Leave over half the row for text, including in a narrow Split View window.
        min(215, max(0, width * 0.44))
    }
}
