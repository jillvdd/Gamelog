import SwiftUI
import SwiftData
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

@main
private enum GameLogLaunch {
    @MainActor
    static func main() {
        #if DEBUG && os(macOS)
        // A test root redirects files and credentials, but UserDefaults follows the bundle ID.
        if StoreLocation.hasTestRootArgument {
            guard let bundleID = Bundle.main.bundleIdentifier, bundleID != "com.abcleg.GameLog" else {
                fputs("GameLog: --gamelog-test-root requires a separate PRODUCT_BUNDLE_IDENTIFIER, such as com.abcleg.GameLog.mac-review.\n", stderr)
                exit(EXIT_FAILURE)
            }
            guard StoreLocation.testRootDirectory != nil else {
                fputs("GameLog: --gamelog-test-root requires a directory path.\n", stderr)
                exit(EXIT_FAILURE)
            }
        }
        #endif
        GameLogApp.main()
    }
}

struct GameLogApp: App {
    @AppStorage("appLanguage") private var languageCode = AppLanguage.chinese.localeCode
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// 各场景共享同一个容器实例。
    @StateObject private var startup = StartupContainer()

    fileprivate static func makeContainer() throws -> ModelContainer {
        // 外部账号同步（beta 3.1）新增 LinkedAccount / ExternalGameRecord 两个实体，
        // 并在 Game 上加了一条 .nullify 反向关系。纯增量 + 全部声明处带默认值 →
        // SwiftData 轻量迁移可覆盖，无需 VersionedSchema / MigrationStage，不删字段不重建库。
        let schema = Schema([
            Game.self, Completion.self, GameGroup.self,
            LinkedAccount.self, ExternalGameRecord.self
        ])
        do {
            #if DEBUG
            if AdaptivePreviewLibrary.isEnabled {
                return try AdaptivePreviewLibrary.makeContainer(schema: schema)
            }
            #endif
            let container: ModelContainer
            if let selection = try StartupRecoveryStore.appStore.active() {
                PlatformMigration.sanitizeDatabase(at: selection.store)
                container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: selection.store)])
                AutoBackup.recoveredBackupDirectory = selection.platformBackupDirectory
                AutoBackup.recoveredLibraryID = selection.store.deletingLastPathComponent().lastPathComponent
            } else {
                AutoBackup.recoveredBackupDirectory = nil
                AutoBackup.recoveredLibraryID = nil
                #if os(macOS)
                // macOS 非沙盒：SwiftData 默认库落在全用户共享的 Application Support/default.store，
                // 三次「打开就空库」都发生在这个全局文件上。启动时先确保库在 app 专属目录
                // （首次启动整体 rename 旧库；失败则继续用旧库，下次重试 —— 绝不新开空库）。
                // sanitize 必须针对**本次实际要打开的**库、且在容器创建前跑。
                let storeURL = StoreLocation.prepare()
                PlatformMigration.sanitizeDatabase(at: storeURL)
                container = try ModelContainer(
                    for: schema,
                    configurations: [ModelConfiguration(url: storeURL)]
                )
                #else
                PlatformMigration.sanitizeDefaultStore()
                container = try ModelContainer(for: schema)
                #endif
            }
            // PlatformMigration.migrate runs in AutoBackupContainer after recoverIfNeeded completes
            // so interrupted-import rollbacks are never preempted by startup migrations.
            container.mainContext.autosaveEnabled = false
            return container
        } catch {
            throw error
        }
    }

    var body: some Scene {
        WindowGroup {
            // LaunchGate：开屏界面（品牌图标 + app 名 + 进度条），主界面就绪后淡出接管。
            // iOS 另有系统 UILaunchScreen 静态开屏（点图标瞬间显示，底色一致无缝衔接）。
            StartupContainerView(startup: startup) {
                LaunchGate {
                    // AutoBackupContainer：启动时执行自动备份的启动检查（启动备份/版本快照/空库检测恢复）。
                    AutoBackupContainer {
                        Group {
                            #if os(macOS)
                            RootView()
                            #else
                            iOSRootView()
                            #endif
                        }
                        .modifier(TransferFileOpenPresenter())
                        .environment(\.appLanguageCode, languageCode)
                        .environment(\.locale, Locale(identifier: languageCode))
                        #if os(macOS)
                        .onAppear { UserCustomization.applyDockIcon() }
                        #endif
                    }
                }
                .environment(\.appLanguageCode, languageCode)
                .environment(\.locale, Locale(identifier: languageCode))
            }
        }
        #if os(macOS)
        // 尺寸契约与内容对齐：`RootView` 自己声明了 `minWidth: 980, minHeight: 600`，
        // 但 scene 侧此前什么也没说 —— 首启窗口按系统默认尺寸开出，比内容下限还小，
        // 而且能被拖到下限以下（内容被压扁）。`windowResizability` 让窗口下限就是内容下限。
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button {
                    openWindow(id: "about")
                } label: {
                    Text(verbatim: L10n.tr("about.menu", lang: languageCode))
                }
            }
            // 「关联设置」紧跟在系统「设置…」(⌘,) 的正下方 —— `CommandGroupPlacement.appSettings`
            // 正是系统 Settings 项的位置。它开的是独立窗口而不是第二个设置面板：这一页装的是
            // 外部服务凭证 / 账号绑定 / 整库导入导出，跟「本机偏好」不是一类东西（见 LinkSettingsView）。
            CommandGroup(after: .appSettings) {
                Button {
                    openWindow(id: "linkSettings")
                } label: {
                    Text(verbatim: L10n.tr("links.menu", lang: languageCode))
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])
            }
        }
        #endif

        #if os(macOS)
        Settings {
            StartupContainerView(startup: startup) {
                SettingsView()
                    .modifier(AppErrorPresenter())
                    .environment(\.appLanguageCode, languageCode)
                    .environment(\.locale, Locale(identifier: languageCode))
            }
        }

        Window(Text(verbatim: L10n.tr("app.menu", lang: languageCode)), id: "about") {
            AboutView()
                .environment(\.appLanguageCode, languageCode)
                .environment(\.locale, Locale(identifier: languageCode))
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 380, height: 300)

        // 关联设置独立窗口（App 菜单「关联设置…」⌘⇧, 打开）：SteamGridDB key / 游戏账号 /
        // 数据备份。⚠️ 这一页用 `@Query` 与 `modelContext`，`modelContainer` 必须给上；
        // ⚠️ 窗口标题由这里给，页面自己也**不**设 `navigationTitle` —— 否则「隐藏上方毛玻璃」
        // 会把标题置空，独立窗口就变成无名窗口。
        Window(Text(verbatim: L10n.tr("links.title", lang: languageCode)), id: "linkSettings") {
            StartupContainerView(startup: startup) {
                AutoBackupContainer { LinkSettingsView() }
                    .environment(\.appLanguageCode, languageCode)
                    .environment(\.locale, Locale(identifier: languageCode))
            }
        }
        .defaultSize(width: 560, height: 780)

        // 评价编辑独立窗口（macOS 专属「写字台」）：详情页点「编辑评价」打开，
        // 保存才写回 reviewTitle/reviewBody。当前编辑目标经 ReviewEditorSession 共享。
        Window(Text(verbatim: L10n.tr("review.editor", lang: languageCode)), id: "reviewEditor") {
            StartupContainerView(startup: startup) {
                AutoBackupContainer { ReviewEditorView() }
                    .environment(\.appLanguageCode, languageCode)
                    .environment(\.locale, Locale(identifier: languageCode))
            }
        }
        // 这一整块已经在 `#if os(macOS)` 里（见上），不必再套一层 —— 此前多包的那层
        // 让「哪些 scene 是 macOS 专属」读起来比实际更绕。
        .defaultSize(width: 800, height: 600)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        #endif
    }
}

private extension StartupRecoveryStore {
    static var appStore: StartupRecoveryStore {
        StartupRecoveryStore(root: StoreLocation.recoveredLibrariesDirectory)
    }
}

private extension StartupRecoveryStore.Selection {
    var platformBackupDirectory: URL {
        #if os(macOS)
        return backupDirectory(in: nil)
        #else
        return backupDirectory(in: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
        #endif
    }
}

@MainActor
final class StartupContainer: ObservableObject {
    @Published private(set) var result: Result<ModelContainer, Error>
    @Published private(set) var isRecovering = false
    @Published var recoveryError: String?
    @Published private(set) var failedImages: [StartupRecoveryImporter.AppearanceImage] = []

    func retryAppearance() {
        failedImages = StartupRecoveryImporter.restoreImages(failedImages)
    }

    func dismissAppearanceWarning() { failedImages = [] }

    private let factory: @MainActor () throws -> ModelContainer
    init(factory: @escaping @MainActor () throws -> ModelContainer = GameLogApp.makeContainer) {
        _ = CollectorCurrency.initialize(language: UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.chinese.localeCode)
        self.factory = factory
        result = Result { try factory() }
    }
    func retry() { result = Result { try factory() } }

    func restore(from url: URL) {
        guard !isRecovering else { return }
        isRecovering = true
        recoveryError = nil
        Task {
            defer { isRecovering = false }
            do {
                let recovery = StartupRecoveryStore.appStore
                let prepared = try await StartupRecoveryImporter.prepare(source: url, requestAccess: true, recovery: recovery)
                prepared.container.mainContext.autosaveEnabled = false
                let selection = StartupRecoveryStore.Selection(
                    store: prepared.workspace.appendingPathComponent(recovery.storeFilename),
                    backupDirectory: prepared.workspace.appendingPathComponent("Backups", isDirectory: true))
                let backupDirectory = selection.platformBackupDirectory
                try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
                try recovery.publish(prepared.workspace) { _ in
                    guard case .nonEmpty = LibraryIntegrity.probe(ModelContext(prepared.container)) else {
                        throw ImportError.emptyBackup
                    }
                }
                AutoBackup.recoveredBackupDirectory = backupDirectory
                AutoBackup.recoveredLibraryID = prepared.workspace.lastPathComponent
                failedImages = StartupRecoveryImporter.restoreAppearance(prepared.customization)
                UserCustomization.applyPreferences(prepared.preferences)
                result = .success(prepared.container)
            } catch {
                recoveryError = error.localizedDescription
            }
        }
    }
}

private struct StartupContainerView<Content: View>: View {
    @ObservedObject var startup: StartupContainer
    @AppStorage("appLanguage") private var languageCode = AppLanguage.chinese.localeCode
    @ViewBuilder var content: () -> Content
    @State private var confirmRestore = false
    @State private var pendingChooseBackup = false

    private func message(_ chinese: String, _ japanese: String, _ english: String) -> String {
        switch AppLanguage(localeCode: languageCode) {
        case .chinese: chinese
        case .japanese: japanese
        case .english: english
        }
    }

    var body: some View {
        switch startup.result {
        case .success(let container):
            content().modelContainer(container)
                .safeAreaInset(edge: .top) {
                    if !startup.failedImages.isEmpty {
                        appearanceWarning
                    }
                }
        case .failure(let error):
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(verbatim: message("无法打开游戏资料库", "ライブラリを開けません", "Unable to open your library"))
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        Text(verbatim: message("资料库未能打开。请检查存储空间或重新启动后重试。", "ライブラリを開けませんでした。空き容量を確認するか、再起動してからもう一度お試しください。", "Your library could not be opened. Check available storage or restart, then try again."))
                            .multilineTextAlignment(.center)
                        Text(verbatim: error.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                        if startup.isRecovering {
                            ProgressView(message("正在恢复资料…", "データを復元中…", "Restoring library…"))
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    retryButton(fullWidth: false)
                                        .fixedSize(horizontal: true, vertical: false)
                                    restoreButton(fullWidth: false)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                VStack(spacing: 12) {
                                    retryButton(fullWidth: true)
                                    restoreButton(fullWidth: true)
                                }
                            }
                        }
                        if let failure = startup.recoveryError {
                            Text(verbatim: failure)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding(32)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .platformConfirmDialog(
                L10n.tr("backup.restoreNow", lang: languageCode),
                isPresented: $confirmRestore,
                message: message("将在新资料库中恢复游戏资料和账号记录，并应用备份中包含的个性化设置和偏好。原资料库将保留。", "ゲームデータとアカウント記録を新しいライブラリに復元し、バックアップに含まれるカスタマイズと設定を適用します。元のライブラリは保持されます。", "Restore games and account records to a new library and apply the customization and preferences included in the backup. Your original library is preserved."),
                cancelTitle: L10n.tr("common.cancel", lang: languageCode),
                actions: [
                    ConfirmAction(title: message("选择备份", "バックアップを選択", "Choose Backup")) {
                        #if os(macOS)
                        chooseBackup()
                        #else
                        pendingChooseBackup = true
                        #endif
                    }
                ],
                onDismiss: {
                    #if !os(macOS)
                    guard pendingChooseBackup else { return }
                    pendingChooseBackup = false
                    chooseBackup()
                    #endif
                }
            )
        }
    }

    private var appearanceWarning: some View {
        let names = startup.failedImages.map { image in
            switch image {
            case .avatar: message("头像", "アバター", "avatar")
            case .icon: message("应用图标", "アプリアイコン", "app icon")
            case .bannerBackground: message("横幅背景", "バナー背景", "banner background")
            }
        }.joined(separator: message("、", "、", ", "))
        return VStack(spacing: 8) {
            Text(verbatim: message("资料库已恢复。以下项目未能恢复：\(names)。",
                                  "ライブラリを復元しました。復元できなかった項目：\(names)。",
                                  "Your library was recovered. Failed to restore: \(names)."))
            HStack {
                Button(message("重试", "再試行", "Try Again")) { startup.retryAppearance() }
                Button(message("关闭", "閉じる", "Dismiss")) { startup.dismissAppearanceWarning() }
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func retryButton(fullWidth: Bool) -> some View {
        Button {
            startup.retry()
        } label: {
            Text(verbatim: message("重试", "再試行", "Try Again"))
                #if os(iOS)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 22)
                #endif
        }
        .appPrimaryButton()
        #if os(iOS)
        .controlSize(.large)
        #endif
    }

    @ViewBuilder
    private func restoreButton(fullWidth: Bool) -> some View {
        Button {
            confirmRestore = true
        } label: {
            Text(verbatim: message("从备份恢复…", "バックアップから復元…", "Restore from Backup…"))
                #if os(iOS)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 22)
                #endif
        }
        .appStandardButton()
        #if os(iOS)
        .controlSize(.large)
        #endif
    }

    private func chooseBackup() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gamelogBackup, .json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { startup.restore(from: url) }
        #else
        DocumentPicker.present(types: [.gamelogBackup, .json], onPicked: { startup.restore(from: $0) })
        #endif
    }

}
