import Foundation
import SwiftData

enum ImportError: Error {
    case backupUnreadable
    case emptyBackup
    case replacementFailed(underlying: String)
}

let schema = Schema([Game.self, Completion.self, GameGroup.self])
let config = ModelConfiguration(isStoredInMemoryOnly: true)
let container = try ModelContainer(for: schema, configurations: [config])
let context = ModelContext(container)
func measure(_ name: String, _ action: () -> Int) {
    _ = action()
    var samples: [Double] = []
    var checksum = 0
    for _ in 0..<7 {
        let start = ContinuousClock.now
        checksum += action()
        let elapsed = start.duration(to: .now).components
        samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
    }
    samples.sort()
    print("\(name): median \(String(format: "%.2f", samples[3])) ms, p95 \(String(format: "%.2f", samples[6])) ms, checksum \(checksum)")
}
for size in [1000, 10000] {
    var games: [Game] = []
    for i in 0..<size {
        let game = Game(name: String(format: "Game %05d", i), createdAt: Date(timeIntervalSince1970: Double(i)))
        context.insert(game)
        games.append(game)
    }
    measure("\(size) search 10 prefixes") {
        (0..<10).reduce(0) { $0 + LibraryQuery.filter(games: games, search: String(format: "Game %02d", $1)).count }
    }
    for option in LibrarySort.allCases {
        let baseline = games.sorted { a, b in
            if option.areInOrder(a, b, language: "en") { return true }
            if option.areInOrder(b, a, language: "en") { return false }
            let an = a.displayName(for: "en"), bn = b.displayName(for: "en")
            if an.caseInsensitiveCompare(bn) == .orderedAscending { return true }
            if bn.caseInsensitiveCompare(an) == .orderedAscending { return false }
            return a.createdAt < b.createdAt
        }
        precondition(baseline.map(\.persistentModelID) == LibraryQuery.sorted(games, by: option, language: "en").map(\.persistentModelID), "Sort mismatch: \(option)")
        measure("\(size) \(option.rawValue)") { LibraryQuery.sorted(games, by: option, language: "en").count }
    }
    for game in games { context.delete(game) }
}
