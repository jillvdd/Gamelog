import Foundation

let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent("startup-recovery-test-\(UUID().uuidString)")
defer { try? fm.removeItem(at: base) }
try fm.createDirectory(at: base, withIntermediateDirectories: true)
let original = base.appendingPathComponent("original.store")
try Data("original".utf8).write(to: original)
let root = base.appendingPathComponent("recovery")
let recovery = StartupRecoveryStore(root: root)
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { fatalError(message) }
}
func rejects(_ action: () throws -> Void, _ message: String) {
    do { try action(); fatalError(message) } catch { }
}
func makeStore(_ workspace: URL, _ contents: String) throws {
    try Data(contents.utf8).write(to: workspace.appendingPathComponent("GameLog.store"))
}
let first = try recovery.createWorkspace()
try makeStore(first, "first")
try check(try recovery.active() == nil, "staging must not publish")
rejects({ try recovery.publish(first) { _ in throw CocoaError(.fileReadCorruptFile) } }, "validation must run before publication")
try check(try recovery.active() == nil, "failed validation must not publish")
try recovery.publish(first) { _ in }
try check(try recovery.active()?.store == first.appendingPathComponent("GameLog.store"), "published store not selected")
let documents = base.appendingPathComponent("Documents", isDirectory: true)
let firstSelection = try recovery.active()!
let visibleBackup = firstSelection.backupDirectory(in: documents)
try check(visibleBackup == documents.appendingPathComponent("Backups/Recovered/\(first.lastPathComponent)", isDirectory: true), "iOS backup location is not Files-visible")
try check(firstSelection.backupDirectory(in: nil) == first.appendingPathComponent("Backups", isDirectory: true), "macOS backup location changed")
try check(firstSelection.backupDirectory(in: documents) == visibleBackup, "backup location changed on reopen")
let second = try recovery.createWorkspace()
try makeStore(second, "second")
try check(try recovery.active()?.store == first.appendingPathComponent("GameLog.store"), "interrupted staging changed selection")
let activeManifest = root.appendingPathComponent("active.json")
let previousManifest = try Data(contentsOf: activeManifest)
// Deny creating AtomicFile's temporary file only after path validation succeeds.
var rejectedWrite = false
do {
    try recovery.publish(second) { _ in
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
    }
} catch { rejectedWrite = true }
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
try check(rejectedWrite, "read-only directory did not reject publication")
try check(try Data(contentsOf: activeManifest) == previousManifest, "write failure changed manifest")
try check(try recovery.active()?.store == first.appendingPathComponent("GameLog.store"), "write failure changed selection")
try recovery.publish(second) { _ in }
try check(try recovery.active()?.store == second.appendingPathComponent("GameLog.store"), "second publication failed")
try check(try recovery.active()!.backupDirectory(in: documents) != visibleBackup, "recovered libraries share a backup directory")
try check(try Data(contentsOf: original) == Data("original".utf8), "original changed")
try check(try Data(contentsOf: first.appendingPathComponent("GameLog.store")) == Data("first".utf8), "previous recovery changed")
let manifest = root.appendingPathComponent("active.json")
for value in ["../outside", "/tmp/outside", "bad", ""] {
    try JSONSerialization.data(withJSONObject: ["workspace": value]).write(to: manifest)
    rejects({ _ = try recovery.active() }, "invalid manifest accepted")
}
try Data("{".utf8).write(to: manifest)
rejects({ _ = try recovery.active() }, "malformed manifest accepted")
let missing = try recovery.createWorkspace()
try JSONSerialization.data(withJSONObject: ["workspace": missing.lastPathComponent]).write(to: manifest)
rejects({ _ = try recovery.active() }, "missing store accepted")
let linked = root.appendingPathComponent(UUID().uuidString)
try fm.createSymbolicLink(at: linked, withDestinationURL: second)
try JSONSerialization.data(withJSONObject: ["workspace": linked.lastPathComponent]).write(to: manifest)
rejects({ _ = try recovery.active() }, "symlink workspace accepted")
let storeLink = try recovery.createWorkspace()
try fm.createSymbolicLink(at: storeLink.appendingPathComponent("GameLog.store"), withDestinationURL: original)
try JSONSerialization.data(withJSONObject: ["workspace": storeLink.lastPathComponent]).write(to: manifest)
rejects({ _ = try recovery.active() }, "symlink store accepted")
try fm.removeItem(at: manifest)
try fm.createSymbolicLink(at: manifest, withDestinationURL: original)
rejects({ _ = try recovery.active() }, "symlink manifest accepted")
print("StartupRecoveryStore tests passed")
