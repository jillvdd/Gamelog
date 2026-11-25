import Foundation
import SwiftData
import SQLite3
import Darwin

struct DatabaseSnapshot {
    let directory: URL
    let store: URL

    static func supportDirectory(for store: URL) -> URL {
        store.deletingLastPathComponent().appendingPathComponent(
            ".\(store.deletingPathExtension().lastPathComponent)_SUPPORT", isDirectory: true)
    }

    /// Caller holds LibraryIOGate; UI autosave is disabled. sqlite3_backup includes
    /// committed WAL data, and the external-data tree is cloned before writers resume.
    static func capture(store source: URL, in root: URL = AppTemporaryFiles.directory) throws -> DatabaseSnapshot {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("read-copy-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        do {
            var input: OpaquePointer?
            var output: OpaquePointer?
            guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if let input { sqlite3_close(input) }
                throw failure("open source")
            }
            defer { sqlite3_close(input) }
            sqlite3_busy_timeout(input, 5000)
            guard sqlite3_open(destination.path, &output) == SQLITE_OK else {
                if let output { sqlite3_close(output) }
                throw failure("open snapshot")
            }
            defer { sqlite3_close(output) }
            sqlite3_busy_timeout(output, 5000)
            guard let backup = sqlite3_backup_init(output, "main", input, "main") else { throw failure("begin snapshot") }
            var status = SQLITE_OK
            var busyRetries = 0
            while true {
                status = sqlite3_backup_step(backup, 256)
                if status == SQLITE_OK { continue }
                if status == SQLITE_BUSY || status == SQLITE_LOCKED {
                    busyRetries += 1
                    if busyRetries > 100 { break }
                    usleep(50_000)
                    continue
                }
                break
            }
            let finished = sqlite3_backup_finish(backup)
            guard status == SQLITE_DONE, finished == SQLITE_OK else { throw failure("copy snapshot") }
            let support = supportDirectory(for: source)
            if fm.fileExists(atPath: support.path) {
                try clone(support, to: supportDirectory(for: destination))
            }
            return DatabaseSnapshot(directory: directory, store: destination)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    /// APFS copy-on-write when available, regular copying as a portable fallback.
    static func clone(_ source: URL, to destination: URL) throws {
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_RECURSIVE)
        if copyfile(source.path, destination.path, nil, flags) == 0 { return }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
    }

    private static func failure(_ stage: String) -> NSError {
        NSError(domain: "GameLog.DatabaseSnapshot", code: 1, userInfo: [NSLocalizedDescriptionKey: stage])
    }
}
