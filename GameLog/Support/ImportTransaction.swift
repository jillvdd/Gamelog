import Foundation

/// A durable recovery anchor. An interrupted batch import is never accepted as
/// a normal nonempty library on the next launch.
struct ImportTransaction: Codable {
    enum Phase: String, Codable { case applying, committed }
    let id: UUID
    /// Single-component filename inside the active backup directory.
    /// Persisting filenames rather than absolute URLs survives iOS container UUID rotations
    /// and `/var` vs `/private/var` symlink differences across launches.
    let snapshotFilename: String
    /// Single-component workspace directory name inside `<backupDir>/.imports/`.
    let sourceWorkspaceName: String
    var phase: Phase

    private enum CodingKeys: String, CodingKey {
        case id
        case snapshotFilename
        case sourceWorkspaceName
        case phase
        // Legacy keys from absolute-URL format.
        case snapshot
        case sourceDirectory
    }

    init(id: UUID, snapshotFilename: String, sourceWorkspaceName: String, phase: Phase) {
        self.id = id
        self.snapshotFilename = snapshotFilename
        self.sourceWorkspaceName = sourceWorkspaceName
        self.phase = phase
    }

    init(id: UUID, snapshot: URL, sourceDirectory: URL, phase: Phase) {
        self.id = id
        self.snapshotFilename = snapshot.lastPathComponent
        self.sourceWorkspaceName = sourceDirectory.lastPathComponent
        self.phase = phase
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        phase = try container.decode(Phase.self, forKey: .phase)
        if let snapshotFilename = try container.decodeIfPresent(String.self, forKey: .snapshotFilename),
           let sourceWorkspaceName = try container.decodeIfPresent(String.self, forKey: .sourceWorkspaceName) {
            guard Self.isSafeComponent(snapshotFilename), Self.isSafeComponent(sourceWorkspaceName) else {
                throw BackupValidation.fail("recovery journal")
            }
            self.snapshotFilename = snapshotFilename
            self.sourceWorkspaceName = sourceWorkspaceName
            return
        }
        // Fallback for transactions written before relative-component encoding.
        let legacySnapshot = try container.decode(URL.self, forKey: .snapshot)
        let legacySourceDir = try container.decode(URL.self, forKey: .sourceDirectory)
        let snapName = legacySnapshot.lastPathComponent
        let workspaceName = legacySourceDir.lastPathComponent
        guard legacySourceDir.deletingLastPathComponent().lastPathComponent == ".imports",
              Self.isSafeComponent(snapName), Self.isSafeComponent(workspaceName) else {
            throw BackupValidation.fail("recovery journal")
        }
        self.snapshotFilename = snapName
        self.sourceWorkspaceName = workspaceName
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(snapshotFilename, forKey: .snapshotFilename)
        try container.encode(sourceWorkspaceName, forKey: .sourceWorkspaceName)
        try container.encode(phase, forKey: .phase)
    }

    private static func isSafeComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
    }

    func snapshotURL(in directory: URL) -> URL {
        directory.resolvingSymlinksInPath().appendingPathComponent(snapshotFilename)
    }

    func sourceDirectoryURL(in directory: URL) -> URL {
        directory.resolvingSymlinksInPath()
            .appendingPathComponent(".imports", isDirectory: true)
            .appendingPathComponent(sourceWorkspaceName, isDirectory: true)
    }

    static func location(in directory: URL) -> URL {
        directory.appendingPathComponent("GameLog-import-transaction.json")
    }

    static func load(in directory: URL) throws -> ImportTransaction? {
        let file = location(in: directory)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        let resolvedDir = directory.resolvingSymlinksInPath().standardizedFileURL
        let snapParent = value.snapshotURL(in: directory).deletingLastPathComponent().standardizedFileURL
        let importsDir = value.sourceDirectoryURL(in: directory).deletingLastPathComponent()
        guard snapParent == resolvedDir,
              importsDir.lastPathComponent == ".imports",
              importsDir.deletingLastPathComponent().standardizedFileURL == resolvedDir else {
            throw BackupValidation.fail("recovery journal")
        }
        return value
    }

    func save(in directory: URL) throws {
        try AtomicFile.write(JSONEncoder().encode(self), to: Self.location(in: directory))
    }

    func commit(in directory: URL) throws {
        var committed = self
        committed.phase = .committed
        try committed.save(in: directory)
        // If cleanup fails, the durable committed marker still prevents rolling
        // back an import which has already been reported as successful.
        try? FileManager.default.removeItem(at: Self.location(in: directory))
        try? FileManager.default.removeItem(at: sourceDirectoryURL(in: directory))
    }

    static func stage(source: URL, requestAccess: Bool, in directory: URL) throws -> URL {
        let granted = requestAccess ? source.startAccessingSecurityScopedResource() : false
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        let workspace = directory.appendingPathComponent(".imports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let destination = workspace.appendingPathComponent("source.json")
        do { try DatabaseSnapshot.clone(source, to: destination); return destination }
        catch { try? FileManager.default.removeItem(at: workspace); throw error }
    }
}
