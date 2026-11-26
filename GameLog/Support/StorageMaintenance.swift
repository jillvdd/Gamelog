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

    static func audit(container: ModelContainer, backupDir: URL) async -> Audit {
        let context = ModelContext(container)
        let activeHashes = collectActiveHashes(in: context, backupDir: backupDir)
        let hasLegacyBlobs = storeHasLegacyBlobs(in: context)
        let storeURL = container.configurations.first?.url

        return await Task.detached(priority: .utility) {
            let tempBytes = abandonedTempSize(in: backupDir)
            let mediaBytes = unreferencedMediaSize(keeping: activeHashes)
            let externalBytes = hasLegacyBlobs ? 0 : externalDataSize(for: storeURL)
            return Audit(
                abandonedTempBytes: tempBytes,
                unreferencedMediaBytes: mediaBytes,
                externalDataOrphanBytes: externalBytes
            )
        }.value
    }

    @discardableResult
    static func cleanup(container: ModelContainer, backupDir: URL) async -> Int64 {
        let context = ModelContext(container)
        let activeHashes = collectActiveHashes(in: context, backupDir: backupDir)
        let hasLegacyBlobs = storeHasLegacyBlobs(in: context)
        let storeURL = container.configurations.first?.url

        return await Task.detached(priority: .utility) {
            var freed: Int64 = 0
            let beforeTemp = abandonedTempSize(in: backupDir)
            AutoBackup.sweepAbandonedTempArtifacts(in: backupDir, minAge: 60)
            freed += max(0, beforeTemp - abandonedTempSize(in: backupDir))

            let gcResult = MediaStore.gc(keeping: activeHashes, graceSeconds: 60)
            freed += gcResult.freedBytes

            if !hasLegacyBlobs, let storeURL {
                freed += purgeExternalDataDirectory(for: storeURL)
            }
            return freed
        }.value
    }

    static func collectActiveHashes(in context: ModelContext, backupDir: URL) -> Set<String> {
        var hashes = Set<String>()
        if let games = try? context.fetch(FetchDescriptor<Game>()) {
            for game in games {
                for kind in ArtworkKind.allCases {
                    if let h = game.artworkHash(kind) { hashes.insert(h) }
                }
            }
        }
        if let copies = try? context.fetch(FetchDescriptor<PhysicalCopy>()) {
            for copy in copies {
                hashes.formUnion(copy.imageHashes)
            }
        }
        hashes.formUnion(LocalSnapshotBackup.referencedMediaHashes(in: backupDir))
        return hashes
    }

    private static func storeHasLegacyBlobs(in context: ModelContext) -> Bool {
        if let games = try? context.fetch(FetchDescriptor<Game>()) {
            for g in games {
                if g.coverData != nil || g.squareData != nil || g.landscapeData != nil
                    || g.heroData != nil || g.logoData != nil {
                    return true
                }
            }
        }
        if let copies = try? context.fetch(FetchDescriptor<PhysicalCopy>()) {
            if copies.contains(where: { !$0.images.isEmpty }) { return true }
        }
        return false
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
        let bytes = externalDataSize(for: storeURL)
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
        return bytes
    }
}
