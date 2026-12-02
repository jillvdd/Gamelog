import SwiftUI
import SwiftData

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import PhotosUI
import UIKit
import UniformTypeIdentifiers
#endif

/// 设置：本机偏好 —— 语言（中日英）、个性化（用户名 / 头像 / 图标 / 主页横幅 / 显示开关）、
/// 浏览与收藏、存储与数据。
///
/// ⚠️ 跟**外部服务**有关的三节（SteamGridDB API Key / 游戏账号 / 完整数据备份）位于
/// `LinkSettingsView`（macOS 走 App 菜单「关联设置…」⌘⇧,，iOS 走底部页签「关联」）。
struct SettingsView: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.modelContext) private var context
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    #if os(macOS)
    @ObservedObject private var autoBackup = AutoBackup.shared
    #endif

    @AppStorage("appLanguage") private var languageCode = AppLanguage.chinese.localeCode
    @AppStorage(CollectorCurrency.preferenceKey) private var currencyRaw = ""

    @AppStorage(UserCustomization.usernameKey) private var username = ""
    @AppStorage(UserCustomization.avatarFileKey) private var avatarFile = ""
    #if os(macOS)
    @AppStorage(UserCustomization.iconFileKey) private var iconFile = ""
    #endif
    @AppStorage(UserCustomization.autoMatchCoverKey) private var autoMatchCover = false
    #if os(macOS)
    @AppStorage(UserCustomization.hideToolbarGlassKey) private var hideToolbarGlass = false
    @AppStorage(UserCustomization.macCardDensityKey) private var macCardDensity = "detailed"
    #endif
    @AppStorage(UserCustomization.collectorModeKey) private var collectorMode = false
    @AppStorage(UserCustomization.keepOriginalImagesKey) private var keepOriginalImages = false
    @AppStorage(UserCustomization.platformIconsKey) private var showPlatformIcons = true
    @AppStorage(UserCustomization.minimalGridKey) private var minimalGrid = false
    @AppStorage(UserCustomization.bannerTitleKey) private var storedBannerTitle = ""
    @AppStorage(UserCustomization.bannerSubtitleKey) private var storedBannerSubtitle = ""
    @AppStorage(UserCustomization.bannerBackgroundFileKey) private var bannerBackgroundFile = ""
    @AppStorage(UserCustomization.spotlightBackdropPreferenceKey) private var spotlightBackdropRaw = UserCustomization.spotlightBackdropAuto

    #if os(macOS)
    private enum SettingsTab: Hashable {
        case general
        case profileHome
        case browseCollector
    }
    @State private var selectedTab: SettingsTab = .general
    #endif

    /// Cached user images decoded off the body hot-path; refreshed on image change notifications.
    @State private var avatarImage: AppImage?
    @State private var bannerImage: AppImage?
    #if os(macOS)
    @State private var iconImage: AppImage?
    #endif

    @State private var showingCacheConfirm = false
    @State private var showingBackups = false
    @State private var reclaimableStorageBytes: Int64 = 0
    @State private var showingStorageCleanupConfirm = false
    @State private var storageCleanupMessage: String?
    @State private var cacheSizeBytes: Int64 = 0
    @State private var cacheMessage: String?
    @State private var backupRefreshToken = 0

    #if os(macOS)
    @State private var cropSession: CropSession?
    @State private var bannerCropSession: BannerCropSession?
    @State private var showingAvatarLibrary = false
    @State private var showingIconLibrary = false
    @State private var showingBannerLibrary = false
    @State private var showingBannerSearch = false
    #else
    @State private var showingAbout = false
    #endif

    // MARK: - Bindings & derived state

    /// 用户名绑定：写入时截断到上限。用 Binding 替代 `.onChange`——`.onChange` 挂 TextField 在 macOS 会吞尾随空格。
    private var usernameBinding: Binding<String> {
        Binding(
            get: { username },
            set: { UserCustomization.setUsername($0) }
        )
    }

    /// 主页横幅标题/副标题绑定：读取走 @AppStorage（驱动微缩预览实时刷新），写入走 UserCustomization。
    private var bannerTitleBinding: Binding<String> {
        Binding(
            get: { storedBannerTitle },
            set: { UserCustomization.setBannerTitle($0) }
        )
    }

    private var bannerSubtitleBinding: Binding<String> {
        Binding(
            get: { storedBannerSubtitle },
            set: { UserCustomization.setBannerSubtitle($0) }
        )
    }

    #if os(macOS)
    /// Synced 3-way card density picker matching LibraryView's toolbar menu (detailed / compact / cover).
    private var macCardDensityBinding: Binding<String> {
        Binding(
            get: {
                if minimalGrid { return "cover" }
                return macCardDensity == "compact" ? "compact" : "detailed"
            },
            set: { newValue in
                minimalGrid = (newValue == "cover")
                if newValue != "cover" {
                    macCardDensity = newValue
                }
            }
        )
    }
    #endif

    private var hasArtworkKey: Bool {
        !artworkCredentials.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var lastBackupText: String {
        _ = backupRefreshToken
        if let date = AutoBackup.lastBackupDate {
            return L10n.date(date, date: .abbreviated, time: .shortened, language: language)
        }
        return L10n.tr("backup.noBackupYet", lang: language)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    // MARK: - Body

    var body: some View {
        #if os(macOS)
        macSettingsTabs
            .disabled(autoBackup.importProgress != nil || autoBackup.recoveryFailure != nil)
            .onAppear {
                CollectorCurrency.initialize(language: languageCode)
                reloadUserImages()
                refreshStorageInfo()
            }
            .onChange(of: showingBackups) { _, isPresented in
                if !isPresented {
                    refreshStorageInfo()
                    reloadUserImages()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UserCustomization.userImagesChangedNotification)) { _ in
                reloadUserImages()
            }
            .onReceive(NotificationCenter.default.publisher(for: UserCustomization.backupDataChangedNotification)) { _ in
                iconImage = UserCustomization.iconImage()
                backupRefreshToken &+= 1
            }
            .sheet(isPresented: $showingBackups) {
                AutoBackupContainer { LinkSettingsView(backupOnly: true) }
            }
            .sheet(item: $cropSession) { session in
                ImageCropSheet(
                    kind: session.kind,
                    sourceImage: session.image,
                    onCancel: { cropSession = nil },
                    onConfirm: { result in
                        saveCrop(kind: session.kind, image: result)
                        cropSession = nil
                    }
                )
            }
            .sheet(item: $bannerCropSession) { session in
                BannerCropSheet(
                    sourceImage: session.image,
                    onCancel: { bannerCropSession = nil },
                    onConfirm: { cropped in
                        bannerCropSession = nil
                        saveBannerCrop(cropped)
                    }
                )
            }
            .sheet(isPresented: $showingBannerSearch) {
                BannerSearchSheet()
            }
            .photoLibraryPicker(isPresented: $showingAvatarLibrary, onImages: { datas in
                if let data = datas.first, let image = AppImage(data: data) {
                    cropSession = CropSession(kind: .avatar, image: image)
                }
            })
            .photoLibraryPicker(isPresented: $showingIconLibrary, onImages: { datas in
                if let data = datas.first, let image = AppImage(data: data) {
                    cropSession = CropSession(kind: .icon, image: image)
                }
            })
            .photoLibraryPicker(isPresented: $showingBannerLibrary, onImages: { datas in
                if let data = datas.first, let image = AppImage(data: data) {
                    bannerCropSession = BannerCropSession(image: image)
                }
            })
            .platformConfirmDialog(
                L10n.tr("settings.cacheClear", lang: language),
                isPresented: $showingCacheConfirm,
                message: L10n.tr("settings.cacheClearConfirm", lang: language),
                cancelTitle: L10n.tr("common.cancel", lang: language),
                actions: [
                    ConfirmAction(title: L10n.tr("settings.cacheClearShort", lang: language)) { clearCache() }
                ]
            )
            .platformConfirmDialog(
                L10n.tr("settings.storageCleanupTitle", lang: language),
                isPresented: $showingStorageCleanupConfirm,
                message: L10n.tr("settings.storageCleanupConfirm", lang: language),
                cancelTitle: L10n.tr("common.cancel", lang: language),
                actions: [
                    ConfirmAction(title: L10n.tr("settings.storageCleanupAction", lang: language), isDestructive: true) {
                        runStorageCleanup()
                    }
                ]
            )
        #else
        NavigationStack {
            iOSRootForm
                .navigationTitle(L10n.tr("tab.settings", lang: language))
        }
        .onAppear {
            CollectorCurrency.initialize(language: languageCode)
            reloadUserImages()
            refreshStorageInfo()
        }
        .onChange(of: showingBackups) { _, isPresented in
            if !isPresented {
                refreshStorageInfo()
                reloadUserImages()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.userImagesChangedNotification)) { _ in
            reloadUserImages()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.backupDataChangedNotification)) { _ in
            backupRefreshToken &+= 1
        }
        .sheet(isPresented: $showingBackups) {
            LinkSettingsView(backupOnly: true)
        }
        .sheet(isPresented: $showingAbout) {
            AboutView()
        }
        .platformConfirmDialog(
            L10n.tr("settings.cacheClear", lang: language),
            isPresented: $showingCacheConfirm,
            message: L10n.tr("settings.cacheClearConfirm", lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(title: L10n.tr("settings.cacheClearShort", lang: language)) { clearCache() }
            ]
        )
        .platformConfirmDialog(
            L10n.tr("settings.storageCleanupTitle", lang: language),
            isPresented: $showingStorageCleanupConfirm,
            message: L10n.tr("settings.storageCleanupConfirm", lang: language),
            cancelTitle: L10n.tr("common.cancel", lang: language),
            actions: [
                ConfirmAction(title: L10n.tr("settings.storageCleanupAction", lang: language), isDestructive: true) {
                    runStorageCleanup()
                }
            ]
        )
        #endif
    }

    // MARK: - macOS Native Tabbed Settings

    #if os(macOS)
    private var macSettingsTabs: some View {
        TabView(selection: $selectedTab) {
            macGeneralTab
                .tabItem {
                    Label(L10n.tr("settings.tab.general", lang: language), systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            macProfileHomeTab
                .tabItem {
                    Label(L10n.tr("settings.tab.profileHome", lang: language), systemImage: "person.crop.rectangle")
                }
                .tag(SettingsTab.profileHome)

            macBrowseCollectorTab
                .tabItem {
                    Label(L10n.tr("settings.tab.browseCollector", lang: language), systemImage: "square.grid.2x2")
                }
                .tag(SettingsTab.browseCollector)
        }
    }

    private var macGeneralTab: some View {
        Form {
            Section {
                Picker(L10n.tr("settings.language", lang: language), selection: $languageCode) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(verbatim: lang.displayName).tag(lang.localeCode)
                    }
                }

                LabeledContent(L10n.tr("settings.icon", lang: language)) {
                    HStack(spacing: 10) {
                        iconPreview
                        Menu(L10n.tr(iconFile.isEmpty ? "settings.action.choose" : "settings.action.change", lang: language)) {
                            Button { pickImage(for: .icon) } label: {
                                Label(L10n.tr("settings.chooseFromFiles", lang: language), systemImage: "folder")
                            }
                            Button { showingIconLibrary = true } label: {
                                Label(L10n.tr("image.photoLibrary", lang: language), systemImage: "photo.on.rectangle")
                            }
                            if !iconFile.isEmpty {
                                Divider()
                                Button(role: .destructive) {
                                    removeIcon()
                                } label: {
                                    Label(L10n.tr("settings.restoreIcon", lang: language), systemImage: "trash")
                                }
                            }
                        }
                        .fixedSize()
                    }
                }

                if hasArtworkKey {
                    Toggle(L10n.tr("settings.autoMatchCover", lang: language), isOn: $autoMatchCover)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: $autoMatchCover) {
                            LText("settings.autoMatchCover")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                        HStack(spacing: 8) {
                            LText("settings.autoMatchCoverHint")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Button(L10n.tr("settings.openLinkSettings", lang: language)) {
                                openWindow(id: "linkSettings")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            Section {
                Button {
                    showingBackups = true
                } label: {
                    HStack(spacing: 8) {
                        LText("settings.dataBackups")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(verbatim: lastBackupText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))

                LabeledContent(L10n.tr("settings.tempCache", lang: language)) {
                    HStack(spacing: 10) {
                        Text(verbatim: ByteFormat.fileSize(cacheSizeBytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button(L10n.tr("settings.cacheClearShort", lang: language)) {
                            showingCacheConfirm = true
                        }
                        .buttonStyle(.bordered)
                        .disabled(cacheSizeBytes == 0)
                    }
                }

                LabeledContent(L10n.tr("settings.storageMaintenance", lang: language)) {
                    HStack(spacing: 10) {
                        Text(verbatim: ByteFormat.fileSize(reclaimableStorageBytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button(L10n.tr("settings.storageCleanupAction", lang: language)) {
                            showingStorageCleanupConfirm = true
                        }
                        .buttonStyle(.bordered)
                        .disabled(reclaimableStorageBytes == 0)
                    }
                }
            } header: {
                LText("settings.storageData")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let cacheMessage {
                        Text(verbatim: cacheMessage)
                    }
                    if let storageCleanupMessage {
                        Text(verbatim: storageCleanupMessage)
                    }
                }
            }
            .adaptivePreviewAnchor("storage")
        }
        .formStyle(.grouped)
        #if DEBUG
        .modifier(AdaptivePreviewScroll())
        #endif
        .frame(width: 540, height: 370)
    }

    private var macProfileHomeTab: some View {
        VStack(spacing: 0) {
            SettingsBannerPreview(
                backgroundImage: bannerImage,
                avatarImage: avatarImage,
                customTitle: storedBannerTitle,
                customSubtitle: storedBannerSubtitle,
                cornerRadius: 12,
                showsBorder: true,
                showsShadow: false
            )
            .frame(height: 140)
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Form {
                Section(L10n.tr("settings.section.profile", lang: language)) {
                    LabeledContent(L10n.tr("settings.username", lang: language)) {
                        BorderedTextField(text: usernameBinding, placeholder: L10n.tr("settings.username", lang: language))
                    }

                    LabeledContent(L10n.tr("settings.avatar", lang: language)) {
                        HStack(spacing: 10) {
                            avatarPreview(size: 32)
                            Menu(L10n.tr(avatarFile.isEmpty ? "settings.action.choose" : "settings.action.change", lang: language)) {
                                Button { pickImage(for: .avatar) } label: {
                                    Label(L10n.tr("settings.chooseFromFiles", lang: language), systemImage: "folder")
                                }
                                Button { showingAvatarLibrary = true } label: {
                                    Label(L10n.tr("image.photoLibrary", lang: language), systemImage: "photo.on.rectangle")
                                }
                                if !avatarFile.isEmpty {
                                    Divider()
                                    Button(role: .destructive) {
                                        removeAvatar()
                                    } label: {
                                        Label(L10n.tr("settings.removeAvatar", lang: language), systemImage: "trash")
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }

                Section(L10n.tr("settings.section.homeCarousel", lang: language)) {
                    LabeledContent(L10n.tr("settings.bannerTitle", lang: language)) {
                        BorderedTextField(text: bannerTitleBinding, placeholder: L10n.tr("app.menu", lang: language))
                    }

                    LabeledContent(L10n.tr("settings.bannerSubtitle", lang: language)) {
                        BorderedTextField(text: bannerSubtitleBinding, placeholder: L10n.tr("settings.bannerSubtitle", lang: language))
                    }

                    LabeledContent(L10n.tr("settings.bannerBackground", lang: language)) {
                        HStack(spacing: 10) {
                            bannerBackgroundPreview(width: 64, height: 32)
                            Menu(L10n.tr(bannerBackgroundFile.isEmpty ? "settings.action.choose" : "settings.action.change", lang: language)) {
                                Button { pickBannerBackgroundFromFiles() } label: {
                                    Label(L10n.tr("settings.chooseFromFiles", lang: language), systemImage: "folder")
                                }
                                Button { showingBannerLibrary = true } label: {
                                    Label(L10n.tr("image.photoLibrary", lang: language), systemImage: "photo.on.rectangle")
                                }
                                Button { showingBannerSearch = true } label: {
                                    Label(L10n.tr("settings.searchBannerBackground", lang: language), systemImage: "magnifyingglass")
                                }
                                if !bannerBackgroundFile.isEmpty {
                                    Divider()
                                    Button(role: .destructive) {
                                        removeBannerBackground()
                                    } label: {
                                        Label(L10n.tr("settings.removeBanner", lang: language), systemImage: "trash")
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }

                    Picker(L10n.tr("settings.spotlightBackdrop", lang: language), selection: $spotlightBackdropRaw) {
                        Text(verbatim: L10n.tr("settings.spotlightBackdropAuto", lang: language)).tag(UserCustomization.spotlightBackdropAuto)
                        Text(verbatim: L10n.tr("game.hero", lang: language)).tag(UserCustomization.spotlightBackdropHero)
                        Text(verbatim: L10n.tr("game.landscape", lang: language)).tag(UserCustomization.spotlightBackdropLandscape)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 540, height: 550)
    }

    private var macBrowseCollectorTab: some View {
        Form {
            Section(L10n.tr("settings.section.browsing", lang: language)) {
                Toggle(L10n.tr("settings.platformIcons", lang: language), isOn: $showPlatformIcons)

                Picker(L10n.tr("settings.cardDensity", lang: language), selection: macCardDensityBinding) {
                    Text(verbatim: L10n.tr("library.density.detailed", lang: language)).tag("detailed")
                    Text(verbatim: L10n.tr("library.density.compact", lang: language)).tag("compact")
                    Text(verbatim: L10n.tr("library.density.cover", lang: language)).tag("cover")
                }

                Toggle(L10n.tr("settings.hideToolbarGlass", lang: language), isOn: $hideToolbarGlass)
            }

            Section {
                Toggle(isOn: $collectorMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        LText("settings.collectorMode")
                        LText("settings.collectorModeHint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(L10n.tr("settings.collectionCurrency", lang: language), selection: $currencyRaw) {
                    ForEach(CollectorCurrency.allCases) { currency in
                        Text(verbatim: currency.rawValue).tag(currency.rawValue)
                    }
                }

                if collectorMode {
                    Toggle(isOn: $keepOriginalImages) {
                        VStack(alignment: .leading, spacing: 2) {
                            LText("settings.keepOriginalImages")
                            LText("settings.keepOriginalImagesHint")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                LText("settings.section.collector")
            } footer: {
                LText("settings.currencyFooter")
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 420)
    }
    #endif

    // MARK: - iOS / iPadOS / Duo Native Settings

    #if !os(macOS)
    private var iOSRootForm: some View {
        Form {
            Section {
                NavigationLink {
                    SettingsProfileHomeView()
                } label: {
                    HStack(spacing: 14) {
                        avatarPreview(size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: username.isEmpty ? L10n.tr("app.menu", lang: language) : username)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            LText("settings.profileHomeSubtitle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Section(L10n.tr("settings.tab.general", lang: language)) {
                Picker(L10n.tr("settings.language", lang: language), selection: $languageCode) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(verbatim: lang.displayName).tag(lang.localeCode)
                    }
                }

                if hasArtworkKey {
                    Toggle(L10n.tr("settings.autoMatchCover", lang: language), isOn: $autoMatchCover)
                } else {
                    Toggle(isOn: $autoMatchCover) {
                        VStack(alignment: .leading, spacing: 2) {
                            LText("settings.autoMatchCover")
                            LText("settings.autoMatchCoverHint")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section(L10n.tr("settings.section.browse", lang: language)) {
                Toggle(L10n.tr("settings.platformIcons", lang: language), isOn: $showPlatformIcons)

                Toggle(isOn: $minimalGrid) {
                    VStack(alignment: .leading, spacing: 2) {
                        LText("settings.minimalGrid")
                        LText("settings.minimalGridHint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Toggle(isOn: $collectorMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        LText("settings.collectorMode")
                        LText("settings.collectorModeHint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(L10n.tr("settings.collectionCurrency", lang: language), selection: $currencyRaw) {
                    ForEach(CollectorCurrency.allCases) { currency in
                        Text(verbatim: currency.rawValue).tag(currency.rawValue)
                    }
                }

                if collectorMode {
                    Toggle(isOn: $keepOriginalImages) {
                        VStack(alignment: .leading, spacing: 2) {
                            LText("settings.keepOriginalImages")
                            LText("settings.keepOriginalImagesHint")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                LText("settings.section.collector")
            } footer: {
                LText("settings.currencyFooter")
            }

            Section {
                Button {
                    showingBackups = true
                } label: {
                    iOSDisclosureRow(titleKey: "settings.dataBackups", value: lastBackupText)
                }

                LabeledContent(L10n.tr("settings.tempCache", lang: language)) {
                    Text(verbatim: ByteFormat.fileSize(cacheSizeBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Button(L10n.tr("settings.cacheClear", lang: language)) {
                    showingCacheConfirm = true
                }
                .disabled(cacheSizeBytes == 0)

                LabeledContent(L10n.tr("settings.storageMaintenance", lang: language)) {
                    Text(verbatim: ByteFormat.fileSize(reclaimableStorageBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Button(L10n.tr("settings.storageCleanupTitle", lang: language)) {
                    showingStorageCleanupConfirm = true
                }
                .disabled(reclaimableStorageBytes == 0)
            } header: {
                LText("settings.storageData")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let cacheMessage {
                        Text(verbatim: cacheMessage)
                    }
                    if let storageCleanupMessage {
                        Text(verbatim: storageCleanupMessage)
                    }
                }
            }
            .adaptivePreviewAnchor("storage")

            Section {
                Button {
                    showingAbout = true
                } label: {
                    iOSDisclosureRow(titleKey: "about.menu", value: appVersion)
                }
            }
        }
        .formStyle(.grouped)
        #if DEBUG
        .modifier(AdaptivePreviewScroll())
        #endif
        .modifier(SettingsReadableContentMargins())
    }

    @ViewBuilder
    private func iOSDisclosureRow(titleKey: String, value: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    LText(titleKey)
                        .foregroundStyle(.primary)
                    if !value.isEmpty {
                        Text(verbatim: value)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        } else {
            HStack(spacing: 8) {
                LText(titleKey)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(verbatim: value)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
    #endif

    // MARK: - Thumbnails

    private func avatarPreview(size: CGFloat) -> some View {
        Group {
            if let img = avatarImage {
                Image(appImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: size * 0.8))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            }
        }
    }

    #if os(macOS)
    private var iconPreview: some View {
        Group {
            if let img = iconImage {
                Image(appImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
            }
        }
    }

    private func bannerBackgroundPreview(width: CGFloat, height: CGFloat) -> some View {
        Group {
            if let img = bannerImage {
                Image(appImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [BrandPalette.gradientTop, BrandPalette.background],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "photo")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }
    #endif

    // MARK: - Image loading & persistence

    private func reloadUserImages() {
        avatarImage = UserCustomization.avatarImage()
        bannerImage = UserCustomization.bannerBackgroundImage()
        #if os(macOS)
        iconImage = UserCustomization.iconImage()
        #endif
    }

    #if os(macOS)
    private func pickImage(for kind: CropKind) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageImport.allowedTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = loadAppImage(from: url) else { return }
        cropSession = CropSession(kind: kind, image: image)
    }

    private func pickBannerBackgroundFromFiles() {
        guard let data = ImageImport.pickOneFromPanel(), let image = AppImage(data: data) else { return }
        bannerCropSession = BannerCropSession(image: image)
    }

    private func saveCrop(kind: CropKind, image: AppImage) {
        guard let data = image.pngData() else { return }
        do {
            switch kind {
            case .avatar:
                try UserCustomization.saveAvatarPNG(data)
            case .icon:
                try UserCustomization.saveIconPNG(data)
                iconImage = UserCustomization.iconImage()
            }
        } catch {
            AppErrors.shared.report(error)
        }
    }

    private func saveBannerCrop(_ cropped: AppImage) {
        guard let data = cropped.pngData() else { return }
        do {
            try UserCustomization.saveBannerBackgroundPNG(data)
        } catch {
            AppErrors.shared.report(error)
        }
    }

    private func removeAvatar() {
        do { try UserCustomization.removeAvatar() } catch { AppErrors.shared.report(error) }
    }

    private func removeIcon() {
        do {
            try UserCustomization.removeIcon()
            iconImage = nil
        } catch {
            AppErrors.shared.report(error)
        }
    }

    private func removeBannerBackground() {
        do { try UserCustomization.removeBannerBackground() } catch { AppErrors.shared.report(error) }
    }
    #endif

    // MARK: - Storage & Cache

    private func clearCache() {
        let freed = CacheCleaner.clear()
        cacheSizeBytes = CacheCleaner.diskSize()
        cacheMessage = L10n.tr("settings.cacheCleared", [ByteFormat.fileSize(freed)], lang: language)
    }

    private func refreshStorageInfo() {
        cacheSizeBytes = CacheCleaner.diskSize()
        backupRefreshToken &+= 1
        let container = context.container
        let dir = AutoBackup.backupDir
        Task { @MainActor in
            let audit = await StorageMaintenance.audit(container: container, backupDir: dir)
            reclaimableStorageBytes = audit.totalReclaimableBytes
        }
    }

    private func runStorageCleanup() {
        let container = context.container
        let dir = AutoBackup.backupDir
        let lang = language
        Task { @MainActor in
            let freed: Int64
            do {
                freed = try await StorageMaintenance.cleanup(container: container, backupDir: dir)
            } catch {
                storageCleanupMessage = L10n.tr("settings.storageCleanDeferred", lang: lang)
                return
            }
            let audit = await StorageMaintenance.audit(container: container, backupDir: dir)
            reclaimableStorageBytes = audit.totalReclaimableBytes
            cacheSizeBytes = CacheCleaner.diskSize()
            storageCleanupMessage = freed > 0
                ? L10n.tr("settings.storageCleaned", [ByteFormat.fileSize(freed)], lang: lang)
                : L10n.tr("settings.storageCleanNone", lang: lang)
        }
    }
}

// MARK: - Live Miniature Banner Preview

/// Isolates the lightweight `@Query` for default game count so typing in Settings
/// never triggers unnecessary reloads of the entire settings form.
private struct SettingsBannerPreview: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.modelContext) private var context
    @Query private var games: [Game]

    let backgroundImage: AppImage?
    let avatarImage: AppImage?
    let customTitle: String
    let customSubtitle: String
    var cornerRadius: CGFloat = 12
    var showsBorder: Bool = true
    var showsShadow: Bool = false

    private var resolvedTitle: String {
        customTitle.isEmpty ? L10n.tr("app.menu", lang: language) : customTitle
    }

    private var resolvedSubtitle: String {
        if !customSubtitle.isEmpty { return customSubtitle }
        let count = games.filter(\.isLive).count
        return L10n.tr("home.bannerSubtitleDefault", [count], lang: language)
    }

    var body: some View {
        HomeBannerVisual(
            backgroundImage: backgroundImage,
            avatarImage: avatarImage,
            title: resolvedTitle,
            subtitle: resolvedSubtitle,
            scaleUnit: nil,
            cornerRadius: cornerRadius,
            showsBorder: showsBorder,
            showsShadow: showsShadow
        )
    }
}

// MARK: - iOS Profile & Home Subpage

#if !os(macOS)
private struct SettingsProfileHomeView: View {
    @Environment(\.appLanguageCode) private var language
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(UserCustomization.usernameKey) private var username = ""
    @AppStorage(UserCustomization.avatarFileKey) private var avatarFile = ""
    @AppStorage(UserCustomization.bannerTitleKey) private var storedBannerTitle = ""
    @AppStorage(UserCustomization.bannerSubtitleKey) private var storedBannerSubtitle = ""
    @AppStorage(UserCustomization.bannerBackgroundFileKey) private var bannerBackgroundFile = ""
    @AppStorage(UserCustomization.spotlightBackdropPreferenceKey) private var spotlightBackdropRaw = UserCustomization.spotlightBackdropAuto
    @AppStorage(UserCustomization.spotlightBackdropPadLandscapeKey) private var spotlightBackdropPadLandscapeRaw = UserCustomization.spotlightBackdropAuto

    @State private var avatarImage: AppImage?
    @State private var bannerImage: AppImage?

    private enum PhotoTarget {
        case avatar, banner
    }

    @State private var photoPickerTarget: PhotoTarget?
    @State private var showingPhotosPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingAvatarCamera = false
    @State private var showingNoCamera = false
    @State private var showingBannerSearch = false
    @State private var cropSession: CropSession?
    @State private var bannerCropSession: BannerCropSession?

    private var usernameBinding: Binding<String> {
        Binding(
            get: { username },
            set: { UserCustomization.setUsername($0) }
        )
    }

    private var bannerTitleBinding: Binding<String> {
        Binding(
            get: { storedBannerTitle },
            set: { UserCustomization.setBannerTitle($0) }
        )
    }

    private var bannerSubtitleBinding: Binding<String> {
        Binding(
            get: { storedBannerSubtitle },
            set: { UserCustomization.setBannerSubtitle($0) }
        )
    }

    var body: some View {
        Form {
            Section {
                SettingsBannerPreview(
                    backgroundImage: bannerImage,
                    avatarImage: avatarImage,
                    customTitle: storedBannerTitle,
                    customSubtitle: storedBannerSubtitle,
                    cornerRadius: 0,
                    showsBorder: false,
                    showsShadow: false
                )
                .frame(height: 140)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section(L10n.tr("settings.section.profile", lang: language)) {
                inlineTextField("settings.username", text: usernameBinding)

                LabeledContent(L10n.tr("settings.avatar", lang: language)) {
                    Menu {
                        Button {
                            photoPickerTarget = .avatar
                            showingPhotosPicker = true
                        } label: {
                            Label(L10n.tr("image.fromPhotos", lang: language), systemImage: "photo.on.rectangle")
                        }
                        Button {
                            pickFromFiles(target: .avatar)
                        } label: {
                            Label(L10n.tr("image.fromFiles", lang: language), systemImage: "folder")
                        }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                openAvatarCamera()
                            } label: {
                                Label(L10n.tr("image.takePhoto", lang: language), systemImage: "camera")
                            }
                        }
                        if !avatarFile.isEmpty {
                            Divider()
                            Button(role: .destructive) {
                                removeAvatar()
                            } label: {
                                Label(L10n.tr("settings.removeAvatar", lang: language), systemImage: "trash")
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            avatarThumbnail
                                .accessibilityHidden(true)
                            HStack(spacing: 4) {
                                Text(verbatim: L10n.tr(avatarFile.isEmpty ? "settings.action.choose" : "settings.action.change", lang: language))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                    }
                    .fixedSize()
                }
            }

            Section(L10n.tr("settings.section.homeCarousel", lang: language)) {
                inlineTextField("settings.bannerTitle", text: bannerTitleBinding, placeholder: L10n.tr("app.menu", lang: language))
                inlineTextField("settings.bannerSubtitle", text: bannerSubtitleBinding)

                LabeledContent(L10n.tr("settings.bannerBackground", lang: language)) {
                    Menu {
                        Button {
                            photoPickerTarget = .banner
                            showingPhotosPicker = true
                        } label: {
                            Label(L10n.tr("image.fromPhotos", lang: language), systemImage: "photo.on.rectangle")
                        }
                        Button {
                            pickFromFiles(target: .banner)
                        } label: {
                            Label(L10n.tr("image.fromFiles", lang: language), systemImage: "folder")
                        }
                        Button {
                            showingBannerSearch = true
                        } label: {
                            Label(L10n.tr("settings.searchBannerShort", lang: language), systemImage: "magnifyingglass")
                        }
                        if !bannerBackgroundFile.isEmpty {
                            Divider()
                            Button(role: .destructive) {
                                removeBannerBackground()
                            } label: {
                                Label(L10n.tr("settings.removeBanner", lang: language), systemImage: "trash")
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            bannerThumbnail
                                .accessibilityHidden(true)
                            HStack(spacing: 4) {
                                Text(verbatim: L10n.tr(bannerBackgroundFile.isEmpty ? "settings.action.choose" : "settings.action.change", lang: language))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                    }
                    .fixedSize()
                }

                Picker(L10n.tr("settings.spotlightBackdrop", lang: language), selection: $spotlightBackdropRaw) {
                    Text(verbatim: L10n.tr("settings.spotlightBackdropAuto", lang: language)).tag(UserCustomization.spotlightBackdropAuto)
                    Text(verbatim: L10n.tr("game.hero", lang: language)).tag(UserCustomization.spotlightBackdropHero)
                    Text(verbatim: L10n.tr("game.landscape", lang: language)).tag(UserCustomization.spotlightBackdropLandscape)
                }

                Picker(L10n.tr("settings.spotlightBackdropPadLandscape", lang: language), selection: $spotlightBackdropPadLandscapeRaw) {
                    Text(verbatim: L10n.tr("settings.spotlightBackdropAuto", lang: language)).tag(UserCustomization.spotlightBackdropAuto)
                    Text(verbatim: L10n.tr("game.hero", lang: language)).tag(UserCustomization.spotlightBackdropHero)
                    Text(verbatim: L10n.tr("game.landscape", lang: language)).tag(UserCustomization.spotlightBackdropLandscape)
                }
            }
        }
        .formStyle(.grouped)
        .modifier(SettingsReadableContentMargins())
        .navigationTitle(L10n.tr("settings.tab.profileHome", lang: language))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reloadImages() }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.userImagesChangedNotification)) { _ in
            reloadImages()
        }
        .photosPicker(isPresented: $showingPhotosPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            let target = photoPickerTarget
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = AppImage(data: data) {
                    switch target {
                    case .avatar:
                        cropSession = CropSession(kind: .avatar, image: image)
                    case .banner:
                        bannerCropSession = BannerCropSession(image: image)
                    case nil:
                        break
                    }
                }
                selectedPhotoItem = nil
                photoPickerTarget = nil
            }
        }
        .fullScreenCover(isPresented: $showingAvatarCamera) {
            SettingsCameraCaptureView(
                onCapture: { captured in
                    showingAvatarCamera = false
                    cropSession = CropSession(kind: .avatar, image: captured)
                },
                onCancel: { showingAvatarCamera = false }
            )
        }
        .alert(L10n.tr("image.cameraUnavailable", lang: language), isPresented: $showingNoCamera) {
            Button(L10n.tr("common.ok", lang: language), role: .cancel) {}
        }
        .sheet(item: $cropSession) { session in
            ImageCropSheet(
                kind: session.kind,
                sourceImage: session.image,
                onCancel: { cropSession = nil },
                onConfirm: { result in
                    if let data = result.pngData() {
                        do { try UserCustomization.saveAvatarPNG(data) } catch { AppErrors.shared.report(error) }
                    }
                    cropSession = nil
                }
            )
        }
        .sheet(item: $bannerCropSession) { session in
            BannerCropSheet(
                sourceImage: session.image,
                onCancel: { bannerCropSession = nil },
                onConfirm: { cropped in
                    bannerCropSession = nil
                    if let data = cropped.pngData() {
                        do { try UserCustomization.saveBannerBackgroundPNG(data) } catch { AppErrors.shared.report(error) }
                    }
                }
            )
        }
        .sheet(isPresented: $showingBannerSearch) {
            NavigationStack { BannerSearchSheet() }
        }
    }

    @ViewBuilder
    private func inlineTextField(_ key: String, text: Binding<String>, placeholder: String? = nil) -> some View {
        let prompt = placeholder ?? L10n.tr(key, lang: language)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                LText(key)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField(prompt, text: text)
                    .textFieldStyle(.plain)
            }
        } else {
            LabeledContent(L10n.tr(key, lang: language)) {
                TextField(prompt, text: text)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.plain)
            }
        }
    }

    private var avatarThumbnail: some View {
        Group {
            if let img = avatarImage {
                Image(appImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
            }
        }
    }

    private var bannerThumbnail: some View {
        Group {
            if let img = bannerImage {
                Image(appImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [BrandPalette.gradientTop, BrandPalette.background],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "photo")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(width: 60, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }

    private func reloadImages() {
        avatarImage = UserCustomization.avatarImage()
        bannerImage = UserCustomization.bannerBackgroundImage()
    }

    private func pickFromFiles(target: PhotoTarget) {
        DocumentPicker.present(types: [.image]) { url in
            guard let data = try? Data(contentsOf: url), let image = AppImage(data: data) else { return }
            switch target {
            case .avatar:
                cropSession = CropSession(kind: .avatar, image: image)
            case .banner:
                bannerCropSession = BannerCropSession(image: image)
            }
        }
    }

    private func openAvatarCamera() {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            showingAvatarCamera = true
        } else {
            showingNoCamera = true
        }
    }

    private func removeAvatar() {
        do { try UserCustomization.removeAvatar() } catch { AppErrors.shared.report(error) }
    }

    private func removeBannerBackground() {
        do { try UserCustomization.removeBannerBackground() } catch { AppErrors.shared.report(error) }
    }
}

/// Keeps the Form full-width (preventing dead touch gutters and floating scrollbars on wide
/// Duo Open Landscape / iPad screens) while centering grouped content to a comfortable 680pt measure.
private struct SettingsReadableContentMargins: ViewModifier {
    @State private var viewportWidth: CGFloat = 0

    private var wideHorizontalMargin: CGFloat? {
        guard viewportWidth > 720 else { return nil }
        return max(20, (viewportWidth - 680) / 2)
    }

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, wideHorizontalMargin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if abs(viewportWidth - newWidth) > 0.5 {
                    viewportWidth = newWidth
                }
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}

/// Camera capture wrapper used directly from the Avatar menu on iOS.
private struct SettingsCameraCaptureView: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
#endif

// MARK: - Sheet sessions

/// 一次「选图 → 裁切」会话，供 `.sheet(item:)` 驱动。
private struct CropSession: Identifiable {
    let id = UUID()
    let kind: CropKind
    let image: AppImage
}

/// 一次「选图 → 横幅裁切」会话，统一本地选图与搜图的 2.8:1 裁切口径。
private struct BannerCropSession: Identifiable {
    let id = UUID()
    let image: AppImage
}
