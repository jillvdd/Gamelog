import SwiftUI
import SwiftData

/// 分组右键「选择游戏…」的 Popover：从整库挑游戏加入分组。
/// 网格封面 + 标题，组内游戏封面右上角 ✓；支持搜索（英/中/日名+别名）与平台筛选（整库口径）；
/// 点封面/标题即切换加入/移出并即时保存。筛选不持久化，重开面板重置。
struct GroupGamePickerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss
    let group: GameGroup

    @Query(sort: \Game.createdAt) private var games: [Game]
    @State private var searchText = ""
    /// 平台筛选，nil = 全部平台。
    @State private var platformFilter: String?

    /// 整库出现过的平台：唯一归属 LibraryStats。
    ///
    /// 先滤掉已销毁的游戏：本页每个格子都读 `game.coverImage`（外置存储，必 fault 回
    /// store），而整库替换 / 「清空该账号导入数据」之后 `@Query` 会滞后一帧 ——
    /// 那就是 `Fatal error: This backing data was detached`（判据见 `Game.isLive`）。
    private var platforms: [String] { LibraryStats.platformsInUse(games.filter(\.isLive)) }

    private var visibleGames: [Game] {
        // 过滤+排序统一走 LibraryQuery（按名排序 + 稳定平级裁决——修复并列游戏重渲染换位）。
        let result = LibraryQuery.filter(
            games: games.filter(\.isLive), group: nil, platform: platformFilter, status: nil, search: searchText
        )
        return LibraryQuery.sorted(result, by: .name, language: language)
    }

    private func isInGroup(_ game: Game) -> Bool {
        guard group.isLive else { return false }
        return group.games.contains { $0.persistentModelID == game.persistentModelID }
    }

    private func toggle(_ game: Game) {
        Persistence.perform {
            // 纵深守卫：分组可能已被整库替换删掉，`group.games` 读一下就是 SwiftData fatal
            //（本页是 popover，不会随根视图的状态重置一起关掉）。
            guard group.isLive, game.isLive else { return }
            if let idx = group.games.firstIndex(where: { $0.persistentModelID == game.persistentModelID }) {
                group.games.remove(at: idx)
            } else {
                group.games.append(game)
            }
            game.updatedAt = .now
            guard Persistence.commit(context) else { return }

        }
    }

    private var liveMemberCount: Int {
        guard group.isLive else { return 0 }
        return group.games.filter(\.isLive).count
    }

    var body: some View {
        Group {
            if group.isLive {
                content
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
    }

    private var content: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: group.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: L10n.tr("group.memberCount", [liveMemberCount], lang: language))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                BorderedTextField(text: $searchText, placeholder: L10n.tr("group.pickSearch", lang: language))
                if !platforms.isEmpty {
                    platformMenu
                }
            }

            if visibleGames.isEmpty {
                Spacer()
                LText("library.noResult")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 150), spacing: 10, alignment: .top)], spacing: 12) {
                        ForEach(visibleGames) { game in
                            cell(for: game)
                        }
                    }
                    .padding(2)
                }
                .frame(maxHeight: 460)
            }
        }
        .padding(16)
        .frame(width: 460)
        #else
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    Text(verbatim: L10n.tr("group.memberCount", [liveMemberCount], lang: language))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    if let platformFilter {
                        let platformName = Presets.display(platformFilter, category: .platform, language: language)
                        Button {
                            self.platformFilter = nil
                        } label: {
                            HStack(spacing: 6) {
                                PlatformIcon(platform: platformFilter, size: 14)
                                Text(verbatim: platformName)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.semantic(.quaternarySystemFill)))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.96))
                        .accessibilityLabel("\(L10n.tr("library.clearFilter", lang: language)): \(platformName)")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, platformFilter == nil ? 10 : 2)

                if visibleGames.isEmpty {
                    ContentUnavailableView(
                        L10n.tr("library.noResult", lang: language),
                        systemImage: "magnifyingglass"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 10, alignment: .top)],
                            spacing: 12
                        ) {
                            ForEach(visibleGames) { game in
                                cell(for: game)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                    }
                }
            }
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.tr("group.pickSearch", lang: language)
            )
            .toolbar {
                if !platforms.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        platformMenu
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("common.done", lang: language)) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        #endif
    }

    @ViewBuilder
    private func cell(for game: Game) -> some View {
        let selected = isInGroup(game)
        // 按钮化：按压反馈（原 onTapGesture 无视觉响应）。
        Button {
            toggle(game)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    cover(for: game, isSelected: selected)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Color.accentColor, in: Circle())
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .padding(5)
                            .accessibilityHidden(true)
                    }
                }
                Text(verbatim: game.displayName(for: language))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle(pressedScale: 0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 选择器格子的比例（3:4）。画图的判据与 `aspectRatio` **共用这一个数**，
    /// 见 `GameRowView.thumbSize` 那条说明。
    private static let coverAspect: CGFloat = 3.0 / 4.0

    @ViewBuilder
    private func cover(for game: Game, isSelected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let image = game.coverImage {
                Image(appImage: image)
                    .resizable()
                    // 比 3:4 这个框宽的图（1:1 图标、导入的横图）完整显示、上下留空；
                    // 竖版封面比它窄 → 照旧填满裁切。外层锚点不变，选择器网格不会错位。
                    // 见 `AppImage.letterboxes(inBoxAspect:)`（判据只有那一处）。
                    .aspectRatio(contentMode: image.letterboxes(inBoxAspect: Self.coverAspect) ? .fit : .fill)
            } else {
                ZStack {
                    Rectangle().fill(Color.semantic(.quaternarySystemFill))
                    Image(systemName: "gamecontroller")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .aspectRatio(Self.coverAspect, contentMode: .fit)
        .clipShape(shape)
        .overlay {
            if isSelected {
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
    }

    private var platformMenu: some View {
        Menu {
            Toggle(isOn: Binding(
                get: { platformFilter == nil },
                set: { if $0 { platformFilter = nil } }
            )) {
                Text(verbatim: L10n.tr("library.allPlatforms", lang: language))
            }
            ForEach(platforms, id: \.self) { p in
                Toggle(isOn: Binding(
                    get: { platformFilter == p },
                    set: { platformFilter = $0 ? p : nil }
                )) {
                    Label {
                        Text(verbatim: Presets.display(p, category: .platform, language: language))
                    } icon: {
                        PlatformIcon(platform: p, size: 16)
                    }
                }
            }
        } label: {
            #if os(macOS)
            HStack(spacing: 4) {
                if let platformFilter {
                    PlatformIcon(platform: platformFilter, size: 14)
                } else {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                Text(verbatim: platformMenuLabel)
                    .lineLimit(1)
            }
            #else
            Label(platformMenuLabel, systemImage: "line.3.horizontal.decrease")
                .foregroundStyle(platformFilter == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
            #endif
        }
        #if os(macOS)
        .frame(maxWidth: 180)
        #else
        .tint(platformFilter == nil ? nil : Color.accentColor)
        #endif
        .accessibilityLabel(L10n.tr("library.filterPlatform", lang: language))
        .accessibilityValue(platformMenuLabel)
        .help(L10n.tr("library.filterPlatform", lang: language))
    }

    private var platformMenuLabel: String {
        if let platformFilter {
            return Presets.display(platformFilter, category: .platform, language: language)
        }
        return L10n.tr("library.allPlatforms", lang: language)
    }
}
