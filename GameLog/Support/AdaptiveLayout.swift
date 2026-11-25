import Foundation

/// Layout budgets refer to the available content, never to a device model or orientation.
/// Size classes select the experience; measured width keeps split windows from squeezing it.
enum AdaptiveLayout {
    static let cardSpacing: CGFloat = 14
    static let minimumColumnWidth: CGFloat = 280
    static let portraitTextBlockMinimumHeight: CGFloat = 164
    // Two horizontal cards each need a square cover and a readable metadata column.
    static let horizontalCardsMinimumWidth: CGFloat = 760
    // A banner header needs room for artwork, metadata and a score card.
    static let wideBannerMinimumWidth: CGFloat = 760
    // Side-by-side library sidebar + detail needs a wide iPad-class regular landscape canvas,
    // keeping foldable canvases (such as iPhone Duo across all poses) on one unified gallery stack.
    static let splitLibraryMinimumWidth: CGFloat = 1000

    static func usesExpandedContent(regularWidth: Bool, regularHeight: Bool, width: CGFloat) -> Bool {
        regularWidth && regularHeight && width >= minimumColumnWidth * 2 + cardSpacing
    }

    static func usesWideBanner(expanded: Bool, width: CGFloat) -> Bool {
        expanded && width >= wideBannerMinimumWidth
    }

    static func usesHorizontalCards(expanded: Bool, width: CGFloat) -> Bool {
        expanded && width >= horizontalCardsMinimumWidth
    }

    /// Side-by-side library sidebar + detail requires a regular landscape/wide canvas.
    /// Regular portrait canvases (e.g. iPad Portrait) start on the full-width gallery grid.
    static func usesSplitLibrary(regularWidth: Bool, regularHeight: Bool,
                                 width: CGFloat, height: CGFloat) -> Bool {
        guard regularWidth, regularHeight,
              width.isFinite, height.isFinite,
              width > 0, height > 0 else { return false }
        return width >= height && width >= splitLibraryMinimumWidth
    }

    /// A desktop header needs a cover, a readable title column, and optionally a score card.
    static func usesDesktopMediaHeader(width: CGFloat, hasScore: Bool) -> Bool {
        let coverWidth: CGFloat = 160
        let metadataWidth: CGFloat = 320
        let scoreWidth: CGFloat = hasScore ? 310 : 0
        let gaps: CGFloat = hasScore ? 48 : 24
        return width >= coverWidth + metadataWidth + scoreWidth + gaps
    }

    /// Preserve readable metric columns as the canvas folds, narrows or type grows.
    static func supportingMetricColumns(width: CGFloat, minimumWidth: CGFloat, accessibility: Bool) -> Int {
        guard !accessibility, width.isFinite, minimumWidth.isFinite else { return 1 }
        let budget = (max(0, width) + cardSpacing) / (max(1, minimumWidth) + cardSpacing)
        return Int(min(3, max(1, budget)))
    }

    static func editorialHeroHeight(width: CGFloat, compactHeight: Bool) -> CGFloat {
        guard width.isFinite else { return compactHeight ? 120 : 180 }
        return min(compactHeight ? 180 : 300, max(compactHeight ? 120 : 180, width * 0.48))
    }

    static func columnWidth(in width: CGFloat) -> CGFloat {
        max(0, (width - cardSpacing) / 2)
    }

    static func compactCoverEdge(in width: CGFloat) -> CGFloat {
        // Leave over half the row for text, including in a narrow Split View window.
        min(215, max(0, width * 0.44))
    }
}
