import SwiftUI
import SwiftData

/// 侧边栏条目：全部游戏 / 我的最爱 / 某状态 / 某个平台 / 某个分组 / 统计。
enum SidebarItem: Hashable {
    case all
    case favorites
    case status(GameStatus)
    case platform(String)
    case group(GameGroup)
    case stats
}

private struct SidebarRowHover: ViewModifier {
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .listRowBackground(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(isHovering && !isSelected ? 0.10 : 0))
                    .padding(.horizontal, 10)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            )
    }
}

/// 侧边栏折叠分区头的轻量悬停/按压样式（状态与环境放在内部 View 上）。
private struct SidebarSectionHeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SidebarSectionHeaderButtonBody(configuration: configuration)
    }
}

private struct SidebarSectionHeaderButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var backgroundOpacity: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.10 }
        if isHovering { return 0.06 }
        return 0
    }

    var body: some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(backgroundOpacity))
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { isHovering = $0 }
    }
}

/// 可折叠 section 的 header：系统小字样式 + 前置折叠 chevron（展开朝下、收起朝右，Finder 惯例），
/// 整行可点切换。原生 `Section(isExpanded:)` 在 macOS 27 beta 侧边栏上不出 chevron，故自绘。
private struct SidebarSectionHeader: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let isExpanded: Bool
    let action: () -> Void

    var body: some View {
        Button {
            if reduceMotion {
                action()
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    action()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isExpanded)
                    .accessibilityHidden(true)
                Text(verbatim: title)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        }
        .buttonStyle(SidebarSectionHeaderButtonStyle())
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(L10n.tr(isExpanded ? "common.expanded" : "common.collapsed", lang: language))
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.libraryReplacing) private var libraryReplacing
    @Query(sort: \GameGroup.name) private var groups: [GameGroup]
    @Query(sort: \Game.createdAt) private var games: [Game]
    @AppStorage(UserCustomization.avatarFileKey) private var avatarFile = ""
    @AppStorage(UserCustomization.usernameKey) private var username = ""
    // 侧边栏三区展开状态（默认 true=展开；直接喂给 Section(isExpanded:)，跨会话记忆）。
    @AppStorage(UserCustomization.sidebarStatusExpandedKey) private var statusExpanded = true
    @AppStorage(UserCustomization.sidebarPlatformsExpandedKey) private var platformsExpanded = true
    @AppStorage(UserCustomization.sidebarGroupsExpandedKey) private var groupsExpanded = true
    @State private var selection: SidebarItem? = .all
    @State private var showingNewGroup = false
    @State private var renameGroup: GameGroup?
    @State private var deleteGroup: GameGroup?
    @State private var pickingGamesGroup: GameGroup?
    @State private var incomingBackupURL: URL?
    @State private var showingIncomingImport = false
    @State private var incomingImportMessage: String?

    /// 还活着的分组。侧边栏每行都要读 `group.name`，死分组会直接崩（见 `Game.isLive`）。
    private var liveGroups: [GameGroup] { groups.filter(\.isLive) }

    /// 分组行「选择游戏」的 popover 绑定：只在该行分组被选中时弹出，锚定到该行。
    private func popoverBinding(for group: GameGroup) -> Binding<GameGroup?> {
        Binding(
            get: { pickingGamesGroup?.persistentModelID == group.persistentModelID ? group : nil },
            set: { if $0 == nil { pickingGamesGroup = nil } }
        )
    }

    var body: some View {
        Group {
            if libraryReplacing {
                // SwiftData can still vend old relationships while the importer replaces their backing rows.
                Color.clear.frame(minWidth: 980, minHeight: 600)
            } else {
                rootContent
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
            selection = .all
            renameGroup = nil
            deleteGroup = nil
            pickingGamesGroup = nil
            showingNewGroup = false
        }
    }

    private var rootContent: some View {
        mainRoot
            #if DEBUG && os(macOS)
            .modifier(MacPreviewScreens())
            .task {
                if AdaptivePreviewLibrary.isEnabled {
                    switch AdaptivePreviewLibrary.page {
                    case "stats": selection = .stats
                    case "favorites": selection = .favorites
                    case "group-library": if let group = liveGroups.first { selection = .group(group) }
                    case "status": selection = .status(.playing)
                    default: break
                    }
                }
            }
            #endif
    }

    private var mainRoot: some View {
        let platformCounts = LibraryStats.platformCounts(games.filter(\.isLive))
        let platformsInUse = Presets.ordered(Array(platformCounts.keys))
        return NavigationSplitView {
            List(selection: $selection) {
                Section {
                    Label(L10n.tr("library.all", lang: language), systemImage: "books.vertical")
                        .modifier(SidebarRowHover(isSelected: selection == .all))
                        .tag(SidebarItem.all)
                }
                Section {
                    if statusExpanded {
                        ForEach(GameStatus.allCases) { status in
                            Label(L10n.tr(status.labelKey, lang: language), systemImage: status.statusIcon)
                                .modifier(SidebarRowHover(isSelected: selection == .status(status)))
                                .tag(SidebarItem.status(status))
                        }
                    }
                } header: {
                    SidebarSectionHeader(title: L10n.tr("game.status", lang: language), isExpanded: statusExpanded) {
                        statusExpanded.toggle()
                    }
                }
                if !platformsInUse.isEmpty {
                    Section {
                        if platformsExpanded {
                            ForEach(platformsInUse, id: \.self) { platform in
                                // 统一图标槽位（等比 contain，品牌 logo 参差不再撑行）+ 名字单行:
                                // 此前放大图标 + ViewThatFits 两行退化让平台区行高错乱、宽字标溢出。
                                HStack(spacing: 8) {
                                    PlatformIcon(platform: platform, size: 16, slot: CGSize(width: 32, height: 20))
                                    Text(verbatim: Presets.display(platform, category: .platform, language: language))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    Spacer(minLength: 0)
                                    // Keep the count inside the row's hover area.
                                    Text((platformCounts[platform] ?? 0).formatted())
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                }
                                .accessibilityElement(children: .combine)
                                .modifier(SidebarRowHover(isSelected: selection == .platform(platform)))
                                .tag(SidebarItem.platform(platform))
                            }
                        }
                    } header: {
                        SidebarSectionHeader(title: L10n.tr("library.platforms", lang: language), isExpanded: platformsExpanded) {
                            platformsExpanded.toggle()
                        }
                    }
                }
                // 分组区常驻：顶部默认「我的最爱」虚拟分组（与真实分组并存，允许多个）；
                // 分区只在有真实分组时才在最爱下方列出。
                Section {
                    if groupsExpanded {
                        Label(L10n.tr("game.favorites", lang: language), systemImage: "heart")
                            .modifier(SidebarRowHover(isSelected: selection == .favorites))
                            .tag(SidebarItem.favorites)
                        ForEach(liveGroups) { group in
                            Label(group.name, systemImage: "folder")
                                .modifier(SidebarRowHover(isSelected: selection == .group(group)))
                                .tag(SidebarItem.group(group))
                                .contextMenu {
                                    Button {
                                        renameGroup = group
                                    } label: {
                                        Label(L10n.tr("group.rename", lang: language), systemImage: "pencil")
                                    }
                                    Button {
                                        pickingGamesGroup = group
                                    } label: {
                                        Label(L10n.tr("group.pickGames", lang: language), systemImage: "checklist")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        deleteGroup = group
                                    } label: {
                                        Label(L10n.tr("common.delete", lang: language), systemImage: "trash")
                                    }
                                }
                                .popover(item: popoverBinding(for: group), arrowEdge: .trailing) { _ in
                                    GroupGamePickerView(group: group)
                                }
                        }
                    }
                } header: {
                    SidebarSectionHeader(title: L10n.tr("sidebar.groups", lang: language), isExpanded: groupsExpanded) {
                        groupsExpanded.toggle()
                    }
                }
                Section {
                    Label(L10n.tr("library.stats", lang: language), systemImage: "chart.bar")
                        .modifier(SidebarRowHover(isSelected: selection == .stats))
                        .tag(SidebarItem.stats)
                }
            }
            .listStyle(.sidebar)
            // 常驻滚动条槽位：折叠/展开会让内容在「溢出↔适配」间翻转，滚动条随之出现/消失，
            // 行宽突跳（~18pt）造成抖动、header 内容横移。恒定保留槽位后宽度稳定不再抖。
            .scrollIndicators(.visible)
            // 三参数全给:此前 min/ideal 两参形式在实测中被忽略,侧边栏被压到 ~127pt,
            // 平台名单行放不下(平台区混乱的另一半根源)。
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
            .safeAreaInset(edge: .bottom) {
                // 底部条加毛玻璃背景：内容滚动到下方时被半透明遮罩模糊，避免与头像/按钮重叠突兀。
                // 头像右侧显示用户名（同 Apple Music 左下角形态）；未设置用户名时只显示头像。
                HStack(spacing: 8) {
                    if !avatarFile.isEmpty, let avatar = UserCustomization.avatarImage() {
                        Image(appImage: avatar)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 32, height: 32)
                            .clipShape(Circle())
                            .accessibilityHidden(true)
                    }
                    let name = username.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        Text(verbatim: name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    // 头像/用户名靠左，「新建分组」推到右端。
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        Button {
                            showingNewGroup = true
                        } label: {
                            Label {
                                Text(verbatim: L10n.tr("group.newGroup", lang: language))
                                    .lineLimit(1)
                            } icon: {
                                Image(systemName: "plus")
                            }
                        }
                        .appStandardButton()
                        .fixedSize(horizontal: true, vertical: false)
                        .help(L10n.tr("group.newGroup", lang: language))

                        Button {
                            showingNewGroup = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .appStandardButton()
                        .accessibilityLabel(L10n.tr("group.newGroup", lang: language))
                        .help(L10n.tr("group.newGroup", lang: language))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial)
                .overlay(alignment: .top) { Divider() }
            }
        } detail: {
            switch selection {
            case .all, .none:
                LibraryView(groupFilter: nil)
            case .favorites:
                LibraryView(groupFilter: nil, favoritesOnly: true)
            case .status(let status):
                LibraryView(groupFilter: nil, statusFilter: status)
            case .platform(let platform):
                LibraryView(groupFilter: nil, platform: platform)
            case .group(let group):
                LibraryView(groupFilter: group)
            case .stats:
                StatsView()
            }
        }
        // 最小窗口 980×600：对齐本机 Music 手动可拉到的最小尺寸(2026-08-26 用户实测;
        // HIG 对 macOS 无数值标准)。此前 1150 过宽——缩窗后详情区低于宽头部阈值即自动
        // 回落紧凑布局,无需再用窗口宽度兜底。侧边栏 min 220 在 980 下仍有 ~700 详情区。
        .frame(minWidth: 980, minHeight: 600)
        // 导入备份 / 从自动备份恢复会整体删除重建分组（设置页入口），侧边栏若正选中
        // 被删分组，继续渲染会访问已删 SwiftData 模型——与 iOS 侧 iOSLibraryTab 的
        // onChange 兜底同款机制（§24.2#1）。
        .onChange(of: groups) { _, newGroups in
            if case .group(let selected) = selection,
               !newGroups.contains(where: { $0.persistentModelID == selected.persistentModelID }) {
                selection = .all
            }
            if let picking = pickingGamesGroup,
               !newGroups.contains(where: { $0.persistentModelID == picking.persistentModelID }) {
                pickingGamesGroup = nil
            }
        }
        .sheet(isPresented: $showingNewGroup) {
            NewGroupSheet()
        }
        // 守卫判据是 `isLive`（`modelContext != nil`），不是 `isDeleted` —— 后者在 save()
        // 之后会翻回 false（见 `Game.isLive`）。改名面板自己也在 body 里挡一道，这里是第二道。
        .sheet(item: Binding(
            get: { renameGroup?.isLive == true ? renameGroup : nil },
            set: { renameGroup = $0 }
        )) { group in
            RenameGroupSheet(group: group)
        }
        .confirmationDialog(
            L10n.tr("group.deleteTitle", lang: language),
            isPresented: Binding(get: { deleteGroup != nil }, set: { if !$0 { deleteGroup = nil } }),
            titleVisibility: .visible
        ) {
            Button(L10n.tr("common.delete", lang: language), role: .destructive) {
                let requestedGroup = deleteGroup
                Persistence.perform {
                    if let group = requestedGroup, group.isLive {
                        if case .group(let selected) = selection, selected.persistentModelID == group.persistentModelID {
                            selection = .all
                        }
                        if pickingGamesGroup?.persistentModelID == group.persistentModelID {
                            pickingGamesGroup = nil
                        }
                        context.delete(group)
                        guard Persistence.commit(context) else { return }
                    }
                    deleteGroup = nil

                }
            }
            Button(L10n.tr("common.cancel", lang: language), role: .cancel) {
                deleteGroup = nil
            }
        } message: {
            if let group = deleteGroup, group.isLive {
                Text(verbatim: L10n.tr("group.deleteConfirm", [group.name], lang: language))
            }
        }
        .onOpenURL { url in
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

    private func importIncomingBackup() {
        guard let url = incomingBackupURL else { return }
        incomingBackupURL = nil
        let lang = language
        let context = context
        Task { @MainActor in
            do {
                try await AutoBackup.shared.importBackup(fromFile: url, into: context, requestAccess: true)
                incomingImportMessage = L10n.tr("backup.importDone", lang: lang)
            } catch {
                NSLog("GameLog incoming import failed: \(error)")
                incomingImportMessage = importFailMessageForUser(error, lang: lang)
            }
        }
    }
}

/// 重命名分组的弹窗。空名或与其它分组重名不允许保存（排除自身）。
struct RenameGroupSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GameGroup.name) private var groups: [GameGroup]
    let group: GameGroup
    /// 名字**不在 init 里读**（`init` 会无条件执行，而这张面板可能开在整库替换的同一刻，
    /// 那时 `group` 已是死模型 —— 在 init 里读 `group.name` 就直接崩）。改在 `body` 的
    /// `isLive` 守卫之后装填。
    @State private var name = ""
    @State private var didLoad = false
    #if !os(macOS)
    @FocusState private var isFocused: Bool
    #endif

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    /// 重名判定要滤掉死分组：整库替换后 `@Query` 会滞后一帧，读死分组的 `name` 即 fatal。
    private var isDuplicate: Bool {
        !trimmed.isEmpty && groups.contains {
            $0.isLive && $0.persistentModelID != group.persistentModelID && $0.name == trimmed
        }
    }

    var body: some View {
        Group {
            if group.isLive {
                content
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        #if !os(macOS)
        .presentationDetents([.medium])
        #endif
        .onAppear {
            // 装填前再挡一道 `isLive`：`onAppear` 挂在 Group 上，死分支也会触发，
            // 那时 `group.name` 就是读已销毁模型（见 `GameGroup.isLive`）。
            guard !didLoad, group.isLive else { return }
            didLoad = true
            name = group.name
        }
    }

    private var content: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            LText("group.rename")
                .font(.headline)
            BorderedTextField(
                text: $name,
                placeholder: L10n.tr("group.name", lang: language),
                onSubmit: { saveRename() }
            )
            .frame(maxWidth: .infinity)
            // 固定高度占位，避免错误出现时窗口跳动
            Text(verbatim: isDuplicate ? L10n.tr("group.nameExists", lang: language) : " ")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
            HStack(spacing: 12) {
                Spacer()
                Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appStandardButton()
                Button(L10n.tr("common.save", lang: language)) { saveRename() }
                    .keyboardShortcut(.defaultAction)
                    .appPrimaryButton()
                    .disabled(trimmed.isEmpty || isDuplicate)
            }
        }
        .padding(24)
        .frame(width: 360)
        #else
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.tr("group.name", lang: language), text: $name)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            if !trimmed.isEmpty && !isDuplicate { saveRename() }
                        }
                } footer: {
                    if isDuplicate {
                        Text(verbatim: L10n.tr("group.nameExists", lang: language))
                            .foregroundStyle(.red)
                    }
                }
            }
            .onAppear { isFocused = true }
            .navigationTitle(L10n.tr("group.rename", lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.save", lang: language)) { saveRename() }
                        .disabled(trimmed.isEmpty || isDuplicate)
                }
            }
        }
        #endif
    }

    private func saveRename() {
        guard !trimmed.isEmpty, !isDuplicate else { return }
        Persistence.perform {
            guard group.isLive else { return }
            group.name = trimmed
            guard Persistence.commit(context) else { return }
            dismiss()
        }
    }
}
