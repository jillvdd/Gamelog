import SwiftUI

/// 要素池条目协议：供通用配置区渲染（Toggle + 上移/下移）。
private protocol ShareConfigItem: Hashable, CaseIterable, Identifiable, RawRepresentable where RawValue == String, ID == String {}

extension OverviewHeaderStat: ShareConfigItem {}
extension GameTileField: ShareConfigItem {}
extension GroupStatItem: ShareConfigItem {}

/// 单个要素池的配置区：已启用（按用户顺序）→ 未启用（canonical 序），行内 Toggle + 排序箭头。
private struct ConfigSectionView<T: ShareConfigItem>: View {
    @Environment(\.appLanguageCode) private var language
    var label: (T) -> String
    @Binding var items: [T]

    private var reorderSpacing: CGFloat {
        #if os(macOS)
        4
        #else
        0
        #endif
    }

    var body: some View {
        let display = items + T.allCases.filter { !items.contains($0) }
        let moveUpText = L10n.tr("share.moveUp", lang: language)
        let moveDownText = L10n.tr("share.moveDown", lang: language)
        ForEach(display, id: \.self) { item in
            let itemLabel = label(item)
            let index = items.firstIndex(of: item)
            HStack(spacing: 12) {
                Toggle(itemLabel, isOn: Binding(
                    get: { items.contains(item) },
                    set: { on in
                        if on {
                            items.append(item)
                        } else {
                            items.removeAll { $0 == item }
                        }
                    }
                ))
                .toggleStyle(.switch)
                Spacer()
                HStack(spacing: reorderSpacing) {
                    if let index, items.count > 1 {
                        Button {
                            move(index, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                                #if !os(macOS)
                                .frame(minWidth: 44, minHeight: 44)
                                #else
                                .frame(width: 24, height: 24)
                                #endif
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .accessibilityLabel("\(itemLabel), \(moveUpText)")
                        .help(moveUpText)

                        Button {
                            move(index, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                #if !os(macOS)
                                .frame(minWidth: 44, minHeight: 44)
                                #else
                                .frame(width: 24, height: 24)
                                #endif
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == items.count - 1)
                        .accessibilityLabel("\(itemLabel), \(moveDownText)")
                        .help(moveDownText)
                    } else {
                        // 静态占位：与启用行等宽，开关启停时位置不跳动且不产生无障碍幽灵按钮。
                        #if !os(macOS)
                        Color.clear
                            .frame(width: 44, height: 44)
                            .accessibilityHidden(true)
                        Color.clear
                            .frame(width: 44, height: 44)
                            .accessibilityHidden(true)
                        #else
                        Color.clear
                            .frame(width: 24, height: 24)
                            .accessibilityHidden(true)
                        Color.clear
                            .frame(width: 24, height: 24)
                            .accessibilityHidden(true)
                        #endif
                    }
                }
            }
        }
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }
}

struct ShareStyleConfigurator: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageCode) private var language
    /// 保存后回调（面板借此触发重渲染）。
    let onSave: () -> Void
    @State private var overviewStats: [OverviewHeaderStat]
    @State private var tileFields: [GameTileField]
    @State private var groupStats: [GroupStatItem]
    @State private var watermarkStyle: ShareWatermarkStyle
    @State private var watermarkText: String
    @AppStorage(UserCustomization.usernameKey) private var username = ""

    /// 输入框 prompt：与 `BrandWatermark` 默认拼接逻辑同源的预览文案。
    private var defaultWatermarkText: String {
        let name = username.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return L10n.tr("app.menu", lang: language) }
        return L10n.tr("share.brandUser", [name], lang: language)
    }

    init(onSave: @escaping () -> Void) {
        self.onSave = onSave
        _overviewStats = State(initialValue: ShareOverviewStatsConfig.load())
        _tileFields = State(initialValue: ShareTileFieldsConfig.load())
        _groupStats = State(initialValue: ShareGroupStatsConfig.load())
        _watermarkStyle = State(initialValue: ShareWatermarkStyle.current)
        _watermarkText = State(initialValue: UserDefaults.standard.string(forKey: UserCustomization.shareWatermarkTextKey) ?? "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section(L10n.tr("share.section.header", lang: language)) {
                    ConfigSectionView(label: { Self.headerLabel($0, language: language) }, items: $overviewStats)
                }
                Section(L10n.tr("share.section.tiles", lang: language)) {
                    ConfigSectionView(label: { Self.tileLabel($0, language: language) }, items: $tileFields)
                }
                Section(L10n.tr("share.section.group", lang: language)) {
                    ConfigSectionView(label: { Self.groupLabel($0, language: language) }, items: $groupStats)
                }
                Section(L10n.tr("share.section.watermark", lang: language)) {
                    TextField(text: $watermarkText, prompt: Text(verbatim: defaultWatermarkText)) {
                        Text(verbatim: L10n.tr("share.watermark.text", lang: language))
                    }
                    .onChange(of: watermarkText) { _, new in
                        watermarkText = UserCustomization.truncateShareTitle(new)
                    }
                    Picker(L10n.tr("share.section.watermark", lang: language), selection: $watermarkStyle) {
                        ForEach(ShareWatermarkStyle.allCases) { style in
                            Text(verbatim: Self.watermarkLabel(style, language: language)).tag(style)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle(L10n.tr("share.styleSettingsTitle", lang: language))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.done", lang: language)) {
                        ShareOverviewStatsConfig.save(overviewStats)
                        ShareTileFieldsConfig.save(tileFields)
                        ShareGroupStatsConfig.save(groupStats)
                        ShareWatermarkStyle.save(watermarkStyle)
                        UserDefaults.standard.set(
                            watermarkText.trimmingCharacters(in: .whitespaces),
                            forKey: UserCustomization.shareWatermarkTextKey
                        )
                        onSave()
                        dismiss()
                    }
                    #if os(macOS)
                    .appPrimaryButton()
                    #endif
                    .keyboardShortcut(.defaultAction)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        // 固定尺寸仅 macOS;iPhone 屏宽 393pt,460pt frame 会把标题/取消/完成裁出屏外。
        #if os(macOS)
        .frame(width: 460, height: 620)
        #endif
    }

    private static func headerLabel(_ item: OverviewHeaderStat, language: String) -> String {
        switch item {
        case .gameCount: return L10n.tr("share.header.gameCount", lang: language)
        case .averageScore: return L10n.tr("group.avgScore", lang: language)
        case .completionCount: return L10n.tr("stats.totalGames", lang: language)
        case .collectionValue: return L10n.tr("share.stat.collectionValue", lang: language)
        }
    }

    private static func tileLabel(_ item: GameTileField, language: String) -> String {
        switch item {
        case .platform: return L10n.tr("completion.platform", lang: language)
        case .score: return L10n.tr("share.field.score", lang: language)
        case .date: return L10n.tr("share.field.date", lang: language)
        case .releaseYear: return L10n.tr("share.field.releaseYear", lang: language)
        case .status: return L10n.tr("share.field.status", lang: language)
        }
    }

    private static func groupLabel(_ item: GroupStatItem, language: String) -> String {
        switch item {
        case .averageScore: return L10n.tr("group.avgScore", lang: language)
        case .gameCount: return L10n.tr("group.gameCount", lang: language)
        case .completionCount: return L10n.tr("group.completionCount", lang: language)
        case .topGame: return L10n.tr("share.stat.topGame", lang: language)
        case .collectionValue: return L10n.tr("share.stat.collectionValue", lang: language)
        }
    }

    private static func watermarkLabel(_ style: ShareWatermarkStyle, language: String) -> String {
        switch style {
        case .full: return L10n.tr("share.watermark.full", lang: language)
        case .textOnly: return L10n.tr("share.watermark.textOnly", lang: language)
        case .avatarOnly: return L10n.tr("share.watermark.avatarOnly", lang: language)
        case .hidden: return L10n.tr("share.watermark.hidden", lang: language)
        }
    }
}
