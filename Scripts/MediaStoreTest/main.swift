import Foundation
import SwiftData

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("GameLog-MediaStoreTest-\(UUID().uuidString)", isDirectory: true)
let mediaRoot = root.appendingPathComponent("Media", isDirectory: true)
let backupDir = root.appendingPathComponent("Backups", isDirectory: true)
try fm.createDirectory(at: mediaRoot, withIntermediateDirectories: true)
try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
defer {
    MediaStore.overrideRoot = nil
    try? fm.removeItem(at: root)
}
MediaStore.overrideRoot = mediaRoot

var passed = 0
func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
    passed += 1
    print("PASS: \(msg)")
}

// 1. Magic-byte extension sniffing & SHA-256 deduplication
let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03])
let jpg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
let h1 = try MediaStore.put(png)
let h1Dup = try MediaStore.put(png)
let h2 = try MediaStore.put(jpg)
check(h1 == h1Dup, "dedup same PNG hash")
check(h1 != h2, "different payload produces different hash")
check(MediaStore.url(for: h1)?.pathExtension == "png", "PNG extension detected")
check(MediaStore.url(for: h2)?.pathExtension == "jpg", "JPEG extension detected")
check(MediaStore.data(for: h1) == png, "PNG round-trip bytes match")
check(MediaStore.data(for: h2) == jpg, "JPEG round-trip bytes match")

// 2. MediaMigration from legacy BLOBs
let schema = Schema([Game.self, Completion.self, GameGroup.self, PhysicalCopy.self,
                     LinkedAccount.self, ExternalGameRecord.self])
let storeURL = root.appendingPathComponent("Test.store")
let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: storeURL)])
let context = ModelContext(container)
let game = Game(name: "Legacy Game", coverData: png, heroData: jpg)
let copy = PhysicalCopy(version: "Limited", images: [png, jpg])
copy.game = game
context.insert(game)
context.insert(copy)
try context.save()

// A prior file may exist under the correct hash but contain different bytes.
try Data("damaged before migration".utf8).write(to: MediaStore.url(for: h1)!)
let migrated = try MediaMigration.migrate(container: container)
check(MediaStore.data(for: h1) == png, "migration repairs the stored image before clearing its legacy BLOB")
check(migrated >= 2, "migrated legacy game + copy")
let verifyContext = ModelContext(container)
let refreshedGame = try verifyContext.fetch(FetchDescriptor<Game>()).first!
let refreshedCopy = refreshedGame.copies.first!
check(refreshedGame.coverData == nil && refreshedGame.heroData == nil, "legacy game BLOBs cleared")
check(refreshedGame.coverHash == h1 && refreshedGame.heroHash == h2, "game hashes populated")
check(refreshedGame.artwork(.poster) == png && refreshedGame.artwork(.hero) == jpg, "resolved artwork matches")
check(refreshedCopy.images.isEmpty && refreshedCopy.imageHashes == [h1, h2], "copy migrated to hashes")
check(refreshedCopy.resolvedImages == [png, jpg], "copy resolvedImages matches")

// 3. GC keeps active hashes and sweeps unreferenced old files
let orphan = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]) // GIF
let hOrphan = try MediaStore.put(orphan)
if let orphanURL = MediaStore.url(for: hOrphan) {
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: orphanURL.path)
}
let gc = MediaStore.gc(keeping: [h1, h2], graceSeconds: 60)
check(gc.removedCount == 1, "GC removed 1 orphan file")
check(MediaStore.exists(h1) && MediaStore.exists(h2), "GC preserved active files")
check(!MediaStore.exists(hOrphan), "GC deleted orphan file")

// 4. Abandoned temp sweep in StorageMaintenance
let oldTmp = backupDir.appendingPathComponent(".autobackup-tmp-orphan.json")
try Data("orphan".utf8).write(to: oldTmp)
try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: oldTmp.path)
let protectedHash = try MediaStore.put(Data("snapshot-only image".utf8))
let expiredHash = try MediaStore.put(Data("unreferenced image".utf8))
for hash in [protectedHash, expiredHash] {
    let url = MediaStore.url(for: hash)!
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: url.path)
}
let snapshot = LocalSnapshotBackup.rollingSnapshotURL(in: backupDir)
try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
let manifestURL = snapshot.appendingPathComponent("manifest.json")
try Data("broken manifest".utf8).write(to: manifestURL)
do {
    _ = try await StorageMaintenance.cleanup(container: container, backupDir: backupDir)
    check(false, "cleanup must stop when a snapshot cannot be read")
} catch {
    check(fm.fileExists(atPath: oldTmp.path) && MediaStore.exists(expiredHash),
          "failed reference scan leaves temporary files and media untouched")
}
let manifest = LocalSnapshotBackup.Manifest(formatVersion: 2, createdAt: .now, gameCount: 1, accountCount: 0,
    hasAccountsKey: true, mediaHashes: [protectedHash], username: nil, avatarHash: nil, iconHash: nil,
    bannerTitle: nil, bannerSubtitle: nil, bannerBackgroundHash: nil, preferences: nil)
try JSONEncoder().encode(manifest).write(to: manifestURL)
LibraryIOGate.shared.beginBackupRead()
do {
    _ = try await StorageMaintenance.cleanup(container: container, backupDir: backupDir)
    check(false, "cleanup must stop while a backup reads media")
} catch { check(MediaStore.exists(expiredHash), "active backup prevents cleanup") }
LibraryIOGate.shared.endBackupRead()
_ = try await StorageMaintenance.cleanup(container: container, backupDir: backupDir)
check(MediaStore.exists(h1) && MediaStore.exists(h2) && MediaStore.exists(protectedHash),
      "cleanup keeps current library and snapshot-only media")
check(!MediaStore.exists(expiredHash) && !fm.fileExists(atPath: oldTmp.path),
      "cleanup still removes abandoned files when references are readable")

// 5. Report the on-disk restore point even when it predates freshness reporting.
AutoBackup.recoveredLibraryID = root.lastPathComponent
AutoBackup.recoveredBackupDirectory = backupDir
defer {
    AutoBackup.recoveredLibraryID = nil
    AutoBackup.recoveredBackupDirectory = nil
}
do {
    _ = try LocalSnapshotBackup.rollingDate(in: backupDir)
    check(false, "snapshot with missing store must report a read error")
} catch { check(true, "snapshot with missing store reports a read error") }
let legacyStore = try DatabaseSnapshot.capture(store: storeURL, in: root)
try fm.copyItem(at: legacyStore.store, to: snapshot.appendingPathComponent("Existing.store"))
check(try LocalSnapshotBackup.rollingDate(in: backupDir) == manifest.createdAt,
      "existing SQLite snapshot reports its manifest time without defaults")
let backup = AutoBackup()
UserDefaults.standard.set(false, forKey: UserCustomization.autoBackupKey)
backup.setup(container: container)
NotificationCenter.default.post(name: .gameLogFirstFrameReady, object: nil)
try await Task.sleep(nanoseconds: 2_200_000_000)

// Make the SQLite destination unwritable while leaving the JSON destination writable.
let snapshots = LocalSnapshotBackup.snapshotsRoot(in: backupDir)
try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: snapshots.path)
let partial = await withCheckedContinuation { continuation in
    backup.writeNowWithStatus { continuation.resume(returning: $0) }
}
check(partial == .jsonOnly && AutoBackup.snapshotCaptureError != nil,
      "routine capture reports a committed JSON and a failed SQLite snapshot")
let jsonPoint = await AutoBackup.findAutomaticBackup()
check(jsonPoint?.isSnapshot == false && jsonPoint?.date == AutoBackup.lastBackupDate,
      "a newer JSON file is the selected restore point after SQLite failure")
let jsonDate = AutoBackup.lastBackupDate
check(jsonDate == EmptyRestoreInfo.modifiedDate(of: AutoBackup.backupFileURL) && jsonDate != nil,
      "JSON time matches the committed JSON file")
check(try LocalSnapshotBackup.rollingDate(in: backupDir) == manifest.createdAt,
      "failed routine capture preserves the existing snapshot time")
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: snapshots.path)

let otherLibrary = root.appendingPathComponent("OtherBackups")
AutoBackup.recoveredLibraryID = "other-" + root.lastPathComponent
AutoBackup.recoveredBackupDirectory = otherLibrary
check(try LocalSnapshotBackup.rollingDate(in: AutoBackup.backupDir) == nil &&
      AutoBackup.snapshotCaptureError == nil && AutoBackup.lastBackupDate == nil,
      "another recovered library has independent backup dates and capture status")
AutoBackup.recoveredLibraryID = root.lastPathComponent
AutoBackup.recoveredBackupDirectory = backupDir

let marker = "background capture after JSON"
container.mainContext.insert(Game(name: marker))
await backup.captureRollingSnapshot(in: backupDir, container: container)
let point = try LocalSnapshotBackup.rolling(in: backupDir)
check(point.manifest.createdAt > manifest.createdAt && AutoBackup.snapshotCaptureError == nil &&
      AutoBackup.lastBackupDate == jsonDate, "snapshot-only retry advances SQLite and clears its failure")
let selected = await AutoBackup.findAutomaticBackup()
check(selected?.isSnapshot == true && selected?.date == point.manifest.createdAt,
      "restore confirmation uses the selected snapshot timestamp")
let inspection = root.appendingPathComponent("Inspection", isDirectory: true)
try DatabaseSnapshot.clone(point.store.deletingLastPathComponent(), to: inspection)
let inspectedStore = inspection.appendingPathComponent(point.store.lastPathComponent)
let capturedDB = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: inspectedStore)])
check(try capturedDB.mainContext.fetch(FetchDescriptor<Game>()).contains { $0.name == marker },
      "selected snapshot contains the edit made after the JSON backup")

print("MediaStoreTest: \(passed) PASS / 0 FAIL")
