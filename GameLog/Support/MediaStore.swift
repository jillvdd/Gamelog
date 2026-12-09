import CryptoKit
import Foundation

/// Self-managed content-addressed immutable media store.
/// Layout: `<root>/<sha256[0..<2]>/<sha256>.<ext>`
enum MediaStore {
    struct GCResult: Sendable {
        let removedCount: Int
        let freedBytes: Int64
    }

    private static let lock = NSLock()
    private static var _overrideRoot: URL?

    /// Isolated test root override; nil uses `StoreLocation.appSupportDirectory/GameLog/Media`.
    static var overrideRoot: URL? {
        get { lock.withLock { _overrideRoot } }
        set { lock.withLock { _overrideRoot = newValue } }
    }

    static var rootDirectory: URL {
        if let override = overrideRoot { return override }
        return StoreLocation.appSupportDirectory
            .appendingPathComponent("GameLog", isDirectory: true)
            .appendingPathComponent("Media", isDirectory: true)
    }

    private static let knownExtensions = ["png", "jpg", "webp", "heic", "gif", "bin"]

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isValidHash(_ hash: String) -> Bool {
        hash.count == 64 && hash.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66)
        }
    }

    static func imageExtension(for data: Data) -> String {
        let prefix = [UInt8](data.prefix(12))
        if prefix.count >= 8,
           prefix[0] == 0x89, prefix[1] == 0x50, prefix[2] == 0x4E, prefix[3] == 0x47,
           prefix[4] == 0x0D, prefix[5] == 0x0A, prefix[6] == 0x1A, prefix[7] == 0x0A {
            return "png"
        }
        if prefix.count >= 3, prefix[0] == 0xFF, prefix[1] == 0xD8, prefix[2] == 0xFF {
            return "jpg"
        }
        if prefix.count >= 12,
           prefix[0] == 0x52, prefix[1] == 0x49, prefix[2] == 0x46, prefix[3] == 0x46,
           prefix[8] == 0x57, prefix[9] == 0x45, prefix[10] == 0x42, prefix[11] == 0x50 {
            return "webp"
        }
        if prefix.count >= 3, prefix[0] == 0x47, prefix[1] == 0x49, prefix[2] == 0x46 {
            return "gif"
        }
        if prefix.count >= 12,
           prefix[4] == 0x66, prefix[5] == 0x74, prefix[6] == 0x79, prefix[7] == 0x70 {
            let brand = String(bytes: prefix[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) {
                return "heic"
            }
        }
        return "bin"
    }

    @discardableResult
    static func put(_ data: Data) throws -> String {
        let hash = sha256Hex(data)
        if let existing = url(for: hash) {
            // Migration can discard its legacy BLOB after this call returns.
            if try !matchesHash(at: existing, hash: hash) {
                try AtomicFile.write(data, to: existing)
            }
            return hash
        }
        let target = rootDirectory.appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
            .appendingPathComponent("\(hash).\(imageExtension(for: data))")
        try AtomicFile.write(data, to: target)
        return hash
    }

    static func matchesHash(at url: URL, hash: String) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while true {
            let consumed = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { return false }
                digest.update(data: chunk)
                return true
            }
            if !consumed { break }
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined() == hash
    }

    /// Installs a validated archive entry, repairing an existing damaged file in place.
    static func installArchiveMedia(_ data: Data, expectedHash: String) throws {
        guard sha256Hex(data) == expectedHash else { throw CocoaError(.fileReadCorruptFile) }
        if let existing = url(for: expectedHash) {
            try AtomicFile.write(data, to: existing)
        } else {
            _ = try put(data)
        }
    }

    static func url(for hash: String) -> URL? {
        guard isValidHash(hash) else { return nil }
        let fm = FileManager.default
        let subdir = rootDirectory.appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
        for ext in knownExtensions {
            let candidate = subdir.appendingPathComponent("\(hash).\(ext)")
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func data(for hash: String) -> Data? {
        guard let fileURL = url(for: hash) else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    static func exists(_ hash: String) -> Bool {
        url(for: hash) != nil
    }

    static func size(for hash: String) -> Int64 {
        guard let fileURL = url(for: hash),
              let vals = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) else {
            return 0
        }
        return Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
    }

    static func gc(keeping activeHashes: Set<String>, graceSeconds: TimeInterval = 60) -> GCResult {
        let fm = FileManager.default
        let root = rootDirectory
        guard fm.fileExists(atPath: root.path),
              let enumerator = fm.enumerator(
                  at: root,
                  includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return GCResult(removedCount: 0, freedBytes: 0)
        }
        let cutoff = Date().addingTimeInterval(-graceSeconds)
        var removed = 0
        var freed: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
            ), vals.isRegularFile == true else { continue }
            let hash = fileURL.deletingPathExtension().lastPathComponent
            guard isValidHash(hash), !activeHashes.contains(hash) else { continue }
            let mtime = vals.contentModificationDate ?? .distantPast
            guard mtime < cutoff else { continue }
            let bytes = Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? 0)
            if (try? fm.removeItem(at: fileURL)) != nil {
                removed += 1
                freed += bytes
            }
        }
        return GCResult(removedCount: removed, freedBytes: freed)
    }
}
