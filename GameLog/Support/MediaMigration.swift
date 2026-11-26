import Foundation
import SwiftData

/// Background one-time migration from legacy CoreData `.externalStorage` BLOBs
/// into self-managed `MediaStore` content-addressed files.
enum MediaMigration {
    private static let lock = NSLock()
    private static var hasScheduled = false

    static func scheduleIfNeeded(container: ModelContainer) {
        guard container.configurations.first?.isStoredInMemoryOnly != true else { return }
        let shouldRun = lock.withLock { () -> Bool in
            if hasScheduled { return false }
            hasScheduled = true
            return true
        }
        guard shouldRun else { return }
        Task.detached(priority: .utility) {
            await LibraryIOGate.shared.acquire()
            defer { LibraryIOGate.shared.release() }
            do {
                let migrated = try migrate(container: container)
                if migrated > 0 {
                    await MainActor.run {
                        ImageDecodeCache.bump()
                    }
                    NSLog("GameLog: MediaMigration migrated \(migrated) item(s) into MediaStore")
                }
            } catch {
                NSLog("GameLog: MediaMigration failed: \(error)")
            }
        }
    }

    @discardableResult
    static func migrate(container: ModelContainer, batchSize: Int = 16) throws -> Int {
        var migratedCount = 0
        let context = ModelContext(container)

        let games = try context.fetch(FetchDescriptor<Game>())
        var dirtyInBatch = 0
        for game in games {
            var gameChanged = false
            for kind in ArtworkKind.allCases {
                let legacy: Data? = switch kind {
                case .poster: game.coverData
                case .square: game.squareData
                case .landscape: game.landscapeData
                case .hero: game.heroData
                case .logo: game.logoData
                }
                if let legacy {
                    game.setArtwork(kind, legacy)
                    gameChanged = true
                }
            }
            if gameChanged {
                migratedCount += 1
                dirtyInBatch += 1
            }
            for copy in game.copies where !copy.images.isEmpty {
                copy.setImages(copy.images)
                migratedCount += 1
                dirtyInBatch += 1
            }
            if dirtyInBatch >= batchSize {
                try context.save()
                dirtyInBatch = 0
            }
        }

        // Catch any standalone PhysicalCopy rows without a game reference.
        let orphanCopies = try context.fetch(FetchDescriptor<PhysicalCopy>())
        for copy in orphanCopies where !copy.images.isEmpty {
            copy.setImages(copy.images)
            migratedCount += 1
            dirtyInBatch += 1
        }

        if dirtyInBatch > 0 {
            try context.save()
        }
        return migratedCount
    }
}
