import SwiftUI
import SwiftData

#if os(iOS)

/// Native tabs keep one navigation hierarchy as the window resizes.
/// With the iOS 27.1 SDK, the system places bars along the Duo display's edge.
struct iOSRootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.libraryReplacing) private var libraryReplacing
    @State private var tab = Tab.library
    /// AirDrop / 打开方式 收到的备份文件 URL（确认后导入）。
    @State private var incomingBackupURL: URL?
    @State private var showingIncomingImport = false
    /// 导入失败的分型提示（旧版静默吞错，用户只能看到「无效或已损坏」误报）。
    @State private var incomingImportMessage: String?

    private enum Tab: Hashable { case library, stats, links, settings }

    var body: some View {
        TabView(selection: $tab) {
            Group {
                if libraryReplacing { Color.clear } else { iOSLibraryTab() }
            }
                .tabItem {
                    Label(L10n.tr("tab.library", lang: language), systemImage: "books.vertical")
                }
                .tag(Tab.library)
            Group {
                if libraryReplacing { Color.clear } else { StatsView() }
            }
                .tabItem {
                    Label(L10n.tr("library.stats", lang: language), systemImage: "chart.bar")
                }
                .tag(Tab.stats)
            // 「关联」（关联设置）：外部服务凭证 / 游戏账号 / 数据备份。与 macOS 的
            // App 菜单「关联设置…」是同一个页面、同一份内容，只是入口按平台各就各位。
            // 页签栏外观零设置 —— 液态玻璃是系统 TabBar 自己的皮（iPad 走同一个 root，
            // 系统会把页签栏按 iPadOS 规范摆到它认为对的位置，那是系统行为）。
            LinkSettingsView()
                .tabItem {
                    Label(L10n.tr("tab.links", lang: language), systemImage: "link")
                }
                .tag(Tab.links)
            SettingsView()
                .tabItem {
                    Label(L10n.tr("tab.settings", lang: language), systemImage: "gearshape")
                }
                .tag(Tab.settings)
        }
        #if DEBUG
        .modifier(AdaptivePreviewScreens())
        .onAppear {
            if AdaptivePreviewLibrary.isEnabled {
                switch AdaptivePreviewLibrary.page {
                case "stats", "rankings": tab = .stats
                case "links", "account", "add-account": tab = .links
                case "settings", "about": tab = .settings
                default: break
                }
            }
        }
        #endif
        .onOpenURL { url in
            // AirDrop 备份 JSON：弹确认后导入（会替换当前数据）。
            incomingBackupURL = url
            showingIncomingImport = true
        }
        .alert(L10n.tr("backup.importTitle", lang: language), isPresented: .init(
            get: { incomingImportMessage != nil }, set: { if !$0 { incomingImportMessage = nil } })) {
            Button(L10n.tr("common.ok", lang: language), role: .cancel) {}
        } message: {
            Text(verbatim: incomingImportMessage ?? "")
        }
        .platformConfirmDialog(
            L10n.tr("backup.importTitle", lang: language),
            isPresented: $showingIncomingImport,
            message: L10n.tr("backup.importConfirm", lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("backup.importAction", lang: language),
                    isDestructive: true
                ) {
                    importIncomingBackup()
                }
            ]
        )
    }

    /// 导入 AirDrop/打开方式收到的备份：走 AutoBackup.importBackup(fromFile:)（后台读盘 +
    /// 快照→后台重建→定制回写→广播→补备份），与设置页导入同一实现。
    /// 旧实现在主线程同步 `Data(contentsOf:)` 读 GB 级备份且 `try?` 吞错（2026-09-23 修复）。
    private func importIncomingBackup() {
        guard let url = incomingBackupURL else { return }
        incomingBackupURL = nil
        let context = context
        let language = language
        Task { @MainActor in
            do {
                // 「文件」App 打开方式发来的 URL 是 security-scoped；AirDrop 路径系统已拷入沙盒，
                // 无条件 start 对后者是 no-op。
                try await AutoBackup.shared.importBackup(fromFile: url, into: context,
                                                         requestAccess: true) { _ in }
            } catch {
                NSLog("GameLog onOpenURL import failed: %@", String(describing: error))
                incomingImportMessage = importFailMessageForUser(error, lang: language)
            }
        }
    }
}

/// iOS 库页：分组 / 平台两个工具栏筛选菜单 + 新建分组与分组管理入口。
/// LibraryView 自身工具栏（排序/网格/分享/新建游戏）复用；分组与平台筛选由本页驱动。
struct iOSLibraryTab: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.libraryReplacing) private var libraryReplacing
    @State private var selectedLibraryGame: Game?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var navigationViewport: CGSize = .zero
    @State private var librarySearch = ""

    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @AppStorage("librarySort") private var sortRaw = LibrarySort.recentEdit.rawValue
    @AppStorage(UserCustomization.libraryShowDemosKey) private var showDemos = true
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""
    @Query(sort: \GameGroup.name) private var groups: [GameGroup]
    @Query(sort: \Game.createdAt) private var games: [Game]

    @State private var groupFilter: GameGroup?
    @State private var platformFilter: String?
    /// 状态筛选（想玩/在玩/…），与分组/平台互斥单选。
    @State private var statusFilter: GameStatus?
    /// 虚拟分组「我的最爱」筛选（与分组/平台/状态互斥单选）。
    @State private var favoritesOnly = false
    @State private var showingGroupManager = false

    /// 还活着的游戏/分组。批量删除（整库替换 / 清空账号导入数据）之后 SwiftUI 会拿旧
    /// `@Query` 数组再渲染一帧，那时读已销毁模型就是 SwiftData fatal（判据见 `Game.isLive`）。
    private var liveGames: [Game] { games.filter(\.isLive) }
    private var liveGroups: [GameGroup] { groups.filter(\.isLive) }

    private var awaitsViewportMeasurement: Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular
            && (navigationViewport.width <= 0 || navigationViewport.height <= 0)
    }

    private var usesSplitLibrary: Bool {
        AdaptiveLayout.usesSplitLibrary(
            regularWidth: horizontalSizeClass == .regular,
            regularHeight: verticalSizeClass == .regular,
            width: navigationViewport.width,
            height: navigationViewport.height
        )
    }

    /// A wide layout can preview the first game without turning it into a
    /// navigation selection when the interface becomes compact again.
    private var displayedLibraryGame: Game? {
        guard !libraryReplacing else { return nil }
        if let selectedLibraryGame {
            return selectedLibraryGame.isLive ? selectedLibraryGame : nil
        }
        guard usesSplitLibrary,
              librarySearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              groupFilter == nil, platformFilter == nil, statusFilter == nil, !favoritesOnly else { return nil }
        let sort = LibrarySort(rawValue: sortRaw) ?? .completionDate
        let currency = CollectorCurrency(rawValue: currencyRaw) ?? .defaultCurrency(for: language)
        let filtered = LibraryQuery.filter(games: liveGames, showDemos: showDemos)
        return LibraryQuery.sorted(filtered, by: sort, language: language, currency: currency).first
    }

    /// 库里出现过的平台：唯一归属 LibraryStats。
    private var platformsInUse: [String] { LibraryStats.platformsInUse(liveGames) }

    var body: some View {
        let displayedGame = displayedLibraryGame
        Group {
            if awaitsViewportMeasurement {
                // Regular canvases wait for first measured bounds before choosing
                // NavigationSplitView vs NavigationStack, preventing cold-launch flicker.
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if usesSplitLibrary {
                NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
                    LibraryView(groupFilter: groupFilter, platform: platformFilter,
                        statusFilter: statusFilter, favoritesOnly: favoritesOnly,
                        presentsAsSidebar: true,
                        onSelect: selectLibraryGame,
                        highlightedGameID: displayedGame?.persistentModelID,
                        navigationViewport: navigationViewport, filterContents: AnyView(filterMenuContents),
                        resetFilter: resetFilter, onSearchChange: updateSearch)
                        .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 340)
                } detail: {
                    if let game = displayedGame {
                        GameDetailView(game: game)
                            .id(game.persistentModelID)
                    } else {
                        ContentUnavailableView(
                            L10n.tr("library.selectGame", lang: language),
                            systemImage: "books.vertical"
                        )
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack {
                    LibraryView(groupFilter: groupFilter, platform: platformFilter,
                        statusFilter: statusFilter, favoritesOnly: favoritesOnly,
                        presentsAsSidebar: false,
                        onSelect: selectLibraryGame,
                        highlightedGameID: selectedLibraryGame?.isLive == true ? selectedLibraryGame?.persistentModelID : nil,
                        navigationViewport: navigationViewport, filterContents: AnyView(filterMenuContents),
                        resetFilter: resetFilter, onSearchChange: updateSearch)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) { filterMenu }
                                .keepsVisibleWhenPossible()
                        }
                        .navigationDestination(item: Binding(
                            get: { (!libraryReplacing && selectedLibraryGame?.isLive == true) ? selectedLibraryGame : nil },
                            set: { selectedLibraryGame = $0 }
                        )) { game in
                            GameDetailView(game: game)
                                .id(game.persistentModelID)
                        }
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard size.width > 0, size.height > 0 else { return }
            navigationViewport = size
        }
        .onChange(of: usesSplitLibrary) { _, _ in
            librarySearch = ""
        }
        .onChange(of: games) { _, _ in
            if selectedLibraryGame?.isLive == false { clearLibrarySelection() }
        }
        .onChange(of: libraryReplacing) { _, replacing in
            if replacing { clearLibrarySelection() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
            clearLibrarySelection()
            resetFilter()
            librarySearch = ""
            showingGroupManager = false
        }
        .onChange(of: compactColumn) { _, newColumn in
            if !usesSplitLibrary, newColumn == .sidebar {
                selectedLibraryGame = nil
            }
        }
        .onChange(of: groupFilter?.persistentModelID) { _, _ in clearLibrarySelection() }
        .onChange(of: platformFilter) { _, _ in clearLibrarySelection() }
        .onChange(of: statusFilter) { _, _ in clearLibrarySelection() }
        .onChange(of: favoritesOnly) { _, _ in clearLibrarySelection() }
        .sheet(isPresented: $showingGroupManager) { iOSGroupManagerSheet() }
        // 分组被删除（分组管理页）后，若当前筛选正指向该分组，先清掉引用，
        // 避免 LibraryView 继续访问已删除的模型对象而崩溃（macOS 侧删除前先清选中态，iOS 靠这里兜底）。
        .onChange(of: groups) { _, newGroups in
            if let current = groupFilter,
               !newGroups.contains(where: { $0.persistentModelID == current.persistentModelID }) {
                groupFilter = nil
            }
        }
    }

    private func selectLibraryGame(_ game: Game) {
        guard game.isLive, !libraryReplacing else { return }
        selectedLibraryGame = game
        compactColumn = .detail
    }

    private func clearLibrarySelection() {
        selectedLibraryGame = nil
        compactColumn = .sidebar
    }

    private func updateSearch(_ value: String) {
        librarySearch = value
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let selectedLibraryGame, selectedLibraryGame.isLive,
           !query.isEmpty, !selectedLibraryGame.matches(search: query) {
            clearLibrarySelection()
        }
    }

    /// 整合的筛选菜单：状态 / 分组 / 平台 / 全部游戏互斥单选（与 macOS 侧边栏的导航一致）。
    /// 选中任一维度会清掉其他维度，不会同时生效，始终只有一个勾选。
    private func resetFilter() {
        statusFilter = nil
        groupFilter = nil
        platformFilter = nil
        favoritesOnly = false
    }

    private var hasActiveFilter: Bool {
        statusFilter != nil || platformFilter != nil || groupFilter != nil || favoritesOnly
    }

    private var activeFilterAccessibilityValue: String {
        if let statusFilter {
            return L10n.tr(statusFilter.labelKey, lang: language)
        }
        if favoritesOnly {
            return L10n.tr("game.favorites", lang: language)
        }
        if let groupFilter, groupFilter.isLive {
            return groupFilter.name
        }
        if let platformFilter {
            return Presets.display(platformFilter, category: .platform, language: language)
        }
        return L10n.tr("library.all", lang: language)
    }

    private var filterMenu: some View {
        Menu { filterMenuContents } label: {
            if hasActiveFilter {
                Label(L10n.tr("library.filter", lang: language), systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(Color.accentColor)
            } else {
                Label(L10n.tr("library.filter", lang: language), systemImage: "line.3.horizontal.decrease")
            }
        }
        .tint(hasActiveFilter ? .accentColor : nil)
        .accessibilityValue(activeFilterAccessibilityValue)
    }

    @ViewBuilder private var filterMenuContents: some View {
        Toggle(
            isOn: Binding(
                get: { !hasActiveFilter },
                set: { if $0 { resetFilter() } }
            )
        ) {
            Label {
                Text(verbatim: L10n.tr("library.all", lang: language))
            } icon: {
                Image(systemName: "books.vertical")
            }
        }

        Section(L10n.tr("game.status", lang: language)) {
            ForEach(GameStatus.allCases) { s in
                Toggle(
                    isOn: Binding(
                        get: { statusFilter == s && groupFilter == nil && platformFilter == nil && !favoritesOnly },
                        set: { isOn in
                            if isOn {
                                statusFilter = s
                                groupFilter = nil
                                platformFilter = nil
                                favoritesOnly = false
                            } else {
                                resetFilter()
                            }
                        }
                    )
                ) {
                    Label {
                        Text(verbatim: L10n.tr(s.labelKey, lang: language))
                    } icon: {
                        Image(systemName: s.statusIcon)
                    }
                }
            }
        }

        Section(L10n.tr("library.filterGroup", lang: language)) {
            // 虚拟分组「我的最爱」常驻首位（与真实分组并存）。
            Toggle(
                isOn: Binding(
                    get: { favoritesOnly && statusFilter == nil && groupFilter == nil && platformFilter == nil },
                    set: { isOn in
                        if isOn {
                            favoritesOnly = true
                            statusFilter = nil
                            groupFilter = nil
                            platformFilter = nil
                        } else {
                            resetFilter()
                        }
                    }
                )
            ) {
                Label {
                    Text(verbatim: L10n.tr("game.favorites", lang: language))
                } icon: {
                    Image(systemName: "heart")
                }
            }
            ForEach(liveGroups) { group in
                Toggle(
                    isOn: Binding(
                        get: {
                            groupFilter?.persistentModelID == group.persistentModelID
                                && statusFilter == nil && platformFilter == nil && !favoritesOnly
                        },
                        set: { isOn in
                            if isOn {
                                groupFilter = group
                                statusFilter = nil
                                platformFilter = nil
                                favoritesOnly = false
                            } else {
                                resetFilter()
                            }
                        }
                    )
                ) {
                    Label {
                        Text(verbatim: group.name)
                    } icon: {
                        Image(systemName: "folder")
                    }
                }
            }
        }

        if !platformsInUse.isEmpty {
            Section(L10n.tr("library.filterPlatform", lang: language)) {
                ForEach(platformsInUse, id: \.self) { platform in
                    Toggle(
                        isOn: Binding(
                            get: {
                                platformFilter == platform
                                    && statusFilter == nil && groupFilter == nil && !favoritesOnly
                            },
                            set: { isOn in
                                if isOn {
                                    platformFilter = platform
                                    statusFilter = nil
                                    groupFilter = nil
                                    favoritesOnly = false
                                } else {
                                    resetFilter()
                                }
                            }
                        )
                    ) {
                        Label {
                            Text(verbatim: Presets.display(platform, category: .platform, language: language))
                        } icon: {
                            PlatformIcon(platform: platform, size: 16)
                        }
                    }
                }
            }
        }

        Divider()
        Button {
            showingGroupManager = true
        } label: {
            Label {
                Text(verbatim: L10n.tr("group.manage", lang: language))
            } icon: {
                Image(systemName: "folder.badge.gearshape")
            }
        }
    }
}

/// iOS 分组管理页：列出全部分组，提供改名 / 选择游戏 / 删除。
struct iOSGroupManagerSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GameGroup.name) private var groups: [GameGroup]
    @State private var renaming: GameGroup?
    @State private var pickingGames: GameGroup?
    @State private var deleting: GameGroup?
    @State private var showingNewGroup = false

    var body: some View {
        let liveGroups = groups.filter(\.isLive)
        NavigationStack {
            Group {
                if liveGroups.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text(verbatim: L10n.tr("group.noneAvailable", lang: language))
                        } icon: {
                            Image(systemName: "folder")
                        }
                    } description: {
                        EmptyView()
                    } actions: {
                        Button {
                            showingNewGroup = true
                        } label: {
                            Label {
                                Text(verbatim: L10n.tr("group.newGroup", lang: language))
                            } icon: {
                                Image(systemName: "plus")
                            }
                        }
                        .appPrimaryButton()
                        .controlSize(.large)
                    }
                } else {
                    List {
                        ForEach(liveGroups) { group in
                            HStack(spacing: 12) {
                                Button {
                                    pickingGames = group
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: group.name)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                            .lineLimit(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(verbatim: L10n.tr("group.memberCount", [group.games.filter(\.isLive).count], lang: language))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
                                .accessibilityHint(L10n.tr("group.pickGames", lang: language))

                                Menu {
                                    Button {
                                        renaming = group
                                    } label: {
                                        Label(L10n.tr("group.rename", lang: language), systemImage: "pencil")
                                    }
                                    Button {
                                        pickingGames = group
                                    } label: {
                                        Label(L10n.tr("group.pickGames", lang: language), systemImage: "checklist")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        deleting = group
                                    } label: {
                                        Label(L10n.tr("common.delete", lang: language), systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 44, alignment: .trailing)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(L10n.tr("common.moreActions", lang: language))
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleting = group
                                } label: {
                                    Label(L10n.tr("common.delete", lang: language), systemImage: "trash")
                                }
                                Button {
                                    renaming = group
                                } label: {
                                    Label(L10n.tr("group.rename", lang: language), systemImage: "pencil")
                                }
                                .tint(.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L10n.tr("group.manage", lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingNewGroup = true
                    } label: {
                        Label(L10n.tr("group.newGroup", lang: language), systemImage: "plus")
                    }
                }
                .keepsVisibleWhenPossible()
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.done", lang: language)) { dismiss() }
                }
                .keepsVisibleWhenPossible()
            }
        }
        .sheet(isPresented: $showingNewGroup) { NewGroupSheet() }
        // 两个 item 绑定都过一道 `isLive`（判据见 `Game.isLive`，勿用 `isDeleted`）：
        // 分组可能已被别处删掉（整库替换 / 本页自己的删除），那时 sheet 里读它即 fatal。
        // `GroupGamePickerView` / `RenameGroupSheet` 自己也在 body 挡一道，这里是第一道。
        .sheet(item: Binding(
            get: { renaming?.isLive == true ? renaming : nil },
            set: { renaming = $0 }
        )) { RenameGroupSheet(group: $0) }
        .sheet(item: Binding(
            get: { pickingGames?.isLive == true ? pickingGames : nil },
            set: { pickingGames = $0 }
        )) { GroupGamePickerView(group: $0) }
        .platformConfirmDialog(
            L10n.tr("group.deleteTitle", lang: language),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            message: deleting.flatMap { group in
                group.isLive ? L10n.tr("group.deleteConfirm", [group.name], lang: language) : nil
            },
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(
                    title: L10n.tr("common.delete", lang: language),
                    isDestructive: true
                ) {
                let requestedGroup = deleting
                        Persistence.perform {
                            if let group = requestedGroup, group.isLive {
                                context.delete(group)
                                guard Persistence.commit(context) else { return }
                            }
                            deleting = nil

                        }
            }
            ]
        )
    }
}
#endif
