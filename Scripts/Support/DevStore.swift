// 开发脚本的 store 入口守卫：默认只操作 live 库的克隆副本，绝不误写真实库。
//
// 规则：
// - 不给 --store：自动发现 live 库（GameLog 专属新路径优先，其次旧 default.store），
//   用 APFS clone 复制出本次工作副本（同卷零额外空间），脚本只改副本。
// - --store <path>：显式库路径；若指向 live 库还必须加 --allow-live。
// - --allow-live：确认直接改 live 库。
// - live 库正在被 GameLog 使用时一律拒绝（加不加 --allow-live 都一样）：
//   打开/复制活动中的 SQLite 可能得到不一致快照，等用户退 app 的代价远小于毁库。
//
// 副本布局：~/Library/Application Support/GameLog-backups/dev-work-<时间>/<原文件名>
// 外置图目录 `.＜原文件名＞_SUPPORT`、-wal、-shm 一并复制并保持命名对应
// （Core Data 的外置图目录名由 store 文件名推导，改名会找不到图）。
import AppKit
import Foundation

enum DevStore {
    static let bundleID = "com.abcleg.GameLog"

    static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var dedicatedURL: URL {
        appSupport.appendingPathComponent("GameLog/GameLog.store")
    }
    static var legacyURL: URL {
        appSupport.appendingPathComponent("default.store")
    }

    enum Failure: Error, CustomStringConvertible {
        case appRunning
        case storeNotFound(String)
        case liveRequiresFlag(String)
        case copyFailed(String)

        var description: String {
            switch self {
            case .appRunning:
                return "GameLog 正在运行。请先完全退出 app 再跑脚本（活动中的 SQLite 不能安全打开/复制）。"
            case .storeNotFound(let path):
                return "找不到 store：\(path)。用 --store <path> 指定现有库。"
            case .liveRequiresFlag(let path):
                return "--store 指向正在使用的 live 库：\(path)\n"
                    + "  · 想安全操作：去掉 --store（自动克隆副本），或\n"
                    + "  · 确认要直接改 live：加 --allow-live（app 必须先退出）。"
            case .copyFailed(let message):
                return "复制工作副本失败：\(message)"
            }
        }
    }

    /// 解析并返回本次要打开的 store；从 `args` 中摘掉脚本自己消费的选项。
    /// 剩余参数（如 BulkArtworkFill 的 API key 位置参数）原样留给调用方。
    static func resolve(_ args: inout [String]) throws -> URL {
        var explicit: URL?
        var allowLive = false
        var kept: [String] = []
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--allow-live":
                allowLive = true
            case "--store":
                i += 1
                guard i < args.count else {
                    throw Failure.storeNotFound("--store 后面缺少路径")
                }
                explicit = URL(fileURLWithPath: args[i]).standardizedFileURL
            default:
                kept.append(args[i])
            }
            i += 1
        }
        args = kept

        if let explicit {
            guard FileManager.default.fileExists(atPath: explicit.path) else {
                throw Failure.storeNotFound(explicit.path)
            }
            if isLive(explicit) {
                if !allowLive { throw Failure.liveRequiresFlag(explicit.path) }
                // 只有活库需要「app 已退出」：改一份自己的副本不受 app 运行影响。
                try requireAppNotRunning()
            }
            say("store: \(explicit.path)\(isLive(explicit) ? "  ⚠️ LIVE（直接写入）" : "（副本）")")
            return explicit
        }

        let live = discoverLive()
        try requireAppNotRunning()
        let copy = try cloneForWork(from: live)
        say("live 库: \(live.path)")
        say("本次操作副本: \(copy.path)")
        say("脚本不会写 live；确认结果后，可加 --allow-live 直接对 live 重跑。")
        return copy
    }

    static func isLive(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path == dedicatedURL.standardizedFileURL.path
            || path == legacyURL.standardizedFileURL.path
    }

    private static func discoverLive() -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: dedicatedURL.path) { return dedicatedURL }
        return legacyURL
    }

    private static func requireAppNotRunning() throws {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { !$0.isTerminated }
        if running { throw Failure.appRunning }
    }

    private static func cloneForWork(from source: URL) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else {
            throw Failure.storeNotFound(source.path)
        }
        let stamp = Self.stamp()
        let dir = appSupport.appendingPathComponent(
            "GameLog-backups/dev-work-\(stamp)", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw Failure.copyFailed(String(describing: error))
        }

        let name = source.lastPathComponent
        let dest = dir.appendingPathComponent(name)
        let srcDir = source.deletingLastPathComponent()
        let supportName = ".\(source.deletingPathExtension().lastPathComponent)_SUPPORT"
        let items: [(URL, URL)] = [
            (source, dest),
            (URL(fileURLWithPath: source.path + "-wal"),
             URL(fileURLWithPath: dest.path + "-wal")),
            (URL(fileURLWithPath: source.path + "-shm"),
             URL(fileURLWithPath: dest.path + "-shm")),
            (srcDir.appendingPathComponent(supportName),
             dir.appendingPathComponent(supportName)),
        ]
        for (src, dst) in items where fm.fileExists(atPath: src.path) {
            do {
                try cloneItem(src, dst)
            } catch {
                throw Failure.copyFailed("\(src.lastPathComponent): \(error)")
            }
        }
        return dest
    }

    private static func cloneItem(_ src: URL, _ dst: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        // APFS clone：同卷零额外空间、瞬时完成（8GB 外置封面目录不必真拷）。
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_RECURSIVE)
        if copyfile(src.path, dst.path, nil, flags) == 0 { return }
        try fm.copyItem(at: src, to: dst)
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(UUID().uuidString.prefix(4))
        return "\(formatter.string(from: Date()))-\(suffix)"
    }

    private static func say(_ message: String) {
        print(message)
        fflush(stdout)
    }
}
