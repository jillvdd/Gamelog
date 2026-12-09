import Foundation
import SwiftData
import SwiftUI
import Combine
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 自动备份管理器：监听 SwiftData 保存事件，防抖 3 秒后把完整备份（与手动导出同格式）
/// 原子写入本地滚动文件。附带版本升级前快照、恢复/导入前快照、启动空库检测恢复。
///
/// 2026-08-29 性能改造：编码与写盘全部移到 BackupWriter（ModelActor 后台上下文），
/// 逐游戏分片流式写——主线程只剩事件转发。启动检查不再同步写盘（后台进行，
/// 完成后更新「最后备份」元数据）；iOS 退后台不再同步编码（等回到前台/下次启动补写）。
///
/// 文件布局（backupDir）：
///   GameLog-autobackup.json                   滚动备份（每次覆盖）
///   GameLog-autobackup-pre-<版本号>.json      版本升级前快照，保留最近 3 份
///   GameLog-autobackup-snapshot-<时间>.json   恢复/导入前快照（不参与滚动覆盖）
///   GameLog-autobackup-rescue-<时间>.json     导入前的滚动备份（硬链接，零额外空间，保留 1 份）
///
/// backupDir：macOS = `~/Library/Application Support/GameLog/`（私有）；
///            iOS = Documents/Backups/（「文件」App 可见——签名证书过期等无法打开 app 时
///            用户仍可取走文件手动恢复）。
@MainActor
final class AutoBackup: ObservableObject {
    static let shared = AutoBackup()

    // MARK: - 元数据（UserDefaults key）

    static let lastBackupDateKey = "backup.lastBackupDate"
    static let lastBackupSizeKey = "backup.lastBackupSize"
    private static let lastVersionKey = "backup.lastVersion"

    /// 防抖时长：改动停止后等待 3 秒才写盘，避免连续操作反复写大文件。
    private static let debounceNanos: UInt64 = 3_000_000_000

    /// 启动空库检测到的恢复信息（非空时根视图弹「是否从自动备份恢复」询问）。
    @Published var emptyRestoreInfo: EmptyRestoreInfo?

    private var container: ModelContainer?
    private var didSetup = false
    private var didStartupCheck = false
    private var needsWrite = false
    /// 后台写盘进行中（期间新触发的防抖在写完后补一轮）。
    private var isWriting = false
    /// 整库替换进行中（备份导入/自动备份恢复/AirDrop 导入）：抑制自动备份写盘，
    /// 防后台 save 触发 didSave 监听（object:nil）去编码半替换库（2026-09-08）。
    private var isImporting = false
    /// 「此刻有别的上下文正在批量写库」的计数 —— 自动备份据此让路（见 `performWrite` 的守卫）。
    ///
    /// ⚠️ 与 `isImporting` 是**两件事**，别合并：那个是「整库替换」的重入锁兼 UI 上锁依据，
    /// 这个是纯写盘闸门。外部账号同步不改整库、不上锁，但它**批量改写封面**，同样必须挡住备份。
    ///
    /// 为什么非挡不可（2026-09-18 两份崩溃报告，已离线复现）：`@Attribute(.externalStorage)`
    /// 的图**不在 store 里**，在 `_EXTERNAL_DATA/<uuid>` 文件里，store 行里只存一个引用。
    /// 另一个上下文改写封面时 CoreData 会删掉旧文件，而**正在跑的备份**手里攥着 fetch 时
    /// 缓存的旧引用 → 读的时候文件已经没了 → CoreData 抛
    /// `NSInternalInconsistencyException: External data reference can't find underlying file.`。
    /// **Swift 捕获不到 NSException**（`do/catch` 只接 Swift error），后台线程上没人接 → abort，
    /// 整个 app 死掉、备份从此不再推进。所以唯一的修法是**不让两边同时发生**。
    ///
    /// ⚠️ 必须计数而不是布尔：整库替换与外部账号同步是两条独立路径，任一条结束就清零的话，
    /// 另一条还在跑的时候备份就恢复写盘了。
    private var backupSuppression = 0
    /// 导入进度 0~1（非 nil = 锁定期，根容器据此上锁+显示进度；nil = 无锁）。
    /// @Published 供 AutoBackupContainer 观察；只在主线程读写（本类 @MainActor）。
    @Published var importProgress: Double? = nil
    /// Only the applying and rollback phases can invalidate models held by views.
    @Published private(set) var isReplacingLibrary = false
    private var debounceTask: Task<Void, Never>?
    private var didSaveObserver: NSObjectProtocol?
    private var lifecycleObserver: NSObjectProtocol?

    // MARK: - 启动写闸门（防 scene-create 看门狗，2026-09-24）
    //
    // iOS 的 scene-create 看门狗只给 10 秒墙钟。真机大库（数千款 + 外置封面）首帧
    // 要在主队列 SQLQueue 上跑完整 @Query fetch；若在它旁边并发启动备份重活
    // （1.1GB pre 快照拷贝 + 全库逐款读图编码写盘），SQLite 连接池与磁盘带宽被吃满，
    // 主线程 fetch 直接超预算 → 0x8BADF00D 被 FrontBoard 杀掉（beta 3.5 实机复现，
    // 崩溃日志两份 SQLQueue 全库 fetch 并发）。所以启动期的一切整库级重活都排在
    // 「开屏淡出（首帧已提交）+ 2 秒宽限」之后统一放行，另有 15 秒兜底。
    //
    /// 闸门已开（首帧就绪 + 宽限，或兜底超时）。
    private var writeGateOpen = false
    /// 版本升级待拷贝的 pre- 快照旧版本号（闸门开启时消费；nil = 无）。
    private var checkedVersion: String?
    private var isPreparingVersionSnapshot = false
    private var pendingSnapshotVersion: String?
    /// 闸门开启时要执行的排队回调。
    private var gateCallbacks: [@MainActor () -> Void] = []
    private var firstFrameObserver: NSObjectProtocol?
    private var gateFallbackTask: Task<Void, Never>?
    #if !os(macOS)
    private var resignActiveObserver: NSObjectProtocol?
    #endif

    init() {}
    @Published var recoveryFailure: String?
    private var activeImportID: UUID?
    private var customizationObserver: NSObjectProtocol?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: UserCustomization.autoBackupKey) as? Bool ?? true
    }

    // MARK: - 文件位置

    /// 备份目录（macOS 私有 / iOS Documents 可见）。
    static var recoveredBackupDirectory: URL?
    static var recoveredLibraryID: String?

    private static func metadataKey(_ original: String) -> String {
        guard let recoveredLibraryID else { return original }
        return "\(original).recovered.\(recoveredLibraryID)"
    }

    nonisolated static var defaultBackupDirectory: URL {
        #if os(macOS)
        return UserCustomization.supportDirectory
        #else
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups", isDirectory: true)
        #endif
    }

    static var backupDir: URL {
        if let recoveredBackupDirectory { return recoveredBackupDirectory }
        let dir = defaultBackupDirectory
        ensureBackupDirectory(dir)
        return dir
    }

    nonisolated static func ensureBackupDirectory(_ url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        #if !os(macOS)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        #endif
    }

    /// 滚动备份文件。
    static var backupFileURL: URL {
        backupDir.appendingPathComponent("GameLog-autobackup.json")
    }

    // MARK: - 元数据读取（设置页展示）

    static var lastBackupDate: Date? {
        UserDefaults.standard.object(forKey: metadataKey(lastBackupDateKey)) as? Date
    }

    static var lastBackupSize: Int {
        UserDefaults.standard.integer(forKey: metadataKey(lastBackupSizeKey))
    }

    @Published private(set) var backupStatusRevision = 0

    static var snapshotCaptureError: String? {
        UserDefaults.standard.string(forKey: metadataKey("backup.snapshotCaptureError"))
    }

    /// The manifest is the durable success record. A failed attempt leaves that point available.
    @discardableResult
    func captureRollingSnapshot(in directory: URL, container: ModelContainer) async -> Bool {
        guard directory == Self.backupDir else { return false }
        let errorKey = Self.metadataKey("backup.snapshotCaptureError")
        do {
            let bytes = try await LocalSnapshotBackup.writeSnapshot(
                to: LocalSnapshotBackup.rollingSnapshotURL(in: directory),
                container: container, context: container.mainContext
            ) {
                !self.isImporting && self.recoveryFailure == nil && self.backupSuppression == 0 &&
                    directory == Self.backupDir
            }
            guard bytes > 0 else { return false }
            UserDefaults.standard.removeObject(forKey: errorKey)
        } catch is CancellationError {
            return false
        } catch {
            UserDefaults.standard.set(error.localizedDescription, forKey: errorKey)
            backupStatusRevision &+= 1
            return false
        }
        backupStatusRevision &+= 1
        return true
    }

    // MARK: - 生命周期接入

    /// 注册监听（幂等）：挂 ModelContext.didSave（每次保存触发防抖备份）。
    /// macOS 额外挂 willTerminate 做退出兜底（只标记，下次启动补写——终止时刻
    /// 后台编码已来不及）；iOS 改挂 willEnterForeground 补写（退后台同步编码
    /// 771MB 会被系统终止，正是「编辑后卡死需重启」的元凶之一）。
    func setup(container: ModelContainer) {
        guard !didSetup else { return }
        didSetup = true
        self.container = container
        container.mainContext.autosaveEnabled = false
        customizationObserver = NotificationCenter.default.addObserver(
            forName: UserCustomization.backupDataChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleWrite() }
        }

        didSaveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard !self.isWriting, !self.isImporting, self.backupSuppression == 0 else { return }
                if Self.isEnabled { self.scheduleWrite() }
            }
        }

        #if os(macOS)
        lifecycleObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 终止时刻只标记；下次启动检查会把这笔补上（needsWrite 持久化在 UserDefaults）。
            MainActor.assumeIsolated { self?.markPending() }
        }
        #else
        lifecycleObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.needsWrite || Self.pendingFlag { self.performWrite() }
            }
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, Self.isEnabled, !self.isImporting,
                      (self.needsWrite || Self.pendingFlag || Self.snapshotCaptureError != nil),
                      let container = self.container else { return }
                var bgTask: UIBackgroundTaskIdentifier = .invalid
                bgTask = UIApplication.shared.beginBackgroundTask(withName: "GameLogFastSnapshot") {
                    if bgTask != .invalid {
                        UIApplication.shared.endBackgroundTask(bgTask)
                        bgTask = .invalid
                    }
                }
                await self.captureRollingSnapshot(in: Self.backupDir, container: container)
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
            }
        }
        #endif

        armWriteGate()
    }

    // MARK: - 写闸门实现（见 `writeGateOpen` 的注释）

    /// 挂首帧广播监听 + 15 秒兜底；闸门开启时先冲启动备份（setup 必在
    /// performStartupCheck 之前调用，冲账读到的是其置好的状态）。
    private func armWriteGate() {
        guard !writeGateOpen else { return }
        // 先排入默认冲账回调：闸门开启时执行版本快照拷贝 + 滚动备份写盘 + 孤儿临时文件清扫 + 媒体迁移。
        gateCallbacks.append { [weak self] in
            self?.sweepOrphanTempFilesInBackground()
            if let container = self?.container {
                MediaMigration.scheduleIfNeeded(container: container)
            }
            self?.flushLaunchBackupIfNeeded()
        }
        firstFrameObserver = NotificationCenter.default.addObserver(
            forName: .gameLogFirstFrameReady, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.writeGateOpen, self.firstFrameObserver != nil else { return }
                if let observer = self.firstFrameObserver { NotificationCenter.default.removeObserver(observer) }
                self.firstFrameObserver = nil
                // 再留 2 秒：淡出动画 + 卡片封面首轮物化，让主队列彻底缓过劲。
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    self?.openWriteGate()
                }
            }
        }
        gateFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            self?.openWriteGate()
        }
    }

    private func openWriteGate() {
        guard !writeGateOpen else { return }
        writeGateOpen = true
        gateFallbackTask?.cancel()
        gateFallbackTask = nil
        firstFrameObserver.map { NotificationCenter.default.removeObserver($0) }
        firstFrameObserver = nil
        let callbacks = gateCallbacks
        gateCallbacks.removeAll()
        for callback in callbacks { callback() }
    }

    /// 闸门开启后的启动备份冲账：先补版本升级 pre- 快照拷贝（大文件，后台做），
    /// 再修剪旧快照、写滚动备份。逻辑与原 performStartupCheck 内联版一致，
    /// 只是整体推迟到首帧之后。
    private func flushLaunchBackupIfNeeded(allowWhenDisabled: Bool = false, completion: ((ManualWriteResult) -> Void)? = nil) {
        guard (Self.isEnabled || allowWhenDisabled), !isPreparingVersionSnapshot, !isImporting, recoveryFailure == nil else {
            completion?(.failed); return
        }
        guard needsWrite || Self.pendingFlag else { completion?(.failed); return }
        guard let snapshotVersion = pendingSnapshotVersion else {
            performWrite(allowWhenDisabled: allowWhenDisabled, completion: completion); return
        }
        isPreparingVersionSnapshot = true
        let source = Self.backupFileURL
        let destination = Self.backupDir.appendingPathComponent("GameLog-autobackup-pre-\(snapshotVersion).json")
        let version = checkedVersion
        Task { @MainActor [weak self] in
            do {
                try await Task.detached(priority: .utility) {
                    if FileManager.default.fileExists(atPath: source.path) {
                        let temporary = source.deletingLastPathComponent().appendingPathComponent(".pre-tmp-\(UUID().uuidString)")
                        defer { try? FileManager.default.removeItem(at: temporary) }
                        try DatabaseSnapshot.clone(source, to: temporary)
                        try AtomicFile.commit(temporary, to: destination)
                    }
                }.value
                guard let self else { return }
                self.pendingSnapshotVersion = nil
                self.isPreparingVersionSnapshot = false
                if let version { UserDefaults.standard.set(version, forKey: Self.lastVersionKey) }
                self.trimPreVersionFiles(keep: 3)
                self.performWrite(allowWhenDisabled: allowWhenDisabled, completion: completion)
            } catch {
                self?.isPreparingVersionSnapshot = false
                Self.setPendingFlag(true)
                completion?(.failed)
            }
        }
    }

    /// 把重活排到写闸门之后；闸门已开则立即执行。
    fileprivate func afterWriteGate(_ work: @escaping @MainActor () -> Void) {
        if writeGateOpen { work() } else { gateCallbacks.append(work) }
    }

    // MARK: - 触发

    /// 防抖编排：取消旧任务，3 秒无新改动后执行一次写入。
    func scheduleWrite() {
        guard Self.isEnabled else { return }
        needsWrite = true
        Self.setPendingFlag(true)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounceNanos)
            guard !Task.isCancelled else { return }
            self?.performWrite()
        }
    }

    enum ManualWriteResult: Equatable { case saved, jsonOnly, busy, failed }

    /// Temporary contention is reported before changing pending-write state.
    func writeNowWithStatus(completion: @escaping (ManualWriteResult) -> Void) {
        guard writeGateOpen, !isWriting, !isPreparingVersionSnapshot,
              !isImporting, backupSuppression == 0 else {
            completion(.busy)
            return
        }
        needsWrite = true
        Self.setPendingFlag(true)
        debounceTask?.cancel()
        debounceTask = nil
        performWrite(allowWhenDisabled: true, completion: completion)
    }

    /// Compatibility for callers that only need to know whether a file was saved.
    func writeNowAsync(completion: ((Bool) -> Void)? = nil) {
        writeNowWithStatus { result in completion?(result == .saved || result == .jsonOnly) }
    }

    /// 退出兜底（macOS willTerminate）：只持久化「有待写」标记。
    /// 备份数据本身自上次成功写盘起未变（滚动文件仍是完整的旧状态），可安全回退。
    func markPending() {
        guard needsWrite else { return }
        Self.setPendingFlag(true)
    }

    // MARK: - 让路（别的上下文正在批量写库）

    /// 声明「从现在起别的上下文会批量写库」，期间自动备份不写盘。
    /// 必须与 `endBackupSuppression()` 配对（调用方用 `defer`），否则自动备份被永久关掉。
    ///
    /// 调用点：`ExternalSyncDriver.sync`（外部账号同步会批量回填封面）。
    /// 整库替换那条路径不用它 —— 它有自己的 `isImporting` 守卫。
    func beginBackupSuppression() { backupSuppression += 1 }

    /// 结束让路。归零时**补写一次**：被压掉的那几轮不能丢，否则同步完的库要等到
    /// 下一次改动才进备份（与整库替换路径「先解锁再补一次」同一条纪律）。
    func endBackupSuppression() {
        backupSuppression = max(0, backupSuppression - 1)
        guard backupSuppression == 0 else { return }
        scheduleWrite()
    }

    // MARK: - 写入（后台）

    /// 空库/读失败保护判定（三态，见 `LibraryIntegrity`）：只有确认「非空」才允许写盘。
    /// 旧实现用 `try?` 把读失败当空库，跳过写盘、还可能上报「备份成功」。
    private func backupGateState() -> LibraryReadState {
        guard let container else { return .unreadable("container not ready") }
        return LibraryIntegrity.probe(container.mainContext)
    }

    /// 后台流式写滚动备份。completion 回主线程；ok = 是否成功写盘。
    private func performWrite(allowWhenDisabled: Bool = false, completion: ((ManualWriteResult) -> Void)? = nil) {
        guard (Self.isEnabled || allowWhenDisabled), writeGateOpen, !isImporting, recoveryFailure == nil,
              backupSuppression == 0, let container else { completion?(.failed); return }
        guard !isWriting else { completion?(.failed); return }
        if pendingSnapshotVersion != nil {
            needsWrite = true
            flushLaunchBackupIfNeeded(allowWhenDisabled: allowWhenDisabled, completion: completion)
            return
        }
        switch backupGateState() {
        case .nonEmpty: break
        case .empty: needsWrite = false; completion?(.failed); return
        case .unreadable: completion?(.failed); return
        }
        isWriting = true
        needsWrite = false
        let directory = Self.backupDir
        let url = Self.backupFileURL
        let dateKey = Self.metadataKey(Self.lastBackupDateKey)
        let sizeKey = Self.metadataKey(Self.lastBackupSizeKey)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome: ManualWriteResult
            do {
                let result = try await BackupService.write(to: url, context: container.mainContext,
                    canCapture: { !self.isImporting && self.recoveryFailure == nil })
                UserDefaults.standard.set(EmptyRestoreInfo.modifiedDate(of: url) ?? Date(), forKey: dateKey)
                UserDefaults.standard.set(result.bytes, forKey: sizeKey)
                self.backupStatusRevision &+= 1
                let captured = await self.captureRollingSnapshot(in: directory, container: container)
                BackupDirty.clear(ifRevision: result.revision)
                outcome = captured ? .saved : .jsonOnly
            } catch is CancellationError {
                outcome = .failed
            } catch {
                Self.setPendingFlag(true)
                outcome = .failed
            }
            self.isWriting = false
            if outcome != .failed && (self.needsWrite || BackupDirty.isPending) { self.scheduleWrite() }
            completion?(outcome)
        }
    }

    // MARK: - 启动检查（启动备份 / 版本快照 / 空库检测）

    /// 启动时调用一次：版本变化时先把上次会话留下的滚动备份复制为 pre- 快照；
    /// 空库且有备份 → 弹恢复询问；有待写标记或版本变化 → 后台刷新滚动备份。
    /// **全部即时返回**（旧实现在这里同步编码 771MB，正是「启动要等一会儿」的主因）。
    func performStartupCheck(context: ModelContext, currentVersion: String) {
        guard !didStartupCheck else { return }
        didStartupCheck = true

        // 1. 版本升级保护：先把「上次会话留下的滚动备份」（升级前数据）复制为 pre-<旧版本> 快照。
        //    2026-09-24：这里只置账，不立刻动手 —— 整库级重活（1.1GB 拷贝 + 全库读图编码写盘）
        //    一律等写闸门（首帧提交 + 宽限）开启后由 `flushLaunchBackupIfNeeded` 冲账，
        //    保证「先快照旧内容、再覆盖滚动文件」的顺序不变（两者在同一条后台链上）。
        let lastVersion = UserDefaults.standard.string(forKey: Self.lastVersionKey)
        let versionChanged = lastVersion != currentVersion
        checkedVersion = currentVersion
        if versionChanged { pendingSnapshotVersion = lastVersion }
        if lastVersion == nil { UserDefaults.standard.set(currentVersion, forKey: Self.lastVersionKey) }
        if Self.isEnabled, versionChanged || Self.pendingFlag || Self.snapshotCaptureError != nil {
            needsWrite = true
        }

        // 2. 空库检测：库为空 + 备份里有数据 → 弹窗询问是否恢复（取消保留空库，不强行恢复）。
        //    库空判定用 fetchLimit=1 的轻量探测；备份游戏数统计要流式扫完整个大文件
        //    （可达 GB 级），同样排到写闸门之后再跑（2026-09-24 防看门狗对撞）。
        switch LibraryIntegrity.probe(context) {
        case .nonEmpty:
            break
        case .unreadable(let reason):
            // 读失败 ≠ 空库：不弹恢复询问（此时做整库替换可能把还能读回的数据毁掉）。
            NSLog("GameLog startup: library read failed, skip empty-restore prompt: \(reason)")
        case .empty:
            guard context.container.configurations.first?.isStoredInMemoryOnly != true else { break }
            let url = Self.backupFileURL
            let dir = Self.backupDir
            afterWriteGate { [weak self] in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    let info = await Task.detached(priority: .utility) {
                        EmptyRestoreInfo.find(in: dir, legacyURL: url)
                    }.value
                    guard let self, self.emptyRestoreInfo == nil, !self.isImporting,
                          case .empty = LibraryIntegrity.probe(context) else { return }
                    self.emptyRestoreInfo = info
                }
            }
        }
    }

    func dismissEmptyRestore() {
        emptyRestoreInfo = nil
    }

    /// 跨会话「有待写」标记（退出兜底 / 写盘失败重试用），统一走 BackupDirty 锁。
    private static var pendingFlag: Bool {
        BackupDirty.isPending
    }

    private static func setPendingFlag(_ value: Bool) {
        if value {
            BackupDirty.mark()
        } else {
            BackupDirty.clear(ifRevision: BackupDirty.revision)
        }
    }

    private func sweepOrphanTempFilesInBackground() {
        let dir = Self.backupDir
        Task.detached(priority: .utility) {
            Self.sweepAbandonedTempArtifacts(in: dir)
        }
    }

    nonisolated static func sweepAbandonedTempArtifacts(in backupDir: URL, minAge: TimeInterval = 300) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-minAge)
        if let items = try? fm.contentsOfDirectory(
            at: backupDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) {
            for url in items {
                let name = url.lastPathComponent
                guard name.hasPrefix(".autobackup-tmp-") || name.hasPrefix(".pre-tmp-") else { continue }
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if mtime < cutoff {
                    try? fm.removeItem(at: url)
                }
            }
        }
        let activeTransaction = try? ImportTransaction.load(in: backupDir)
        let activeSourceName = activeTransaction?.sourceDirectoryURL(in: backupDir).lastPathComponent
        let importsDir = backupDir.appendingPathComponent(".imports", isDirectory: true)
        if let importEntries = try? fm.contentsOfDirectory(
            at: importsDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) {
            for entry in importEntries {
                if let activeSourceName, entry.lastPathComponent == activeSourceName { continue }
                let mtime = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if mtime < cutoff {
                    try? fm.removeItem(at: entry)
                }
            }
        }
    }

    // MARK: - 恢复与快照

    /// 统一导入入口：三条导入路径（设置页手动导入 / AirDrop / 自动备份恢复）唯一收敛点。
    ///
    /// 定序（新不变量，2026-09-08）：上锁 → 快照落盘 → 后台 decode+重建+save →
    /// 主线程定制回写 → 主线程清缓存 → 主线程广播整库替换 → 补一次自动备份 → 解锁。
    /// 清库前完整预检，替换前持久化恢复日志；替换后的失败从快照回滚。
    /// 回滚失败保留日志并锁定编辑，下次启动或用户重试时继续恢复。
    ///
    /// - Parameters:
    ///   - data: 已读入内存的备份 JSON（调用方在安全作用域内同步读完后传入，
    ///     后续链路只碰 Data 不碰 URL——`defer{stop}` 不可跨 await）。
    ///   - context: 主线程上下文（仅用于取 container 建后台上下文 + 读定制项；
    ///     绝不传进后台任务做 save）。
    ///   - onProgress: 0~1 进度（后台每 ~50 游戏一次 MainActor.run 上报）。
    func importBackup(_ data: Data, into context: ModelContext,
                      onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws {
        let url = AppTemporaryFiles.directory.appendingPathComponent("import-\(UUID().uuidString).json")
        try AtomicFile.write(data, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await importBackup(fromFile: url, into: context, requestAccess: false, onProgress: onProgress)
    }

    static func findAutomaticBackup() async -> EmptyRestoreInfo? {
        let dir = Self.backupDir
        let url = Self.backupFileURL
        return await Task.detached(priority: .utility) {
            EmptyRestoreInfo.find(in: dir, legacyURL: url)
        }.value
    }

    func restoreFromAutoBackup(context: ModelContext, selected info: EmptyRestoreInfo,
                               onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws {
        try await importBackup(fromFile: info.source, into: context, requestAccess: false,
                               selectedAutoBackup: info, onProgress: onProgress)
    }

    private func stageAutomaticBackup(_ info: EmptyRestoreInfo, in backupDirectory: URL,
                                      schema: Schema) async throws -> URL {
        await LibraryIOGate.shared.acquire()
        defer { LibraryIOGate.shared.release() }
        return try await Task.detached(priority: .utility) {
            guard info.isSnapshot else {
                guard EmptyRestoreInfo.modifiedDate(of: info.source) == info.date else {
                    throw ImportError.automaticBackupChanged
                }
                let pinned = try ImportTransaction.stage(source: info.source, requestAccess: false, in: backupDirectory)
                guard EmptyRestoreInfo.modifiedDate(of: pinned) == info.date else {
                    try? FileManager.default.removeItem(at: pinned.deletingLastPathComponent())
                    throw ImportError.automaticBackupChanged
                }
                return pinned
            }
            let rolling = try LocalSnapshotBackup.rolling(in: backupDirectory)
            let manifest = rolling.manifest
            guard rolling.store == info.source, manifest.createdAt == info.date else {
                throw ImportError.automaticBackupChanged
            }
            let workspace = AppTemporaryFiles.directory
                .appendingPathComponent("snapshot-restore-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workspace) }
            // The snapshot is already a complete SQLite copy. Clone its support files
            // too, and let SwiftData open the clone without changing the saved snapshot.
            try DatabaseSnapshot.clone(rolling.store.deletingLastPathComponent(), to: workspace)
            let store = workspace.appendingPathComponent(rolling.store.lastPathComponent)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: store)])
            func media(_ hash: String?) throws -> Data? {
                guard let hash else { return nil }
                guard let data = MediaStore.data(for: hash), MediaStore.sha256Hex(data) == hash else {
                    throw BackupValidation.fail("missing or damaged snapshot media")
                }
                return data
            }
            let archive = workspace.appendingPathComponent("recovery.gamelogbackup")
            _ = try BackupArchiveV2.writeArchive(to: archive, atomic: false, modelContainer: container,
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                username: manifest.username, avatarData: media(manifest.avatarHash), iconData: media(manifest.iconHash),
                bannerTitle: manifest.bannerTitle, bannerSubtitle: manifest.bannerSubtitle,
                bannerBackgroundData: media(manifest.bannerBackgroundHash), preferences: manifest.preferences,
                shouldCommit: { true })
            return try ImportTransaction.stage(source: archive, requestAccess: false, in: backupDirectory)
        }.value
    }

    /// 从用户文件导入（设置页「导入备份」与 AirDrop/打开方式两入口共用）：**流式**整库替换。
    ///
    /// 定序：上锁 → 后台字节扫描 + header 校验（只读文件，不碰 DB、不写快照）→
    /// 恢复前快照（此后才是回滚锚点）→ 逐游戏增量落库 → 主线程定制回写 → 清缓存 →
    /// 广播整库替换 → 补一次自动备份 → 解锁。
    /// 全程峰值内存与备份体积无关，GB 级备份也能在 iOS 上导完（bulk `decode(Data(整文件))`
    /// 是 jetsam/OOM 根因，文件入口已全部改走此路径）。
    ///
    /// 失败分类：读盘/扫描/header/快照阶段 DB 尚未动，直接抛（`importFailMessageForUser`
    /// 按阶段出文案 + 附原始错误串）；`applyStreaming` 清库后抛 `replacementFailed`
    /// → 从快照尽力回滚后再抛原错。
    ///
    /// - Parameter requestAccess: 用户选择/AirDrop 打开的文件传 true（安全作用域）；
    ///   App 沙盒内的自动备份文件传 false。
    func importBackup(fromFile url: URL, into context: ModelContext, requestAccess: Bool,
                      selectedAutoBackup: EmptyRestoreInfo? = nil,
                      validateTransfer: (@MainActor () throws -> Void)? = nil, mergingTransfer: Bool = false,
                      onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws {
        guard !isImporting else { throw ImportError.alreadyImporting }
        guard recoveryFailure == nil else { throw ImportError.recoveryRequired }
        if let existing = try ImportTransaction.load(in: Self.backupDir), existing.phase == .applying {
            throw ImportError.recoveryRequired
        }
        isImporting = true
        LibraryIOGate.shared.beginBackupRead()
        defer { LibraryIOGate.shared.endBackupRead() }
        let id = UUID()
        activeImportID = id
        importProgress = 0
        defer {
            isImporting = false
            activeImportID = nil
            isReplacingLibrary = false
            importProgress = nil
        }
        let report: @MainActor (Double) -> Void = { [weak self] progress in
            guard let self, self.activeImportID == id else { return }
            self.importProgress = progress
            onProgress(progress)
        }
        // Pin an immutable APFS clone, so scan offsets cannot be invalidated by
        // an external editor, file provider or an old automatic backup task.
        let backupDirectory = Self.backupDir
        let pinned: URL
        if let selectedAutoBackup {
            pinned = try await stageAutomaticBackup(selectedAutoBackup, in: backupDirectory, schema: context.container.schema)
        } else {
            pinned = try await Task.detached(priority: .utility) {
                try ImportTransaction.stage(source: url, requestAccess: requestAccess, in: backupDirectory)
            }.value
        }
        var retainSource = false
        defer { if !retainSource { try? FileManager.default.removeItem(at: pinned.deletingLastPathComponent()) } }
        if BackupArchiveV2.isV2Archive(at: pinned) {
            await LibraryIOGate.shared.acquire()
            defer { LibraryIOGate.shared.release() }
            let v2Staging = AppTemporaryFiles.directory.appendingPathComponent("v2-stage-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: v2Staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: v2Staging) }
            report(0.15)
            let staged = try await Task.detached(priority: .utility) {
                try BackupArchiveV2.stageAndValidate(from: pinned, stagingDir: v2Staging, allowEmpty: mergingTransfer)
            }.value
            try validateTransfer?()
            Persistence.invalidateQueuedEdits()
            Self.rescueRollingBackupIfNeeded(source: url)
            report(0.45)
            let snapshot: URL
            do {
                guard let captured = try await writeSnapshot(context: context, alreadyLocked: true) else { throw SnapshotError.writeFailed }
                snapshot = captured
            } catch { throw ImportError.snapshotFailed(underlying: String(describing: error)) }
            let transaction = ImportTransaction(id: id, snapshot: snapshot,
                sourceDirectory: pinned.deletingLastPathComponent(), phase: .applying)
            try transaction.save(in: Self.backupDir)
            retainSource = true
            isReplacingLibrary = true
            do {
                let (dto, customization) = try await Task.detached(priority: .utility) {
                    _ = try BackupArchiveV2.commitStagedMedia(staged.mediaMap)
                    return try BackupArchiveV2.toBackupDTO(payload: staged.payload, mediaMap: staged.mediaMap)
                }.value
                report(0.6)
                let total = max(1, dto.games.count)
                try await BackupImporter(modelContainer: context.container).applyDTO(
                    dto,
                    onProgress: { completed, _ in
                        let fraction = 0.6 + 0.32 * (Double(completed) / Double(total))
                        Task { @MainActor in report(fraction) }
                    },
                    coordinated: false, allowEmpty: mergingTransfer, preserveDeviceAccounts: mergingTransfer
                )
                report(0.93)
                try applyCustomization(customization)
                UserCustomization.applyPreferences(staged.payload.preferences)
                try transaction.commit(in: Self.backupDir)
            } catch {
                let original = error
                do {
                    try await rollbackToSnapshot(snapshot, into: context, report: report)
                    try transaction.commit(in: Self.backupDir)
                } catch {
                    recoveryFailure = "backup.recoveryFailed"
                    throw ImportError.recoveryRequired
                }
                throw ImportError.rolledBack(underlying: String(describing: original))
            }
            finishReplacement(context: context)
            report(1)
            isImporting = false
            scheduleWrite()
            return
        }
        let (scan, header) = try await scanAndHeader(url: pinned, requestAccess: false, report: report)
        guard BackupValidation.hasContent(games: scan.gameRanges.count, groups: header.groups,
                                          accounts: header.accounts, records: header.records) else { throw ImportError.emptyBackup }
        await LibraryIOGate.shared.acquire()
        defer { LibraryIOGate.shared.release() }
        try validateTransfer?()
        Persistence.invalidateQueuedEdits()
        Self.rescueRollingBackupIfNeeded(source: url)
        report(0.5)
        let snapshot: URL
        do {
            guard let captured = try await writeSnapshot(context: context, alreadyLocked: true) else { throw SnapshotError.writeFailed }
            snapshot = captured
        } catch { throw ImportError.snapshotFailed(underlying: String(describing: error)) }
        let transaction = ImportTransaction(id: id, snapshot: snapshot,
            sourceDirectory: pinned.deletingLastPathComponent(), phase: .applying)
        try transaction.save(in: Self.backupDir)
        retainSource = true
        isReplacingLibrary = true
        do {
            let (customization, preferences) = try await applyScan(scan, header: header, url: pinned,
                requestAccess: false, into: context, report: report, coordinated: false)
            report(0.93)
            try applyCustomization(customization)
            UserCustomization.applyPreferences(preferences)
            try transaction.commit(in: Self.backupDir)
        } catch {
            let original = error
            do {
                try await rollbackToSnapshot(snapshot, into: context, report: report)
                try transaction.commit(in: Self.backupDir)
            } catch {
                recoveryFailure = "backup.recoveryFailed"
                throw ImportError.recoveryRequired
            }
            throw ImportError.rolledBack(underlying: String(describing: original))
        }
        finishReplacement(context: context)
        report(1)
        isImporting = false
        scheduleWrite()
    }

    private func applyCustomization(_ value: BackupCustomization, replacingMissing: Bool = false) throws {
        try UserCustomization.applyCustomization(username: value.username, avatarBase64: value.avatarBase64,
            iconBase64: value.iconBase64, bannerTitle: value.bannerTitle, bannerSubtitle: value.bannerSubtitle,
            bannerBackgroundBase64: value.bannerBackgroundBase64, replacingMissing: replacingMissing)
    }

    private func finishReplacement(context: ModelContext) {
        context.rollback()
        if let accounts = try? context.fetch(FetchDescriptor<LinkedAccount>()) {
            var changed = false
            for account in accounts {
                let before = account.credentialState
                AccountCredentialStore.refreshCredentialState(of: account)
                if account.credentialState != before { changed = true }
            }
            if changed { try? context.save() }
        }
        ImageDecodeCache.bump()
        NotificationCenter.default.post(name: UserCustomization.libraryReplacedNotification, object: nil)
    }

    /// Runs before ordinary startup backup checks. A half-imported nonempty store
    /// is treated as an interrupted transaction, not as a healthy library.
    func recoverIfNeeded(context: ModelContext) async -> Bool {
        guard !isImporting else { return false }
        let transaction: ImportTransaction
        do {
            guard let pending = try ImportTransaction.load(in: Self.backupDir) else { return recoveryFailure == nil }
            if pending.phase == .committed {
                try? FileManager.default.removeItem(at: ImportTransaction.location(in: Self.backupDir))
                try? FileManager.default.removeItem(at: pending.sourceDirectoryURL(in: Self.backupDir))
                recoveryFailure = nil
                return true
            }
            transaction = pending
        } catch { recoveryFailure = "backup.recoveryFailed"; return false }
        isImporting = true
        let id = UUID()
        activeImportID = id
        importProgress = 0
        isReplacingLibrary = true
        defer {
            isImporting = false
            activeImportID = nil
            isReplacingLibrary = false
            importProgress = nil
        }
        await LibraryIOGate.shared.acquire()
        defer { LibraryIOGate.shared.release() }
        Persistence.invalidateQueuedEdits()
        do {
            try await rollbackToSnapshot(transaction.snapshotURL(in: Self.backupDir), into: context, report: { [weak self] value in
                guard let self, self.activeImportID == id else { return }
                self.importProgress = value
            })
            try transaction.commit(in: Self.backupDir)
            recoveryFailure = nil
            scheduleWrite()
            return true
        } catch { recoveryFailure = "backup.recoveryFailed"; return false }
    }

    /// 流式替换·阶段 1：后台扫描（1MB 窗口恒定内存）+ 读 header（groups + 定制）。
    /// 全程只读文件、不碰 DB —— 结构非法/读不到的备份在这里就抛，调用方因此**不必**先写快照。
    /// 安全作用域在同步读闭包内 start/stop（不跨 await）。进度 0.05→0.45（按字节）。
    private func scanAndHeader(url: URL, requestAccess: Bool,
                               report: @escaping @MainActor (Double) -> Void) async throws
        -> (BackupScanResult, BackupHeaderData) {
        try await Task.detached(priority: .utility) {
            let didStart = requestAccess ? url.startAccessingSecurityScopedResource() : false
            defer { if didStart { url.stopAccessingSecurityScopedResource() } }
            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let scan = try StreamingBackupReader.scan(url: url) { doneBytes in
                guard fileSize > 0 else { return }
                let frac = min(0.45, 0.05 + 0.40 * Double(doneBytes) / Double(fileSize))
                Task { @MainActor in report(frac) }
            }
            // games 键缺失 = 非备份文件（与 bulk decode 同口径报 DecodingError，走「解码失败」文案）。
            guard scan.hasGamesKey else {
                throw DecodingError.dataCorrupted(.init(codingPath: [],
                      debugDescription: "GameLog backup: missing games"))
            }
            let header = try StreamingBackupReader.header(of: scan, url: url)
            try BackupValidation.file(at: url, scan: scan, header: header)
            return (scan, header)
        }.value
    }

    /// 流式替换·阶段 2：按扫描区间逐游戏增量落库（`BackupImporter.applyStreaming`
    /// 自带安全作用域 + `replacementFailed` 包装）。进度 0.5→0.92（按游戏数）。
    /// 这一步会先清库，失败即半替换 → 调用方拿阶段 1 之后写的快照回滚。
    private func applyScan(_ scan: BackupScanResult, header: BackupHeaderData, url: URL,
                           requestAccess: Bool, into context: ModelContext,
                           report: @escaping @MainActor (Double) -> Void,
                           coordinated: Bool = true, allowEmpty: Bool = false) async throws
        -> (BackupCustomization, BackupPreferences?) {
        report(0.5)
        let importer = BackupImporter(modelContainer: context.container)
        try await importer.applyStreaming(url: url, requestAccess: requestAccess,
                                          scan: scan, groups: header.groups,
                                          accounts: header.accounts,
                                          records: header.records, onProgress: { done, total in
            let frac = min(0.92, 0.5 + 0.42 * Double(done) / Double(max(1, total)))
            Task { @MainActor in report(frac) }
        }, coordinated: coordinated, prevalidated: true, allowEmpty: allowEmpty)
        return (header.customization, header.preferences)
    }

    /// 半替换后的尽力回滚：从快照再跑一次流式替换，把库整体恢复回替换前状态。
    /// 回滚失败必须向上传播，保留恢复日志并阻止继续编辑或覆盖滚动备份。
    /// 只有回滚成功才清缓存和广播，让界面重新读取完整的原库。
    private func rollbackToSnapshot(_ snapshotURL: URL, into context: ModelContext,
                                    report: @escaping @MainActor (Double) -> Void) async throws {
        let (scan, header) = try await scanAndHeader(url: snapshotURL, requestAccess: false, report: report)
        let (customization, preferences) = try await applyScan(scan, header: header, url: snapshotURL,
            requestAccess: false, into: context, report: report, coordinated: false, allowEmpty: true)
        try applyCustomization(customization, replacingMissing: true)
        UserCustomization.applyPreferences(preferences)
        finishReplacement(context: context)
    }

    /// 恢复/导入前快照：把当前数据写为带时间戳的文件（不参与滚动覆盖）。
    /// 每次「整体替换」操作（恢复、手动导入、AirDrop 导入）前调用，误恢复时能找回。
    /// 编码与写盘在 ModelActor 后台执行；`await` 返回 = 原子换名完成 = 快照已落盘，
    /// 调用方在 await 之后才能替换，顺序由编译器保证（2026-09-08 去 semaphore 化，
    /// 旧 DispatchSemaphore 同步等待阻塞主线程）。
    /// 空库也写快照，确保新用户的首次导入失败后能恢复到原来的空库；失败时 throw。
    /// 返回快照 URL 供流式导入的**失败回滚锚点**用（半替换状态可从它整库恢复）。
    @discardableResult
    func writeSnapshot(context: ModelContext, alreadyLocked: Bool = false) async throws -> URL? {
        let expectedGames: Int
        switch LibraryIntegrity.probe(context) {
        case .empty: expectedGames = 0
        case .unreadable(let reason): throw SnapshotError.libraryUnreadable(reason)
        case .nonEmpty(let count, _): expectedGames = count
        }
        let url = Self.backupDir.appendingPathComponent(
            "GameLog-autobackup-snapshot-\(Self.snapshotTimestamp())-\(UUID().uuidString.prefix(8)).json")
        let result = try await BackupService.write(to: url, context: context, alreadyLocked: alreadyLocked)
        guard result.bytes > 0 else { throw SnapshotError.writeFailed }
        let actual = try await Task.detached(priority: .utility) {
            let scan = try StreamingBackupReader.scan(url: url)
            let header = try StreamingBackupReader.header(of: scan, url: url)
            try BackupValidation.file(at: url, scan: scan, header: header)
            return scan.gameRanges.count
        }.value
        guard actual >= expectedGames else {
            try? FileManager.default.removeItem(at: url)
            throw SnapshotError.incomplete(expected: expectedGames, actual: actual)
        }
        Self.trimSnapshotFilesStatic(keep: Self.snapshotKeepCount, in: Self.backupDir)
        return url
    }

    /// 恢复前快照保留份数。
    ///
    /// 2026-09-29 用户决策「iOS 恢复前快照保留一份就行」：iOS 的快照与滚动备份同在
    /// `Documents/Backups`，每份都是**整库含图**（本机 1.1 GB 量级），保留 10 份等于
    /// 把 App 沙盒当成 11 倍的备份盘 —— 在 iOS 上这会直接触发「存储空间不足」类失败，
    /// 也正是导入崩溃的诱因之一。macOS 的备份目录在 Application Support、磁盘预算宽裕，
    /// 维持 10 份不变。
    #if os(macOS)
    nonisolated private static let snapshotKeepCount = 10
    #else
    nonisolated private static let snapshotKeepCount = 1
    #endif

    /// trimSnapshotFiles 的静态包装（后台 Task 闭包内用）。
    nonisolated private static func trimSnapshotFilesStatic(keep: Int, in directory: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let matches = files
            .filter { $0.lastPathComponent.hasPrefix("GameLog-autobackup-snapshot-") && $0.pathExtension == "json" }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return l < r
            }
        if matches.count > keep {
            matches.prefix(matches.count - keep).forEach { try? fm.removeItem(at: $0) }
        }
    }

    /// 导入前给当前滚动备份留一份 rescue：同卷硬链接，不占额外空间
    /// （滚动件是「临时件 + rename」替换，链接指向的旧 inode 因此原样保留）。
    /// 失败只记日志：rescue 是额外保险，不能挡住导入本身。
    private static func rescueRollingBackupIfNeeded(source: URL) {
        let fm = FileManager.default
        let rolling = backupFileURL
        guard source.standardizedFileURL != rolling.standardizedFileURL,
              fm.fileExists(atPath: rolling.path) else { return }
        let dst = backupDir.appendingPathComponent(
            "GameLog-autobackup-rescue-\(snapshotTimestamp()).json")
        try? fm.removeItem(at: dst)
        do {
            try fm.linkItem(at: rolling, to: dst)
        } catch {
            NSLog("GameLog import: rescue link failed: \(error)")
            return
        }
        // 只留这一份 rescue（旧的都是更早导入前留下的滚动件）。
        if let files = try? fm.contentsOfDirectory(
            at: backupDir, includingPropertiesForKeys: nil) {
            for file in files
            where file.lastPathComponent.hasPrefix("GameLog-autobackup-rescue-")
                && file.pathExtension == "json"
                && file.standardizedFileURL != dst.standardizedFileURL {
                try? fm.removeItem(at: file)
            }
        }
    }

    /// 只保留最近 keep 份 pre-版本 快照（按修改时间，删除更旧的）。
    private func trimPreVersionFiles(keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: Self.backupDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let matches = files
            .filter { $0.lastPathComponent.hasPrefix("GameLog-autobackup-pre-") && $0.pathExtension == "json" }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return l < r
            }
        if matches.count > keep {
            matches.prefix(matches.count - keep).forEach { try? fm.removeItem(at: $0) }
        }
    }

    private static func snapshotTimestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

/// 快照失败错误（writeSnapshot 改 async throws 后的失败载体）。
enum SnapshotError: Error {
    case writeFailed
    /// 库读不出来（不是空库）：不能把「没有快照」当成「无需快照」继续替换。
    case libraryUnreadable(String)
    /// 快照写完后扫回的游戏数少于开始时（截断/漏写）。
    case incomplete(expected: Int, actual: Int)
}

/// 统一导入入口错误。
enum ImportError: Error {
    /// 导入锁定期间重入（导入未完成又点导入/恢复）。
    case alreadyImporting
    case recoveryRequired
    case rolledBack(underlying: String)
    /// 自动备份文件读不出（不存在/权限/损坏到连 Data 都读不出）。
    case backupUnreadable
    case automaticBackupChanged
    /// 备份里一款游戏都没有：拒绝整库替换（空文件/结构损坏不能当「清空库」用）。
    case emptyBackup
    /// 读盘阶段失败（权限/磁盘/内存分配）。与解码/落库失败分开报，定位「无效或已损坏」误报。
    case readFailed(underlying: String)
    /// 导入前的「恢复前快照」写盘失败（多为存储空间不足 / 目录不可写）。
    /// 这一步在**读备份文件之前**，此时备份文件尚未被看过一眼，绝不能报成「文件损坏」。
    case snapshotFailed(underlying: String)
    /// 流式替换**已开始清库**后的失败（DB 可能半替换，须从快照回滚）。
    /// 扫描/头字段阶段的失败不裹这层 —— 那时 DB 尚未动过，回滚是纯浪费。
    case replacementFailed(underlying: String)
}

/// 导入错误 → 用户可读文案（设置页导入与 AirDrop/打开方式导入两入口共用，防口径漂移）。
///
/// 口径：**每个阶段说自己那句**。旧版把 `backupUnreadable` / 快照失败 / 落库失败 / 重入
/// 全部落进兜底的「备份文件无效或已损坏」，用户和我们都无从区分「文件坏了」和
/// 「这台机器读不到 / 写不下」（2026-09-30 iOS 真机 1.1GB 备份导入排查）。
/// 带 `underlying` 的阶段一律附原始错误串（beta 期自证用，`backup.importDiagnosis`）。
func importFailMessageForUser(_ error: Error, lang: String) -> String {
    func diagnose(_ stage: String, _ reason: String) -> String {
        // 原始 underlying 可能是整棵 CoreData 错误树（数 KB），弹窗放不下：截前 300 字符，
        // 完整串仍由调用方 NSLog 落到系统日志里。
        let tail = reason.count > 300 ? String(reason.prefix(300)) + "…" : reason
        return L10n.tr("backup.importDiagnosis", [stage, tail], lang: lang)
    }
    switch error {
    case ImportError.recoveryRequired:
        return L10n.tr("backup.recoveryFailed", lang: lang)
    case ImportError.rolledBack:
        return L10n.tr("backup.importRolledBack", lang: lang)
    case ImportError.readFailed(let reason):
        return diagnose(L10n.tr("backup.importReadFailed", lang: lang), reason)
    case ImportError.automaticBackupChanged:
        return L10n.tr("backup.automaticBackupChanged", lang: lang)
    case ImportError.backupUnreadable:
        return L10n.tr("backup.importReadFailed", lang: lang)
    case ImportError.emptyBackup:
        return L10n.tr("backup.importEmpty", lang: lang)
    case ImportError.snapshotFailed(let reason):
        return diagnose(L10n.tr("backup.importSnapshotFailed", lang: lang), reason)
    case ImportError.replacementFailed(let reason):
        return diagnose(L10n.tr("backup.importStoreFailed", lang: lang), reason)
    case ImportError.alreadyImporting:
        return L10n.tr("backup.importLocked", lang: lang)
    case let decodingError as DecodingError:
        return diagnose(L10n.tr("backup.importDecodeFailed", lang: lang), decodingFailReason(decodingError))
    default:
        return diagnose(L10n.tr("backup.importUnknown", lang: lang), String(describing: error))
    }
}

/// `DecodingError` 里真正有信息量的那一段（`localizedDescription` 会把整棵 codingPath 的
/// Swift 反射类型名糊上来，一行塞不进弹窗）。
private func decodingFailReason(_ error: DecodingError) -> String {
    func path(_ context: DecodingError.Context) -> String {
        context.codingPath.isEmpty ? "root" : context.codingPath.map(\.stringValue).joined(separator: ".")
    }
    switch error {
    case .keyNotFound(let key, let context):
        return "keyNotFound \(key.stringValue) @ \(path(context))"
    case .typeMismatch(let type, let context):
        return "typeMismatch \(type) @ \(path(context)): \(context.debugDescription)"
    case .valueNotFound(let type, let context):
        return "valueNotFound \(type) @ \(path(context))"
    case .dataCorrupted(let context):
        return "dataCorrupted @ \(path(context)): \(context.debugDescription)"
    @unknown default:
        return String(describing: error)
    }
}

/// 整库替换锁定态环境键：根容器在替换或回滚时置 true，下层 LibraryView 据此
/// 切静态占位分支（不持有任何 Game/Group，杜绝 detached 渲染崩溃 2026-09-08）。
private struct LibraryReplacingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var libraryReplacing: Bool {
        get { self[LibraryReplacingKey.self] }
        set { self[LibraryReplacingKey.self] = newValue }
    }
}

/// 空库恢复询问的内容（供 .platformConfirmDialog presenting 识别）。
struct EmptyRestoreInfo: Identifiable, Sendable {
    let id = UUID()
    let contents: BackupFileContents
    let source: URL
    let date: Date
    let isSnapshot: Bool

    func dateMessage(language: String) -> String {
        let dateText = L10n.date(date, date: .abbreviated, time: .standard, language: language)
        return L10n.tr(isSnapshot ? "backup.sqliteRestoreDate" : "backup.jsonRestoreDate", [dateText], lang: language)
    }

    static func modifiedDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    static func find(in directory: URL, legacyURL: URL) -> EmptyRestoreInfo? {
        let snapshot = try? LocalSnapshotBackup.rolling(in: directory)
        let snapshotInfo = snapshot.flatMap { rolling -> EmptyRestoreInfo? in
            guard rolling.contents.hasContent else { return nil }
            return EmptyRestoreInfo(contents: rolling.contents, source: rolling.store,
                                    date: rolling.manifest.createdAt, isSnapshot: true)
        }
        guard let date = modifiedDate(of: legacyURL), snapshotInfo.map({ $0.date < date }) ?? true else {
            return snapshotInfo
        }
        let contents = BackupWriter.countContents(at: legacyURL)
        guard contents.hasContent, modifiedDate(of: legacyURL) == date else { return snapshotInfo }
        return EmptyRestoreInfo(contents: contents, source: legacyURL, date: date, isSnapshot: false)
    }
}

/// 根视图包装：承载启动检查与「检测到库为空」恢复询问。
/// 挂在 WindowGroup 最外层，macOS/iOS 共用。
struct AutoBackupContainer<Content: View>: View {
    @StateObject private var backup = AutoBackup.shared
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    private var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    /// 空库恢复弹窗的呈现绑定：出现时弹、消失时清 state。
    private var emptyRestoreBinding: Binding<Bool> {
        Binding(
            get: { backup.emptyRestoreInfo != nil },
            set: { if !$0 { backup.dismissEmptyRestore() } }
        )
    }

    /// 空库恢复询问正文。旧版备份（不含账号段）追加一句「恢复后需重新绑定」——
    /// 2026-10-02 事故：空库恢复把 591 款游戏救回来了，账号绑定却静默全丢，
    /// 因为备份格式压根没覆盖那张表，而弹窗只说「恢复」。
    private var emptyRestoreMessage: String {
        let count = backup.emptyRestoreInfo?.contents.gameCount ?? 0
        var text = count == 0
            ? L10n.tr("backup.emptyRestoreOtherData", lang: language)
            : L10n.tr("backup.emptyRestoreMessage", [count], lang: language)
        if let info = backup.emptyRestoreInfo { text += "\n" + info.dateMessage(language: language) }
        if backup.emptyRestoreInfo?.contents.hasAccountsKey == false {
            text += "\n" + L10n.tr("backup.emptyRestoreNoAccounts", lang: language)
        }
        return text
    }

    var body: some View {
        ZStack {
            content
                // 导入锁定时禁用底层一切交互（挡手；挡渲染靠 LibraryView 的分支占位）。
                .disabled(backup.importProgress != nil || backup.recoveryFailure != nil)
            if let failure = backup.recoveryFailure {
                Color.black.opacity(0.6).ignoresSafeArea()
                    .overlay {
                        VStack(spacing: 16) {
                            Text(verbatim: L10n.tr(failure, lang: language))
                                .multilineTextAlignment(.center)
                            Button(L10n.tr("backup.retryRecovery", lang: language)) {
                                Task { @MainActor in
                                    if await backup.recoverIfNeeded(context: context) {
                                        PlatformMigration.scheduleIfNeeded(container: context.container) { error in
                                            AppErrors.shared.report(error, key: "startup.maintenanceFailed")
                                        }
                                        backup.performStartupCheck(context: context, currentVersion: currentVersion)
                                    }
                                }
                            }
                        }
                        .padding(28).frame(maxWidth: 400)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
            }
            // 整库替换锁定期全屏进度遮罩：吃掉所有触摸，防止用户在新旧库交替时操作。
            if let frac = backup.importProgress {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .allowsHitTesting(true)
                    .overlay {
                        VStack(spacing: 12) {
                            ProgressView(value: frac)
                                .frame(width: 220)
                            LText("backup.importing")
                                .foregroundStyle(.white)
                                .font(.headline)
                            Text("\(Int((frac * 100).rounded()))%")
                                .foregroundStyle(.white.opacity(0.85))
                                .font(.subheadline.monospacedDigit())
                            LText("backup.importingHint")
                                .foregroundStyle(.white.opacity(0.7))
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                        }
                        .padding(28)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
            }
        }
            .environment(\.libraryReplacing, backup.isReplacingLibrary || backup.recoveryFailure != nil)
            .modifier(AppErrorPresenter())
            .platformConfirmDialog(
                L10n.tr("backup.emptyRestoreTitle", lang: language),
                isPresented: emptyRestoreBinding,
                message: emptyRestoreMessage,
                cancelTitle: L10n.tr("backup.keepEmpty", lang: language),
                actions: [
                    ConfirmAction(title: L10n.tr("backup.restoreNow", lang: language)) { [selected = backup.emptyRestoreInfo] in
                        guard let selected else { return }
                        let context = context
                        Task { @MainActor in
                            do { try await backup.restoreFromAutoBackup(context: context, selected: selected) }
                            catch ImportError.automaticBackupChanged {
                                AppErrors.shared.report(ImportError.automaticBackupChanged, key: "backup.automaticBackupChanged")
                            }
                            catch { AppErrors.shared.report(error, key: "backup.restoreFailed") }
                        }
                    }
                ]
            )
            .task {
                let context = context
                AutoBackup.shared.setup(container: context.container)
                if await AutoBackup.shared.recoverIfNeeded(context: context) {
                    PlatformMigration.scheduleIfNeeded(container: context.container) { error in
                        AppErrors.shared.report(error, key: "startup.maintenanceFailed")
                    }
                    AutoBackup.shared.performStartupCheck(context: context, currentVersion: currentVersion)
                }
            }
    }
}
