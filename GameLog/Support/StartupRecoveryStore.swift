import Foundation

/// A recovered library is published by replacing one small manifest. The
/// original library and all previous workspaces remain untouched.
struct StartupRecoveryStore {
    struct Selection {
        let store: URL
        let backupDirectory: URL

        /// iOS keeps backups visible in Files, while macOS keeps them beside
        /// the recovered store. Each recovered library gets its own journal.
        func backupDirectory(in documentsDirectory: URL?) -> URL {
            guard let documentsDirectory else { return backupDirectory }
            return documentsDirectory.appendingPathComponent("Backups", isDirectory: true)
                .appendingPathComponent("Recovered", isDirectory: true)
                .appendingPathComponent(store.deletingLastPathComponent().lastPathComponent, isDirectory: true)
        }
    }
    private struct Manifest: Codable { let workspace: String }
    enum Failure: Error { case invalidManifest, invalidWorkspace, missingStore }

    let root: URL
    let storeFilename: String
    private var manifest: URL { root.appendingPathComponent("active.json") }

    init(root: URL, storeFilename: String = "GameLog.store") {
        self.root = root.standardizedFileURL
        self.storeFilename = storeFilename
    }

    func createWorkspace() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// Call only after importing has finished; validation runs before publication.
    func publish(_ workspace: URL, validate: (URL) throws -> Void) throws {
        let selection = try selection(for: workspace.lastPathComponent)
        guard workspace.standardizedFileURL == selection.store.deletingLastPathComponent() else {
            throw Failure.invalidWorkspace
        }
        try validate(selection.store)
        // Validation is allowed to read the store, but not to substitute paths.
        _ = try self.selection(for: workspace.lastPathComponent)
        try AtomicFile.write(JSONEncoder().encode(Manifest(workspace: workspace.lastPathComponent)), to: manifest)
    }

    func active() throws -> Selection? {
        if (try? manifest.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw Failure.invalidManifest
        }
        guard FileManager.default.fileExists(atPath: manifest.path) else { return nil }
        let value: Manifest
        do { value = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifest)) }
        catch { throw Failure.invalidManifest }
        return try selection(for: value.workspace)
    }

    private func selection(for name: String) throws -> Selection {
        guard let id = UUID(uuidString: name), id.uuidString == name,
              !storeFilename.isEmpty, storeFilename != ".", storeFilename != "..",
              !storeFilename.contains("/") else { throw Failure.invalidWorkspace }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        let store = folder.appendingPathComponent(storeFilename)
        let backup = folder.appendingPathComponent("Backups", isDirectory: true)
        // Reject symlinks in the recovery root, workspace, store, and backup path.
        // Comparing against the resolved root also works when an ancestor of root
        // is itself a platform-managed symlink (for example /var on macOS).
        let resolvedRoot = root.resolvingSymlinksInPath()
        guard folder.resolvingSymlinksInPath().path == resolvedRoot.appendingPathComponent(name, isDirectory: true).path,
              store.resolvingSymlinksInPath().path == resolvedRoot.appendingPathComponent(name, isDirectory: true).appendingPathComponent(storeFilename).path,
              backup.resolvingSymlinksInPath().path == resolvedRoot.appendingPathComponent(name, isDirectory: true).appendingPathComponent("Backups", isDirectory: true).path else {
            throw Failure.invalidWorkspace
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: store.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw Failure.missingStore
        }
        return Selection(store: store, backupDirectory: backup)
    }
}
