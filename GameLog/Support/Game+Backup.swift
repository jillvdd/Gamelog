import Foundation

private struct BackupMediaError: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
}

private func verifiedMedia(hash: String, field: String, legacyMatch: () -> Data?) throws -> Data {
    if let bytes = MediaStore.data(for: hash), MediaStore.sha256Hex(bytes) == hash {
        return bytes
    }
    if let bytes = legacyMatch() { return bytes }
    throw BackupMediaError(description: "Missing or damaged media for \(field) (SHA-256: \(hash)).")
}

private extension Game {
    func backupArtwork(_ kind: ArtworkKind, legacy: @autoclosure () -> Data?) throws -> String? {
        guard let hash = artworkHash(kind) else { return legacy()?.base64EncodedString() }
        let bytes = try verifiedMedia(hash: hash, field: "\(name) / \(kind.rawValue)") {
            guard let bytes = legacy(), MediaStore.sha256Hex(bytes) == hash else { return nil }
            return bytes
        }
        return bytes.base64EncodedString()
    }
}

// MARK: - Game↔DTO 单一映射（2026-08-29 深化）

/// Game / Completion / PhysicalCopy / LinkedAccount 与备份 DTO 之间的**唯一**字段映射。
/// 此前同一映射存在三份手抄：BackupManager.encode、BackupWriter.writeStreamingBackup、
/// decodeAndReplace——加新字段要改 5 处，漏一处自动备份静默丢字段。
/// 深化后两条导出路径与导入都经这里的构造器；DataSmokeTest 的
/// 「手动导出与自动备份输出一致」断言守住两条路径永不漂移。
extension GameDTO {
    /// 从模型构建 DTO（导出路径唯一入口）。
    init(from game: Game) throws {
        self.init(
            name: game.name,
            nameZh: game.nameZh,
            nameJa: game.nameJa,
            aliases: game.aliases,
            platform: game.platform,
            releaseDate: game.releaseDate,
            developer: game.developer,
            publisher: game.publisher,
            genre: game.genre,
            coverBase64: try game.backupArtwork(.poster, legacy: game.coverData),
            squareBase64: try game.backupArtwork(.square, legacy: game.squareData),
            landscapeBase64: try game.backupArtwork(.landscape, legacy: game.landscapeData),
            heroBase64: try game.backupArtwork(.hero, legacy: game.heroData),
            logoBase64: try game.backupArtwork(.logo, legacy: game.logoData),
            logoSizeRaw: game.logoSize,
            logoVerticalRaw: game.logoVertical,
            logoHorizontalRaw: game.logoHorizontal,
            reviewTitle: game.reviewTitle,
            reviewBody: game.reviewBody,
            groupLocalIds: game.groups.allSatisfy { $0.localId != nil }
                ? game.groups.compactMap(\.localId).sorted { $0.uuidString < $1.uuidString } : nil,
            groupNames: game.groups.map(\.name).sorted(),
            completions: game.sortedCompletions.map { CompletionDTO(from: $0) },
            copies: try game.copies.map { try CopyDTO(from: $0, gameName: game.name) },
            status: game.status,
            isFavorite: game.isFavorite,
            createdAt: game.createdAt,
            updatedAt: game.updatedAt,
            localId: game.localId,
            isAutoCreated: game.isAutoCreated,
            versionTypeRaw: game.versionTypeRaw
        )
    }
}

extension ExternalRecordDTO {
    /// 从模型构建 DTO（导出路径唯一入口，与 `GameDTO(from:)` 同一条防漂移纪律）。
    /// `gameLocalId` 经 `liveGame` 取：已删/脱离 context 的条目视为未绑定（与 UI 同一条守卫，
    /// 直读 `record.game` 在批量删除后会碰到已销毁模型）。
    init(from record: ExternalGameRecord) {
        self.init(
            providerRaw: record.providerRaw,
            externalAccountId: record.externalAccountId,
            titleId: record.titleId,
            conceptId: record.conceptId,
            titleName: record.titleName,
            platform: record.platform,
            platformRaw: record.platformRaw,
            versionTypeRaw: record.versionTypeRaw,
            skipReasonRaw: record.skipReasonRaw,
            firstPlayedAt: record.firstPlayedAt,
            lastPlayedAt: record.lastPlayedAt,
            playedSeconds: record.playedSeconds,
            playCount: record.playCount,
            trophies: record.trophies,
            achievements: record.achievements,
            imageURLString: record.imageURLString,
            firstSeenAt: record.firstSeenAt,
            lastSeenAt: record.lastSeenAt,
            presentInLastSync: record.presentInLastSync,
            isIgnored: record.isIgnored,
            gameLocalId: record.liveGame?.localId
        )
    }
}

extension CompletionDTO {
    /// 从模型构建 DTO（导出路径唯一入口）。
    init(from completion: Completion) {
        self.init(
            localId: completion.localId,
            platform: completion.platform,
            date: completion.date,
            degree: completion.degree,
            playtime: completion.playtime,
            notes: completion.notes,
            scoreGameplay: completion.scoreGameplay,
            scoreDesign: completion.scoreDesign,
            scoreStory: completion.scoreStory,
            scoreArt: completion.scoreArt,
            scoreMusic: completion.scoreMusic,
            scorePerformance: completion.scorePerformance,
            createdAt: completion.createdAt
        )
    }
}

extension CopyDTO {
    /// 从模型构建 DTO（导出路径唯一入口）。
    /// 归一化约定（与历史 encode 一致）：空平台/空备注写 nil，备份文件里不落空串。
    init(from copy: PhysicalCopy, gameName: String) throws {
        let photos: [String]
        if copy.imageHashes.isEmpty {
            photos = copy.images.map { $0.base64EncodedString() }
        } else {
            photos = try copy.imageHashes.enumerated().map { index, hash in
                let field = "\(gameName) / \(copy.version) / photo \(index + 1)"
                let bytes = try verifiedMedia(hash: hash, field: field) {
                    copy.images.first { MediaStore.sha256Hex($0) == hash }
                }
                return bytes.base64EncodedString()
            }
        }
        self.init(
            localId: copy.localId,
            version: copy.version,
            count: copy.count,
            images: photos,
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
            createdAt: copy.createdAt
        )
    }
}

extension LinkedAccountDTO {
    /// 从模型构建 DTO（导出路径唯一入口，与 `GameDTO(from:)` 同一条防漂移纪律）。
    /// 排除项与理由见 `LinkedAccountDTO` 的字段注释（凭证 / PII / 时刻类快照值一律不抄）。
    init(from account: LinkedAccount) {
        self.init(
            localId: account.localId,
            providerRaw: account.providerRaw,
            externalAccountId: account.externalAccountId,
            displayName: account.displayName,
            avatarURLString: account.avatarURLString,
            titleLocaleRaw: account.titleLocaleRaw,
            sourceLocale: account.sourceLocale,
            autoSyncEnabled: account.autoSyncEnabled,
            linkedAt: account.linkedAt
        )
    }
}
