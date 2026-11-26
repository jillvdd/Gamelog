import Foundation
import SwiftData

/// Builds a recovered library in a fresh, unpublished workspace. No live
/// library, backup journal, preferences, or customization files are changed.
@MainActor
enum StartupRecoveryImporter {
    struct Prepared {
        let workspace: URL
        let container: ModelContainer
        let customization: BackupCustomization
        let preferences: BackupPreferences?
    }

    static func prepare(source: URL, requestAccess: Bool,
                        recovery: StartupRecoveryStore) async throws -> Prepared {
        let workspace = try recovery.createWorkspace()
        let pinned = workspace.appendingPathComponent("source.json")
        do {
            // Keep a stable copy so validation offsets cannot be invalidated by
            // a file provider or an external writer during the import.
            let scanAndHeader = try await Task.detached(priority: .utility) {
                let granted = requestAccess ? source.startAccessingSecurityScopedResource() : false
                defer { if granted { source.stopAccessingSecurityScopedResource() } }
                try DatabaseSnapshot.clone(source, to: pinned)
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
