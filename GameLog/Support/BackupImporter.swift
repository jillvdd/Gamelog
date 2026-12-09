import Foundation
import SwiftData

/// 后台备份导入执行器：在独立 ModelContext 里解码 + 删库重建 + save，全程不占用主线程。
///
/// 用法（调用方在 @MainActor）：先 `BackupManager.decode` 得 DTO（IBAction 内同步读完 Data），
/// 再 `Task.detached` 里 `BackupImporter(modelContainer:)` 执行 `applyDTO`，成功后回主线程
/// 按定序做定制回写 → bump → 发通知 → 解锁（见 AutoBackup.importBackup）。
///
/// 线程红线：绝不把主线程的 ModelContext 传进来；绝不在后台碰 container.mainContext；
/// notification 不在这里 post（后台发通知会让观察者在后台线程跑 UI 重置）。
@ModelActor
actor BackupImporter {

    /// 在后台上下文里按 DTO 重建全库并 save。
    /// - Parameters:
    ///   - dto: 已解码的备份（调用方在主线程 `BackupManager.decode` 得到）。
    ///   - onProgress: 已处理游戏数/总数（约每 50 个游戏一次 + 末尾一次），后台线程回调，
    ///     调用方负责 hop 回主线程（如 `MainActor.run`）再更新 UI。
    func applyDTO(_ dto: BackupDTO, onProgress: @escaping (Int, Int) -> Void, coordinated: Bool = true, allowEmpty: Bool = false, preserveDeviceAccounts: Bool = false) async throws {
        // 0 款游戏 = 空文件/结构损坏：绝不当成「清空库」执行（2026-10-21 加固）。
        guard allowEmpty || BackupValidation.hasContent(games: dto.games.count, groups: dto.groups, accounts: dto.accounts, records: dto.records) else { throw ImportError.emptyBackup }
        for game in dto.games { try BackupValidation.game(game) }
        if coordinated { await LibraryIOGate.shared.acquire() }
        defer { if coordinated { LibraryIOGate.shared.release() } }
        let session = try BackupManager.beginReplace(
            groups: dto.groups, into: modelContext, batching: false, history: dto.history)
        try session.applyAccounts(dto.accounts, preserveDeviceAccounts: preserveDeviceAccounts)
        let total = dto.games.count
        for (index, gameDTO) in dto.games.enumerated() {
            if index % 50 == 0 || index + 1 == total { onProgress(index + 1, total) }
            try session.applyGame(gameDTO)
        }
        try session.applyRecords(dto.records)
        try session.finish(save: true)
        try verify(expectedGames: total, session: session,
                   accountsFromFile: dto.accounts, recordsFromFile: dto.records)
        modelContext.rollback()
    }

    /// 流式整库替换：按扫描区间逐游戏读盘 → 解码 → 增量落库（每 25 款 save 一次）。
    /// 峰值内存 = 单款游戏 JSON + 当前批次对象，与备份总体积无关 —— GB 级备份在
    /// iOS 上也能导完（bulk 路径 `decode(Data(整文件))` 是内存爆炸根因，已弃用于文件入口）。
    /// 安全作用域在本同步调用内 start/stop（不跨 await，满足线程与生命周期约束）。
    /// 替换开始（clear 已执行）后的任何失败统一包装为 `ImportError.replacementFailed`，
    /// 调用方据此决定「库可能半替换 → 从快照回滚」；扫描/头字段失败不裹（DB 未动）。
    func applyStreaming(url: URL, requestAccess: Bool, scan: BackupScanResult,
                        groups: [GroupDTO], accounts: [LinkedAccountDTO]?,
                        records: [ExternalRecordDTO]?,
                        onProgress: @escaping @Sendable (Int, Int) -> Void,
                        coordinated: Bool = true, prevalidated: Bool = false, allowEmpty: Bool = false) async throws {
        let didStart = requestAccess ? url.startAccessingSecurityScopedResource() : false
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        // 清库之前就拒绝：0 款的备份（空文件/扫描结构假有效）不能把现有库换没。
        guard allowEmpty || BackupValidation.hasContent(games: scan.gameRanges.count, groups: groups, accounts: accounts, records: records) else { throw ImportError.emptyBackup }
        let history = try scan.historyRange.map { range in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try JSONDecoder().decode(TransferHistory.self, from: StreamingBackupReader.read(handle, range))
        }
        let total = max(1, scan.gameRanges.count)
        let validationHeader = BackupHeaderData(groups: groups, accounts: accounts, records: records, customization: BackupCustomization())
        if !prevalidated { try BackupValidation.file(at: url, scan: scan, header: validationHeader) }
        if coordinated { await LibraryIOGate.shared.acquire() }
        defer { if coordinated { LibraryIOGate.shared.release() } }
        do {
            let session = try BackupManager.beginReplace(groups: groups, into: modelContext, batching: true, history: history, archiveScope: scan.archiveDigest)
            try session.applyAccounts(accounts)
            // 在 beginReplace（已清库）之后打开：读盘失败经外层 catch 归为 replacementFailed → 触发回滚。
            let fh = try FileHandle(forReadingFrom: url)
            defer { try? fh.close() }
            let decoder = StreamingBackupReader.decoder()
            for (index, range) in scan.gameRanges.enumerated() {
                // 逐款套池：`readData(ofLength:)` 与 JSONDecoder 的中间对象都走 autoreleased，
                // 而整个循环是 actor 上的**一个** job —— 不逐轮排空就要等函数返回才释放。
                // （2026-09-30 模拟器实测：1.1GB 备份导入峰值 1638MB，加不加这一层数字不动，
                // 大头在别处；留着是因为它压的是瞬时分配，成本为零。）
                try autoreleasepool {
                    let dto = try StreamingBackupReader.game(from: fh, decoder: decoder, range: range)
                    try session.applyGame(dto)
                }
                onProgress(index + 1, total)
            }
            // 记录段在游戏段之后：绑定按 gameLocalId 解析（映射由 applyGame 边建边走）。
            try session.applyRecords(records)
            try session.finish(save: true)
            modelContext.rollback()
            // 写后对账：库里的行数必须与「文件里应有的」和「本次实际建的」一致。
            // 任何一项对不上都按半替换处理 → 调用方从恢复前快照整库回滚。
            try verify(expectedGames: scan.gameRanges.count, session: session,
                       accountsFromFile: accounts, recordsFromFile: records)
        } catch let error as ImportError {
            throw error
        } catch {
            throw ImportError.replacementFailed(underlying: String(describing: error))
        }
    }

    /// 导入收尾对账（save 之后、放行之前）。读失败也按替换失败处理：
    /// 宁可回滚到快照，也不让一个「数不对但看起来成功」的库进入使用。
    private func verify(expectedGames: Int, session: BackupApplySession,
                        accountsFromFile: [LinkedAccountDTO]?,
                        recordsFromFile: [ExternalRecordDTO]?) throws {
        do {
            let readContext = ModelContext(modelContainer)
            let games = try readContext.fetchCount(FetchDescriptor<Game>())
            let groups = try readContext.fetchCount(FetchDescriptor<GameGroup>())
            let accounts = try readContext.fetchCount(FetchDescriptor<LinkedAccount>())
            let records = try readContext.fetchCount(FetchDescriptor<ExternalGameRecord>())
            var idDescriptor = FetchDescriptor<Game>()
            idDescriptor.propertiesToFetch = [\.localId]
            let storedGames = try readContext.fetch(idDescriptor)
            let uniqueLocalIds = Set(storedGames.compactMap(\.localId)).count

            var problems: [String] = []
            if games != expectedGames { problems.append("games \(games)/\(expectedGames)") }
            if groups != session.createdGroupCount {
                problems.append("groups \(groups)/\(session.createdGroupCount)")
            }
            // nil = 旧版备份没有该段 → 保留导入前数据，不参与数量对账。
            if accountsFromFile != nil, accounts != session.appliedAccountsCount {
                problems.append("accounts \(accounts)/\(session.appliedAccountsCount)")
            }
            if recordsFromFile != nil, records != session.appliedRecordsCount {
                problems.append("records \(records)/\(session.appliedRecordsCount)")
            }
            if uniqueLocalIds != games {
                problems.append("duplicate localId \(games - uniqueLocalIds)")
            }
            guard problems.isEmpty else {
                throw ImportError.replacementFailed(
                    underlying: "post-import verification: " + problems.joined(separator: ", "))
            }
        } catch let error as ImportError {
            throw error
        } catch {
            throw ImportError.replacementFailed(
                underlying: "post-import verification read failed: \(error)")
        }
    }
}
