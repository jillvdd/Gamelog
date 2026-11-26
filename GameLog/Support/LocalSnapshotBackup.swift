import Foundation
import SwiftData

/// Fast local SQLite snapshot backups sharing immutable `MediaStore` files.
/// Writes metadata snapshots in ~15–40 ms instead of re-encoding 1.3 GB JSON on every edit.
enum LocalSnapshotBackup {
    struct Manifest: Codable, Sendable {
        let formatVersion: Int
        let createdAt: Date
        let gameCount: Int
        let accountCount: Int
        let hasAccountsKey: Bool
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

    static func latestRollingContents(in backupDir: URL) -> BackupFileContents? {
        let manifestURL = rollingSnapshotURL(in: backupDir).appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return nil
        }
        return BackupFileContents(
            gameCount: manifest.gameCount,
            accountCount: manifest.accountCount,
            hasAccountsKey: manifest.hasAccountsKey
        )
    }

    static func referencedMediaHashes(in backupDir: URL) -> Set<String> {
        let root = snapshotsRoot(in: backupDir)
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
            return []
        }
        var result = Set<String>()
        let decoder = JSONDecoder()
        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(Manifest.self, from: data) else { continue }
            result.formUnion(manifest.mediaHashes)
            if let h = manifest.avatarHash { result.insert(h) }
            if let h = manifest.iconHash { result.insert(h) }
            if let h = manifest.bannerBackgroundHash { result.insert(h) }
        }
        return result
    }

    @MainActor
    static func writeSnapshot(to targetDir: URL, container: ModelContainer, context: ModelContext) async throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)

        let rawCustom = UserCustomization.rawCustomizationSnapshot()
        let prefs = UserCustomization.capturePreferences()
        let games = try context.fetch(FetchDescriptor<Game>())
        let accountsCount = try context.fetchCount(FetchDescriptor<LinkedAccount>())
        var mediaHashes = Set<String>()
        for g in games {
            for kind in ArtworkKind.allCases {
                if let h = g.artworkHash(kind) { mediaHashes.insert(h) }
            }
            for c in g.copies { mediaHashes.formUnion(c.imageHashes) }
        }
        let avatarHash = try rawCustom.avatarData.map { try MediaStore.put($0) }
        let iconHash = try rawCustom.iconData.map { try MediaStore.put($0) }
        let bannerHash = try rawCustom.bannerBackgroundData.map { try MediaStore.put($0) }

        let manifest = Manifest(
            formatVersion: 2,
            createdAt: .now,
            gameCount: games.count,
            accountCount: accountsCount,
            hasAccountsKey: true,
            mediaHashes: Array(mediaHashes).sorted(),
            username: rawCustom.username,
            avatarHash: avatarHash,
            iconHash: iconHash,
            bannerTitle: rawCustom.bannerTitle,
            bannerSubtitle: rawCustom.bannerSubtitle,
            bannerBackgroundHash: bannerHash,
            preferences: prefs
        )

        guard let storeURL = container.configurations.first?.url,
              !container.configurations.first!.isStoredInMemoryOnly else {
            return 0
        }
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

        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: snap.directory, to: targetDir)
        let storeBytes = (try? targetDir.appendingPathComponent(storeURL.lastPathComponent)
            .resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return storeBytes
    }
}
