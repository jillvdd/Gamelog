import Foundation
import SwiftData

/// 后台流式备份写入器：在 ModelActor 的后台上下文里 fetch 全库并**逐游戏分片编码**，
/// 边编边写文件（FileHandle），任何时刻内存里只有一个游戏的 JSON 片段。
///
/// 2026-08-29 性能改造：旧路径 BackupManager.encode 在主线程一次性产出 771MB Data
/// （DTO 树 + base64 膨胀 + JSON 缓冲，峰值 ~2GB），大库下编辑保存后 3 秒必卡死、
/// iOS 退后台兜底写盘直接被系统终止。本类型把这些全部移出主线程。
///
/// 输出格式与 BackupDTO 完全兼容（标准 JSON、日期 ISO8601），JSONDecoder /
/// decodeAndReplace 可直接读取；差异仅在无 prettyPrinted 空白（JSON 语义无影响，文件更小）。
/// 字段映射与 BackupManager.encode 共用 GameDTO(from:)（Support/Game+Backup.swift），
/// 由构造保证一致——DataSmokeTest 的「双路径输出一致」断言兜底。
@ModelActor
actor BackupWriter {

    /// 一次取多少款游戏（见 `writeStreamingBackup` 的 games 段：内存峰值 = 一批的外置图 Data）。
    static let backupBatchSize = 32

    /// 流式写整个备份到 url。返回写入字节数。
    /// - 顶层结构按 BackupDTO 字段顺序手拼：version / exportedAt / groups / accounts / games /
    ///   records / username / avatarBase64 / iconBase64 / bannerTitle / bannerSubtitle / bannerBackgroundBase64
    /// - groups 与 accounts 数组一次编码（体量小）；games **逐个**编码写盘（单游戏峰值 ~几十 MB）
    /// - 头像/图标/横幅背景 PNG 由调用方传入（后台读文件），base64 后写盘
    /// Always stage beside the destination and atomically replace it. `atomic` is
    /// retained for source compatibility; the non-sandboxed macOS target also uses
    /// this safe path for NSSavePanel exports.
    func writeStreamingBackup(to url: URL,
                              username: String?,
                              avatarPNG: Data?,
                              iconPNG: Data?,
                              bannerTitle: String? = nil,
                              bannerSubtitle: String? = nil,
                              bannerBackgroundPNG: Data? = nil,
                              preferences: BackupPreferences? = nil,
                              atomic: Bool = true,
                              shouldCommit: (@Sendable () -> Bool)? = nil) async throws -> Int {
        // 上一轮若中途抛错，故障物化的封面还挂在本上下文对象图里；开头回滚一次清账
        // （只读用途的上下文，无未提交改动可丢）。
        modelContext.rollback()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]

        // 分页键前置整理（2026-10-02 §93 回填 + 2026-10-21 分页修复）。
        //
        // localId 是记录绑定键，也是本函数稳定的分页排序键（UUID，无 collation）。旧实现按
        // (createdAt, name) 分页：SortDescriptor 对 name 大小写不敏感，而 #Predicate 的
        // `name >` 是二进制比较，页边界那一族只有大小写差异的游戏会重复出现、把别的游戏挤
        // 出结果集 —— 2026-10-21 实测 650 款真实库只写出 526 条（2 条重复、126 款缺失）。
        //
        // localId 必须唯一，以保证排序稳定并正确绑定记录；先全量取一遍 id
        //（propertiesToFetch 只读这一列，不 fault 外置封面）：
        // 1) nil → 补新 UUID（不补的行永远无法与记录绑定）；
        // 2) 重复 → 保留先到者、后来者换新 UUID（与导入侧 seenGameLocalIds 同一纪律）；
        // 3) 记下修复后的全库 id 集合 startIDs，写完逐一对账（见 games 段末尾）。
        // save 失败必须抛：写一份缺绑定键的备份 = 静默丢用户数据，宁可本次导出失败。
        var idDescriptor = FetchDescriptor<Game>()
        idDescriptor.propertiesToFetch = [\.localId]
        let allGames = try modelContext.fetch(idDescriptor)
        var startIDs = Set<UUID>(minimumCapacity: allGames.count)
        var repairedIDs = false
        for game in allGames {
            if game.localId == nil {
                game.localId = UUID()
                repairedIDs = true
            }
            let id = game.localId!
            if !startIDs.insert(id).inserted {
                let replacement = UUID()
                game.localId = replacement
                startIDs.insert(replacement)
                repairedIDs = true
            }
        }
        if repairedIDs { try modelContext.save() }

        // 先写临时文件、成功后原子换名：中途被杀只留孤儿临时件，目标文件（旧备份）完好。
        let tmpURL = url.deletingLastPathComponent()
            .appendingPathComponent(".autobackup-tmp-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        // 目录必须先存在。iOS 的 `Documents/Backups` 此前**没有任何代码创建过它**
        //（macOS 侧靠 `UserCustomization.supportDir` 的懒建目录侥幸覆盖），全新安装的 iPhone
        // 上第一次导入/第一次自动备份必失败：`createFile` 在缺目录时只返回 false 且被忽略，
        // 紧接着 `FileHandle(forWritingTo:)` 抛 NSCocoaErrorDomain Code=4「文件不存在」，
        // 真因被盖成「备份文件无效或已损坏」（2026-09-30 真机排查）。
        try FileManager.default.createDirectory(
            at: tmpURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 返回值必须看：实测 `createFile` 会把已存在的目标**清空**（直写分支靠这一点截断旧备份），
        // 而在缺目录/不可写时返回 false —— 忽略它就是把真实原因换成一句误导性的「文件不存在」。
        guard FileManager.default.createFile(atPath: tmpURL.path, contents: nil) else {
            throw BackupWriterError.cannotCreate(path: tmpURL.path)
        }
        let fh = try FileHandle(forWritingTo: tmpURL)
        var closed = false
        func closeFH() {
            guard !closed else { return }
            closed = true
            try? fh.close()
        }
        defer { closeFH() }
        var total = 0

        func write(_ data: Data) throws {
            try fh.write(contentsOf: data)
            total += data.count
        }

        // 头
        try write(Data("{\"version\":1,\"exportedAt\":".utf8))
        try write(try encoder.encode(Date.now))
        try write(Data(",".utf8))

        if let history = try TransferHistory.load(in: modelContext) {
            try write(Data("\"history\":".utf8))
            try write(try encoder.encode(history))
            try write(Data(",".utf8))
        }

        // groups（小，一次编）
        let groups = try modelContext.fetch(FetchDescriptor<GameGroup>(sortBy: [SortDescriptor(\.name)]))
        let groupDTOs: [GroupDTO] = groups.map { g in
            GroupDTO(localId: g.localId, name: g.name, review: g.review, createdAt: g.createdAt)
        }
        try write(Data("\"groups\":".utf8))
        try write(try encoder.encode(groupDTOs))
        // accounts（小，一次编）—— 只有元数据，凭证不在模型里、也就不会出现在这里。
        // 按 localId 排序：写出序确定，两份同内容备份可逐字节比对（与 groups 按 name 同理）。
        let accounts = try modelContext.fetch(FetchDescriptor<LinkedAccount>())
        let accountDTOs: [LinkedAccountDTO] = accounts
            .sorted { $0.localId.uuidString < $1.localId.uuidString }
            .map { LinkedAccountDTO(from: $0) }
        try write(Data(",\"accounts\":".utf8))
        try write(try encoder.encode(accountDTOs))
        try write(Data(",\"games\":[".utf8))

        // games：按游标分批取、逐款编码写盘（2026-09-29 审计 P1）。
        //
        // 一次 `fetch` 整库在内存上是隐藏的双峰：
        // 1) **外置图 Data 挂账**。`coverData` 等字段是 externalStorage，逐款 fault 之后原始
        //    字节就钉在对象槽里，直到下一次 `rollback()` —— 而回滚原本在**整库编完之后**。
        //    峰值于是等于整库备份体积（本机 1.1 GB 级），iOS 上这就是导入/启动闪退的内存底座。
        //    现在每批只取 32 款，批末回滚 → 峰值 = 一批（约 130 MB 量级）。
        // 2) **自动释放池不排**。编码产物（每款数 MB 的 Data 片段）经 Foundation 走 autorelease，
        //    而 Swift 并发协作线程不像 RunLoop 那样逐轮排池，一个 actor job 跑到完都不排 →
        //    全程累积。逐款 `autoreleasepool` 把它们就地释放。
        //
        // BackupService supplies an immutable on-disk snapshot, or holds the
        // write gate for an in-memory store. A sorted offset is therefore stable
        // while encoding and avoids optional-UUID predicate operations unsupported
        // by SwiftData on iOS 18. Reconciliation below still rejects an incomplete
        // result if a caller changes the source unexpectedly.
        var written = 0
        var writtenIDs = Set<UUID>(minimumCapacity: startIDs.count)
        while true {
            if let shouldCommit, !shouldCommit() { throw CancellationError() }
            var descriptor = FetchDescriptor<Game>(sortBy: [SortDescriptor(\.localId)])
            descriptor.fetchLimit = Self.backupBatchSize
            descriptor.fetchOffset = written
            let batch = try modelContext.fetch(descriptor)
            if batch.isEmpty { break }
            for game in batch {
                guard let id = game.localId else {
                    // 前置整理后不该出现；出现说明库在备份期间被别的上下文改坏。
                    throw BackupWriterError.missingLocalId
                }
                // 唯一性兜底：重复会让游标跳行，这里再拦一次；异常时旧备份不换名。
                guard writtenIDs.insert(id).inserted else {
                    throw BackupWriterError.duplicateLocalId(id)
                }
                if written > 0 { try write(Data(",".utf8)) }
                written += 1
                // 字段映射唯一入口 = GameDTO(from:)（与 BackupManager.encode 同一构造器，永不漂移）。
                try autoreleasepool {
                    try write(try encoder.encode(GameDTO(from: game)))
                }
                // 每 24 款让路一次：编码要逐款 fault 外置封面（每款数百 KB 磁盘读），
                // 一口气跑几千款会把共享连接池/页缓存吃满 —— 主线程任何一次查询都被饿死
                // （2026-09-24 iOS 实机：启动备份与首帧全库 fetch 对撞 → 0x8BADF00D 看门狗）。
                // 4ms/24 款的节流对总时长影响 <2%，但让 SQLite 事务与磁盘 I/O 有插空窗口。
                if written % 24 == 0 { try? await Task.sleep(nanoseconds: 4_000_000) }
            }
            // 批末回滚：这一批 fault 出来的外置图 Data 就地交还内存（下一批各自重新 fault）。
            modelContext.rollback()
        }

        // 写后对账：开始时库里的每一款都必须恰好写出一次。漏写/重写一律抛错 ——
        // 自动备份因此保留旧文件不换名、下次改动重试；直写导出（atomic=false）至少让
        // 调用方看到失败，而不是拿到一份「看起来成功」的残缺备份。
        let missingIDs = startIDs.subtracting(writtenIDs)
        guard writtenIDs == startIDs else {
            throw BackupWriterError.incompleteBackup(
                expected: startIDs.count, written: written, missing: missingIDs.count)
        }

        try write(Data("]".utf8))
        // 收尾再回滚一次：最后一批的对象同样不该留到下一次写盘。
        modelContext.rollback()

        // records（来源记录：条目绑定 + 抓取数据；中量级，一次编）。写出序确定与 groups/accounts 同理：
        // 按 (provider, account, titleId) 排完再写，两份同内容备份可逐字节比对。
        // gameLocalId 经 `liveGame` 取 —— 已删/脱离 context 的条目一律视为未绑定（与 UI 同一条守卫）。
        let records = try modelContext.fetch(FetchDescriptor<ExternalGameRecord>())
        let recordDTOs: [ExternalRecordDTO] = records
            .sorted {
                ($0.providerRaw, $0.externalAccountId, $0.titleId)
                    < ($1.providerRaw, $1.externalAccountId, $1.titleId)
            }
            .map { ExternalRecordDTO(from: $0) }
        try write(Data(",\"records\":".utf8))
        try write(try encoder.encode(recordDTOs))
        modelContext.rollback()

        // 自定义项（与 BackupManager.encode 同字段名；缺省 = null）
        try write(Data(",\"username\":".utf8))
        try write(try encoder.encode(username))
        try write(Data(",\"avatarBase64\":".utf8))
        try write(try encoder.encode(avatarPNG?.base64EncodedString()))
        try write(Data(",\"iconBase64\":".utf8))
        try write(try encoder.encode(iconPNG?.base64EncodedString()))
        try write(Data(",\"bannerTitle\":".utf8))
        try write(try encoder.encode(bannerTitle))
        try write(Data(",\"bannerSubtitle\":".utf8))
        try write(try encoder.encode(bannerSubtitle))
        try write(Data(",\"bannerBackgroundBase64\":".utf8))
        try write(try encoder.encode(bannerBackgroundPNG?.base64EncodedString()))
        if let preferences {
            try write(Data(",\"preferences\":".utf8))
            try write(try encoder.encode(preferences))
        }
        try write(Data("}".utf8))

        try fh.synchronize()
        try fh.close()
        closed = true
        if let shouldCommit, !shouldCommit() {
            throw CancellationError()
        }
        try AtomicFile.commit(tmpURL, to: url)

        return total
    }

    /// 流式统计备份文件里的游戏数 / 账号数 / 是否含 `accounts` 键。供启动空库恢复询问用。
    ///
    /// **结构化的：直接复用 `StreamingBackupReader.scan`**（每一次导入都走的那台字节状态机）。
    /// 此前按「`"localId"` 出现次数」数账号 —— `GameDTO` 也带上 `localId` 之后会数成
    /// 「游戏数 + 账号数」（735 款游戏报成 735 个账号，2026-10-02 决策②）。结构口径下：
    /// - 游戏数 = `games` 数组元素个数（键盘值/用户文本一概不参与）；
    /// - 账号数 = `accounts` 数组 depth-1 元素个数（数结构、不数字节）。
    ///
    /// 性能实测（本机 1.0GB / 1.18GB 真实备份）：**1.06s / 1.08s**，与旧 memmem 扫针法相当
    ///（1.7s @1.18GB），并且省掉了「多针游标」那套只为本函数存在的机制。
    /// 扫描失败（文件截断/结构非法）→ 全零返回：拿不出统计就不弹恢复询问（导入同样会失败）。
    static func countContents(at url: URL) -> BackupFileContents {
        guard let scan = try? StreamingBackupReader.scan(url: url) else {
            return BackupFileContents(gameCount: 0, accountCount: 0, hasAccountsKey: false)
        }
        var accounts = 0
        var hasAccountsKey = false
        if let range = scan.accountsRange,
           let fh = try? FileHandle(forReadingFrom: url),
           let data = try? StreamingBackupReader.read(fh, range) {
            defer { try? fh.close() }
            // `accounts` 必须是数组才算「带账号段」（手改过的文件可能写 null/对象）：
            // 认不出来按没有处理 —— 恢复询问会提示「需重新绑定」，比说「带绑定」却恢复不出来好。
            if let first = data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }),
               first == 0x5B {
                hasAccountsKey = true
                accounts = countTopLevelElements(in: data)
            }
        }
        func count(_ range: BackupByteRange?) -> Int {
            guard let range, let file = try? FileHandle(forReadingFrom: url) else { return 0 }
            defer { try? file.close() }
            guard let data = try? StreamingBackupReader.read(file, range),
                  data.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == 0x5B else { return 0 }
            return countTopLevelElements(in: data)
        }
        return BackupFileContents(gameCount: scan.gameRanges.count, accountCount: accounts,
                                  hasAccountsKey: hasAccountsKey, groupCount: count(scan.groupsRange),
                                  recordCount: count(scan.recordsRange))
    }

    /// 数一个 JSON 数组（`data` 含首尾方括号）里 depth-1 的元素个数。
    /// 字符串与转义按状态跳过（元素内的引号/括号/逗号不参与结构计数）。
    private static func countTopLevelElements(in data: Data) -> Int {
        var depth = 0
        var inString = false
        var escaped = false
        var count = 0
        var atElementStart = false
        for byte in data {
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { inString = false }
                continue
            }
            if byte == 0x22 {                                   // 字符串起始（可能是元素）
                if depth == 1 && atElementStart { count += 1; atElementStart = false }
                inString = true
                continue
            }
            switch byte {
            case 0x5B:                                          // [
                if depth == 1 && atElementStart { count += 1; atElementStart = false }
                depth += 1
                if depth == 1 { atElementStart = true }
            case 0x7B:                                          // {
                if depth == 1 && atElementStart { count += 1; atElementStart = false }
                depth += 1
            case 0x5D, 0x7D:                                    // ] }
                depth -= 1
            case 0x2C:                                          // ,
                if depth == 1 { atElementStart = true }
            case 0x20, 0x09, 0x0A, 0x0D:
                break
            default:                                            // 标量起始
                if depth == 1 && atElementStart { count += 1; atElementStart = false }
            }
        }
        return count
    }
}

/// 备份文件内容统计（启动空库恢复询问用）。
struct BackupFileContents: Sendable {
    let gameCount: Int
    /// `accounts` 数组的元素个数（结构口径；老实现数 `localId` 出现次数，
    /// `GameDTO` 带上 `localId` 后那个口径会把游戏数也数进账号）。
    let accountCount: Int
    /// 是否含 `accounts` 键。false = 该备份由账号入备份之前的旧版本写出，
    /// 恢复回去**不会**带绑定，界面必须提前说明。
    let hasAccountsKey: Bool
    var groupCount: Int = 0
    var recordCount: Int = 0
    var hasContent: Bool { gameCount > 0 || accountCount > 0 || groupCount > 0 || recordCount > 0 }
}

/// 写备份文件本身建不出来（目录缺失/不可写）。与「磁盘写满」（在 `fh.write` 处抛真实 POSIX 错）
/// 分开，避免两种完全不同的故障共用一句「文件不存在」。
enum BackupWriterError: Error, CustomStringConvertible {
    case cannotCreate(path: String)
    /// 分页途中遇到 nil localId（前置回填后不应发生）。
    case missingLocalId
    /// 写出时同一 localId 出现第二次（唯一键分页失效，继续写会漏行）。
    case duplicateLocalId(UUID)
    /// 写完对账发现开始时的游戏没有全部写出 —— 宁可保留旧备份，也不换上一份残缺件。
    case incompleteBackup(expected: Int, written: Int, missing: Int)

    var description: String {
        switch self {
        case .cannotCreate(let path): return "BackupWriter.cannotCreate(\(path))"
        case .missingLocalId: return "BackupWriter.missingLocalId"
        case .duplicateLocalId(let id): return "BackupWriter.duplicateLocalId(\(id.uuidString))"
        case .incompleteBackup(let expected, let written, let missing):
            return "BackupWriter.incompleteBackup(expected: \(expected), written: \(written), missing: \(missing))"
        }
    }
}
