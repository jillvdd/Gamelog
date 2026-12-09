import Foundation
import SwiftData

let root = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { MediaStore.overrideRoot = nil; try? FileManager.default.removeItem(at: root) }
let schema = Schema([Game.self, Completion.self, GameGroup.self, LinkedAccount.self, ExternalGameRecord.self])
func library(_ name: String) throws -> ModelContainer {
    try ModelContainer(for: schema, configurations: [ModelConfiguration(url: root.appendingPathComponent("\(name).store"))])
}
@MainActor
func activate(_ name: String) {
    AutoBackup.recoveredBackupDirectory = root.appendingPathComponent(name + "-backups")
    AutoBackup.recoveredLibraryID = name
    MediaStore.overrideRoot = root.appendingPathComponent(name + "-media")
}
func require(_ condition: Bool, _ label: String) {
    precondition(condition, label)
    print("PASS " + label)
}
@MainActor
func entry(_ db: ModelContainer) throws -> Game {
    let g = try db.mainContext.fetch(FetchDescriptor<Game>())
    guard g.count == 1 else { throw CocoaError(.coderReadCorrupt) }
    return g[0]
}
@MainActor
func save(_ db: ModelContainer) throws {
    try db.mainContext.save()
    BackupDirty.mark()
}
let mac = try library("mac")
let phone = try library("phone")
activate("mac")
let source = Game(name: "共享游戏", reviewBody: "First review")
source.setArtwork(.poster, Data([0, 12, 57]))
mac.mainContext.insert(source)
try save(mac)
let seed = root.appendingPathComponent("seed.gamelogbackup")
_ = try await BackupArchiveV2.export(to: seed, context: mac.mainContext)

activate("phone")
let seedPreview = try await CrossDeviceTransfer.prepare(url: seed, context: phone.mainContext, requestAccess: false)
try await CrossDeviceTransfer.apply(preview: seedPreview, decisions: [:], context: phone.mainContext, replace: true)
let mobile = try entry(phone)
require(mobile.artwork(.poster) == Data([0,12,57]), "empty device restores portable artwork")
let completion = Completion(platform: "Switch", date: .now, degree: "Completed", notes: "on the train")
phone.mainContext.insert(completion)
completion.game = mobile
try save(phone)
let fromPhone = root.appendingPathComponent("phone.gamelogbackup")
_ = try await BackupArchiveV2.export(to: fromPhone, context: phone.mainContext)

activate("mac")
let desktop = try entry(mac)
desktop.reviewBody = "Edited on Mac"
desktop.updatedAt = .now
try save(mac)
let first = try await CrossDeviceTransfer.prepare(url: fromPhone, context: mac.mainContext, requestAccess: false)
require(first.plan.conflicts.isEmpty, "independent changes merge without prompting")
try await CrossDeviceTransfer.apply(preview: first, decisions: [:], context: mac.mainContext, replace: false)
var merged = try entry(mac)
require(merged.reviewBody == "Edited on Mac" && merged.completions.count == 1 && merged.completions[0].notes == "on the train", "merge preserves both edits")
let again = try await CrossDeviceTransfer.prepare(url: fromPhone, context: mac.mainContext, requestAccess: false)
require(again.plan.conflicts.isEmpty, "same file is safe to merge again")
try await CrossDeviceTransfer.apply(preview: again, decisions: [:], context: mac.mainContext, replace: false)
merged = try entry(mac)
require(merged.completions.count == 1 && merged.reviewBody == "Edited on Mac", "repeat import is idempotent")
let fromMac = root.appendingPathComponent("mac.gamelogbackup")
_ = try await BackupArchiveV2.export(to: fromMac, context: mac.mainContext)
activate("phone")
let back = try await CrossDeviceTransfer.prepare(url: fromMac, context: phone.mainContext, requestAccess: false)
require(back.plan.conflicts.isEmpty, "round trip converges without duplicate conflict")
try await CrossDeviceTransfer.apply(preview: back, decisions: [:], context: phone.mainContext, replace: false)
let converged = try entry(phone)
require(converged.reviewBody == "Edited on Mac" && converged.completions.count == 1, "second device converges")
let stale = try await CrossDeviceTransfer.prepare(url: fromMac, context: phone.mainContext, requestAccess: false)
converged.reviewBody = "edited during preview"
try save(phone)
do {
    try await CrossDeviceTransfer.apply(preview: stale, decisions: [:], context: phone.mainContext, replace: false)
    preconditionFailure("stale preview applied")
} catch is CrossDeviceTransfer.TransferChangedError { }
require(try entry(phone).reviewBody == "edited during preview", "stale preview preserves newer changes")

// A deletion on one branch and an edit on another require a conscious choice.
let deletionFile = root.appendingPathComponent("deleted.gamelogbackup")
activate("mac")
mac.mainContext.delete(try entry(mac).completions[0])
try save(mac)
_ = try await BackupArchiveV2.export(to: deletionFile, context: mac.mainContext)
activate("phone")
let local = try entry(phone)
local.completions[0].notes = "keep this edit"
try save(phone)
let deletion = try await CrossDeviceTransfer.prepare(url: deletionFile, context: phone.mainContext, requestAccess: false)
require(deletion.plan.conflicts.contains { $0.kind == .deleteEdit }, "delete versus edit is a conflict")
do {
    try await CrossDeviceTransfer.apply(preview: deletion, decisions: [:], context: phone.mainContext, replace: false)
    preconditionFailure("unresolved conflict applied")
} catch is TransferMerge.MergeError { }
require(try entry(phone).completions[0].notes == "keep this edit", "cancelled or unresolved merge leaves the library intact")
let choices = Dictionary(uniqueKeysWithValues: deletion.plan.conflicts.map { ($0.id, TransferMerge.Side.local) })
try await CrossDeviceTransfer.apply(preview: deletion, decisions: choices, context: phone.mainContext, replace: false)
require(try entry(phone).completions[0].notes == "keep this edit", "explicit local resolution retains edited child")

// Start both devices from the same checkpoint, then delete the final game on one.
activate("phone")
let lastSeed = root.appendingPathComponent("last-seed.gamelogbackup")
_ = try await BackupArchiveV2.export(to: lastSeed, context: phone.mainContext)
activate("mac")
let reset = try await CrossDeviceTransfer.prepare(url: lastSeed, context: mac.mainContext, requestAccess: false)
try await CrossDeviceTransfer.apply(preview: reset, decisions: [:], context: mac.mainContext, replace: true)
mac.mainContext.delete(try entry(mac))
try save(mac)
let emptyFile = root.appendingPathComponent("empty.gamelogbackup")
_ = try await BackupArchiveV2.export(to: emptyFile, context: mac.mainContext)
activate("phone")
let last = try await CrossDeviceTransfer.prepare(url: emptyFile, context: phone.mainContext, requestAccess: false)
require(!last.canReplace && last.plan.conflicts.isEmpty, "empty descendant permits deletion through merge only")
try await CrossDeviceTransfer.apply(preview: last, decisions: [:], context: phone.mainContext, replace: false)
require(try phone.mainContext.fetchCount(FetchDescriptor<Game>()) == 0, "last deletion propagates to second device")

let sameName = Game(name: "旧游戏", reviewBody: "本机条目")
phone.mainContext.insert(sameName)
try save(phone)
let legacyFile = root.appendingPathComponent("old.json")
let legacyGame: [String: Any] = ["name": "旧游戏", "reviewTitle": "", "reviewBody": "来自旧文件", "aliases": [],
                                 "groupNames": [], "completions": []]
let legacy: [String: Any] = ["version": 1, "exportedAt": "2024-01-01T00:00:00Z",
                             "groups": [], "games": [legacyGame]]
try JSONSerialization.data(withJSONObject: legacy).write(to: legacyFile)
for pass in 1...2 {
    let preview = try await CrossDeviceTransfer.prepare(url: legacyFile, context: phone.mainContext, requestAccess: false)
    require(preview.differences.entries[.unresolved]?.isEmpty == false, "legacy identity disclosed on pass \(pass)")
    require(preview.plan.conflicts.isEmpty, "old file can be merged without guessing identity on pass \(pass)")
    try await CrossDeviceTransfer.apply(preview: preview, decisions: [:], context: phone.mainContext, replace: false)
    let reviews = try phone.mainContext.fetch(FetchDescriptor<Game>()).map(\.reviewBody)
    require(reviews.count == 2 && reviews.contains("本机条目") && reviews.contains("来自旧文件"),
            "same-name items stay independent across legacy import \(pass)")
}
