import Foundation
import SwiftData

guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("isolated-home"),
      URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path else {
    fatalError("isolated home required")
}
guard let bundleID = ProcessInfo.processInfo.environment["GAMELOG_TEST_BUNDLE_ID"],
      bundleID.hasPrefix("org.gamelog.recoverytest."), Bundle.main.bundleIdentifier == bundleID,
      StoreLocation.appSupportDirectory.path.hasPrefix(home + "/") else { fatalError("isolated bundle and support directory required") }
let rootLocation = URL(fileURLWithPath: home).appendingPathComponent("recovery-test")
try FileManager.default.createDirectory(at: rootLocation, withIntermediateDirectories: true)
let root = rootLocation.resolvingSymlinksInPath()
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
let copy = PhysicalCopy(version: "Legacy edition", priceZh: 12.5, priceJa: 1200, priceEn: 35)
copy.game = game
game.copies = [copy]
UserCustomization.setUsername("Backup name")
UserCustomization.setBannerTitle("Backup banner")
let source = root.appendingPathComponent("backup.json")
try BackupManager.encode(games: [game], groups: [group]).write(to: source)
UserCustomization.setUsername("Local name")
UserCustomization.setBannerTitle("Local banner")
let ordinarySchema = Schema([Game.self, Completion.self, GameGroup.self, LinkedAccount.self, ExternalGameRecord.self])
let ordinaryContainer = try ModelContainer(for: ordinarySchema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
let ordinaryContext = ModelContext(ordinaryContainer)
try await AutoBackup().importBackup(fromFile: source, into: ordinaryContext, requestAccess: false)
let ordinaryGames = try ordinaryContext.fetch(FetchDescriptor<Game>())
guard let ordinaryCopy = ordinaryGames.first?.copies.first, ordinaryCopy.priceZh == 12.5,
      ordinaryCopy.priceJa == 1200, ordinaryCopy.priceEn == 35 else { fatalError("ordinary import lost legacy price slots") }
guard UserDefaults.standard.string(forKey: UserCustomization.usernameKey) == "Backup name",
      UserDefaults.standard.string(forKey: UserCustomization.bannerTitleKey) == "Backup banner" else { fatalError("ordinary import did not restore appearance") }
UserCustomization.setUsername("Local name")
UserCustomization.setBannerTitle("Local banner")
let newest = root.appendingPathComponent("backup.gamelogbackup")
_ = try await BackupArchiveV2.export(to: newest, context: ordinaryContext)
let newestPrepared = try await StartupRecoveryImporter.prepare(source: newest, requestAccess: false, recovery: recovery)
let newestGames = try ModelContext(newestPrepared.container).fetch(FetchDescriptor<Game>())
guard newestGames.count == 1, newestGames[0].artwork(.poster) == cover,
      newestGames[0].completions.count == 1, newestGames[0].copies.first?.priceZh == 12.5,
      try recovery.active()?.store == old.appendingPathComponent("GameLog.store") else {
    fatalError("v2 startup restore did not preserve the records and original store")
}
print("PASS v2 startup recovery restores artwork and records")
// Historical version-1 backups predate account, record, and customization fields.
var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as! [String: Any]
for key in ["accounts", "records", "username", "avatarBase64", "iconBase64", "bannerTitle", "bannerSubtitle", "bannerBackgroundBase64"] { legacy.removeValue(forKey: key) }
let legacySource = root.appendingPathComponent("legacy-backup.json")
try JSONSerialization.data(withJSONObject: legacy).write(to: legacySource)
let legacyPrepared = try await StartupRecoveryImporter.prepare(source: legacySource, requestAccess: false, recovery: recovery)
let legacyGames = try ModelContext(legacyPrepared.container).fetch(FetchDescriptor<Game>())
guard let legacyCopy = legacyGames.first?.copies.first, legacyCopy.priceZh == 12.5,
      legacyCopy.priceJa == 1200, legacyCopy.priceEn == 35 else { fatalError("legacy recovery lost price slots") }
let prepared = try await StartupRecoveryImporter.prepare(source: source, requestAccess: false, recovery: recovery)
guard UserDefaults.standard.string(forKey: UserCustomization.usernameKey) == "Local name",
      UserDefaults.standard.string(forKey: UserCustomization.bannerTitleKey) == "Local banner" else { fatalError("startup recovery changed local appearance") }
let context = ModelContext(prepared.container)
let games = try context.fetch(FetchDescriptor<Game>())
guard games.count == 1, games[0].name == game.name, games[0].artwork(.poster) == cover,
      games[0].groups.first?.name == group.name, games[0].completions.count == 1,
      games[0].copies.first?.priceZh == 12.5, games[0].copies.first?.priceJa == 1200,
      games[0].copies.first?.priceEn == 35 else { fatalError("restored content mismatch") }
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
guard UserDefaults.standard.string(forKey: UserCustomization.usernameKey) == "Local name",
      UserDefaults.standard.string(forKey: UserCustomization.bannerTitleKey) == "Local banner" else { fatalError("publishing recovery changed local appearance") }
let selected = try recovery.active()!
guard selected.backupDirectory == prepared.workspace.appendingPathComponent("Backups", isDirectory: true),
      selected.store == prepared.workspace.appendingPathComponent("GameLog.store") else { fatalError("wrong active selection") }
let schema = Schema([Game.self, Completion.self, GameGroup.self, LinkedAccount.self, ExternalGameRecord.self])
let reopened = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: selected.store)])
let restored = try ModelContext(reopened).fetch(FetchDescriptor<Game>())
guard restored.count == 1, restored[0].artwork(.poster) == cover,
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

// Simulate independent filesystem failures after the recovered library is active.
let imagesDirectory = UserCustomization.supportDirectory
let avatarPath = imagesDirectory.appendingPathComponent("avatar.png")
let backgroundPath = imagesDirectory.appendingPathComponent("bannerBackground.png")
for path in [avatarPath, backgroundPath] {
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
}
UserCustomization.setBannerSubtitle("Local subtitle")
var appearance = prepared.customization
appearance.avatarBase64 = cover.base64EncodedString()
appearance.bannerBackgroundBase64 = cover.base64EncodedString()
appearance.bannerSubtitle = nil
let failed = StartupRecoveryImporter.restoreAppearance(appearance)
guard failed.count == 2, case .avatar = failed[0], case .bannerBackground = failed[1],
      defaults.string(forKey: UserCustomization.usernameKey) == "Backup name",
      defaults.string(forKey: UserCustomization.bannerTitleKey) == "Backup banner",
      defaults.string(forKey: UserCustomization.bannerSubtitleKey) == "Local subtitle",
      try recovery.active()?.store == selected.store else { fatalError("partial appearance recovery mismatch") }

UserCustomization.setUsername("Edited after restore")
try FileManager.default.removeItem(at: avatarPath)
let remaining = StartupRecoveryImporter.restoreImages(failed)
guard remaining.count == 1, case .bannerBackground = remaining[0],
      UserCustomization.avatarImageData() == cover else { fatalError("partial retry mismatch") }
let editedAvatar = Data("edited avatar".utf8)
try UserCustomization.saveAvatarPNG(editedAvatar)
try FileManager.default.removeItem(at: backgroundPath)
guard StartupRecoveryImporter.restoreImages(remaining).isEmpty,
      UserCustomization.bannerBackgroundImageData() == cover,
      UserCustomization.avatarImageData() == editedAvatar,
      defaults.string(forKey: UserCustomization.usernameKey) == "Edited after restore",
      try recovery.active()?.store == selected.store,
      try ModelContext(reopened).fetchCount(FetchDescriptor<Game>()) == 1,
      try Data(contentsOf: original) == originalBytes else { fatalError("appearance retry altered recovered or local data") }
print("PASS partial appearance recovery and selective retry")
