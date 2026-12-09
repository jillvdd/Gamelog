import Foundation
import SwiftData
import UniformTypeIdentifiers

extension UTType {
    static let gamelogBackup = UTType(exportedAs: "com.abcleg.gamelog.backup")
}

/// `.gamelogbackup` v2 归档格式：
/// - `manifest.json`（DEFLATE）：摘要与版本元数据，支持 O(1) 预览而不解压整库。
/// - `library.json`（DEFLATE）：结构化游戏库、分组、账号状态与偏好设置（不含 Base64 图片）。
/// - `media/<sha256>.<ext>`（STORE）：SHA-256 去重的无损原图，导入时跳过已存在于 `MediaStore` 的文件。
enum BackupArchiveV2 {
    static let formatVersion = 2

    struct Manifest: Codable, Sendable {
        let formatVersion: Int
        let appVersion: String
        let exportedAt: Date
        let gameCount: Int
        let groupCount: Int
        let accountCount: Int
        let recordCount: Int
        let mediaCount: Int
        let totalMediaBytes: Int64
        let username: String?
        let bannerTitle: String?
        let bannerSubtitle: String?
    }

    struct ArchivePreview: Sendable {
        let manifest: Manifest
        let fileSize: Int64
    }

    struct CustomizationV2DTO: Codable, Sendable {
        var username: String?
        var bannerTitle: String?
        var bannerSubtitle: String?
        var avatarHash: String?
        var iconHash: String?
        var bannerBackgroundHash: String?
    }

    struct LibraryPayloadV2: Codable {
        let version: Int
        let exportedAt: Date
        var groups: [GroupDTO]
        let accounts: [LinkedAccountDTO]?
        var games: [GameDTO]
        let records: [ExternalRecordDTO]?
        let customization: CustomizationV2DTO
        let preferences: BackupPreferences?
        var history: TransferHistory? = nil
        var legacySourceDigest: String? = nil
    }

    struct StagedImport {
        let payload: LibraryPayloadV2
        let mediaMap: [String: URL]
        let reusedMediaCount: Int
    }

    private enum MediaSource {
        case file(URL)
        case memory(Data)
    }

    static func isV2Archive(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return false }
        return header[0] == 0x50 && header[1] == 0x4B && header[2] == 0x03 && header[3] == 0x04
    }

    static func inspect(at url: URL) throws -> ArchivePreview {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let reader = try ZipArchiveReader(url: url)
        let manifestData = try reader.readEntry(named: "manifest.json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        guard manifest.formatVersion == formatVersion, manifest.gameCount >= 0, manifest.groupCount >= 0,
              manifest.accountCount >= 0, manifest.recordCount >= 0,
              manifest.mediaCount >= 0, manifest.totalMediaBytes >= 0 else {
            throw BackupValidation.fail("manifest.formatVersion")
        }
        return ArchivePreview(manifest: manifest, fileSize: fileSize)
    }

    @MainActor
    static func export(to url: URL, context: ModelContext, atomic: Bool = true,
                       alreadyLocked: Bool = false,
                       recordTransferCheckpoint: Bool = true,
                       canCapture: @MainActor () -> Bool = { true }) async throws -> BackupService.Result {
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
            if recordTransferCheckpoint {
                if context.hasChanges { BackupDirty.mark(); try context.save() }
                try BackupService.repairLocalIDs(in: context)
            } else if context.hasChanges {
                throw BackupValidation.fail("save pending library edits before preview")
            }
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
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let pending = url.deletingLastPathComponent().appendingPathComponent(".transfer-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: pending) }
        let (bytes, history) = try await Task.detached(priority: .utility) {
            let source: ModelContainer
            if let snapshot {
                source = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: snapshot.store)])
            } else {
                source = container
            }
            var history: TransferHistory?
            let size = try writeArchive(
                to: pending, atomic: false, modelContainer: source,
                appVersion: appVersion,
                username: customization.username,
                avatarData: customization.avatarData,
                iconData: customization.iconData,
                bannerTitle: customization.bannerTitle,
                bannerSubtitle: customization.bannerSubtitle,
                bannerBackgroundData: customization.bannerBackgroundData,
                preferences: preferences,
                recordTransferCheckpoint: recordTransferCheckpoint,
                onHistory: { history = $0 },
                shouldCommit: { LibraryIOGate.shared.generation == capturedGeneration }
            )
            return (size, history)
        }.value

        if snapshot != nil, !alreadyLocked { await LibraryIOGate.shared.acquire() }
        defer { if snapshot != nil, !alreadyLocked { LibraryIOGate.shared.release() } }
        guard canCapture(), LibraryIOGate.shared.generation == capturedGeneration else {
            throw CancellationError()
        }
        if recordTransferCheckpoint, let history {
            let writeContext = ModelContext(container)
            let stored = try TransferHistory.load(in: writeContext) ?? TransferHistory()
            let joined = stored.joined(with: history)
            if joined.checkpoints != stored.checkpoints {
                try TransferHistory.replace(joined, in: writeContext)
                try writeContext.save()
            }
        }
        try AtomicFile.commit(pending, to: url)
        return BackupService.Result(bytes: bytes, revision: capturedRevision)
    }

    static func stageAndValidate(from url: URL, stagingDir: URL, allowEmpty: Bool = false) throws -> StagedImport {
        let reader = try ZipArchiveReader(url: url)
        let manifestData = try reader.readEntry(named: "manifest.json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        guard manifest.formatVersion == formatVersion else {
            throw BackupValidation.fail("manifest.formatVersion")
        }

        let libraryData = try reader.readEntry(named: "library.json")
        var payload = try JSONDecoder().decode(LibraryPayloadV2.self, from: libraryData)
        payload.legacySourceDigest = MediaStore.sha256Hex(libraryData)
        guard payload.version == formatVersion, payload.exportedAt == manifest.exportedAt,
              payload.games.count == manifest.gameCount, payload.groups.count == manifest.groupCount,
              (payload.accounts?.count ?? 0) == manifest.accountCount,
              (payload.records?.count ?? 0) == manifest.recordCount else {
            throw BackupValidation.fail("backup summary does not match library")
        }
        guard allowEmpty || BackupValidation.hasContent(games: payload.games.count, groups: payload.groups,
                                          accounts: payload.accounts, records: payload.records) else {
            throw ImportError.emptyBackup
        }

        var requiredHashes = Set<String>()
        func collect(_ hash: String?) {
            if let hash, !hash.isEmpty { requiredHashes.insert(hash) }
        }
        collect(payload.customization.avatarHash)
        collect(payload.customization.iconHash)
        collect(payload.customization.bannerBackgroundHash)

        for game in payload.games {
            try BackupValidation.game(game)
            collect(game.coverHash)
            collect(game.squareHash)
            collect(game.landscapeHash)
            collect(game.heroHash)
            collect(game.logoHash)
            for copy in game.copies ?? [] {
                for h in copy.imageHashes ?? [] { collect(h) }
            }
        }

        var entryByHash: [String: String] = [:]
        for entry in reader.entryNames where entry.hasPrefix("media/") {
            let fileName = String(entry.dropFirst("media/".count))
            let hash = (fileName as NSString).deletingPathExtension
            guard MediaStore.isValidHash(hash), !fileName.contains("/"), entryByHash[hash] == nil else {
                throw BackupValidation.fail("invalid or duplicate media entry")
            }
            entryByHash[hash] = entry
        }

        // Older writers could include extra images beyond the six-photo limit.
        guard requiredHashes.isSubset(of: entryByHash.keys), manifest.mediaCount == entryByHash.count else {
            throw BackupValidation.fail("backup media list does not match library")
        }

        var mediaMap: [String: URL] = [:]
        var reusedCount = 0
        for hash in requiredHashes {
            if let existing = MediaStore.url(for: hash),
               (try? MediaStore.matchesHash(at: existing, hash: hash)) == true {
                mediaMap[hash] = existing
                reusedCount += 1
                continue
            }
            guard let entryName = entryByHash[hash] else {
                throw BackupValidation.fail("missing media \(hash)")
            }
            mediaMap[hash] = try autoreleasepool {
                let data = try reader.readEntry(named: entryName)
                guard MediaStore.sha256Hex(data) == hash else {
                    throw BackupValidation.fail("sha256 mismatch for \(hash)")
                }
                let ext = MediaStore.imageExtension(for: data)
                let stagedURL = stagingDir.appendingPathComponent("\(hash).\(ext)")
                try data.write(to: stagedURL, options: .atomic)
                return stagedURL
            }
        }

        return StagedImport(payload: payload, mediaMap: mediaMap, reusedMediaCount: reusedCount)
    }

    @discardableResult
    static func commitStagedMedia(_ mediaMap: [String: URL]) throws -> Int {
        var imported = 0
        for (hash, stagedURL) in mediaMap {
            if MediaStore.url(for: hash) == stagedURL { continue }
            try autoreleasepool {
                let data = try Data(contentsOf: stagedURL)
                try MediaStore.installArchiveMedia(data, expectedHash: hash)
            }
            imported += 1
        }
        return imported
    }

    static func toBackupDTO(payload: LibraryPayloadV2, mediaMap: [String: URL]) throws -> (BackupDTO, BackupCustomization) {
        func base64(for hash: String?) throws -> String? {
            guard let hash else { return nil }
            if let url = mediaMap[hash] ?? MediaStore.url(for: hash) {
                return try Data(contentsOf: url).base64EncodedString()
            }
            return nil
        }

        let avatarB64 = try base64(for: payload.customization.avatarHash)
        let iconB64 = try base64(for: payload.customization.iconHash)
        let bannerB64 = try base64(for: payload.customization.bannerBackgroundHash)

        let customization = BackupCustomization(
            username: payload.customization.username,
            avatarBase64: avatarB64,
            iconBase64: iconB64,
            bannerTitle: payload.customization.bannerTitle,
            bannerSubtitle: payload.customization.bannerSubtitle,
            bannerBackgroundBase64: bannerB64
        )
        var payload = payload
        try TransferIdentity.normalizeLegacy(&payload)
        let dto = BackupDTO(
            history: payload.history,
            version: 1,
            exportedAt: payload.exportedAt,
            groups: payload.groups,
            accounts: payload.accounts,
            games: payload.games,
            records: payload.records,
            username: customization.username,
            avatarBase64: avatarB64,
            iconBase64: iconB64,
            bannerTitle: customization.bannerTitle,
            bannerSubtitle: customization.bannerSubtitle,
            bannerBackgroundBase64: bannerB64,
            preferences: payload.preferences
        )
        return (dto, customization)
    }

    // MARK: - 内部写入

    static func writeArchive(to url: URL, atomic: Bool, modelContainer: ModelContainer,
                                     appVersion: String,
                                     username: String?, avatarData: Data?, iconData: Data?,
                                     bannerTitle: String?, bannerSubtitle: String?, bannerBackgroundData: Data?,
                                     preferences: BackupPreferences?,
                                     recordTransferCheckpoint: Bool = false,
                                     onHistory: (TransferHistory?) -> Void = { _ in },
                                     shouldCommit: () -> Bool) throws -> Int {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        try TransferIdentity.assignStoreIDs(in: context)
        var mediaQueue: [(entryName: String, source: MediaSource)] = []
        var queuedHashes = Set<String>()
        var totalMediaBytes: Int64 = 0

        func registerMemory(_ data: Data?) -> String? {
            guard let data, !data.isEmpty else { return nil }
            let hash = MediaStore.sha256Hex(data)
            let ext = MediaStore.imageExtension(for: data)
            if queuedHashes.insert(hash).inserted {
                totalMediaBytes += Int64(data.count)
                mediaQueue.append(("media/\(hash).\(ext)", .memory(data)))
            }
            return hash
        }

        func registerStored(hash: String?, legacyData: Data?) throws -> String? {
            guard let hash, !hash.isEmpty else { return registerMemory(legacyData) }
            if queuedHashes.contains(hash) { return hash }
            if let fileURL = MediaStore.url(for: hash),
               (try? MediaStore.matchesHash(at: fileURL, hash: hash)) == true {
                queuedHashes.insert(hash)
                totalMediaBytes += MediaStore.size(for: hash)
                mediaQueue.append(("media/\(hash).\(fileURL.pathExtension)", .file(fileURL)))
                return hash
            }
            if let legacyData, MediaStore.sha256Hex(legacyData) == hash {
                return registerMemory(legacyData)
            }
            throw BackupValidation.fail("missing or damaged media \(hash)")
        }

        let customizationDTO = CustomizationV2DTO(
            username: username,
            bannerTitle: bannerTitle,
            bannerSubtitle: bannerSubtitle,
            avatarHash: registerMemory(avatarData),
            iconHash: registerMemory(iconData),
            bannerBackgroundHash: registerMemory(bannerBackgroundData)
        )

        let groups = try context.fetch(FetchDescriptor<GameGroup>(sortBy: [SortDescriptor(\GameGroup.createdAt)]))
        let groupDTOs = groups.map { GroupDTO(localId: $0.localId, name: $0.name, review: $0.review, createdAt: $0.createdAt) }

        let accounts = try context.fetch(FetchDescriptor<LinkedAccount>(sortBy: [SortDescriptor(\.linkedAt)]))
        let accountDTOs = accounts.map(LinkedAccountDTO.init)
        let records = try context.fetch(FetchDescriptor<ExternalGameRecord>(sortBy: [SortDescriptor(\.firstSeenAt)]))
        let recordDTOs = records.map(ExternalRecordDTO.init)

        let games = try context.fetch(FetchDescriptor<Game>(sortBy: [SortDescriptor(\.createdAt)]))
        var gameDTOs: [GameDTO] = []
        gameDTOs.reserveCapacity(games.count)

        for game in games {
            let copyDTOs: [CopyDTO] = try game.copies.map { copy in
                var hashes: [String] = []
                if !copy.imageHashes.isEmpty {
                    for h in copy.imageHashes {
                        if let resolved = try registerStored(hash: h, legacyData: nil) {
                            hashes.append(resolved)
                        }
                    }
                } else {
                    for blob in copy.images {
                        if let resolved = registerMemory(blob) {
                            hashes.append(resolved)
                        }
                    }
                }
                var seenCopy = Set<String>()
                let deduped = hashes.filter { seenCopy.insert($0).inserted }
                return CopyDTO(
                    localId: copy.localId,
                    version: copy.version,
                    count: copy.count,
                    images: [],
                    mediaRaw: copy.mediaRaw,
                    regionalRaw: copy.regionalRaw,
                    conditionRaw: copy.conditionRaw,
                    acquisitionRaw: copy.acquisitionRaw,
                    platform: copy.platform.isEmpty ? nil : copy.platform,
                    priceZh: copy.priceZh,
                    priceJa: copy.priceJa,
                    priceEn: copy.priceEn,
                    estValueZh: copy.estValueZh,
                    estValueJa: copy.estValueJa,
                    estValueEn: copy.estValueEn,
                    purchaseDate: copy.purchaseDate,
                    notes: copy.notes.isEmpty ? nil : copy.notes,
                    createdAt: copy.createdAt,
                    imageHashes: deduped
                )
            }

            let completionsDTO = game.sortedCompletions.map { CompletionDTO(from: $0) }
            gameDTOs.append(GameDTO(
                name: game.name,
                nameZh: game.nameZh,
                nameJa: game.nameJa,
                aliases: game.aliases,
                platform: game.platform,
                releaseDate: game.releaseDate,
                developer: game.developer,
                publisher: game.publisher,
                genre: game.genre,
                coverBase64: nil,
                squareBase64: nil,
                landscapeBase64: nil,
                heroBase64: nil,
                logoBase64: nil,
                logoSizeRaw: game.logoSize,
                logoVerticalRaw: game.logoVertical,
                logoHorizontalRaw: game.logoHorizontal,
                reviewTitle: game.reviewTitle,
                reviewBody: game.reviewBody,
                groupLocalIds: game.groups.compactMap(\.localId).sorted { $0.uuidString < $1.uuidString },
                groupNames: game.groups.map(\.name).sorted(),
                completions: completionsDTO,
                copies: copyDTOs,
                status: game.status,
                isFavorite: game.isFavorite,
                createdAt: game.createdAt,
                updatedAt: game.updatedAt,
                localId: game.localId,
                isAutoCreated: game.isAutoCreated,
                versionTypeRaw: game.versionTypeRaw,
                coverHash: try registerStored(hash: game.coverHash, legacyData: game.coverData),
                squareHash: try registerStored(hash: game.squareHash, legacyData: game.squareData),
                landscapeHash: try registerStored(hash: game.landscapeHash, legacyData: game.landscapeData),
                heroHash: try registerStored(hash: game.heroHash, legacyData: game.heroData),
                logoHash: try registerStored(hash: game.logoHash, legacyData: game.logoData)
            ))
        }

        let now = Date()
        let manifest = Manifest(
            formatVersion: formatVersion,
            appVersion: appVersion,
            exportedAt: now,
            gameCount: gameDTOs.count,
            groupCount: groupDTOs.count,
            accountCount: accountDTOs.count,
            recordCount: recordDTOs.count,
            mediaCount: mediaQueue.count,
            totalMediaBytes: totalMediaBytes,
            username: username,
            bannerTitle: bannerTitle,
            bannerSubtitle: bannerSubtitle
        )
        var payload = LibraryPayloadV2(
            version: formatVersion,
            exportedAt: now,
            groups: groupDTOs,
            accounts: accountDTOs,
            games: gameDTOs,
            records: recordDTOs,
            customization: customizationDTO,
            preferences: preferences,
            history: try TransferHistory.load(in: context)
        )
        if recordTransferCheckpoint {
            var history = payload.history ?? TransferHistory()
            history.record(try TransferMerge.fieldDigests(payload))
            payload.history = history
        }
        onHistory(payload.history)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let manifestData = try encoder.encode(manifest)
        let libraryData = try encoder.encode(payload)

        guard shouldCommit() else { throw CancellationError() }

        let targetURL: URL
        let tempURL: URL?
        if atomic {
            let tmp = url.deletingLastPathComponent()
                .appendingPathComponent(".export-v2-\(UUID().uuidString).tmp")
            targetURL = tmp
            tempURL = tmp
        } else {
            targetURL = url
            tempURL = nil
        }

        do {
            let writer = try ZipArchiveWriter(url: targetURL)
            try writer.addData(manifestData, name: "manifest.json", compress: true)
            try writer.addData(libraryData, name: "library.json", compress: true)
            for item in mediaQueue {
                switch item.source {
                case .file(let fileURL):
                    try writer.addFile(at: fileURL, name: item.entryName)
                case .memory(let data):
                    try writer.addData(data, name: item.entryName, compress: false)
                }
            }
            try writer.finish()

            guard shouldCommit() else {
                if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
                throw CancellationError()
            }
            if let tempURL {
                try AtomicFile.commit(tempURL, to: url)
            }
        } catch {
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
            throw error
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.size] as? NSNumber)?.intValue ?? 0
    }

}

extension TransferIdentity {
    static func normalizeLegacy(_ payload: inout BackupArchiveV2.LibraryPayloadV2) throws {
        let scope: String
        if let digest = payload.legacySourceDigest {
            scope = digest
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            scope = try MediaStore.sha256Hex(encoder.encode(payload))
        }
        var identities = Self(scope: scope)
        var byName: [String: UUID] = [:]
        for index in payload.groups.indices {
            let name = payload.groups[index].name.trimmingCharacters(in: .whitespaces)
            let id = payload.groups[index].localId ?? identities.group(named: name)
            payload.groups[index].localId = id
            byName[name] = id
        }
        for i in payload.games.indices {
            try identities.normalize(&payload.games[i])
            if payload.games[i].groupLocalIds == nil {
                payload.games[i].groupLocalIds = payload.games[i].groupNames.compactMap {
                    byName[$0.trimmingCharacters(in: .whitespaces)]
                }.sorted { $0.uuidString < $1.uuidString }
            }
        }
        payload.legacySourceDigest = nil
        if payload.history == nil {
            payload.history = try TransferHistory.legacyRoot(TransferMerge.fieldDigests(payload))
        }
    }
}
