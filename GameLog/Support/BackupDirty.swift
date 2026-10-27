import Foundation

/// Persist intent before a live save. A revision prevents a completed old backup
/// from clearing a newer change made while that backup was being encoded.
enum BackupDirty {
    private static let lock = NSLock()
    private static let revisionKey = "backup.dirtyRevision"
    private static let pendingKey = "backup.pendingWrite"

    static var revision: Int { lock.withLock { UserDefaults.standard.integer(forKey: revisionKey) } }
    static var isPending: Bool { lock.withLock { UserDefaults.standard.bool(forKey: pendingKey) } }

    static func mark() {
        lock.withLock {
            let previous = UserDefaults.standard.integer(forKey: revisionKey)
            UserDefaults.standard.set(previous == Int.max ? 1 : previous + 1, forKey: revisionKey)
            UserDefaults.standard.set(true, forKey: pendingKey)
        }
    }

    static func clear(ifRevision revision: Int) {
        lock.withLock {
            guard UserDefaults.standard.integer(forKey: revisionKey) == revision else { return }
            UserDefaults.standard.set(false, forKey: pendingKey)
        }
    }
}
