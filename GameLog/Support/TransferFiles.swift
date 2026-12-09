import Foundation

/// Owns immutable input and temporary media for one preview, including file-provider inputs.
final class TransferFiles: @unchecked Sendable {
    let directory: URL
    var input: URL { directory.appendingPathComponent("incoming.backup") }
    var localArchive: URL { directory.appendingPathComponent("local.gamelogbackup") }

    init() throws {
        directory = AppTemporaryFiles.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func pin(_ url: URL, requestAccess: Bool) throws {
        let access = requestAccess && url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try DatabaseSnapshot.clone(url, to: input)
    }

    func readIncoming() throws -> BackupArchiveV2.StagedImport {
        let staging = directory.appendingPathComponent("incoming-media", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        if BackupArchiveV2.isV2Archive(at: input) {
            let incoming = try BackupArchiveV2.stageAndValidate(from: input, stagingDir: staging, allowEmpty: true)
            let payload = incoming.payload
            guard BackupValidation.hasContent(games: payload.games.count, groups: payload.groups,
                accounts: payload.accounts, records: payload.records) || payload.history?.checkpoints.isEmpty == false
            else { throw ImportError.emptyBackup }
            return incoming
        }
        let scan = try StreamingBackupReader.scan(url: input)
        guard scan.hasGamesKey else { throw ImportError.backupUnreadable }
        let header = try StreamingBackupReader.header(of: scan, url: input)
        try BackupValidation.customization(header.customization)
        let handle = try FileHandle(forReadingFrom: input)
        defer { try? handle.close() }
        let decoder = StreamingBackupReader.decoder()
        var media: [String: URL] = [:]
        func save(_ encoded: String?) throws -> String? {
            guard let encoded else { return nil }
            guard let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else {
                throw ImportError.backupUnreadable
            }
            let hash = MediaStore.sha256Hex(data)
            if media[hash] == nil {
                let file = staging.appendingPathComponent("\(hash).\(MediaStore.imageExtension(for: data))")
                try data.write(to: file)
                media[hash] = file
            }
            return hash
        }
        let custom = header.customization
        let appearance = try BackupArchiveV2.CustomizationV2DTO(username: custom.username,
            bannerTitle: custom.bannerTitle, bannerSubtitle: custom.bannerSubtitle,
            avatarHash: save(custom.avatarBase64), iconHash: save(custom.iconBase64),
            bannerBackgroundHash: save(custom.bannerBackgroundBase64))
        let games = try scan.gameRanges.map { range in
            try autoreleasepool { () throws -> GameDTO in
                try Task.checkCancellation()
                var g = try StreamingBackupReader.game(from: handle, decoder: decoder, range: range)
                try BackupValidation.game(g)
                g.coverHash = try save(g.coverBase64); g.coverBase64 = nil
                g.squareHash = try save(g.squareBase64); g.squareBase64 = nil
                g.landscapeHash = try save(g.landscapeBase64); g.landscapeBase64 = nil
                g.heroHash = try save(g.heroBase64); g.heroBase64 = nil
                g.logoHash = try save(g.logoBase64); g.logoBase64 = nil
                g.copies = try g.copies?.map { original in
                    var copy = original
                    copy.imageHashes = try copy.images.compactMap { try save($0) }
                    copy.images = []
                    return copy
                }
                return g
            }
        }
        guard BackupValidation.hasContent(games: games.count, groups: header.groups,
            accounts: header.accounts, records: header.records) || header.history?.checkpoints.isEmpty == false else { throw ImportError.emptyBackup }
        guard let range = scan.exportedAtRange else { throw ImportError.backupUnreadable }
        let date = try decoder.decode(Date.self, from: StreamingBackupReader.read(handle, range))
        let payload = BackupArchiveV2.LibraryPayloadV2(version: 2, exportedAt: date, groups: header.groups,
            accounts: header.accounts, games: games, records: header.records, customization: appearance,
            preferences: header.preferences, history: header.history, legacySourceDigest: scan.archiveDigest)
        return .init(payload: payload, mediaMap: media, reusedMediaCount: 0)
    }

    /// Write only selected media. The normal v2 importer revalidates the result before replacement.
    func archive(_ payload: BackupArchiveV2.LibraryPayloadV2, media: [String: URL]) throws -> URL {
        var hashes = Set([payload.customization.avatarHash, payload.customization.iconHash,
                          payload.customization.bannerBackgroundHash].compactMap { $0 })
        for game in payload.games {
            hashes.formUnion([game.coverHash, game.squareHash, game.landscapeHash, game.heroHash,
                              game.logoHash].compactMap { $0 })
            for copy in game.copies ?? [] { hashes.formUnion(copy.imageHashes ?? []) }
        }
        let url = directory.appendingPathComponent("\(UUID().uuidString).gamelogbackup")
        let writer = try ZipArchiveWriter(url: url)
        var size: Int64 = 0
        for hash in hashes.sorted() {
            try Task.checkCancellation()
            guard let file = media[hash], try MediaStore.matchesHash(at: file, hash: hash) else {
                throw BackupValidation.fail("missing or damaged transfer media \(hash)")
            }
            size += Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            try writer.addFile(at: file, name: "media/\(hash).\(file.pathExtension)")
        }
        let manifest = BackupArchiveV2.Manifest(formatVersion: 2, appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            exportedAt: payload.exportedAt, gameCount: payload.games.count, groupCount: payload.groups.count,
            accountCount: payload.accounts?.count ?? 0, recordCount: payload.records?.count ?? 0,
            mediaCount: hashes.count, totalMediaBytes: size, username: payload.customization.username,
            bannerTitle: payload.customization.bannerTitle, bannerSubtitle: payload.customization.bannerSubtitle)
        let encoder = JSONEncoder()
        try writer.addData(try encoder.encode(manifest), name: "manifest.json", compress: true)
        try writer.addData(try encoder.encode(payload), name: "library.json", compress: true)
        try writer.finish()
        return url
    }
}
