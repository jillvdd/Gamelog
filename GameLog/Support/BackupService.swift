import Foundation
import SwiftData

/// Freeze a cheap disk snapshot under the write gate, then encode only that copy.
/// Editing remains responsive while a GB-scale export runs.
@MainActor
enum BackupService {
    struct Result { let bytes: Int; let revision: Int }
    static func write(to url: URL, context: ModelContext, alreadyLocked: Bool = false, canCapture: @MainActor () -> Bool = { true }) async throws -> Result {
        let container = context.container
        if !alreadyLocked { await LibraryIOGate.shared.acquire() }
        LibraryIOGate.shared.beginBackupRead()
        defer { LibraryIOGate.shared.endBackupRead() }
        let capturedGeneration = LibraryIOGate.shared.generation
        let customization = UserCustomization.rawCustomizationSnapshot()
        let preferences = UserCustomization.capturePreferences()
        var revision = BackupDirty.revision
        let snapshot: DatabaseSnapshot?
        do {
            guard canCapture() else { throw BackupValidation.fail("library is recovering") }
            // Complete pending UI edits before freezing the committed store.
            if context.hasChanges { BackupDirty.mark(); try context.save() }
            try repairLocalIDs(in: context)
            revision = BackupDirty.revision
            if let config = container.configurations.first, !config.isStoredInMemoryOnly {
                snapshot = try await Task.detached(priority: .utility) {
                    try DatabaseSnapshot.capture(store: config.url)
                }.value
            } else {
                snapshot = nil
            }
        } catch {
            if !alreadyLocked { LibraryIOGate.shared.release() }
            throw error
        }
        // In-memory fixtures have no disk to clone; retain their lease during encoding.
        if snapshot != nil, !alreadyLocked { LibraryIOGate.shared.release() }
        defer {
            if snapshot == nil, !alreadyLocked { LibraryIOGate.shared.release() }
            if let snapshotDir = snapshot?.directory {
                Task.detached(priority: .utility) {
                    try? FileManager.default.removeItem(at: snapshotDir)
                }
            }
        }
        let schema = container.schema
        let capturedRevision = revision
        let result = try await Task.detached(priority: .utility) {
            let source: ModelContainer
            if let snapshot {
                source = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: snapshot.store)])
            } else { source = container }
            let bytes = try await BackupWriter(modelContainer: source).writeStreamingBackup(
                to: url, username: customization.username,
                avatarPNG: customization.avatarData,
                iconPNG: customization.iconData,
                bannerTitle: customization.bannerTitle, bannerSubtitle: customization.bannerSubtitle,
                bannerBackgroundPNG: customization.bannerBackgroundData,
                preferences: preferences,
                shouldCommit: { LibraryIOGate.shared.generation == capturedGeneration })
            return Result(bytes: bytes, revision: capturedRevision)
        }.value
        guard canCapture(), LibraryIOGate.shared.generation == capturedGeneration else {
            throw CancellationError()
        }
        return result
    }

    private static func repairLocalIDs(in context: ModelContext) throws {
        var fetch = FetchDescriptor<Game>()
        fetch.propertiesToFetch = [\.localId]
        var seen = Set<UUID>()
        var changed = false
        for game in try context.fetch(fetch) {
            if let id = game.localId, seen.insert(id).inserted { continue }
            let id = UUID()
            game.localId = id
            seen.insert(id)
            changed = true
        }
        if changed { BackupDirty.mark(); try context.save() }
    }
}
