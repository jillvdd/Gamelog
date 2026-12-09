import Darwin
import Foundation
import SwiftData

/// Fast local SQLite snapshot backups sharing immutable `MediaStore` files.
/// Copies the committed SQLite store and records the shared media it needs.
enum LocalSnapshotBackup {
    struct Manifest: Codable, Sendable {
        let formatVersion: Int
        let createdAt: Date
        let gameCount: Int
        let accountCount: Int
        let hasAccountsKey: Bool
        var groupCount: Int? = nil
        var recordCount: Int? = nil
        var storeFilename: String? = nil
        let mediaHashes: [String]
        let username: String?
        let avatarHash: String?
        let iconHash: String?
        let bannerTitle: String?
        let bannerSubtitle: String?
        let bannerBackgroundHash: String?
        let preferences: BackupPreferences?
    }

    static func snapshotsRoot(in backupDir: URL) -> URL {
        backupDir.appendingPathComponent("Snapshots", isDirectory: true)
    }

    static func rollingSnapshotURL(in backupDir: URL) -> URL {
        snapshotsRoot(in: backupDir).appendingPathComponent("rolling", isDirectory: true)
    }

    struct Rolling: Sendable {
        let store: URL
        let manifest: Manifest

        var contents: BackupFileContents {
            BackupFileContents(gameCount: manifest.gameCount, accountCount: manifest.accountCount,
                               hasAccountsKey: manifest.hasAccountsKey, groupCount: manifest.groupCount ?? 0,
                               recordCount: manifest.recordCount ?? 0)
        }
    }

    static func rolling(in backupDir: URL) throws -> Rolling {
        let directory = rollingSnapshotURL(in: backupDir)
        let manifest = try readManifest(in: directory)
        let stores = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        let candidates = try stores.filter { url in
            let matches = manifest.storeFilename.map { $0 == url.lastPathComponent } ?? (url.pathExtension == "store")
            guard matches else { return false }
            return try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
        guard candidates.count == 1 else { throw ImportError.backupUnreadable }
        return Rolling(store: candidates[0], manifest: manifest)
    }

    static func rollingDate(in backupDir: URL) throws -> Date? {
        let directory = rollingSnapshotURL(in: backupDir)
        do {
            _ = try directory.resourceValues(forKeys: [.isDirectoryKey])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        let point = try rolling(in: backupDir)
        return point.contents.hasContent ? point.manifest.createdAt : nil
    }

    private static func readManifest(in directory: URL) throws -> Manifest {
        let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.formatVersion == 2,
              manifest.gameCount >= 0, manifest.accountCount >= 0,
              (manifest.groupCount ?? 0) >= 0, (manifest.recordCount ?? 0) >= 0 else {
            throw ImportError.backupUnreadable
        }
        return manifest
    }

    static func referencedMediaHashes(in backupDir: URL) throws -> Set<String> {
        let root = snapshotsRoot(in: backupDir)
        let directories: [URL]
        do {
            directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                       options: [.skipsHiddenFiles])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        var result = Set<String>()
        for directory in directories where try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            let manifest = try readManifest(in: directory)
            result.formUnion(manifest.mediaHashes)
            result.formUnion([manifest.avatarHash, manifest.iconHash, manifest.bannerBackgroundHash].compactMap { $0 })
        }
        return result
    }

    @MainActor
    static func writeSnapshot(to targetDir: URL, container: ModelContainer, context: ModelContext,
                              canCapture: @MainActor () -> Bool = { true }) async throws -> Int {
        await LibraryIOGate.shared.acquire()
        defer { LibraryIOGate.shared.release() }
        guard canCapture() else { throw CancellationError() }
        guard let config = container.configurations.first, !config.isStoredInMemoryOnly else { return 0 }
        let storeURL = config.url
        if context.hasChanges { BackupDirty.mark(); try context.save() }
        let games = try context.fetch(FetchDescriptor<Game>())
        let contents = BackupFileContents(
            gameCount: games.count,
            accountCount: try context.fetchCount(FetchDescriptor<LinkedAccount>()),
            hasAccountsKey: true,
            groupCount: try context.fetchCount(FetchDescriptor<GameGroup>()),
            recordCount: try context.fetchCount(FetchDescriptor<ExternalGameRecord>())
        )
        // The iOS background capture also reaches this path without the regular backup's empty-library guard.
        guard contents.hasContent else { return 0 }

        let fm = FileManager.default
        try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)

        let rawCustom = UserCustomization.rawCustomizationSnapshot()
        let prefs = UserCustomization.capturePreferences()
        var mediaHashes = Set<String>()
        for g in games {
            for kind in ArtworkKind.allCases {
                if let h = g.artworkHash(kind) { mediaHashes.insert(h) }
            }
        }
        for copy in try context.fetch(FetchDescriptor<PhysicalCopy>()) { mediaHashes.formUnion(copy.imageHashes) }
        let avatarHash = try rawCustom.avatarData.map { try MediaStore.put($0) }
        let iconHash = try rawCustom.iconData.map { try MediaStore.put($0) }
        let bannerHash = try rawCustom.bannerBackgroundData.map { try MediaStore.put($0) }

        let manifest = Manifest(
            formatVersion: 2,
            createdAt: .now,
            gameCount: contents.gameCount,
            accountCount: contents.accountCount,
            hasAccountsKey: contents.hasAccountsKey,
            groupCount: contents.groupCount,
            recordCount: contents.recordCount,
            storeFilename: storeURL.lastPathComponent,
            mediaHashes: Array(mediaHashes).sorted(),
            username: rawCustom.username,
            avatarHash: avatarHash,
            iconHash: iconHash,
            bannerTitle: rawCustom.bannerTitle,
            bannerSubtitle: rawCustom.bannerSubtitle,
            bannerBackgroundHash: bannerHash,
            preferences: prefs
        )

        let tempDir = targetDir.deletingLastPathComponent()
            .appendingPathComponent(".snap-tmp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let snap = try await Task.detached(priority: .utility) {
            let captured = try DatabaseSnapshot.capture(store: storeURL, in: tempDir)
            let manifestData = try JSONEncoder().encode(manifest)
            try AtomicFile.write(manifestData, to: captured.directory.appendingPathComponent("manifest.json"))
            return captured
        }.value

        let storeBytes = try snap.store.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard storeBytes > 0 else { throw ImportError.backupUnreadable }
        guard canCapture() else { throw CancellationError() }
        if fm.fileExists(atPath: targetDir.path) {
            guard renameatx_np(AT_FDCWD, snap.directory.path, AT_FDCWD, targetDir.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try fm.moveItem(at: snap.directory, to: targetDir)
        }
        return storeBytes
    }
}
