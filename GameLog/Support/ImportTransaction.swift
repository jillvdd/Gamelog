import Foundation

/// A durable recovery anchor. An interrupted batch import is never accepted as
/// a normal nonempty library on the next launch.
struct ImportTransaction: Codable {
    enum Phase: String, Codable { case applying, committed }
    let id: UUID
    let snapshot: URL
    let sourceDirectory: URL
    var phase: Phase

    static func location(in directory: URL) -> URL {
        directory.appendingPathComponent("GameLog-import-transaction.json")
    }

    static func load(in directory: URL) throws -> ImportTransaction? {
        let file = location(in: directory)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        // A transaction may only reference this backup directory, never a path
        // supplied by an imported backup or an arbitrary external URL.
        guard value.snapshot.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
              value.sourceDirectory.deletingLastPathComponent().lastPathComponent == ".imports",
              value.sourceDirectory.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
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
        try? FileManager.default.removeItem(at: sourceDirectory)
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
