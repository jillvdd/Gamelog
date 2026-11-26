import Foundation
import SwiftData
import SQLite3

/// 存量数据迁移（启动时调用、幂等）：平台旧名改名 + Logo 垂直默认档改写。
enum PlatformMigration {
    /// 默认存储文件 URL（macOS / iOS Application Support 目录下）。
    static var defaultStoreURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("default.store")
    }

    /// 尝试自愈默认存储（若文件存在）。
    @discardableResult
    static func sanitizeDefaultStore() -> Int {
        sanitizeDatabase(at: defaultStoreURL)
    }

    /// 检查并修复 SQLite 底层存储中的非空列异常（如轻量迁移/旧数据/异常写入遗留的 NULL 值）。
    ///
    /// ⚠️ **必须在 SwiftData 物化任何实体前运行**：
    /// CoreData 对声明为非可选的属性（如 `logoHorizontal`、`reviewTitle` 等）做严格校验。
    /// 一旦 SQLite 磁盘行里某列为 NULL，CoreData 故障（faulting）该行时会直接抛出
    /// `Row (pk = ...) for entity 'Game' is missing mandatory text data`，
    /// SwiftData 随之触发 `Fatal error: This model instance was invalidated because its backing data could no longer be found`，
    /// 并导致 SIGTRAP 崩溃，Swift 层面无法通过 `do/catch` 捕获。
    /// 
    /// 本方法通过 SQLite C API 幂等自愈，单次耗时 < 5ms。
    @discardableResult
    static func sanitizeDatabase(at url: URL?) -> Int {
        guard let url, url.isFileURL else { return 0 }
        let path = url.path
        guard FileManager.default.fileExists(atPath: path) else { return 0 }

        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return 0
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)

        var existingColumns = Set<String>()
        var infoStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(ZGAME);", -1, &infoStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(infoStmt) }
            while sqlite3_step(infoStmt) == SQLITE_ROW {
                if let cName = sqlite3_column_text(infoStmt, 1) {
                    existingColumns.insert(String(cString: cName))
                }
            }
        }
        guard !existingColumns.isEmpty else { return 0 }

        let columnDefaults: [(column: String, defaultExpr: String)] = [
            ("ZLOGOHORIZONTAL", "'leading'"),
            ("ZLOGOVERTICAL", "'bottom'"),
            ("ZLOGOSIZE", "'medium'"),
            ("ZREVIEWTITLE", "''"),
            ("ZREVIEWBODY", "''"),
            ("ZPLATFORM", "''"),
            ("ZSTATUS", "'completed'"),
            ("ZNAME", "''")
        ]
        let applicable = columnDefaults.filter { existingColumns.contains($0.column) }
        guard !applicable.isEmpty else { return 0 }

        let assignments = applicable.map { "\($0.column) = COALESCE(\($0.column), \($0.defaultExpr))" }
            .joined(separator: ",\n  ")
        let whereClause = applicable.map { "\($0.column) IS NULL" }.joined(separator: " OR ")
        let sql = "UPDATE ZGAME SET\n  \(assignments)\nWHERE \(whereClause);"

        var updateStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &updateStmt, nil) == SQLITE_OK else {
            return 0
        }
        defer { sqlite3_finalize(updateStmt) }

        var repaired = 0
        if sqlite3_step(updateStmt) == SQLITE_DONE {
            repaired = Int(sqlite3_changes(db))
            if repaired > 0 {
                NSLog("GameLog: PlatformMigration repaired \(repaired) corrupted row(s) in ZGAME")
            }
        }

        return repaired
    }

    private static let scheduleLock = NSLock()
    private static var hasScheduled = false

    static func scheduleIfNeeded(
        container: ModelContainer,
        force: Bool = false,
        onFailure: (@MainActor @Sendable (Error) -> Void)? = nil
    ) {
        guard container.configurations.first?.isStoredInMemoryOnly != true else { return }
        let shouldRun = scheduleLock.withLock { () -> Bool in
            if !force && hasScheduled { return false }
            hasScheduled = true
            return true
        }
        guard shouldRun else { return }
        Task.detached(priority: .utility) {
            await LibraryIOGate.shared.acquire()
            defer { LibraryIOGate.shared.release() }
            do {
                try migrate(in: ModelContext(container))
            } catch {
                NSLog("GameLog: PlatformMigration save failed: \(error)")
                if let onFailure {
                    await onFailure(error)
                }
            }
        }
    }

    /// 旧名 → 新名。
    static let renames: [String: String] = [
        "Switch": "Nintendo Switch",
        "Switch 2": "Nintendo Switch 2",
    ]

    /// 一次性迁移库内已存储的旧平台名 + Logo 垂直默认值。幂等，重复调用无害。
    ///
    /// Logo 垂直：beta 2.5 首次建模时默认档是 `center`，已随建模写进存量行；
    /// beta 2.6 起代码默认改 `bottom`，但改默认值救不了已固化的存量数据。
    /// 2026-08-28 用户定稿：默认靠下 → 把仍是 `center` 的存量行改写为 `bottom`。
    /// **只在 UserDefaults 标记未置位时跑一次**：之后用户在编辑页手动选「居中」
    /// 必须保持原样，不能被后续启动再次改写（一次性闸门，跑完即置位）。
    /// save 失败向上抛（调用方记日志不阻断启动）；此前 `try?` 吞错 = 迁移丢失。
    static func migrate(in context: ModelContext) throws {
        var changed = false

        // 平台改名覆盖**全部三处存储**：Completion.platform、Game.platform（主平台）、
        // PhysicalCopy.platform（持有记录）。此前只迁移 Completion，游戏与持有的旧名
        // 永远不同步——platformCounts 按原始字符串计数，同名两行（2026-09-05 审计）。
        // （Game.platformList 是计算属性，源头就是 completions+platform，改完源头即同步。）
        //
        // 2026-09-29 审计 P2：**不用一次性闸门**跳过本段 —— 导入的备份可能带着旧名进来，
        // 闸门会让那些名字永远改不过来。改法是「只取需要的行」：谓词把筛选交给 SQLite，
        // 三处存储各一次 `IN` 查询（命中通常 0 行），不再每启动把三张表整个物化进对象图。
        // 此前那是启动期最重的一笔开销：全库冷启动时它与首帧的全库 fetch 抢同一个连接。
        let oldNames = Array(renames.keys)
        let completions = try context.fetch(
            FetchDescriptor<Completion>(predicate: #Predicate { oldNames.contains($0.platform) })
        )
        do {
            for completion in completions {
                if let newName = renames[completion.platform], completion.platform != newName {
                    completion.platform = newName
                    changed = true
                }
            }
        }
        let gamesWithOldPlatform = try context.fetch(
            FetchDescriptor<Game>(predicate: #Predicate { oldNames.contains($0.platform) })
        )
        do {
            for game in gamesWithOldPlatform {
                if let newName = renames[game.platform], game.platform != newName {
                    game.platform = newName
                    changed = true
                }
            }
        }
        let copies = try context.fetch(
            FetchDescriptor<PhysicalCopy>(predicate: #Predicate { oldNames.contains($0.platform) })
        )
        do {
            for copy in copies {
                if let newName = renames[copy.platform], copy.platform != newName {
                    copy.platform = newName
                    changed = true
                }
            }
        }

        // localId 幂等回填（2026-10-02 §93）：旧库的行 `localId == nil`，而它现在是
        // 记录↔条目的绑定键（备份往返按它挂接）。只取需要的行（命中通常 0 行），
        // 新行在 `Game.init` 已当场赋值。与上面平台改名同一条纪律：不用一次性闸门 ——
        // 导入的备份可能带 nil 进来（由 applyGame 兜底，此处再兜一层）。
        let gamesWithoutID = try context.fetch(
            FetchDescriptor<Game>(predicate: #Predicate { $0.localId == nil })
        )
        do {
            for game in gamesWithoutID {
                game.localId = UUID()
                changed = true
            }
        }

        // ExternalGameRecord 的 nintendo/BEE 改名在 SwiftData 层按谓词补齐，避免容器打开后再裸写 SQLite。
        let beeRecords = try context.fetch(
            FetchDescriptor<ExternalGameRecord>(
                predicate: #Predicate {
                    $0.providerRaw == "nintendo" && $0.platformRaw == "BEE" && $0.platform == "Nintendo Switch"
                }
            )
        )
        for record in beeRecords {
            record.platform = "Nintendo Switch 2"
            changed = true
        }

        // Refresh LinkedAccount credentialState against local Keychain so restored or
        // migrated accounts never claim `.active` when their Keychain credential is missing.
        let skipCredentialRefresh: Bool = {
            #if DEBUG
            return ProcessInfo.processInfo.arguments.contains("--gamelog-preview-demo")
                || ProcessInfo.processInfo.arguments.contains("-gamelog-preview-demo")
            #else
            return false
            #endif
        }()
        if !skipCredentialRefresh {
            let accounts = try context.fetch(FetchDescriptor<LinkedAccount>())
            for account in accounts {
                let before = account.credentialState
                AccountCredentialStore.refreshCredentialState(of: account)
                if account.credentialState != before {
                    changed = true
                }
            }
        }

        // 迁移幂等（改动前后值相等时不重复标记），但 save 失败必须暴露：闸门/重跑语义
        // 依赖 save 真正落盘。静默 `try?` 会让用户以为已迁移（2026-09-05 审计）。
        // 失败时抛给调用方（启动迁移调用点 catch 记日志，不阻断启动）。
        if changed { BackupDirty.mark(); try context.save() }
    }
}
