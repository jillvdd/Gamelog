import Foundation
import SwiftData

/// Stages the library separately from post-publication appearance recovery.
@MainActor
enum StartupRecoveryImporter {
    struct Prepared {
        let workspace: URL
        let container: ModelContainer
        let customization: BackupCustomization
        let preferences: BackupPreferences?
    }

    enum AppearanceImage {
        case avatar(String)
        case icon(String)
        case bannerBackground(String)

        fileprivate func save() throws {
            func decoded(_ value: String) throws -> Data {
                guard let data = Data(base64Encoded: value) else { throw CocoaError(.coderReadCorrupt) }
                return data
            }
            switch self {
            case .avatar(let value): try UserCustomization.saveAvatarPNG(decoded(value))
            case .icon(let value): try UserCustomization.saveIconPNG(decoded(value))
            case .bannerBackground(let value): try UserCustomization.saveBannerBackgroundPNG(decoded(value))
            }
        }
    }

    /// Called only after publication. Absent fields keep their device values.
    static func restoreAppearance(_ value: BackupCustomization) -> [AppearanceImage] {
        if let name = value.username { UserCustomization.setUsername(name) }
        if let title = value.bannerTitle { UserCustomization.setBannerTitle(title) }
        if let subtitle = value.bannerSubtitle { UserCustomization.setBannerSubtitle(subtitle) }
        return restoreImages([
            value.avatarBase64.map(AppearanceImage.avatar),
            value.iconBase64.map(AppearanceImage.icon),
            value.bannerBackgroundBase64.map(AppearanceImage.bannerBackground)
        ].compactMap { $0 })
    }

    static func restoreImages(_ images: [AppearanceImage]) -> [AppearanceImage] {
        images.filter { image in
            do {
                try image.save()
                return false
            } catch {
                return true
            }
        }
    }

    static func prepare(source: URL, requestAccess: Bool,
                        recovery: StartupRecoveryStore) async throws -> Prepared {
        let workspace = try recovery.createWorkspace()
        let pinned = workspace.appendingPathComponent("source.backup")
        do {
            // Keep a stable copy so validation offsets cannot be invalidated by
            // a file provider or an external writer during the import.
            try await Task.detached(priority: .utility) {
                let granted = requestAccess ? source.startAccessingSecurityScopedResource() : false
                defer { if granted { source.stopAccessingSecurityScopedResource() } }
                try DatabaseSnapshot.clone(source, to: pinned)
            }.value
            try Task.checkCancellation()
            if BackupArchiveV2.isV2Archive(at: pinned) {
                let v2Staging = workspace.appendingPathComponent("v2-stage", isDirectory: true)
                try FileManager.default.createDirectory(at: v2Staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: v2Staging) }
                let (dto, customization, preferences) = try await Task.detached(priority: .utility) {
                    let staged = try BackupArchiveV2.stageAndValidate(from: pinned, stagingDir: v2Staging)
                    _ = try BackupArchiveV2.commitStagedMedia(staged.mediaMap)
                    let (dto, customization) = try BackupArchiveV2.toBackupDTO(payload: staged.payload, mediaMap: staged.mediaMap)
                    return (dto, customization, staged.payload.preferences)
                }.value
                try Task.checkCancellation()
                let schema = Schema([Game.self, Completion.self, GameGroup.self,
                                     LinkedAccount.self, ExternalGameRecord.self])
                let store = workspace.appendingPathComponent(recovery.storeFilename)
                let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: store)])
                try await BackupImporter(modelContainer: container).applyDTO(
                    dto, onProgress: { _, _ in }, coordinated: false)
                try Task.checkCancellation()
                guard case .nonEmpty = LibraryIntegrity.probe(ModelContext(container)) else {
                    throw ImportError.emptyBackup
                }
                try FileManager.default.removeItem(at: pinned)
                return Prepared(workspace: workspace, container: container, customization: customization, preferences: preferences)
            }
            let scanAndHeader = try await Task.detached(priority: .utility) {
                let scan = try StreamingBackupReader.scan(url: pinned)
                guard scan.hasGamesKey else {
                    throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Missing games"))
                }
                let header = try StreamingBackupReader.header(of: scan, url: pinned)
                try BackupValidation.file(at: pinned, scan: scan, header: header)
                guard BackupValidation.hasContent(games: scan.gameRanges.count, groups: header.groups,
                                                  accounts: header.accounts, records: header.records) else {
                    throw ImportError.emptyBackup
                }
                return (scan, header)
            }.value
            try Task.checkCancellation()
            let schema = Schema([Game.self, Completion.self, GameGroup.self,
                                 LinkedAccount.self, ExternalGameRecord.self])
            let store = workspace.appendingPathComponent(recovery.storeFilename)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: store)])
            let (scan, header) = scanAndHeader
            try await BackupImporter(modelContainer: container).applyStreaming(
                url: pinned, requestAccess: false, scan: scan, groups: header.groups,
                accounts: header.accounts, records: header.records, onProgress: { _, _ in },
                coordinated: false, prevalidated: true)
            try Task.checkCancellation()
            guard case .nonEmpty = LibraryIntegrity.probe(ModelContext(container)) else {
                throw ImportError.emptyBackup
            }
            try FileManager.default.removeItem(at: pinned)
            return Prepared(workspace: workspace, container: container, customization: header.customization, preferences: header.preferences)
        } catch {
            try? FileManager.default.removeItem(at: workspace)
            throw error
        }
    }
}
