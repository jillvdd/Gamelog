import Foundation
import Darwin

/// Only GameLog owns this subtree. Keep this process's exports alive while system
/// sharing/Quick Look may still be reading them; abandoned sessions are disposable.
enum AppTemporaryFiles {
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("com.abcleg.GameLog", isDirectory: true)
    static let directory: URL = {
        let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? String(ProcessInfo.processInfo.processIdentifier).write(to: url.appendingPathComponent(".owner"), atomically: true, encoding: .utf8)
        return url
    }()

    static func clearAbandonedSessions(in root: URL = root, keeping active: URL = directory) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for item in items where item.standardizedFileURL != active.standardizedFileURL {
            // Do not follow arbitrary directories or symlinks placed in our root.
            guard UUID(uuidString: item.lastPathComponent) != nil else { continue }
            if let text = try? String(contentsOf: item.appendingPathComponent(".owner"), encoding: .utf8),
               let pid = Int32(text), pid > 0, (kill(pid, 0) == 0 || errno == EPERM) { continue }
            try? fm.removeItem(at: item)
        }
    }
}
