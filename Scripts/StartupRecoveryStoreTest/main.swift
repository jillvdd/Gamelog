import Foundation
import Darwin

// A child exits at a real process boundary while leaving its fixture behind.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--interrupt" {
    let store = StartupRecoveryStore(root: URL(fileURLWithPath: CommandLine.arguments[2]))
    let workspace = try store.createWorkspace()
    try Data("interrupted".utf8).write(to: workspace.appendingPathComponent("GameLog.store"))
    if CommandLine.arguments[3] == "staged" { exit(73) }
    if CommandLine.arguments[3] == "validation" {
        try store.publish(workspace) { _ in exit(74) }
    }
    fatalError("unknown interruption point")
}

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
for (point, code) in [("staged", Int32(73)), ("validation", Int32(74))] {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    child.arguments = ["--interrupt", root.path, point]
    try child.run()
    child.waitUntilExit()
    try check(child.terminationReason == .exit && child.terminationStatus == code, "child did not exit at \(point)")
    try check(try Data(contentsOf: activeManifest) == previousManifest, "process exit at \(point) changed manifest")
    try check(try recovery.active()?.store == first.appendingPathComponent("GameLog.store"), "process exit at \(point) changed selection")
}
// Exercise the actual rename failure using an existing nonempty directory as
// destination. The rename must leave both the destination and source intact.
let renameSource = base.appendingPathComponent("rename-source")
let renameDestination = base.appendingPathComponent("rename-destination", isDirectory: true)
let destinationContents = renameDestination.appendingPathComponent("keep")
try Data("candidate".utf8).write(to: renameSource)
try fm.createDirectory(at: renameDestination, withIntermediateDirectories: false)
try Data("previous".utf8).write(to: destinationContents)
rejects({ try AtomicFile.commit(renameSource, to: renameDestination) }, "rename to nonempty directory succeeded")
try check(try Data(contentsOf: renameSource) == Data("candidate".utf8), "failed rename changed source")
try check(try Data(contentsOf: destinationContents) == Data("previous".utf8), "failed rename changed destination")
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
