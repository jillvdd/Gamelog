import SwiftUI
import SwiftData

/// 把两个游戏条目合并成一个：`source` 整个并进 `target`，然后删掉 `source`。
///
/// 出现的场景几乎全是导入带来的：用户库里早有「艾尔登法环」，同步 PSN 时又自动建了一个
/// 「ELDEN RING」——两条各有一半信息，用户想要的是「合成一条」。
///
/// Review choices stay in the sheet until the user confirms the merge.
struct GameMergeSheet: View {
    @State private var isSaving = false

    /// 要并入的条目的 ID，**不是引用**。
    ///
    /// 项目硬规矩（HANDOVER §「@State 永不持有 @Model」）：这张 sheet 可能开在
    /// 「清空该账号导入数据」正删游戏的同一刻，而 SwiftUI 会让它拿旧引用再渲染一帧 ——
    /// 读一个已销毁模型的 `displayName` 直接 SwiftData fatal。存 ID、每帧从 `@Query`
    /// 反查（照 `HomeCarousel.spotlightID` 的范式），查不到就当它不存在。
    let sourceID: PersistentIdentifier

    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Game.createdAt) private var games: [Game]

    @State private var search = ""
    /// 保留哪一个（同样只存 ID，理由见上）。nil = 用户还没选。
    @State private var targetID: PersistentIdentifier?
    @State private var reviewDraft: ReviewMergeDraft?
    @State private var isMerging = false
    @State private var showingConfirm = false

    var body: some View {
        Group {
            if let source = resolvedSource {
                if isMerging {
                    Color.clear
                } else {
                    content(source)
                }
            } else {
                // source 已经没了（清空导入数据 / 整库替换）：这张 sheet 没有意义了。
                // 不能在 body 里直接 dismiss（改状态会重入），交给 onAppear。
                Color.clear
                    .onAppear { dismiss() }
            }
        }
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    // MARK: - 解析

    /// 只认还活着的条目：`@Query` 在批量删除后可能仍含已销毁模型，
    /// 读它们的属性就是那条 fatal（见 `Game.isLive`）。
    private var liveGames: [Game] { games.filter(\.isLive) }

    private var resolvedSource: Game? {
        liveGames.first { $0.persistentModelID == sourceID }
    }

    private var target: Game? {
        guard let targetID else { return nil }
        return liveGames.first { $0.persistentModelID == targetID }
    }

    private func content(_ source: Game) -> some View {
        baseForm(source)
            // 二次确认：`GameMerger.merge` 结尾是 `context.delete(source)`，是本功能唯一的
            // 不可逆删除 —— 与「删除游戏」「清空账号数据」同一档，不能比它们少一道确认。
            .platformConfirmDialog(
                L10n.tr("account.merge.title", lang: language),
                isPresented: $showingConfirm,
                message: L10n.tr("account.merge.confirmHint", lang: language),
                cancelTitle: L10n.tr("common.cancel", lang: language),
                actions: [
                    ConfirmAction(
                        title: L10n.tr("account.merge.confirm", lang: language),
                        isDestructive: true
                    ) { merge() }
                ]
            )
    }

    /// macOS 上 sheet 自带窗口工具栏，再包 `NavigationStack` 会多出一条空导航栏
    ///（与 `GameEditView` / `BannerSearchSheet` / 库页各 sheet 同一口径）。
    /// 单独一个 `@ViewBuilder` 而不是把 `#if` 写在 `content` 里：`#if` 块后面接不了
    /// 尾随修饰符（`.platformConfirmDialog` 会挂不上去）。
    @ViewBuilder
    private func baseForm(_ source: Game) -> some View {
        #if os(macOS)
        // 表单型 sheet 用 min 尺寸：窗口可拉大看长列表，而固定 width/height 会把它锁死。
        form(source)
            .frame(minWidth: 520, minHeight: 600)
        #else
        NavigationStack { form(source) }
        #endif
    }

    private func form(_ source: Game) -> some View {
        Form {
            Section {
                LabeledContent(L10n.tr("account.merge.source", lang: language)) {
                    Text(verbatim: source.displayName(for: language))
                }
                if let target {
                    LabeledContent(L10n.tr("account.merge.target", lang: language)) {
                        Text(verbatim: target.displayName(for: language))
                    }
                    Button(L10n.tr("mergeReview.changeTarget", lang: language)) {
                        targetID = nil
                        reviewDraft = nil
                    }
                }
            } footer: {
                LText("mergeReview.explain")
            }

            if let target, let draft = Binding($reviewDraft) {
                ReviewConflictEditor(draft: draft,
                                     existingLabel: L10n.tr("account.merge.target", lang: language) + " · " + target.displayName(for: language),
                                     incomingLabel: L10n.tr("account.merge.source", lang: language) + " · " + source.displayName(for: language))
            }

            if target == nil {
                Section(L10n.tr("account.merge.choose", lang: language)) {
                    #if os(macOS)
                    BorderedTextField(text: $search,
                                      placeholder: L10n.tr("account.merge.search", lang: language))
                        .autocorrectionDisabled()
                    #else
                    TextField(L10n.tr("account.merge.search", lang: language), text: $search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    #endif
                    if candidates(source).isEmpty {
                        LText("account.link.noMatch")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(candidates(source).prefix(50)) { game in
                            Button {
                                targetID = game.persistentModelID
                                reviewDraft = ReviewMergeDraft(source: source, target: game)
                            } label: {
                                GameChoiceRow(game: game, trailing: counts(of: game))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            #if os(macOS)
                            .buttonStyle(PressFeedbackButtonStyle(allowsScaling: false))
                            #endif
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive) { showingConfirm = true } label: {
                    Text(verbatim: L10n.tr("account.merge.confirm", lang: language))
                }
                #if os(macOS)
                .appStandardButton()
                #endif
                .disabled(target == nil || reviewDraft?.isResolved != true)
            } footer: {
                LText("account.merge.confirmHint")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L10n.tr("account.merge.title", lang: language))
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
                Button(L10n.tr("account.merge.confirm", lang: language), role: .destructive) {
                    showingConfirm = true
                }
                .disabled(target == nil || reviewDraft?.isResolved != true || isSaving)
            }
        }
    }

    /// 候选行右侧的补充信息：这条游戏各有多少数据会跟着合并走。
    private func counts(of game: Game) -> String {
        L10n.tr("account.merge.counts",
                [game.completions.count, game.externalRecords.count],
                lang: language)
    }

    /// 候选 = 除自己以外的全部游戏，按搜索词过滤。
    /// 匹配口径走 `GameLinker.matches`（与关联面板、账号记录列表**共用一处**）。
    private func candidates(_ source: Game) -> [Game] {
        let others = liveGames.filter { $0.persistentModelID != source.persistentModelID }
        return others.filter { GameLinker.matches(query: search, names: $0.allNames) }
    }

    /// 合并。`merge` 会**删掉 source**，所以先把本页切到不碰它的空态，避免 SwiftUI
    /// 在同一个更新周期里再去读一个已删除对象。
    private func merge() {
        guard !isSaving, let targetID, let reviewDraft, reviewDraft.isResolved else { return }
        isSaving = true
        Persistence.perform {
            defer { isSaving = false }
            let transaction = ModelContext(context.container)
            transaction.autosaveEnabled = false
            do {
                let games = try transaction.fetch(FetchDescriptor<Game>())
                guard let source = games.first(where: { $0.persistentModelID == sourceID }),
                      let target = games.first(where: { $0.persistentModelID == targetID }) else {
                    dismiss()
                    return
                }
                guard reviewDraft.matches(source: source, target: target) else {
                    self.reviewDraft = ReviewMergeDraft(source: source, target: target)
                    AppErrors.shared.report(GameMerger.ReviewError.changed, key: "mergeReview.changed")
                    return
                }
                isMerging = true
                try GameMerger.merge(source, into: target, in: transaction, reviews: reviewDraft)
                guard Persistence.commit(transaction) else { isMerging = false; return }
            } catch {
                transaction.rollback()
                isMerging = false
                AppErrors.shared.report(error)
                return
            }
            ImageDecodeCache.bump()
            NotificationCenter.default.post(name: UserCustomization.libraryReplacedNotification,
                                            object: nil)
            dismiss()

        } onCancelled: {
            isSaving = false
            isMerging = false
        }
    }
}

/// Embed inside a Form. Callers own the draft and decide when to commit its results.
struct ReviewConflictEditor: View {
    @Binding var draft: ReviewMergeDraft
    let existingLabel: String
    let incomingLabel: String
    @Environment(\.appLanguageCode) private var language

    var body: some View {
        field($draft.short, title: "mergeReview.short")
        field($draft.long, title: "mergeReview.long")
    }

    @ViewBuilder
    private func field(_ binding: Binding<ReviewMergeDraft.Field>, title: String) -> some View {
        let value = binding.wrappedValue
        if value.hasConflict {
            ReviewTextConflictEditor(field: binding, title: L10n.tr(title, lang: language),
                                     existingLabel: existingLabel, incomingLabel: incomingLabel)
        } else if let result = value.result, !result.isEmpty {
            DisclosureGroup(L10n.tr(title, lang: language)) {
                Text(verbatim: result).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

}

/// Single-field editor for a transfer plan that has already identified a conflict.
/// Bind a Field initialized with both originals, then read its choice and chosenText.
struct ReviewTextConflictEditor: View {
    @Binding var field: ReviewMergeDraft.Field
    let title: String
    let existingLabel: String
    let incomingLabel: String
    @Environment(\.appLanguageCode) private var language

    var body: some View {
        Section(title) {
            original(field.existing, label: existingLabel)
            original(field.incoming, label: incomingLabel)
            Picker(L10n.tr("mergeReview.choice", lang: language), selection: $field.choice) {
                LText("mergeReview.undecided").tag(ReviewMergeDraft.Choice.undecided)
                Text(verbatim: existingLabel).tag(ReviewMergeDraft.Choice.existing)
                Text(verbatim: incomingLabel).tag(ReviewMergeDraft.Choice.incoming)
                LText("mergeReview.both").tag(ReviewMergeDraft.Choice.both)
                LText("mergeReview.edit").tag(ReviewMergeDraft.Choice.edit)
            }
            .pickerStyle(.menu)
            if field.choice == .edit {
                BorderedTextEditor(text: $field.edited, minHeight: 96)
                    .accessibilityLabel(title)
            }
        }
    }

    private func original(_ text: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: text)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
