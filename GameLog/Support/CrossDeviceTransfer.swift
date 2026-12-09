import Foundation
import SwiftData

enum CrossDeviceTransfer {
    typealias Payload = BackupArchiveV2.LibraryPayloadV2

    struct Preview {
        let differences: TransferDifferences
        let plan: TransferMerge.Plan
        var incomingGameCount: Int { incoming.games.count }
        var canReplace: Bool {
            BackupValidation.hasContent(games: incomingGameCount, groups: incoming.groups,
                                        accounts: incoming.accounts, records: incoming.records)
        }
        fileprivate let local: Payload
        fileprivate let incoming: Payload
        fileprivate let media: [String: URL]
        fileprivate let files: TransferFiles
        fileprivate let revision: Int
        fileprivate let generation: Int
        fileprivate let container: ModelContainer
    }

    @MainActor
    static func prepare(url: URL, context: ModelContext, requestAccess: Bool) async throws -> Preview {
        let files = try TransferFiles()
        let incoming = try await Task.detached(priority: .userInitiated) {
            try files.pin(url, requestAccess: requestAccess)
            return try files.readIncoming()
        }.value
        try Task.checkCancellation()
        let generation = LibraryIOGate.shared.generation
        let capture = try await BackupArchiveV2.export(to: files.localArchive, context: context,
                                                       recordTransferCheckpoint: false)
        let container = context.container
        return try await Task.detached(priority: .userInitiated) {
            let stage = files.directory.appendingPathComponent("local-media", isDirectory: true)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            let local = try BackupArchiveV2.stageAndValidate(from: files.localArchive, stagingDir: stage, allowEmpty: true)
            let differences = try TransferDifferences(local: local.payload, incoming: incoming.payload)
            var portable = incoming.payload
            try TransferIdentity.normalizeLegacy(&portable)
            let plan = try TransferMerge.compare(local: local.payload, incoming: portable,
                                                 localHistory: local.payload.history, incomingHistory: portable.history)
            let media = local.mediaMap.merging(incoming.mediaMap) { _, source in source }
            return Preview(differences: differences, plan: plan, local: local.payload,
                           incoming: portable, media: media, files: files, revision: capture.revision,
                           generation: generation, container: container)
        }.value
    }

    @MainActor
    static func apply(preview: Preview, decisions: [String: TransferMerge.Side],
                      context: ModelContext, replace: Bool) async throws {
        let validate: @MainActor () throws -> Void = {
            guard context.container === preview.container, !context.hasChanges,
                  LibraryIOGate.shared.generation == preview.generation,
                  BackupDirty.revision == preview.revision else { throw TransferChangedError() }
        }
        try validate()
        if replace {
            guard preview.canReplace else { throw ImportError.emptyBackup }
            // Reuse normalized identities and the migrated baseline on a legacy restore.
            let archive = try await Task.detached(priority: .userInitiated) {
                try preview.files.archive(preview.incoming, media: preview.media)
            }.value
            defer { try? FileManager.default.removeItem(at: archive) }
            try await AutoBackup.shared.importBackup(fromFile: archive, into: context, requestAccess: false,
                                                     validateTransfer: validate)
            return
        }
        let archive = try await Task.detached(priority: .userInitiated) {
            var merged = try preview.plan.resolved(decisions)
            var history = (preview.local.history ?? TransferHistory()).joined(with: preview.incoming.history ?? TransferHistory())
            try history.record(TransferMerge.fieldDigests(merged))
            merged.history = history
            return try preview.files.archive(merged, media: preview.media)
        }.value
        defer { try? FileManager.default.removeItem(at: archive) }
        try Task.checkCancellation()
        try await AutoBackup.shared.importBackup(fromFile: archive, into: context, requestAccess: false,
                                                 validateTransfer: validate, mergingTransfer: true)
    }

    struct TransferChangedError: LocalizedError {
        var errorDescription: String? {
            L10n.tr("transfer.changedWhilePreviewing", lang: UserDefaults.standard.string(forKey: "appLanguage") ?? "zh-Hans")
        }
    }
}
