import Foundation

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL") \(label)")
    if !condition { failures += 1 }
}

// Model transitions, including a regular-width phone in landscape and a narrowed inner display.
let scenarios: [(String, Bool, Bool, CGFloat, Bool)] = [
    ("outer portrait", false, true, 430, false),
    ("outer landscape", false, false, 800, false),
    ("Pro Max landscape", true, false, 900, false),
    ("inner landscape", true, true, 820, true),
    ("inner portrait", true, true, 600, true),
    ("left Split View", false, true, 380, false),
    ("narrow regular window", true, true, 500, false),
    ("short regular window", true, false, 820, false),
    ("iPad portrait", true, true, 712, true),
    ("iPad landscape", true, true, 1160, true)
]
for (label, horizontal, vertical, width, expected) in scenarios {
    let expanded = AdaptiveLayout.usesExpandedContent(
        regularWidth: horizontal, regularHeight: vertical, width: width)
    check(label, expanded == expected)
    if expanded {
        check("\(label) readable columns", AdaptiveLayout.columnWidth(in: width) >= 280)
    }
}

// Continuous resizing must not produce an oversized image or starve the text column.
for width in stride(from: CGFloat(240), through: 560, by: 20) {
    let cover = AdaptiveLayout.compactCoverEdge(in: width)
    check("compact \(Int(width)) text budget", width - cover - 24 >= 110)
    check("compact \(Int(width)) cover fits", cover > 0 && cover <= 215 && cover < width / 2)
}
check("Duo regular canvas supports banner", AdaptiveLayout.usesWideBanner(expanded: true, width: 820))
check("compact landscape keeps compact banner", !AdaptiveLayout.usesWideBanner(expanded: false, width: 820))
check("wide Duo cards expose metadata", AdaptiveLayout.usesHorizontalCards(expanded: true, width: 820))
check("narrow inner portrait retains vertical artwork", !AdaptiveLayout.usesHorizontalCards(expanded: true, width: 620))
check("large canvas fits horizontal cards", AdaptiveLayout.usesHorizontalCards(expanded: true, width: 1160))
let minimumHorizontalRow = AdaptiveLayout.columnWidth(in: AdaptiveLayout.horizontalCardsMinimumWidth)
check("horizontal cards retain a readable metadata column", minimumHorizontalRow - AdaptiveLayout.compactCoverEdge(in: minimumHorizontalRow) - 24 >= 160)
check("unmeasured geometry is safe", AdaptiveLayout.columnWidth(in: 0) == 0)
check("minimum desktop detail keeps metadata out of three columns", !AdaptiveLayout.usesDesktopMediaHeader(width: 674, hasScore: true))
check("desktop scored header waits for its full width budget", !AdaptiveLayout.usesDesktopMediaHeader(width: 837, hasScore: true))
check("desktop scored header fits at the budget boundary", AdaptiveLayout.usesDesktopMediaHeader(width: 838, hasScore: true))
check("wide desktop detail supports three columns", AdaptiveLayout.usesDesktopMediaHeader(width: 1134, hasScore: true))
check("unscored desktop header needs no score column", AdaptiveLayout.usesDesktopMediaHeader(width: 640, hasScore: false))
check("unmeasured desktop header remains compact", !AdaptiveLayout.usesDesktopMediaHeader(width: 0, hasScore: true))
// Metric layout follows usable width and scaled text, including invalid transient geometry.
check("phone metrics fit three columns", AdaptiveLayout.supportingMetricColumns(width: 370, minimumWidth: 100, accessibility: false) == 3)
check("narrow metrics reduce to two columns", AdaptiveLayout.supportingMetricColumns(width: 300, minimumWidth: 100, accessibility: false) == 2)
check("large type reduces metric columns", AdaptiveLayout.supportingMetricColumns(width: 370, minimumWidth: 150, accessibility: false) == 2)
check("accessibility metrics stay single column", AdaptiveLayout.supportingMetricColumns(width: 1200, minimumWidth: 100, accessibility: true) == 1)
check("wide metrics stop at three columns", AdaptiveLayout.supportingMetricColumns(width: 1200, minimumWidth: 100, accessibility: false) == 3)
check("zero width metrics are safe", AdaptiveLayout.supportingMetricColumns(width: 0, minimumWidth: 100, accessibility: false) == 1)
check("invalid metric geometry is safe", AdaptiveLayout.supportingMetricColumns(width: .infinity, minimumWidth: 100, accessibility: false) == 1)
check("phone editorial header leaves room for personal content", AdaptiveLayout.editorialHeroHeight(width: 402, compactHeight: false) < 200)
check("wide editorial header stays bounded", AdaptiveLayout.editorialHeroHeight(width: 1400, compactHeight: false) == 300)
check("short Duo header preserves vertical room", AdaptiveLayout.editorialHeroHeight(width: 680, compactHeight: true) == 180)
check("invalid editorial geometry is safe", AdaptiveLayout.editorialHeroHeight(width: .nan, compactHeight: false) == 180)

// Side-by-side library split view requires a regular landscape or square wide canvas.
check("iPhone portrait uses gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: false, regularHeight: true, width: 430, height: 932))
check("iPhone landscape uses gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: false, regularHeight: false, width: 844, height: 390))
check("iPhone Pro Max landscape uses gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: false, width: 932, height: 430))
check("iPad 13 portrait uses full-width gallery", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 1032, height: 1376))
check("iPad 11 portrait uses full-width gallery", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 834, height: 1194))
check("iPad 13 landscape uses split library", AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 1376, height: 1032))
check("iPad 11 landscape uses split library", AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 1194, height: 834))
check("Duo closed uses gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: false, regularHeight: true, width: 466, height: 678))
check("Duo closed landscape uses gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: false, regularHeight: false, width: 678, height: 466))
check("Duo open landscape keeps unified gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 870, height: 669))
check("Duo full open landscape keeps unified gallery stack", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 951, height: 669))
check("Duo open portrait uses full-width gallery", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 669, height: 951))
check("square wide canvas uses split library", AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 1000, height: 1000))
check("square below minimum stays gallery", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 999, height: 999))
check("unmeasured split library geometry is safe", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: 0, height: 0))
check("invalid split library geometry is safe", !AdaptiveLayout.usesSplitLibrary(regularWidth: true, regularHeight: true, width: .nan, height: 1032))
exit(failures == 0 ? 0 : 1)
