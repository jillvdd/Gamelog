import Foundation

/// FIFO, suspension-based exclusion for live-store writes and snapshot capture.
/// Encoding a captured snapshot and network requests do not hold this gate.
final class LibraryIOGate: @unchecked Sendable {
    static let shared = LibraryIOGate()
    private let lock = NSLock()
    private var held = false
    private var epoch = 0
    private var backupReaders = 0
    var hasBackupReaders: Bool { lock.withLock { backupReaders > 0 } }
    func beginBackupRead() { lock.withLock { backupReaders += 1 } }
    func endBackupRead() { lock.withLock { backupReaders -= 1 } }
    var generation: Int { lock.withLock { epoch } }
    func invalidateQueuedWork() { lock.withLock { epoch &+= 1 } }
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        await withCheckedContinuation { continuation in
            let enter = lock.withLock { () -> Bool in
                if held { waiters.append(continuation); return false }
                held = true
                return true
            }
            if enter { continuation.resume() }
        }
    }

    func release() {
        let next = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            if waiters.isEmpty { held = false; return nil }
            return waiters.removeFirst()
        }
        next?.resume()
    }
}
