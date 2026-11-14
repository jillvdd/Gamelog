import Foundation
import SwiftData

guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("isolated-home"),
      URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path else {
    fatalError("isolated home required")
}
let root = URL(fileURLWithPath: home).appendingPathComponent("recovery-test")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let original = root.appendingPathComponent("original.store")
let originalBytes = Data("original store and associated files untouched".utf8)
try originalBytes.write(to: original)
let recovery = StartupRecoveryStore(root: root.appendingPathComponent("recovery"))
let old = try recovery.createWorkspace()
try Data("old".utf8).write(to: old.appendingPathComponent("GameLog.store"))
try recovery.publish(old) { _ in }
let cover = Data(repeating: 0x38, count: 256_000)
let game = Game(name: "Recovery fixture", coverData: cover)
let group = GameGroup(name: "Recovery group")
game.groups = [group]
let completion = Completion(platform: "PC", date: nil, degree: "Complete")
completion.game = game
game.completions = [completion]
let source = root.appendingPathComponent("backup.json")
try BackupManager.encode(games: [game], groups: [group]).write(to: source)
let prepared = try await StartupRecoveryImporter.prepare(source: source, requestAccess: false, recovery: recovery)
let context = ModelContext(prepared.container)
let games = try context.fetch(FetchDescriptor<Game>())
guard games.count == 1, games[0].name == game.name, games[0].coverData == cover,
      games[0].groups.first?.name == group.name, games[0].completions.count == 1 else { fatalError("restored content mismatch") }
guard try recovery.active()?.store == old.appendingPathComponent("GameLog.store") else { fatalError("staging published early") }
let invalid = root.appendingPathComponent("invalid.json")
try Data("{\"games\":[{".utf8).write(to: invalid)
do {
    _ = try await StartupRecoveryImporter.prepare(source: invalid, requestAccess: false, recovery: recovery)
    fatalError("invalid backup accepted")
} catch { }
let invalidSemantic = root.appendingPathComponent("invalid-semantic.json")
let json = String(decoding: try Data(contentsOf: source), as: UTF8.self)
try Data(json.replacingOccurrences(of: cover.base64EncodedString(), with: "@@invalid@@").utf8).write(to: invalidSemantic)
do {
    _ = try await StartupRecoveryImporter.prepare(source: invalidSemantic, requestAccess: false, recovery: recovery)
    fatalError("semantically invalid backup accepted")
} catch { }
guard try recovery.active()?.store == old.appendingPathComponent("GameLog.store"),
      try Data(contentsOf: original) == originalBytes else { fatalError("failed import changed previous data") }
try recovery.publish(prepared.workspace) { _ in
    guard case .nonEmpty = LibraryIntegrity.probe(ModelContext(prepared.container)) else { throw ImportError.emptyBackup }
}
let selected = try recovery.active()!
guard selected.backupDirectory == prepared.workspace.appendingPathComponent("Backups", isDirectory: true),
      selected.store == prepared.workspace.appendingPathComponent("GameLog.store") else { fatalError("wrong active selection") }
let schema = Schema([Game.self, Completion.self, GameGroup.self, LinkedAccount.self, ExternalGameRecord.self])
let reopened = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: selected.store)])
let restored = try ModelContext(reopened).fetch(FetchDescriptor<Game>())
guard restored.count == 1, restored[0].coverData == cover,
      restored[0].completions.count == 1, restored[0].groups.count == 1,
      try Data(contentsOf: original) == originalBytes else { fatalError("published store did not reopen intact") }
let defaults = UserDefaults.standard
let oldDate = Date(timeIntervalSince1970: 1234)
defaults.set(oldDate, forKey: AutoBackup.lastBackupDateKey)
defaults.set(999, forKey: AutoBackup.lastBackupSizeKey)
AutoBackup.recoveredLibraryID = prepared.workspace.lastPathComponent
guard AutoBackup.lastBackupDate == nil, AutoBackup.lastBackupSize == 0 else { fatalError("original backup metadata leaked into recovered library") }
let recoveredDate = Date(timeIntervalSince1970: 5678)
defaults.set(recoveredDate, forKey: "\(AutoBackup.lastBackupDateKey).recovered.\(prepared.workspace.lastPathComponent)")
guard AutoBackup.lastBackupDate == recoveredDate else { fatalError("recovered backup metadata missing") }
AutoBackup.recoveredLibraryID = nil
guard AutoBackup.lastBackupDate == oldDate, AutoBackup.lastBackupSize == 999 else { fatalError("original backup metadata changed") }
print("PASS isolated startup recovery import")
