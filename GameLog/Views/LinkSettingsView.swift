import SwiftUI
import SwiftData

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import UIKit
import UniformTypeIdentifiers
#endif

/// 关联设置：跟**外部服务**有关的三件事 —— SteamGridDB API Key、游戏账号、数据备份。
///
/// 这三样此前都住在「设置」里，但它们本质上不是「本机偏好」：一个是外部服务的凭证，
/// 一个是外部服务的绑定与网络同步，一个是整库的导入导出。2026-09-18 用户决定把它们整体
/// 搬到这里，入口分两端：
/// - **macOS**：App 菜单「设置…」正下方的第二个菜单项（⌘⇧,），开一个独立窗口；
/// - **iOS / iPadOS**：底部页签栏「统计」与「设置」之间的第三个位置。
///
/// 游戏账号这一节**不是一层跳转**：账号列表与同步动作直接铺在页面上，只有点某一个具体
/// 账号才 push 进二级页（用户明确要求）。为此这一页**必须**有 `NavigationStack`
/// （macOS 也是）—— 账号行是 `NavigationLink(value:)` + `navigationDestination` 的 push。
///
/// 版式与设置页同源（`Form` + `.formStyle(.grouped)`）：这两页在用户眼里是同胞，
/// 用同一套版式才能在两个窗口之间来回看时不觉得换了个 app。
struct LinkSettingsView: View {
    let backupOnly: Bool
    init(backupOnly: Bool = false) { self.backupOnly = backupOnly }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    private var steamGridDBKey: String { artworkCredentials.value }
    @AppStorage(UserCustomization.autoBackupKey) private var autoBackup = true
    #if os(macOS)
    /// macOS 专属偏好键；iOS 始终显示完整导航栏标题，不受备份同步过来的 macOS 键值影响。
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    #else
    @State private var viewportWidth: CGFloat = 0
    #endif

    @Query(sort: \LinkedAccount.linkedAt) private var accounts: [LinkedAccount]

    // MARK: - 账号状态

    @State private var showingAdd = false
    @State private var syncing: Set<UUID> = []
    @ObservedObject private var syncState = ExternalSyncState.shared
    @State private var retryAccountIDs: Set<UUID> = []
    @State private var banner: String?

    private func isAccountSyncing(_ localId: UUID) -> Bool {
        syncing.contains(localId) || syncState.isSyncing(localId)
    }

    private var anyAccountSyncing: Bool {
        !syncing.isEmpty || !syncState.syncingAccountIDs.isEmpty
    }

    /// 还活着的账号。解绑会 `context.delete(account)` + `save()`，而 `@Query` 结果数组
    /// 会滞后一帧 —— 读死账号的 `displayName` / `localId` 就是 SwiftData fatal
    ///（判据见 `Game.isLive`）。本页所有列表与反查都从这一个入口取。
    private var liveAccounts: [LinkedAccount] { accounts.filter(\.isLive) }

    // MARK: - SteamGridDB key 状态

    /// key 是否明文显示。
    @State private var showKey = false
    /// 复制按钮短暂显示 ✓ 回执状态。
    @State private var keyCopied = false
    @State private var keyCopyResetTask: Task<Void, Never>?
    /// key 验证状态（改动时自动校验，✓/✗）。
    @State private var keyStatus: SteamGridDBKeyStatus = .idle
    /// 最近一次已验证为有效的 key（避免重复请求）。
    @State private var validatedKey = ""
    @State private var keyValidationTask: Task<Void, Never>?

    // MARK: - 备份状态

    @State private var statusMessage: String?
    @State private var transferFile: TransferFile?
    /// macOS 分享备份：待分享的临时文件 URL + 分享面板锚点触发开关。
    @State private var backupShareURL: URL?
    @State private var showingBackupShare = false
    /// 导出禁重入（2026-09-08）：BackupManager.encode 主线程同步编码，800MB 库
    /// 数秒卡死；连点会叠多个 1GB Data 编码。置位期间禁用导出按钮。
    @State private var isExporting = false
    /// 是否显示「从自动备份恢复」确认。
    @State private var showingAutoRestoreConfirm = false
    @State private var autoRestoreSelection: EmptyRestoreInfo?
    @State private var isCheckingAutoBackup = false

    var body: some View {
        NavigationStack {
            Form {
                if !backupOnly {
                    steamGridDBSection
                    accountsSection
                }
                backupSection.adaptivePreviewAnchor("backup")
            }
            .formStyle(.grouped)
            #if DEBUG
            .modifier(AdaptivePreviewScroll())
            #endif
            #if os(macOS)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            #else
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if abs(viewportWidth - width) > 0.5 {
                    viewportWidth = width
                }
            }
            .contentMargins(.horizontal, wideHorizontalMargin, for: .scrollContent)
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            #endif
            .toolbar {
                if backupOnly {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.tr("common.close", lang: language)) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                // 按 localId 反查而不是把对象本身塞进导航值：解绑会把账号删掉，
                // 反查让「已经不存在」变成一个可表达的状态，而不是去碰一个已删除的对象。
                if let account = liveAccounts.first(where: { $0.localId == id }) {
                    ExternalAccountDetailView(account: account)
                } else {
                    Color.clear
                }
            }
            #if os(macOS)
            .modifier(BackupNavigationTitle(enabled: backupOnly, title: L10n.tr("settings.dataBackups", lang: language)))
            #else
            .navigationTitle(L10n.tr(backupOnly ? "settings.dataBackups" : "links.title", lang: language))
            .navigationBarTitleDisplayMode(backupOnly ? .inline : .automatic)
            #endif
        }
        .sheet(isPresented: $showingAdd) {
            AddExternalAccountView { account in
                showingAdd = false
                sync(account)
            }
        }
        #if os(macOS)
        // 用 min 而非固定：这一页要能装下详情子页（比它更长），也要能拉大看长账号列表。
        .frame(minWidth: 520, minHeight: 640)
        #endif
        // 这三个 modifier 是 key 校验的**唯一驱动**，必须跟着这一节走：
        // 留在设置页就会静默失效（那一页已经不认识这个 key 了）。
        .onAppear { if !backupOnly { validateKey() } }
        .onChange(of: steamGridDBKey) { _, _ in
            keyCopyResetTask?.cancel()
            keyCopied = false
            if !backupOnly { validateKey() }
        }
        .onChange(of: autoBackup) { _, enabled in if enabled { AutoBackup.shared.scheduleWrite() } }
        .sheet(item: $transferFile) { file in
            TransferPreviewSheet(file: file)
        }
        .onDisappear {
            keyValidationTask?.cancel()
            keyCopyResetTask?.cancel()
        }
        .platformConfirmDialog(
            L10n.tr("backup.restoreTitle", lang: language),
            isPresented: $showingAutoRestoreConfirm,
            message: automaticRestoreMessage,
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(title: L10n.tr("backup.restoreAction", lang: language), isDestructive: true) { [selected = autoRestoreSelection] in
                    if let selected { restoreFromAutoBackup(selected) }
                }
            ]
        )
    }

    // MARK: - 分区

    #if os(iOS)
    private var wideHorizontalMargin: CGFloat? {
        guard viewportWidth > 720 else { return nil }
        return max(20, (viewportWidth - 680) / 2)
    }
    #endif

    private var steamGridDBField: some View {
        Group {
            if showKey {
                TextField(L10n.tr("links.steamGridDBKey", lang: language), text: artworkCredentials.binding)
            } else {
                SecureField(L10n.tr("links.steamGridDBKey", lang: language), text: artworkCredentials.binding)
            }
        }
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        .textFieldStyle(.plain)
        #else
        .textFieldStyle(.roundedBorder)
        #endif
    }

    @ViewBuilder
    private var steamGridDBActionButtons: some View {
        let hasKey = !steamGridDBKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let toggleLabel = L10n.tr(showKey ? "settings.apiKeyHide" : "settings.apiKeyShow", lang: language)
        let copyLabel = L10n.tr(keyCopied ? "settings.apiKeyCopied" : "settings.apiKeyCopy", lang: language)

        Button {
            showKey.toggle()
        } label: {
            Image(systemName: showKey ? "eye.slash" : "eye")
                #if os(iOS)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                #else
                .frame(width: 16, height: 16)
                #endif
        }
        #if os(iOS)
        .buttonStyle(.borderless)
        #else
        .appStandardButton()
        .frame(width: 28, height: 26)
        #endif
        .help(toggleLabel)
        .accessibilityLabel(toggleLabel)

        Button {
            copyKey()
        } label: {
            Group {
                if keyCopied {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "doc.on.doc")
                }
            }
            #if os(iOS)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            #else
            .frame(width: 16, height: 16)
            #endif
        }
        #if os(iOS)
        .buttonStyle(.borderless)
        #else
        .appStandardButton()
        .frame(width: 28, height: 26)
        #endif
        .disabled(!hasKey)
        .help(copyLabel)
        .accessibilityLabel(copyLabel)
    }

    private var steamGridDBSection: some View {
        Section {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    steamGridDBField
                    HStack(spacing: 8) {
                        #if os(iOS)
                        HStack(spacing: 0) { steamGridDBActionButtons }
                        #else
                        steamGridDBActionButtons
                        #endif
                        Spacer(minLength: 0)
                        if keyStatus != .idle {
                            keyStatusIcon
                                .frame(width: 20, height: 20)
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    steamGridDBField
                    #if os(iOS)
                    HStack(spacing: 0) { steamGridDBActionButtons }
                    #else
                    steamGridDBActionButtons
                    #endif
                    if keyStatus != .idle {
                        keyStatusIcon
                            .frame(width: 20, height: 20)
                    }
                }
            }
        } header: {
            Text(verbatim: L10n.tr("links.steamgriddb", lang: language))
        } footer: {
            LText("links.steamGridDBHint")
        }
    }

    /// 游戏账号列表：本节就是「账号页」的全部内容，不是通往账号页的入口。
    private var accountsSection: some View {
        Section {
            if liveAccounts.isEmpty {
                LText("account.empty")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(liveAccounts) { account in
                    HStack(spacing: 8) {
                        NavigationLink(value: account.localId) {
                            ExternalAccountRowContent(account: account)
                        }
                        ExternalAccountSyncButton(
                            account: account,
                            syncing: isAccountSyncing(account.localId)
                        ) {
                            sync(account)
                        }
                    }
                    #if !os(macOS)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            sync(account)
                        } label: {
                            Label(L10n.tr("account.detail.sync", lang: language), systemImage: AccountUI.syncIcon)
                        }
                        .tint(.accentColor)
                        .disabled(isAccountSyncing(account.localId))
                    }
                    #endif
                }
            }
            #if os(macOS)
            WrappingLayout(spacing: 8, lineSpacing: 8) {
                if !liveAccounts.isEmpty {
                    Button { syncAll() } label: {
                        Label(L10n.tr("account.syncAll", lang: language),
                              systemImage: AccountUI.syncIcon)
                    }
                    .appStandardButton()
                    .disabled(anyAccountSyncing)
                }
                Button { showingAdd = true } label: {
                    Label(L10n.tr("account.add", lang: language), systemImage: "plus")
                }
                .appStandardButton()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #else
            if !liveAccounts.isEmpty {
                Button { syncAll() } label: {
                    Label(L10n.tr("account.syncAll", lang: language),
                          systemImage: AccountUI.syncIcon)
                }
                .disabled(anyAccountSyncing)
            }
            Button { showingAdd = true } label: {
                Label(L10n.tr("account.add", lang: language), systemImage: "plus")
            }
            #endif
            if liveAccounts.contains(where: { retryAccountIDs.contains($0.localId) }) {
                Button(L10n.tr("account.retrySync", lang: language)) { syncAll(only: retryAccountIDs) }
                    .disabled(anyAccountSyncing)
            }
            if let banner {
                Text(verbatim: banner)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack(spacing: 6) {
                Text(verbatim: L10n.tr("links.accounts", lang: language))
                TagLabel(text: L10n.tr("account.experimental", lang: language), tint: .orange)
            }
        } footer: {
            LText("links.accountsHint")
        }
    }

    private var backupSection: some View {
        Section(L10n.tr("links.backup", lang: language)) {
            Toggle(L10n.tr("links.autoBackup", lang: language), isOn: $autoBackup)

            BackupFreshnessView(showSize: true)

            #if os(macOS)
            WrappingLayout(spacing: 8, lineSpacing: 8) {
                Button(L10n.tr("backup.backupNow", lang: language)) { backupNow() }
                    .appStandardButton()
                Button(L10n.tr("backup.autobackupRestore", lang: language)) { promptForAutomaticRestore() }
                .disabled(isCheckingAutoBackup)
                    .appStandardButton()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            WrappingLayout(spacing: 8, lineSpacing: 8) {
                Button(L10n.tr("backup.export", lang: language)) { export() }
                    .appStandardButton()
                    .disabled(isExporting)
                Button(L10n.tr("backup.share", lang: language)) {
                    shareBackup()
                }
                .appStandardButton()
                .disabled(isExporting)
                // 系统分享面板（含 AirDrop）从本按钮位置弹出；anchor 隐藏在按钮背后。
                .background {
                    if let url = backupShareURL {
                        MacSharingAnchor(isPresented: $showingBackupShare) { [url] }
                    }
                }
                Button(L10n.tr("transferUI.open", lang: language)) { importBackup() }
                    .appStandardButton()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #else
            Button(L10n.tr("backup.backupNow", lang: language)) { backupNow() }
            Button(L10n.tr("backup.autobackupRestore", lang: language)) { promptForAutomaticRestore() }
                .disabled(isCheckingAutoBackup)
            // iOS：导出分享单由 prepareBackupShare 直接以 UIKit 呈现（不走 SwiftUI sheet，
            // 规避 sheet 首次弹出为空白、需先弹其他窗「预热」的问题）。
            Button(L10n.tr("backup.export", lang: language)) { prepareBackupShare() }
                .disabled(isExporting)
            Button(L10n.tr("transferUI.open", lang: language)) { importBackup() }
            #endif
            if let statusMessage {
                Text(verbatim: statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 同步

    private func sync(_ account: LinkedAccount) {
        guard !syncing.contains(account.localId) else { return }
        // 记下 localId 再进 Task：await 期间用户完全可能解绑这个账号（对象被删），
        // await 之后**不能再碰 `account`**（读 `displayName` 即 SwiftData fatal）。
        // 本行自身仍要读一次，先在这里取好。
        let localId = account.localId
        let displayName = account.displayName
        syncing.insert(localId)
        banner = nil
        Task { @MainActor in
            let result = await ExternalSyncDriver.sync(account, container: context.container,
                                                       language: AppLanguage(localeCode: language))
            syncing.remove(localId)
            // 账号已不在库里（解绑了）：这轮结果无处可归属，直接丢弃。
            guard accounts.contains(where: { $0.isLive && $0.localId == localId }) else { return }
            retryAccountIDs.remove(localId)
            if result.isRetryable { retryAccountIDs.insert(localId) }
            banner = result.message(name: displayName, language: language)
        }
    }

    private func syncAll(only ids: Set<UUID>? = nil) {
        let targets = liveAccounts.filter { ids?.contains($0.localId) ?? true }
        let names = Dictionary(uniqueKeysWithValues: targets.map { ($0.localId, $0.displayName) })
        let order = targets.map(\.localId)
        guard !targets.isEmpty else { return }
        syncing = Set(targets.map(\.localId))
        banner = nil
        Task { @MainActor in
            var results = await ExternalSyncDriver.syncAll(targets, container: context.container,
                                                           language: AppLanguage(localeCode: language))
            syncing.subtract(order)
            for id in order where results[id] == nil { results[id] = ExternalSyncResult(interrupted: true) }
            retryAccountIDs.subtract(order)
            retryAccountIDs.formUnion(results.filter { $0.value.isRetryable }.keys)
            let values = results.values
            let counts = L10n.tr("account.syncTotals", [values.filter(\.isSuccess).count,
                                values.filter(\.partial).count, values.filter(\.skipped).count,
                                values.filter { $0.error != nil }.count], lang: language)
            let details = order.compactMap { id in
                results[id]?.message(name: names[id] ?? "", language: language)
            }.joined(separator: "\n")
            banner = counts + "\n" + details
        }
    }

    // MARK: - SteamGridDB key 验证

    /// key 验证状态图标：空=无、转圈=验证中、✓=有效、✗=无效。
    @ViewBuilder
    private var keyStatusIcon: some View {
        switch keyStatus {
        case .idle:
            EmptyView()
        case .checking:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(L10n.tr("settings.apiKeyChecking", lang: language))
        case .valid:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help(L10n.tr("settings.apiKeyValid", lang: language))
                .accessibilityLabel(L10n.tr("settings.apiKeyValid", lang: language))
        case .invalid:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .help(L10n.tr("settings.apiKeyInvalid", lang: language))
                .accessibilityLabel(L10n.tr("settings.apiKeyInvalid", lang: language))
        }
    }

    /// 复制 key（复制净化后的值，不带网页粘贴进来的多余文字）。
    private func copyKey() {
        let key = SteamGridDBClient.sanitizedKey(steamGridDBKey)
        guard !key.isEmpty else { return }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        #else
        UIPasteboard.general.string = key
        #endif
        keyCopyResetTask?.cancel()
        keyCopied = true
        AccessibilityNotification.Announcement(L10n.tr("settings.apiKeyCopied", lang: language)).post()
        keyCopyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            keyCopied = false
        }
    }

    /// 校验 key 可用性：取净化后的 key，调 SteamGridDB 搜索接口，200=✓、失败=✗。
    /// 防抖 400ms + 代际守卫，只在停止输入后发一次请求；打开本页也会校验一次。
    private func validateKey() {
        keyValidationTask?.cancel()
        let key = SteamGridDBClient.sanitizedKey(steamGridDBKey)
        guard !key.isEmpty else {
            keyStatus = .idle
            validatedKey = ""
            return
        }
        if keyStatus == .valid, validatedKey == key { return }
        validatedKey = key
        keyStatus = .checking
        let task = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            do {
                _ = try await SteamGridDBClient(apiKey: key).search(term: "zelda")
                guard !Task.isCancelled else { return }
                keyStatus = .valid
            } catch {
                guard !Task.isCancelled else { return }
                keyStatus = .invalid
            }
        }
        keyValidationTask = task
    }

    // MARK: - 备份

    /// 备份导出文件名（macOS NSSavePanel 预填名 / 双平台分享临时文件共用；POSIX locale 保证格式稳定）。
    private func backupFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HH-mm"
        return "GameLog-backup-\(formatter.string(from: Date())).gamelogbackup"
    }

    /// 起后台导出任务：期间按钮禁用 + 「正在导出」状态，完成/失败回填文案。
    private func startStreamingExport(to url: URL,
                                      onDone: @escaping @MainActor () -> Void = {}) {
        isExporting = true
        statusMessage = L10n.tr("backup.exporting", lang: language)
        let language = language
        Task { @MainActor in
            defer { isExporting = false }
            do {
                _ = try await BackupArchiveV2.export(to: url, context: context)
                onDone()
            } catch {
                NSLog("GameLog export failed: %@", String(describing: error))
                statusMessage = L10n.tr("backup.exportFailed", lang: language)
            }
        }
    }

    #if os(macOS)
    private func export() {
        // 禁重入：导出进行中按钮已禁用，此处双保险（2026-09-08）。
        guard !isExporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gamelogBackup]
        panel.nameFieldStringValue = backupFileName()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        startStreamingExport(to: url) {
            statusMessage = L10n.tr("backup.exportDone", lang: language)
        }
    }

    /// macOS 分享备份：后台流式导出临时文件 → 完成后从按钮位置弹系统分享面板（含 AirDrop）。
    private func shareBackup() {
        guard !isExporting else { return }
        let url = AppTemporaryFiles.directory.appendingPathComponent(backupFileName())
        startStreamingExport(to: url) {
            self.statusMessage = nil
            self.backupShareURL = url
            self.showingBackupShare = true
        }
    }
    #endif

    #if !os(macOS)
    /// iOS 备份导出：后台流式写临时文件 → 完成后直接用 UIKit 呈现系统分享单（含 AirDrop / 存储到文件）。
    /// 不走 SwiftUI sheet：挂 Form 行按钮上的 sheet 首次弹窗会呈现为空白、静默失败（先弹别的窗可「预热」）。
    private func prepareBackupShare() {
        guard !isExporting else { return }
        let url = AppTemporaryFiles.directory.appendingPathComponent(backupFileName())
        let language = language
        startStreamingExport(to: url) {
            if !presentShareSheet(url: url) {
                statusMessage = L10n.tr("backup.exportFailed", lang: language)
            } else {
                statusMessage = nil
            }
        }
    }
    #endif

    private func importBackup() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gamelogBackup, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        transferFile = TransferFile(url: url)
        #else
        // iOS：裸 UIDocumentPickerViewController（DocumentPicker），不走 SwiftUI fileImporter。
        DocumentPicker.present(types: [.gamelogBackup, .json]) { url in
            transferFile = TransferFile(url: url)
        }
        #endif
    }

    private func backupNow() {
        // 据实提示：写盘失败（磁盘满等）时不再误报「已保存备份」。
        // 编码在后台进行，完成后回填状态消息（主线程不阻塞，按钮期间不转圈——大库下也秒回）。
        AutoBackup.shared.writeNowWithStatus { result in
            switch result {
            case .saved: statusMessage = L10n.tr("backup.nowDone", lang: language)
            case .jsonOnly: statusMessage = L10n.tr("backup.jsonSaved", lang: language)
            case .busy: statusMessage = L10n.tr("backup.nowBusy", lang: language)
            case .failed: statusMessage = L10n.tr("backup.nowFailed", lang: language)
            }
        }
    }

    private var automaticRestoreMessage: String {
        let prompt = L10n.tr("backup.autobackupRestoreConfirm", lang: language)
        guard let autoRestoreSelection else { return prompt }
        return prompt + "\n" + autoRestoreSelection.dateMessage(language: language)
    }

    private func promptForAutomaticRestore() {
        guard !isCheckingAutoBackup else { return }
        isCheckingAutoBackup = true
        Task { @MainActor in
            defer { isCheckingAutoBackup = false }
            guard let selected = await AutoBackup.findAutomaticBackup() else {
                statusMessage = L10n.tr("backup.noBackupYet", lang: language)
                return
            }
            autoRestoreSelection = selected
            showingAutoRestoreConfirm = true
        }
    }

    private func restoreFromAutoBackup(_ selected: EmptyRestoreInfo) {
        // 统一入口是 async：包 Task，后台重建期间主线程不卡，完成后回填状态。
        // 进度遮罩由根容器按 importProgress 自动呈现。
        let context = context
        Task { @MainActor in
            do {
                try await AutoBackup.shared.restoreFromAutoBackup(context: context, selected: selected)
                statusMessage = L10n.tr("backup.restoreDone", lang: language)
            } catch ImportError.automaticBackupChanged {
                statusMessage = L10n.tr("backup.automaticBackupChanged", lang: language)
            } catch {
                statusMessage = L10n.tr("backup.restoreFailed", lang: language)
            }
        }
    }
}

struct BackupFreshnessView: View {
    let showSize: Bool
    @Environment(\.appLanguageCode) private var language
    @ObservedObject private var backup = AutoBackup.shared
    @State private var snapshot: Result<Date?, Error>?

    private func timestamp(_ date: Date?) -> String {
        guard let date else { return L10n.tr("backup.noBackupYet", lang: language) }
        return L10n.date(date, date: .abbreviated, time: .standard, language: language)
    }

    private var jsonText: String {
        let date = AutoBackup.lastBackupDate
        let size = showSize && date != nil
            ? L10n.tr("backup.sizeSuffix", [ByteFormat.fileSize(Int64(AutoBackup.lastBackupSize))], lang: language)
            : ""
        return L10n.tr("backup.jsonDate", [timestamp(date) + size], lang: language)
    }

    var body: some View {
        let directory = AutoBackup.backupDir
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: jsonText)
            switch snapshot {
            case .success(let date):
                Text(verbatim: L10n.tr("backup.sqliteDate", [timestamp(date)], lang: language))
            case .failure:
                LText("backup.sqliteUnreadable")
            case nil:
                Text(verbatim: L10n.tr("backup.sqliteDate", ["…"], lang: language))
            }
            if let error = AutoBackup.snapshotCaptureError {
                Text(verbatim: L10n.tr("backup.sqliteFailed", [error], lang: language))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .task(id: backup.backupStatusRevision) {
            let result = await Task.detached(priority: .utility) {
                Result { try LocalSnapshotBackup.rollingDate(in: directory) }
            }.value
            if !Task.isCancelled { snapshot = result }
        }
        .id(directory)
    }
}

/// SteamGridDB key 校验状态：无输入=idle，校验中=checking，通过=valid，失败=invalid。
private enum SteamGridDBKeyStatus {
    case idle, checking, valid, invalid
}

#if os(macOS)
private struct BackupNavigationTitle: ViewModifier {
    let enabled: Bool
    let title: String

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.navigationTitle(title) } else { content }
    }
}
#endif
