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

/// 预设 + 自定义的下拉选择：选"自定义…"后变为输入框。
/// 预设选项显示本地化文案，tag 与存储值保持 canonical（中文词条）。
struct PresetOrCustomPicker: View {
    let title: String
    let presets: [String]
    let category: PresetCategory
    /// 平台类长列表：菜单顶部只放前几个快捷项，其余项收进「所有平台…」子菜单。通关程度等短列表传 false。
    var collapsible = false
    @Binding var value: String
    @Environment(\.appLanguageCode) private var language

    /// 收起时直接展示的快捷项条数。
    private static let quickCount = 5

    @State private var isCustom = false
    @State private var customText = ""

    /// 自定义输入绑定：同步写回存储值。用 Binding 替代 `.onChange`——`.onChange` 挂 TextField 在 macOS 会吞尾随空格。
    private var customTextBinding: Binding<String> {
        Binding(
            get: { customText },
            set: { newValue in
                customText = newValue
                value = newValue
            }
        )
    }

    private var quickPresets: [String] { Array(presets.prefix(Self.quickCount)) }

    /// 收起时若当前选中项不在快捷区，补一项保证选中可见（编辑旧记录时菜单里仍能高亮当前平台）。
    private var extraSelection: String? {
        guard collapsible, !isCustom,
              !quickPresets.contains(value) else { return nil }
        return value
    }

    /// 放入「所有平台…」子菜单的其余项（排除快捷项与补出的当前项，避免重复）。
    private var remainingPresets: [String] {
        presets.filter { !quickPresets.contains($0) && $0 != extraSelection }
    }

    var body: some View {
        Group {
            if isCustom {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 4) {
                    BorderedTextField(text: customTextBinding, placeholder: title)
                    Button {
                        value = presets.first ?? ""
                        isCustom = false
                    } label: {
                        Text(verbatim: L10n.tr("common.back", lang: language))
                    }
                    .appStandardButton()
                    .controlSize(.small)
                }
                #else
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(title, text: customTextBinding)
                    Button {
                        value = presets.first ?? ""
                        isCustom = false
                    } label: {
                        Text(verbatim: L10n.tr("common.back", lang: language))
                            .frame(minWidth: 44, minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .appStandardButton()
                    .controlSize(.regular)
                }
                .padding(.vertical, 2)
                #endif
            } else {
                LabeledContent(title) {
                    Menu {
                        if collapsible {
                            ForEach(quickPresets, id: \.self) { p in
                                option(p)
                            }
                            if let extra = extraSelection {
                                option(extra)
                            }
                            Menu {
                                ForEach(remainingPresets, id: \.self) { p in
                                    option(p)
                                }
                            } label: {
                                Text(verbatim: L10n.tr("preset.allPlatforms", lang: language))
                            }
                        } else {
                            ForEach(presets, id: \.self) { p in
                                option(p)
                            }
                        }
                        Divider()
                        Button {
                            isCustom = true
                            customText = ""
                            value = ""
                        } label: {
                            Text(verbatim: L10n.tr("common.custom", lang: language))
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if category == .platform {
                                PlatformIcon(platform: value, size: 14)
                            }
                            Text(verbatim: Presets.display(value, category: category, language: language))
                            #if !os(macOS)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            #endif
                        }
                        #if !os(macOS)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        #endif
                    }
                    .menuStyle(.button)
                }
            }
        }
        .onAppear { sync(to: value) }
        .onChange(of: value) { _, newValue in sync(to: newValue) }
    }

    /// 单个选项：使用原生 `Toggle` 让 `UIMenu` / `NSMenu` 渲染前置对勾，同时保留平台图标。
    private func option(_ p: String) -> some View {
        Toggle(isOn: Binding(
            get: { value == p },
            set: { isOn in
                if isOn { value = p }
            }
        )) {
            if category == .platform {
                Label {
                    Text(verbatim: Presets.display(p, category: category, language: language))
                } icon: {
                    PlatformIcon(platform: p, size: 16)
                }
            } else {
                Text(verbatim: Presets.display(p, category: category, language: language))
            }
        }
    }

    /// 把外部绑定值同步到内部自定义态。
    /// 子视图的 onAppear 先于父视图 load() 执行，因此仅靠 onAppear 同步不够，
    /// 编辑时父视图稍后写入 value，必须再监听 value 变化补一次同步。
    private func sync(to newValue: String) {
        if isCustom && newValue == customText { return }
        if presets.contains(newValue) {
            isCustom = false
        } else {
            isCustom = true
            if !newValue.isEmpty {
                customText = newValue
            }
        }
    }
}

/// 六维评分滑块行。
struct ScoreSliderRow: View {
    let titleKey: String
    @Binding var value: Double
    /// 维度评分开关（nil = 无开关、恒可用）。关 = 该维度不评分：滑块禁用、数值显示 —。
    /// 数据语义 = 该维分数为 nil（平均分/统计口径天然只算非 nil 维度）。
    var isEnabled: Binding<Bool>? = nil

    private var enabled: Bool { isEnabled?.wrappedValue ?? true }

    /// 去掉 step 以避免滑块下方的刻度点点，写入时仍取整到 0.1 保证数据步进。
    private var snapped: Binding<Double> {
        Binding(
            get: { value },
            set: { value = ($0 * 10).rounded() / 10 }
        )
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguageCode) private var language
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .body) private var compactScoreWidth = 46
    #endif

    var body: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact {
            compactScoreRow
        } else {
            adaptiveScoreRow
        }
        #else
        adaptiveScoreRow
        #endif
    }

    private var adaptiveScoreRow: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    scoreLabel.fixedSize()
                    scoreToggle
                    scoreSlider.frame(minWidth: 150)
                    scoreValue
                }
            }
            compactScoreRow
        }
    }

    private var compactScoreRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                scoreLabel
                Spacer(minLength: 0)
                scoreToggle
                scoreValue.frame(width: compactValueWidth, alignment: .trailing)
            }
            scoreSlider
        }
    }

    private var compactValueWidth: CGFloat? {
        #if os(iOS)
        horizontalSizeClass == .compact ? compactScoreWidth : nil
        #else
        nil
        #endif
    }

    private var scoreLabel: some View {
        LText(titleKey)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
    }

    @ViewBuilder private var scoreToggle: some View {
        if let isEnabled {
            Toggle(L10n.tr(titleKey, lang: language), isOn: isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                #if os(macOS)
                .controlSize(.mini)
                #endif
        }
    }

    private var scoreSlider: some View {
        Slider(value: snapped, in: 1...10)
            .accessibilityLabel(L10n.tr(titleKey, lang: language))
            .accessibilityValue(enabled ? String(format: "%.1f / 10", value) : L10n.tr("score.unrated", lang: language))
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
    }

    private var scoreValue: some View {
        Text(verbatim: enabled ? String(format: "%.1f", value) : "—")
            .font(.system(.body, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .fixedSize()
    }
}

/// 新建游戏（game == nil，含首条通关记录 + 评价标题必填）或编辑游戏。
struct GameEditView: View {
    @State private var isSaving = false

    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    let game: Game?

    @Query(sort: \GameGroup.name) private var allGroups: [GameGroup]

    // 游戏信息
    @State private var name = ""
    @State private var nameZh = ""
    @State private var nameJa = ""
    @State private var aliases: [String] = []
    @State private var aliasInput = ""
    @State private var hasReleaseDate = false
    @State private var releaseDate = Date()
    // 厂商/发行商/游戏类型（可选自由文本）。
    @State private var developer = ""
    @State private var publisher = ""
    @State private var genre = ""
    // 五类图（封面/方形/横向/背景图/Logo）：kind 字典化状态（2026-08-29 深化，接线塌缩为 ForEach）。
    // data[kind] = 当前图；gated[kind] = 门控开关（仅 isToggleGated 类型有意义，关 = 保存时清空）；
    // matching[kind] = 自动匹配进行中（spinner）。封面数据恒在、无开关。
    @State private var artworkData: [ArtworkKind: Data] = [:]
    @State private var artworkGated: [ArtworkKind: Bool] = [:]
    @State private var artworkMatching: Set<ArtworkKind> = []
    // Logo 横幅展示三档调节（详情页背景图之上的位置/大小；仅 Logo 开时有意义）。
    @State private var logoSize: LogoBannerSize = .medium
    @State private var logoVertical: LogoBannerVertical = .bottom
    @State private var logoHorizontal: LogoBannerHorizontal = .leading
    // 搜索面板 / 选图器当前服务的图类（targetPickerKind 保留至异步回调读取）。
    @State private var activeSearchKind: ArtworkKind?
    @State private var targetPickerKind: ArtworkKind?
    #if os(macOS)
    @State private var showingPicker = false
    #else
    @State private var showingPhotosPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingCamera = false
    #endif
    @State private var reviewTitle = ""
    @State private var reviewBody = ""
    @State private var groupIDs: Set<PersistentIdentifier> = []
    /// 状态机状态（想玩/在玩等轻量状态新建时无需通关记录与评分）。
    @State private var status = GameStatus.completed
    /// 游戏版本选项（默认关闭；开启后选 demo 或 other）。
    @State private var hasCustomVersion = false
    @State private var customVersion: GameVersion = .demo

    // 首条通关记录（仅新建时）
    @State private var platform = Presets.platforms[0]
    @State private var completionDate = Date()
    @State private var completionDateIsNone = false
    @State private var degree = Presets.degrees[0]
    @State private var playtimeText = ""
    @State private var playtimeIsNone = false
    @State private var notes = ""
    @State private var sGameplay = 7.0
    @State private var sDesign = 7.0
    @State private var sStory = 7.0
    @State private var sArt = 7.0
    @State private var sMusic = 7.0
    @State private var sPerformance = 7.0
    /// 每维评分开关（新建首条记录默认全开；关 = 该维分数存 nil）。
    @State private var eGameplay = true
    @State private var eDesign = true
    @State private var eStory = true
    @State private var eArt = true
    @State private var eMusic = true
    @State private var ePerformance = true

    // 持有档案（仅新建 + 收藏家模式时随游戏一起建一份实体持有）
    @State private var holdingVersion = ""
    @State private var holdingCount = 1
    @State private var holdingMedia: CopyMedia = .physicalStandard
    @State private var holdingRegional: CopyRegional = .jp
    @State private var holdingCondition: CopyCondition = .used
    @State private var holdingAcquisition: CopyAcquisition = .officialChannelOverseas
    @State private var holdingPlatform = Presets.platforms[0]
    @State private var holdingPriceText = ""
    @State private var holdingEstText = ""
    @State private var holdingHasDate = false
    @State private var holdingDate = Date()
    @State private var holdingNotes = ""
    /// 新建时是否真的拥有这份（借的/订阅的不算持有）；默认 false，勾选才展开填写并建档案。
    @State private var createHolding = false

    @State private var validationError: String?
    @State private var validationTarget: String?
    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    private var steamGridDBKey: String { artworkCredentials.value }
    @AppStorage(UserCustomization.autoMatchCoverKey) private var autoMatchCover = false
    @AppStorage(UserCustomization.collectorModeKey) private var collectorMode = false
    @State private var holdingCurrency = CollectorCurrency.initialize(language: UserDefaults.standard.string(forKey: "appLanguage") ?? "zh-Hans")

    @State private var didFinishLoading = false
    /// 加载时的游戏名：自动匹配只在名字被用户改动后才触发（避免编辑打开时误匹配）。
    @State private var nameAtLoad = ""
    /// 加载时的「搜索用名」（见 `searchName`）。**不能拿 `nameAtLoad` 顶替**：
    /// 导入进来的游戏主名可能是空的（中日文标题只落语言槽），那时 `searchName` 是中/日文名，
    /// 拿空的 `nameAtLoad` 一比就永远「不相等」→ 一打开编辑页就白搜一次。
    @State private var searchNameAtLoad = ""

    private var isCreating: Bool { game == nil }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                #if os(macOS)
                LabeledContent(L10n.tr("game.status", lang: language)) {
                    Picker(L10n.tr("game.status", lang: language), selection: $status) {
                        ForEach(GameStatus.allCases) { s in
                            Text(verbatim: L10n.tr(s.labelKey, lang: language)).tag(s)
                        }
                    }
                    .labelsHidden()
                    // Seven translated states exceed a standard macOS sheet width.
                    .pickerStyle(.menu)
                }
                #else
                Picker(L10n.tr("game.status", lang: language), selection: $status) {
                    ForEach(GameStatus.allCases) { s in
                        Text(verbatim: L10n.tr(s.labelKey, lang: language)).tag(s)
                    }
                }
                .pickerStyle(.menu)
                #endif
                if isCreating && status.isCompletedOrLongRunning {
                    LText("validation.completedRequirements")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // 游戏主平台：对所有状态都设置（想玩/在玩等轻量状态没有通关记录，平台挂在游戏上）。
                PresetOrCustomPicker(
                    title: L10n.tr("completion.platform", lang: language),
                    presets: Presets.platforms,
                    category: .platform,
                    collapsible: true,
                    value: $platform
                )
                Toggle(L10n.tr("game.version.enable", lang: language), isOn: $hasCustomVersion)
                if hasCustomVersion {
                    Picker(L10n.tr("game.version.title", lang: language), selection: $customVersion) {
                        ForEach(GameVersion.allCases) { v in
                            Text(verbatim: L10n.tr(v.labelKey, lang: language)).tag(v)
                        }
                    }
                    #if os(macOS)
                    .pickerStyle(.segmented)
                    #else
                    .pickerStyle(.menu)
                    #endif
                }
            }

            Section(L10n.tr("game.name", lang: language)) {
                formTextFieldRow(L10n.tr("game.nameEn", lang: language), text: $name)
                    .id("validation.name")
                    // 用 `.task(id:)` 而非 `.onChange`：输入框重渲染会丢尾随空格，NSTextField 封装已规避。
                    // id 用 `searchName`（不是 `name`）：只填了中文名的游戏也要能自动匹配配图。
                    .task(id: searchName) { await debouncedAutoMatch(searchName) }
                formTextFieldRow(L10n.tr("game.nameZh", lang: language), text: $nameZh)
                formTextFieldRow(L10n.tr("game.nameJa", lang: language), text: $nameJa)

                // 别名
                VStack(alignment: .leading, spacing: 6) {
                    LText("game.aliases")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !aliases.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(aliases, id: \.self) { alias in
                                    #if os(macOS)
                                    HStack(spacing: 2) {
                                        Text(verbatim: alias)
                                            .font(.caption)
                                            .padding(.leading, 10)
                                            .padding(.vertical, 5)
                                        Button {
                                            aliases.removeAll { $0 == alias }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .padding(.vertical, 4)
                                                .padding(.leading, 4)
                                                .padding(.trailing, 7)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.9))
                                        .help(L10n.tr("game.removeAlias", [alias], lang: language))
                                        .accessibilityLabel(L10n.tr("game.removeAlias", [alias], lang: language))
                                    }
                                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                    #else
                                    Button {
                                        aliases.removeAll { $0 == alias }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(verbatim: alias)
                                                .font(.caption)
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .accessibilityHidden(true)
                                        }
                                        .padding(.leading, 10)
                                        .padding(.trailing, 7)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.95))
                                    .accessibilityLabel(L10n.tr("game.removeAlias", [alias], lang: language))
                                    #endif
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    }
                    HStack(spacing: 8) {
                        #if os(macOS)
                        BorderedTextField(
                            text: $aliasInput,
                            placeholder: L10n.tr("game.aliasPlaceholder", lang: language),
                            onSubmit: addAlias
                        )
                        #else
                        TextField(L10n.tr("game.aliasPlaceholder", lang: language), text: $aliasInput)
                            .onSubmit(addAlias)
                        #endif
                        Button {
                            addAlias()
                        } label: {
                            Text(verbatim: L10n.tr("game.aliasAdd", lang: language))
                                #if os(iOS)
                                .frame(minWidth: 44, minHeight: 36)
                                .contentShape(Rectangle())
                                #endif
                        }
                        .appStandardButton()
                        .disabled(aliasInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(.vertical, 2)

                optionalDateRow(titleKey: "game.releaseDate", isOn: $hasReleaseDate, selection: $releaseDate)

                formTextFieldRow(L10n.tr("game.developer", lang: language), text: $developer)
                formTextFieldRow(L10n.tr("game.publisher", lang: language), text: $publisher)
                formTextFieldRow(L10n.tr("game.genre", lang: language), text: $genre)
            }

            // 分组
            let liveGroups = allGroups.filter(\.isLive)
            if !liveGroups.isEmpty {
                Section {
                    ForEach(liveGroups) { group in
                        Toggle(group.name, isOn: Binding(
                            get: { groupIDs.contains(group.persistentModelID) },
                            set: { on in
                                if on { groupIDs.insert(group.persistentModelID) }
                                else { groupIDs.remove(group.persistentModelID) }
                            }
                        ))
                    }
                } header: {
                    Text(verbatim: L10n.tr("game.groups", lang: language))
                }
            }

            // 五类图：kind 表驱动（封面恒显示；其余 Toggle 门控，关 = 保存时清空）。
            // 接线（开关触发/改名触发自动匹配、面板与选图器、删除）全部由 kind 参数化。
            artworkSection

            // 评价
            Section {
                #if os(macOS)
                BorderedTextField(text: $reviewTitle, placeholder: L10n.tr("game.reviewTitleShortPlaceholder", lang: language))
                    .accessibilityLabel(L10n.tr("game.reviewTitle", lang: language))
                    .id("validation.review")
                #else
                TextField(L10n.tr("game.reviewTitleShortPlaceholder", lang: language), text: $reviewTitle)
                    .accessibilityLabel(L10n.tr("game.reviewTitle", lang: language))
                    .id("validation.review")
                #endif
                BorderedTextEditor(text: $reviewBody, minHeight: 140)
            } header: {
                Text(verbatim: L10n.tr("game.reviewTitle", lang: language))
            } footer: {
                Text(verbatim: L10n.tr("review.bodyHint", lang: language))
            }

            if isCreating && collectorMode {
                Section {
                    Toggle(L10n.tr("game.createHolding", lang: language), isOn: $createHolding)
                    if createHolding {
                        formTextFieldRow(
                            L10n.tr("copy.version", lang: language),
                            text: $holdingVersion,
                            placeholder: L10n.tr("copy.versionPlaceholder", lang: language)
                        )
                        Stepper(value: $holdingCount, in: 1...999) {
                            HStack {
                                LText("copy.count")
                                Spacer()
                                Text(verbatim: "\(holdingCount)").monospacedDigit()
                            }
                        }
                        EnumPickerRow(title: L10n.tr("copy.media", lang: language),
                                      cases: CopyMedia.allCases, selection: $holdingMedia, language: language)
                        if holdingMedia.isPhysical {
                            EnumPickerRow(title: L10n.tr("copy.condition", lang: language),
                                          cases: CopyCondition.allCases, selection: $holdingCondition, language: language)
                        }
                        EnumPickerRow(title: L10n.tr("copy.regional", lang: language),
                                      cases: CopyRegional.allCases, selection: $holdingRegional, language: language)
                        EnumPickerRow(title: L10n.tr("copy.acquisition", lang: language),
                                      cases: CopyAcquisition.allCases, selection: $holdingAcquisition, language: language)
                        PresetOrCustomPicker(
                            title: L10n.tr("completion.platform", lang: language),
                            presets: Presets.platforms,
                            category: .platform,
                            collapsible: true,
                            value: $holdingPlatform
                        )
                        #if os(macOS)
                        LabeledContent("\(L10n.tr("copy.price", lang: language)) (\(holdingCurrency.rawValue))") {
                            BorderedTextField(text: $holdingPriceText, placeholder: "0")
                                .id("validation.price")
                                .frame(width: 160)
                        }
                        LabeledContent("\(L10n.tr("copy.estValue", lang: language)) (\(holdingCurrency.rawValue))") {
                            BorderedTextField(text: $holdingEstText, placeholder: "0")
                                .id("validation.estimate")
                                .frame(width: 160)
                        }
                        #else
                        formTextFieldRow(
                            "\(L10n.tr("copy.price", lang: language)) (\(holdingCurrency.rawValue))",
                            text: $holdingPriceText,
                            placeholder: "0",
                            isNumeric: true
                        )
                        .id("validation.price")
                        formTextFieldRow(
                            "\(L10n.tr("copy.estValue", lang: language)) (\(holdingCurrency.rawValue))",
                            text: $holdingEstText,
                            placeholder: "0",
                            isNumeric: true
                        )
                        .id("validation.estimate")
                        #endif
                        optionalDateRow(titleKey: "copy.purchaseDate", isOn: $holdingHasDate, selection: $holdingDate)
                        formTextFieldRow(
                            L10n.tr("copy.notes", lang: language),
                            text: $holdingNotes,
                            placeholder: L10n.tr("copy.notesPlaceholder", lang: language)
                        )
                    }
                } header: {
                    Text(verbatim: L10n.tr("game.holdingArchive", lang: language))
                }
            }

            if isCreating && (status == .completed || status == .longRunning) {
                Section(L10n.tr("game.firstCompletion", lang: language)) {
                    DateMenuPicker(title: L10n.tr("completion.date", lang: language), selection: $completionDate)
                        .disabled(completionDateIsNone)
                        .opacity(completionDateIsNone ? 0.45 : 1)
                    Toggle(L10n.tr("completion.noDate", lang: language), isOn: $completionDateIsNone)
                    PresetOrCustomPicker(
                        title: L10n.tr("completion.degree", lang: language),
                        presets: Presets.degrees,
                        category: .degree,
                        value: $degree
                    )
                    formTextFieldRow(
                        L10n.tr("completion.playtime", lang: language),
                        text: $playtimeText,
                        isEnabled: !playtimeIsNone,
                        isNumeric: true
                    )
                    .id("validation.playtime")
                    Toggle(L10n.tr("completion.noPlaytime", lang: language), isOn: $playtimeIsNone)
                    VStack(alignment: .leading, spacing: 6) {
                        LText("copy.notes")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        BorderedTextEditor(text: $notes, minHeight: 80)
                    }
                }

                Section(L10n.tr("completion.scores", lang: language)) {
                    ScoreSliderRow(titleKey: "dimension.gameplay", value: $sGameplay, isEnabled: $eGameplay)
                    ScoreSliderRow(titleKey: "dimension.design", value: $sDesign, isEnabled: $eDesign)
                    ScoreSliderRow(titleKey: "dimension.story", value: $sStory, isEnabled: $eStory)
                    ScoreSliderRow(titleKey: "dimension.art", value: $sArt, isEnabled: $eArt)
                    ScoreSliderRow(titleKey: "dimension.music", value: $sMusic, isEnabled: $eMusic)
                    ScoreSliderRow(titleKey: "dimension.performance", value: $sPerformance, isEnabled: $ePerformance)
                }
                .id("validation.scores")
                .adaptivePreviewAnchor("scores")
            }
        }
        .formStyle(.grouped)
        #if DEBUG
        .modifier(AdaptivePreviewScroll())
        #endif
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 600)
        #endif
        .navigationTitle(isCreating ? L10n.tr("title.newGame", lang: language) : L10n.tr("title.editGame", lang: language))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.tr("common.save", lang: language)) { save() }
                    #if os(macOS)
                    .appPrimaryButton()
                    #endif
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(isSaving)
            }
        }
        .alert(
            L10n.tr("validation.cannotSave", lang: language),
            isPresented: Binding(get: { validationError != nil }, set: { if !$0 { validationError = nil } })
        ) {
            Button(L10n.tr("common.ok", lang: language)) {
                validationError = nil
                if let target = validationTarget {
                    validationTarget = nil
                    DispatchQueue.main.async { withAnimation { proxy.scrollTo(target, anchor: .center) } }
                }
            }
        } message: {
            Text(verbatim: validationError ?? "")
        }
        .sheet(item: $activeSearchKind) { kind in
            CoverSearchSheet(kind: kind, imageData: artworkBinding(kind), initialTerm: searchName)
        }
        #if !os(macOS)
        .photosPicker(isPresented: $showingPhotosPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            let kind = targetPickerKind
            Task {
                if let kind, let data = try? await item.loadTransferable(type: Data.self) {
                    artworkData[kind] = data
                }
                selectedPhotoItem = nil
                targetPickerKind = nil
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            ArtworkCameraCaptureView(
                onCapture: { image in
                    showingCamera = false
                    if let kind = targetPickerKind, let data = image.jpegData(compressionQuality: 0.9) {
                        artworkData[kind] = data
                    }
                    targetPickerKind = nil
                },
                onCancel: {
                    showingCamera = false
                    targetPickerKind = nil
                }
            )
        }
        #endif
        #if os(macOS)
        // macOS 照片图库选择器：与 iOS 相册分支同口径——取 first 原样入库，不压缩。
        .photoLibraryPicker(isPresented: $showingPicker, onImages: { datas in
            if let kind = targetPickerKind, let data = datas.first {
                artworkData[kind] = data
            }
            targetPickerKind = nil
        })
        #endif
        .onAppear(perform: load)
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
        }
    }

    // MARK: - 表单文本行（macOS 保持 LabeledContent + BorderedTextField；iOS 统一无边框上下排布，杜绝中英文行型割裂与白卡套灰框）

    @ViewBuilder
    private func formTextFieldRow(
        _ title: String,
        text: Binding<String>,
        placeholder: String? = nil,
        isEnabled: Bool = true,
        isNumeric: Bool = false
    ) -> some View {
        #if os(macOS)
        LabeledContent(title) {
            BorderedTextField(text: text, placeholder: placeholder ?? title, isEnabled: isEnabled)
        }
        #else
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder ?? title, text: text)
                .keyboardType(isNumeric ? .decimalPad : .default)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)
        }
        .padding(.vertical, 2)
        #endif
    }

    // MARK: - 可选日期行（开关 + 原生紧凑日期选择器，避免重复标签）

    @ViewBuilder
    private func optionalDateRow(titleKey: String, isOn: Binding<Bool>, selection: Binding<Date>) -> some View {
        let title = L10n.tr(titleKey, lang: language)
        if dynamicTypeSize.isAccessibilitySize {
            Toggle(title, isOn: isOn)
            if isOn.wrappedValue {
                DateMenuPicker(title: title, selection: selection, showsLabel: false)
            }
        } else {
            LabeledContent(title) {
                HStack(spacing: 10) {
                    if isOn.wrappedValue {
                        DateMenuPicker(title: title, selection: selection, showsLabel: false)
                    }
                    Toggle(title, isOn: isOn)
                        .labelsHidden()
                }
            }
        }
    }

    // MARK: - 五类图接线（kind 表驱动）

    /// 单类图的录入行（预览比例/缩略宽/菜单操作全部查 kind 表）。
    private var artworkSection: some View {
        Section {
            ForEach(ArtworkKind.allCases.filter { !$0.isToggleGated }) { kind in
                artworkRow(kind)
            }
            ForEach(ArtworkKind.allCases.filter(\.isToggleGated)) { kind in
                Toggle(L10n.tr(kind.labelKey, lang: language), isOn: gatedBinding(kind))
                    .task(id: artworkGated[kind] ?? false) {
                        await autoMatchOnToggle(kind)
                    }
                if artworkGated[kind] == true {
                    artworkRow(kind)
                    if kind == .logo {
                        EnumPickerRow(title: L10n.tr("game.logoSize", lang: language),
                                      cases: LogoBannerSize.allCases, selection: $logoSize, language: language)
                        EnumPickerRow(title: L10n.tr("game.logoVertical", lang: language),
                                      cases: LogoBannerVertical.allCases, selection: $logoVertical, language: language)
                        EnumPickerRow(title: L10n.tr("game.logoHorizontal", lang: language),
                                      cases: LogoBannerHorizontal.allCases, selection: $logoHorizontal, language: language)
                    }
                }
            }
        } footer: {
            if steamGridDBKey.isEmpty {
                LText("settings.autoMatchCoverHint")
            }
        }
    }

    @ViewBuilder
    private func artworkRow(_ kind: ArtworkKind) -> some View {
        ArtworkRow(
            titleKey: kind.labelKey,
            data: artworkData[kind],
            aspect: kind.previewAspect,
            thumbWidth: kind.previewThumbWidth,
            isAutoMatching: artworkMatching.contains(kind),
            onPick: {
                #if os(macOS)
                pickImageFromPanel { artworkData[kind] = $0 }
                #else
                DocumentPicker.present(types: ImageImport.allowedTypes) { url in
                    if let data = try? Data(contentsOf: url) {
                        artworkData[kind] = data
                    }
                }
                #endif
            },
            onPickFromLibrary: {
                targetPickerKind = kind
                #if os(macOS)
                showingPicker = true
                #else
                showingPhotosPicker = true
                #endif
            },
            onTakePhoto: {
                #if !os(macOS)
                targetPickerKind = kind
                showingCamera = true
                #endif
            },
            onSearch: { activeSearchKind = kind },
            onDelete: { artworkData[kind] = nil }
        )
    }

    /// 门控开关的双向绑定（关 = 保存时清空，数据先保留在字典里供开关重开恢复）。
    private func gatedBinding(_ kind: ArtworkKind) -> Binding<Bool> {
        Binding(
            get: { artworkGated[kind] ?? false },
            set: { artworkGated[kind] = $0 }
        )
    }

    /// 编辑页图数据的双向绑定（搜索面板直接写回对应 kind）。
    private func artworkBinding(_ kind: ArtworkKind) -> Binding<Data?> {
        Binding(
            get: { artworkData[kind] },
            set: { artworkData[kind] = $0 }
        )
    }

    private var savedKey: String {
        artworkCredentials.value
    }

    private func load() {
        guard !didFinishLoading else { return }
        guard let game else {
            // 新建：字段全部保持默认，直接标记已加载完成，之后输入名字即可触发自动匹配。
            nameAtLoad = ""
            searchNameAtLoad = ""
            didFinishLoading = true
            return
        }
        guard game.isLive else { dismiss(); return }
        name = game.name
        nameAtLoad = game.name
        searchNameAtLoad = game.primaryName
        status = game.statusValue
        // 游戏主平台：旧数据可能为空（已通关游戏），回退到首条记录的平台。
        platform = game.platform.isEmpty
            ? (game.sortedCompletions.first?.platform ?? Presets.platforms[0])
            : game.platform
        aliases = game.aliases
        nameZh = game.nameZh ?? ""
        nameJa = game.nameJa ?? ""
        hasCustomVersion = game.version != nil
        customVersion = game.version ?? .demo
        hasReleaseDate = game.releaseDate != nil
        releaseDate = game.releaseDate ?? Date()
        developer = game.developer ?? ""
        publisher = game.publisher ?? ""
        genre = game.genre ?? ""
        for kind in ArtworkKind.allCases {
            artworkData[kind] = game.artwork(kind)
            artworkGated[kind] = game.artwork(kind) != nil
        }
        logoSize = game.logoSizeValue
        logoVertical = game.logoVerticalValue
        logoHorizontal = game.logoHorizontalValue
        reviewTitle = game.reviewTitle
        reviewBody = game.reviewBody
        groupIDs = Set(game.groups.map(\.persistentModelID))
        // 放在所有字段写入之后：避免上面给 name 赋值那一次 onChange 触发自动匹配。
        didFinishLoading = true
    }

    /// 添加别名：去首尾空格、去重，输入框清空。回车（onSubmit）与「添加」按钮共用。
    private func addAlias() {
        let trimmed = aliasInput.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty && !aliases.contains(trimmed) {
            aliases.append(trimmed)
        }
        aliasInput = ""
    }

    // MARK: - 自动匹配封面

    /// macOS 本地选图（统一走 ImageImport seam；iOS 走 imageSourcePicker modifier + activePickerKind）。
    private func pickImageFromPanel(apply: @escaping (Data) -> Void) {
        if let data = ImageImport.pickOneFromPanel() {
            apply(data)
        }
    }

    /// 输入游戏名 → 防抖后自动匹配封面与已开开关且未设置的附加图（仅当开关开、已配 key）。
    /// 由 `.task(id: name)` 驱动：名字每次变化时取消重开、600ms 后匹配；名字未变（如编辑打开）不匹配。
    private func debouncedAutoMatch(_ newValue: String) async {
        guard newValue != searchNameAtLoad,
              autoMatchCover, !steamGridDBKey.isEmpty, didFinishLoading else { return }
        let term = newValue.trimmingCharacters(in: .whitespaces)
        // 名字过短（不足 2 字）不搜，避免输字过程中频繁命中。
        guard term.count >= 2 else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard !Task.isCancelled else { return }
        // 封面（原有路径，kind=.poster 特例：无门控、恒匹配）。
        await autoFillArtwork(.poster, term: term)
        // 其余四类：开关开着且未设置的跟随改名一起匹配（防抖/静默降级与封面同款）。
        for kind in ArtworkKind.allCases where kind.isToggleGated {
            await autoFillArtwork(kind, term: term)
        }
    }

    /// 单类图的自动匹配：门控开 + 未设置才搜；静默降级；写入前复查实时值
    /// （await 期间用户可能已手动选图，不能覆盖）。
    private func autoFillArtwork(_ kind: ArtworkKind, term: String) async {
        // 封面无门控恒匹配；其余类型须开关已开。
        if kind.isToggleGated && artworkGated[kind] != true { return }
        guard artworkData[kind] == nil else { return }
        artworkMatching.insert(kind)
        defer { artworkMatching.remove(kind) }
        let client = SteamGridDBClient(apiKey: steamGridDBKey)
        do {
            if let data = try await client.autoArtwork(for: term, kind: kind), !Task.isCancelled,
               artworkData[kind] == nil {
                artworkData[kind] = data
            }
        } catch {
            // 静默降级，与封面同口径。
        }
    }

    /// 「未设置时打开某类附加图开关」→ 立即触发该类图的自动匹配（防抖 600ms 同改名路径）。
    /// 由 `.task(id: gated[kind])` 驱动；false→true 且数据为 nil 才匹配。
    private func autoMatchOnToggle(_ kind: ArtworkKind) async {
        guard (artworkGated[kind] ?? false), artworkData[kind] == nil,
              autoMatchCover, !steamGridDBKey.isEmpty, didFinishLoading else { return }
        let term = searchName
        guard term.count >= 2 else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard !Task.isCancelled else { return }
        await autoFillArtwork(kind, term: term)
    }

    private var parsedPlaytime: Double? {
        let t = playtimeText.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return NumericInput.parse(t)
    }

    /// 搜索配图用的名字：主名优先，**主名为空时退回任一语言槽**。
    ///
    /// 导入进来的游戏主名可以是空的（来源标题是中日文时只落语言槽，见 `Game.name` 的注释），
    /// 那种游戏直接拿 `name` 去搜会得到一个空词条、静默搜不到图。
    private var searchName: String {
        [name, nameZh, nameJa]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Persistence.perform {
            defer { isSaving = false }
            if let game, !game.isLive { return }
            let trimmedName = name.trimmingCharacters(in: .whitespaces)
            let nameZhTrimmed = nameZh.trimmingCharacters(in: .whitespaces)
            let nameJaTrimmed = nameJa.trimmingCharacters(in: .whitespaces)
            // 名称的硬要求是「**三种语言至少填一个**」（2026-09-16 起，不再是「必须有英文名」）：
            // 同步下来只有中文名的游戏，用户打开编辑页看到的就该是「中文名已填好、英文名空着」，
            // 而不是被逼着把中文复制一份进英文名。三个都空则库里没有任何东西能认出它，仍然拒绝。
            guard [trimmedName, nameZhTrimmed, nameJaTrimmed].contains(where: { !$0.isEmpty }) else {
                validationTarget = "validation.name"
                    validationError = L10n.tr("validation.nameRequired", lang: language)
                return
            }
            let playtimeTextTrimmed = playtimeText.trimmingCharacters(in: .whitespaces)
            if isCreating && status.isCompletedOrLongRunning && !playtimeIsNone && !playtimeTextTrimmed.isEmpty {
                guard NumericInput.parse(playtimeTextTrimmed) != nil else {
                    validationTarget = "validation.playtime"
                    validationError = L10n.tr("validation.playtimeInvalid", lang: language)
                    return
                }
            }

            if isCreating, collectorMode, createHolding,
                !NumericInput.isValidOptionalText(holdingPriceText) || !NumericInput.isValidOptionalText(holdingEstText)
            {
                validationTarget = NumericInput.isValidOptionalText(holdingPriceText) ? "validation.estimate" : "validation.price"
                validationError = L10n.tr("validation.numericInvalid", lang: language)
                return
            }
            if isCreating {
                // 已通关/长线游玩必须写评价标题；想玩等轻量状态不强制（也没有通关记录/评分）。
                if status == .completed || status == .longRunning {
                    let trimmedTitle = reviewTitle.trimmingCharacters(in: .whitespaces)
                    guard !trimmedTitle.isEmpty else {
                        validationTarget = "validation.review"
                    validationError = L10n.tr("validation.reviewTitleRequired", lang: language)
                        return
                    }
                    // 六维至少评一维（视觉小说等可只评剧情/音乐/美术，但不能全不评）。
                    if !(eGameplay || eDesign || eStory || eArt || eMusic || ePerformance) {
                        validationTarget = "validation.scores"
                    validationError = L10n.tr("validation.scoreRequired", lang: language)
                        return
                    }
                }
                let newGame = Game(
                    name: trimmedName,
                    nameZh: nameZhTrimmed.isEmpty ? nil : nameZhTrimmed,
                    nameJa: nameJaTrimmed.isEmpty ? nil : nameJaTrimmed,
                    aliases: aliases,
                    platform: platform,
                    releaseDate: hasReleaseDate ? releaseDate : nil,
                    developer: developer.trimmingCharacters(in: .whitespaces).isEmpty
                        ? nil : developer.trimmingCharacters(in: .whitespaces),
                    publisher: publisher.trimmingCharacters(in: .whitespaces).isEmpty
                        ? nil : publisher.trimmingCharacters(in: .whitespaces),
                    genre: genre.trimmingCharacters(in: .whitespaces).isEmpty ? nil : genre.trimmingCharacters(in: .whitespaces),
                    coverData: artworkData[.poster],
                    squareData: artworkGated[.square] == true ? artworkData[.square] : nil,
                    landscapeData: artworkGated[.landscape] == true ? artworkData[.landscape] : nil,
                    heroData: artworkGated[.hero] == true ? artworkData[.hero] : nil,
                    logoData: artworkGated[.logo] == true ? artworkData[.logo] : nil,
                    logoSize: logoSize,
                    logoVertical: logoVertical,
                    logoHorizontal: logoHorizontal,
                    // 与上方校验同口径：入库用 trim 后的标题（iOS 编辑 sheet / 写字台保存也是 trim 口径）。
                    reviewTitle: reviewTitle.trimmingCharacters(in: .whitespaces),
                    reviewBody: reviewBody,
                    status: status,
                    version: hasCustomVersion ? customVersion : nil
                )
                context.insert(newGame)
                newGame.groups = allGroups.filter { $0.isLive && groupIDs.contains($0.persistentModelID) }

                if status == .completed || status == .longRunning {
                    let completion = Completion(
                        platform: platform,
                        date: completionDateIsNone ? nil : completionDate,
                        degree: degree,
                        playtime: playtimeIsNone ? nil : parsedPlaytime,
                        notes: notes,
                        scoreGameplay: eGameplay ? sGameplay : nil,
                        scoreDesign: eDesign ? sDesign : nil,
                        scoreStory: eStory ? sStory : nil,
                        scoreArt: eArt ? sArt : nil,
                        scoreMusic: eMusic ? sMusic : nil,
                        scorePerformance: ePerformance ? sPerformance : nil
                    )
                    completion.game = newGame
                    context.insert(completion)
                }

                // 收藏家模式：仅当用户勾选「持有」才随新建游戏建一份实体持有（借的/订阅的不算持有）。
                if collectorMode && createHolding {
                    let version =
                        holdingVersion.trimmingCharacters(in: .whitespaces).isEmpty
                        ? L10n.tr("copy.versionAuto", [1], lang: language)
                        : holdingVersion.trimmingCharacters(in: .whitespaces)
                    let trimmedPrice = holdingPriceText.trimmingCharacters(in: .whitespaces)
                    let trimmedEst = holdingEstText.trimmingCharacters(in: .whitespaces)
                    let copy = PhysicalCopy(
                        version: version,
                        count: max(1, holdingCount),
                        media: holdingMedia,
                        regional: holdingRegional,
                        condition: holdingCondition,
                        acquisition: holdingAcquisition,
                        platform: holdingPlatform.trimmingCharacters(in: .whitespaces),
                        priceZh: holdingCurrency == .cny ? NumericInput.parse(trimmedPrice) : nil,
                        priceJa: holdingCurrency == .jpy ? NumericInput.parse(trimmedPrice) : nil,
                        priceEn: holdingCurrency == .usd ? NumericInput.parse(trimmedPrice) : nil,
                        estValueZh: holdingCurrency == .cny ? NumericInput.parse(trimmedEst) : nil,
                        estValueJa: holdingCurrency == .jpy ? NumericInput.parse(trimmedEst) : nil,
                        estValueEn: holdingCurrency == .usd ? NumericInput.parse(trimmedEst) : nil,
                        purchaseDate: holdingHasDate ? holdingDate : nil,
                        notes: holdingNotes.trimmingCharacters(in: .whitespaces)
                    )
                    copy.game = newGame
                    context.insert(copy)
                }
            } else {
                guard let game else { return }
                game.name = trimmedName
                game.nameZh = nameZhTrimmed.isEmpty ? nil : nameZhTrimmed
                game.nameJa = nameJaTrimmed.isEmpty ? nil : nameJaTrimmed
                game.statusValue = status
                game.version = hasCustomVersion ? customVersion : nil
                game.platform = platform
                game.aliases = aliases
                game.releaseDate = hasReleaseDate ? releaseDate : nil
                game.developer =
                    developer.trimmingCharacters(in: .whitespaces).isEmpty ? nil : developer.trimmingCharacters(in: .whitespaces)
                game.publisher =
                    publisher.trimmingCharacters(in: .whitespaces).isEmpty ? nil : publisher.trimmingCharacters(in: .whitespaces)
                game.genre = genre.trimmingCharacters(in: .whitespaces).isEmpty ? nil : genre.trimmingCharacters(in: .whitespaces)
                for kind in ArtworkKind.allCases {
                    let gated = kind.isToggleGated ? (artworkGated[kind] == true) : true
                    game.setArtwork(kind, gated ? artworkData[kind] : nil)
                }
                game.logoSizeValue = logoSize
                game.logoVerticalValue = logoVertical
                game.logoHorizontalValue = logoHorizontal
                game.reviewTitle = reviewTitle.trimmingCharacters(in: .whitespaces)
                game.reviewBody = reviewBody
                game.groups = allGroups.filter { $0.isLive && groupIDs.contains($0.persistentModelID) }
                game.updatedAt = .now
            }
            guard Persistence.commit(context) else { return }
            // 图片可能已变更（编辑写回 / 新建带图），解码缓存按模型 ID 做 key，需全量失效。
            ImageDecodeCache.bump()
            dismiss()

        } onCancelled: { isSaving = false }
    }
}

// MARK: - 图像录入行（封面 / 横向封面 / 背景图 / Logo 四类共用）

/// 图像录入行：左侧按类型比例的缩略预览（无图显示占位），右侧标题 + 收拢为单个原生 `Menu` 的选图/搜索/删除入口。
/// `aspect` = 宽高比（nil = Logo 等不定比例，contain 显示 + 衬底，避免透明 PNG 深色模式隐形）。
struct ArtworkRow: View {
    let titleKey: String
    let data: Data?
    let aspect: Double?
    var thumbWidth: CGFloat = 72
    /// 仅封面行用：自动匹配进行中在缩略图上盖 spinner（由 GameEditView 传入其 @State）。
    var isAutoMatching = false
    /// 从文件选择（macOS = NSOpenPanel，iOS = DocumentPicker）。
    let onPick: () -> Void
    /// 从照片图库选择（macOS = photoLibraryPicker，iOS = PhotosPicker）。
    var onPickFromLibrary: (() -> Void)? = nil
    /// 拍照（仅 iOS 具备相机硬件时显示）。
    var onTakePhoto: (() -> Void)? = nil
    let onSearch: () -> Void
    let onDelete: () -> Void

    /// 搜索菜单项带省略号文案（搜索封面… / 搜索方形封面… / 搜索横向封面… / 搜索背景图… / 搜索 Logo…）。
    private var searchCoverEllipsisKey: String {
        switch titleKey {
        case "game.square": return "cover.titleSquareEllipsis"
        case "game.landscape": return "cover.titleLandscapeEllipsis"
        case "game.hero": return "cover.titleHeroEllipsis"
        case "game.logo": return "cover.titleLogoEllipsis"
        default: return "cover.titleEllipsis"
        }
    }

    private var hasImage: Bool { data != nil }

    private var triggerTitle: String {
        L10n.tr(hasImage ? "settings.action.change" : "settings.action.choose", lang: language)
    }

    #if !os(macOS)
    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }
    #endif

    @Environment(\.appLanguageCode) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @ObservedObject private var artworkCredentials = ArtworkCredentials.shared
    private var steamGridDBKey: String { artworkCredentials.value }

    private var isWideArtwork: Bool {
        (aspect ?? 0) >= 1.8
    }

    private var stacksVertically: Bool {
        if dynamicTypeSize.isAccessibilitySize { return true }
        #if os(iOS)
        if horizontalSizeClass == .compact && isWideArtwork {
            return true
        }
        #endif
        return false
    }

    var body: some View {
        if stacksVertically {
            VStack(alignment: .leading, spacing: 10) {
                LText(titleKey)
                    .font(.callout.weight(.medium))
                thumbnail(fullWidth: isWideArtwork)
                actionButtons
            }
            .padding(.vertical, 2)
        } else {
            HStack(alignment: .top, spacing: 12) {
                thumbnail(fullWidth: false)
                VStack(alignment: .leading, spacing: 10) {
                    LText(titleKey)
                        .font(.callout.weight(.medium))
                    actionButtons
                }
            }
        }
    }

    private func thumbnail(fullWidth: Bool) -> some View {
        Group {
            if let data, let image = AppImage(data: data) {
                if let aspect {
                    // 预览**所见即库内所得**：判据与库里各处共用一处
                    // `AppImage.letterboxes(inBoxAspect:)` —— 比这个槽位宽的图（导入的横图）
                    // 完整显示、上下留空，与网格卡 / 详情页一致；比槽位窄的（竖版封面、
                    // 1:1 图标）照旧填满裁切。
                    Color.clear
                        .aspectRatio(aspect, contentMode: .fit)
                        .overlay {
                            Image(appImage: image)
                                .resizable()
                                .aspectRatio(contentMode: image.letterboxes(inBoxAspect: CGFloat(aspect)) ? .fit : .fill)
                        }
                        .clipped()
                } else {
                    // Logo 等透明 PNG：contain 显示 + 固定浅灰衬底（白 logo 在纯白衬底上会隐形，
                    // 浅灰在深浅色模式下都能衬托白/彩色 logo），描边标出边界。
                    // 宽高必须同时给定：只给高度时宽度无约束，宽幅 logo 会溢出被居中裁掉两侧。
                    Image(appImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                        .background(Rectangle().fill(Color(red: 0.88, green: 0.88, blue: 0.90)))
                        .overlay(Rectangle().strokeBorder(Color.semantic(.separator), lineWidth: 0.5))
                        .frame(width: thumbWidth, height: thumbWidth)
                }
            } else {
                ZStack {
                    Rectangle().fill(Color.semantic(.quaternarySystemFill))
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                }
                .aspectRatio(aspect ?? 1, contentMode: .fit)
            }
        }
        .frame(width: fullWidth ? nil : thumbWidth)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            if isAutoMatching {
                ZStack {
                    Color.black.opacity(0.35)
                    ProgressView()
                        .controlSize(.small)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                #if os(macOS)
                Button(action: onPick) {
                    Label(L10n.tr("settings.chooseFromFiles", lang: language), systemImage: "folder")
                }
                if let onPickFromLibrary {
                    Button(action: onPickFromLibrary) {
                        Label(L10n.tr("image.photoLibrary", lang: language), systemImage: "photo.on.rectangle")
                    }
                }
                Button(action: onSearch) {
                    Label(L10n.tr(searchCoverEllipsisKey, lang: language), systemImage: "magnifyingglass")
                }
                .disabled(steamGridDBKey.isEmpty)
                #else
                if let onPickFromLibrary {
                    Button(action: onPickFromLibrary) {
                        Label(L10n.tr("image.fromPhotos", lang: language), systemImage: "photo.on.rectangle")
                    }
                }
                Button(action: onPick) {
                    Label(L10n.tr("image.fromFiles", lang: language), systemImage: "folder")
                }
                if let onTakePhoto, cameraAvailable {
                    Button(action: onTakePhoto) {
                        Label(L10n.tr("image.takePhoto", lang: language), systemImage: "camera")
                    }
                }
                Button(action: onSearch) {
                    Label(L10n.tr(searchCoverEllipsisKey, lang: language), systemImage: "magnifyingglass")
                }
                .disabled(steamGridDBKey.isEmpty)
                #endif

                if hasImage {
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label(L10n.tr("common.delete", lang: language), systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: triggerTitle)
                    #if !os(macOS)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    #endif
                }
                #if !os(macOS)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                #endif
            }
            #if os(macOS)
            .menuStyle(.button)
            .appStandardButton()
            .controlSize(.regular)
            .fixedSize()
            .help(steamGridDBKey.isEmpty ? L10n.tr("settings.autoMatchCoverHint", lang: language) : triggerTitle)
            #else
            .menuStyle(.button)
            .fixedSize()
            #endif
            .accessibilityLabel("\(L10n.tr(titleKey, lang: language)), \(triggerTitle)")
        }
    }
}

#if !os(macOS)
/// 相机拍摄视图（UIImagePickerController 封装）：供 `GameEditView` 图槽菜单直接拉起相机。
private struct ArtworkCameraCaptureView: UIViewControllerRepresentable {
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

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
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
