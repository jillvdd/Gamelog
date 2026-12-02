import Foundation
#if os(macOS)
import AppKit
#endif

/// 数据库文件位置。
///
/// macOS 是非沙盒应用：SwiftData 默认库落在**全用户共享**的
/// `~/Library/Application Support/default.store`。任何非沙盒工具、旧脚本或一次误操作
/// 都可能替换/清空它 —— 2026-08-17、2026-10-02、2026-10-21 三次「打开就空库」
/// 都发生在同一个全局文件上。现在迁到 app 专属目录，首次启动把旧库整体 rename 过来
/// （同卷瞬时完成，8GB 外置封面目录不拷贝）。
///
/// iOS 是沙盒应用，默认路径本来就专属，保持不动（`Prepare` 不参与 iOS 启动链）。
enum StoreLocation {

    #if DEBUG
    private static var testRootArgumentIndex: Int? {
        ProcessInfo.processInfo.arguments.firstIndex {
            $0 == "--gamelog-test-root" || $0 == "-gamelog-test-root"
        }
    }

    static var hasTestRootArgument: Bool { testRootArgumentIndex != nil }

    static var testRootDirectory: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = testRootArgumentIndex, index + 1 < arguments.count else { return nil }
        let path = arguments[index + 1]
        guard !path.isEmpty, !path.hasPrefix("-") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    #endif

    static var appSupportDirectory: URL {
        #if DEBUG
        if let testRootDirectory {
            return testRootDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var recoveredLibrariesDirectory: URL {
        appSupportDirectory.appendingPathComponent("GameLog", isDirectory: true)
            .appendingPathComponent("RecoveredLibraries", isDirectory: true)
    }

    /// 旧版全局默认库（macOS 迁移来源）。
    static var legacyStoreURL: URL {
        appSupportDirectory.appendingPathComponent("default.store")
    }

    /// app 专属库（macOS）。
    static var dedicatedStoreURL: URL {
        appSupportDirectory
            .appendingPathComponent("GameLog", isDirectory: true)
            .appendingPathComponent("GameLog.store")
    }

    #if os(macOS)
    /// 启动时调用一次：确保新库就位，返回本次应打开的 store URL。
    /// - 新库已存在 → 直接用（旧库即使还在也不再碰）；
    /// - 只有旧库 → 迁移；失败则继续用旧库，下次启动重试；
    /// - 都没有 → 全新安装，返回新库路径（由 ModelContainer 创建）。
    static func prepare() -> URL { prepare(in: appSupportDirectory) }

    /// 可注入基目录的实现（DataSmokeTest 在临时目录里演练同一套 rename 逻辑）。
    static func prepare(in base: URL) -> URL {
        let dedicated = base.appendingPathComponent("GameLog", isDirectory: true)
            .appendingPathComponent("GameLog.store")
        let legacy = base.appendingPathComponent("default.store")
        let fm = FileManager.default

        if fm.fileExists(atPath: dedicated.path) {
            if fm.fileExists(atPath: legacy.path) {
                // 迁移成功后旧库不应再出现；出现说明有旧版本/旧脚本又写了一份。
                // 不删（可能是用户数据），但绝不优先它。
                NSLog("GameLog: legacy store still exists at \(legacy.path); using dedicated store")
            }
            return dedicated
        }
        guard fm.fileExists(atPath: legacy.path) else {
            try? fm.createDirectory(at: dedicated.deletingLastPathComponent(), withIntermediateDirectories: true)
            return dedicated
        }

        // 另一个实例还开着旧库：这一轮不搬（两个进程各写一份状态比空库更糟），
        // 用旧库启动，等旧实例退出后下次再迁。
        if hasOtherRunningInstance() {
            NSLog("GameLog: another instance is running; defer store migration")
            return legacy
        }

        // 两个实例在毫秒级内同时冷启动时，上面的检查可能都放行。flock 让迁移串行化，
        // 锁内重新检查目标状态 —— 后到者看到主库已就位就直接用它，绝不回退到已被搬走的旧路径。
        return withMigrationLock(in: base) {
            if fm.fileExists(atPath: dedicated.path) { return dedicated }
            guard fm.fileExists(atPath: legacy.path) else { return dedicated }
            do {
                try migrate(from: legacy, to: dedicated)
                NSLog("GameLog: store migrated to \(dedicated.path)")
                return dedicated
            } catch {
                NSLog("GameLog: store migration failed (\(error)); continue with legacy store")
                // 另一个进程可能刚好完成了迁移（本进程的 move 因源已消失而失败）：
                // 主库在谁手里就用谁，不能拿着已被搬空的旧路径开新库。
                return fm.fileExists(atPath: dedicated.path) ? dedicated : legacy
            }
        }
    }

    /// 迁移互斥锁（同卷 `.GameLog-store-migration.lock`）。记录锁随 fd 关闭/进程退出
    /// 自动释放，崩溃不会留下死锁；拿不到锁时退回无锁路径（与旧行为一致，不阻断启动）。
    private static func withMigrationLock(in base: URL, _ body: () -> URL) -> URL {
        let lockURL = base.appendingPathComponent(".GameLog-store-migration.lock")
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return body() }
        defer { Darwin.close(fd) }
        var lock = Darwin.flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = 0
        lock.l_len = 0
        guard fcntl(fd, F_SETLKW, &lock) == 0 else { return body() }
        return body()
    }

    /// 同卷 rename。提交顺序：外置图目录 → -wal → -shm → **主库最后**。
    /// 主库出现在新位置 = 迁移完成：中途崩溃时下次启动看到「新库不存在」会继续搬，
    /// 不会把缺 WAL / 缺外置图的半套当成已完成。任何一步失败都反向搬回已完成项。
    static func migrate(from legacy: URL, to dedicated: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dedicated.path) else { return }
        try fm.createDirectory(at: dedicated.deletingLastPathComponent(),
                               withIntermediateDirectories: true)

        let legacySupport = legacy.deletingLastPathComponent()
            .appendingPathComponent(".default_SUPPORT", isDirectory: true)
        let dedicatedSupport = dedicated.deletingLastPathComponent()
            .appendingPathComponent(".GameLog_SUPPORT", isDirectory: true)

        var pairs: [(src: URL, dst: URL)] = []
        if fm.fileExists(atPath: legacySupport.path) {
            guard !fm.fileExists(atPath: dedicatedSupport.path) else {
                throw StoreLocationError.supportDirectoryConflict(dedicatedSupport.path)
            }
            pairs.append((legacySupport, dedicatedSupport))
        }
        // 两侧都有外置图目录是**真冲突**（上面已放弃）；只有目标侧有、源侧没有 =
        // 上次迁移搬完图目录后中途崩溃（主库还没到）。续搬即可，不能报冲突退回旧库 ——
        // 旧库此时已经找不到自己的图了。
        for suffix in ["-wal", "-shm"] {
            let src = URL(fileURLWithPath: legacy.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            pairs.append((src, URL(fileURLWithPath: dedicated.path + suffix)))
        }
        pairs.append((legacy, dedicated))

        var completed: [(src: URL, dst: URL)] = []
        for pair in pairs {
            do {
                try fm.moveItem(at: pair.src, to: pair.dst)
                completed.append(pair)
            } catch {
                for done in completed.reversed() {
                    try? fm.moveItem(at: done.dst, to: done.src)
                }
                throw error
            }
        }
    }

    private static func hasOtherRunningInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != selfPID }
    }
    #endif
}

enum StoreLocationError: Error, CustomStringConvertible {
    /// 新旧外置图目录同时存在：不做合并（两边都可能有图），整次迁移放弃。
    case supportDirectoryConflict(String)

    var description: String {
        switch self {
        case .supportDirectoryConflict(let path):
            return "StoreLocation.supportDirectoryConflict(\(path))"
        }
    }
}
