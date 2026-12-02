import Foundation
import SwiftData

/// Computes and reclaims disk waste across abandoned backup temp files,
/// unreferenced `MediaStore` files, and orphaned CoreData `_EXTERNAL_DATA`.
enum StorageMaintenance {
    struct Audit: Sendable, Equatable {
        let abandonedTempBytes: Int64
        let unreferencedMediaBytes: Int64
        let externalDataOrphanBytes: Int64
        var totalReclaimableBytes: Int64 {
            abandonedTempBytes + unreferencedMediaBytes + externalDataOrphanBytes
        }
    }

    private enum CleanupError: Error { case backupInProgress }

    static func audit(container: ModelContainer, backupDir: URL) async -> Audit {
        await Task.detached(priority: .utility) {
            let storeURL = container.configurations.first?.url
            let references = try? Self.references(in: ModelContext(container), backupDir: backupDir)
            return Audit(
                abandonedTempBytes: abandonedTempSize(in: backupDir),
                unreferencedMediaBytes: references.flatMap { $0.sharedMedia }.map(unreferencedMediaSize(keeping:)) ?? 0,
                externalDataOrphanBytes: references?.hasLegacyBlobs == false ? externalDataSize(for: storeURL) : 0
            )
        }.value
    }

    @discardableResult
    static func cleanup(container: ModelContainer, backupDir: URL) async throws -> Int64 {
        await LibraryIOGate.shared.acquire()
        defer { LibraryIOGate.shared.release() }
        guard !LibraryIOGate.shared.hasBackupReaders else { throw CleanupError.backupInProgress }
        return try await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let references = try Self.references(in: context, backupDir: backupDir)
            let beforeTemp = abandonedTempSize(in: backupDir)
            AutoBackup.sweepAbandonedTempArtifacts(in: backupDir, minAge: 60)
            var freed = max(0, beforeTemp - abandonedTempSize(in: backupDir))

            if let hashes = references.sharedMedia {
                freed += MediaStore.gc(keeping: hashes, graceSeconds: 60).freedBytes
            }
            if !references.hasLegacyBlobs, let storeURL = container.configurations.first?.url {
                freed += purgeExternalDataDirectory(for: storeURL)
            }
            return freed
        }.value
    }

    private static func references(in context: ModelContext, backupDir: URL) throws
        -> (sharedMedia: Set<String>?, hasLegacyBlobs: Bool) {
        var hashes = try LocalSnapshotBackup.referencedMediaHashes(in: backupDir)
        var hasLegacyBlobs = false
        for game in try context.fetch(FetchDescriptor<Game>()) {
            for kind in ArtworkKind.allCases {
                if let hash = game.artworkHash(kind) { hashes.insert(hash) }
            }
            if !hasLegacyBlobs {
                hasLegacyBlobs = game.coverData != nil || game.squareData != nil || game.landscapeData != nil
                    || game.heroData != nil || game.logoData != nil
            }
        }
        for copy in try context.fetch(FetchDescriptor<PhysicalCopy>()) {
            hashes.formUnion(copy.imageHashes)
            if !hasLegacyBlobs { hasLegacyBlobs = !copy.images.isEmpty }
        }
        // Startup recovery preserves previous databases. They share this media store
        // and may still reference files absent from the current database.
        return (try hasRecoveredWorkspaces() ? nil : hashes, hasLegacyBlobs)
    }

    private static func hasRecoveredWorkspaces() throws -> Bool {
        do {
            let workspaces = try FileManager.default.contentsOfDirectory(at: StoreLocation.recoveredLibrariesDirectory,
                                                                        includingPropertiesForKeys: nil)
            return workspaces.contains { UUID(uuidString: $0.lastPathComponent) != nil }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return false
        }
    }

    private static func abandonedTempSize(in backupDir: URL) -> Int64 {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-60)
        var total: Int64 = 0
        if let items = try? fm.contentsOfDirectory(
            at: backupDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        ) {
            for url in items {
                let name = url.lastPathComponent
                guard name.hasPrefix(".autobackup-tmp-") || name.hasPrefix(".pre-tmp-") else { continue }
                let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
                guard (vals?.contentModificationDate ?? .distantPast) < cutoff else { continue }
                total += Int64(vals?.totalFileAllocatedSize ?? vals?.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    private static func unreferencedMediaSize(keeping activeHashes: Set<String>) -> Int64 {
        let fm = FileManager.default
        let root = MediaStore.rootDirectory
        guard fm.fileExists(atPath: root.path),
              let enumerator = fm.enumerator(
                  at: root,
                  includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
                  options: [.skipsHiddenFiles]
              ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]),
                  vals.isRegularFile == true else { continue }
            let hash = url.deletingPathExtension().lastPathComponent
            if MediaStore.isValidHash(hash) && !activeHashes.contains(hash) {
                total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    private static func externalDataDirectory(for storeURL: URL?) -> URL? {
        guard let storeURL else { return nil }
        return DatabaseSnapshot.supportDirectory(for: storeURL).appendingPathComponent("_EXTERNAL_DATA", isDirectory: true)
    }

    private static func externalDataSize(for storeURL: URL?) -> Int64 {
        guard let dir = externalDataDirectory(for: storeURL),
              FileManager.default.fileExists(atPath: dir.path),
              let enumerator = FileManager.default.enumerator(
                  at: dir,
                  includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
              ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]),
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
        }
        return total
    }

    private static func purgeExternalDataDirectory(for storeURL: URL) -> Int64 {
        guard let dir = externalDataDirectory(for: storeURL),
              FileManager.default.fileExists(atPath: dir.path) else { return 0 }
        var freed: Int64 = 0
        if let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        ) {
            for item in items {
                guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]),
                      values.isRegularFile == true else { continue }
                do {
                    try FileManager.default.removeItem(at: item)
                    freed += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                } catch { continue }
            }
        }
        return freed
    }
}
