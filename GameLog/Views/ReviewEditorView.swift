import SwiftUI
import SwiftData

#if os(macOS)
import AppKit

/// 共享的评价编辑会话：详情页把当前编辑目标写入 `gameID`，独立窗口据此加载。
/// 分组编辑写入 `groupID`（单字段 review，无题眼）。独立窗口是单例场景，
/// 切换编辑目标时靠 `.id(targetID)` 重建内部视图。game / group 互斥，仅一个有效。
@MainActor
final class ReviewEditorSession: ObservableObject {
    static let shared = ReviewEditorSession()
    @Published var gameID: PersistentIdentifier?
    @Published var groupID: PersistentIdentifier?
    /// 当前编辑目标的 ID（游戏优先），供 `.id()` 重建内部状态。
    var targetID: PersistentIdentifier? { gameID ?? groupID }
    private init() {}
}

/// macOS 独立评价编辑窗口（写字台）：居中 680pt 写作专栏 + 原生统一工具栏（所见即所得）。
/// 顶栏保留段落样式、加粗/斜体/列表及「取消 / 保存」——「保存」才把富文本转回 Markdown 写回并关闭；
/// 取消 / 直接关窗不写回。写作时看到的是富文本（加粗/标题/列表就在原地显示），
/// 详情页展示时 `MarkdownReviewView` 再把同一份 Markdown 渲染成文章（编辑 / 展示分离）。
struct ReviewEditorView: View {
    private enum ParagraphStyle: Hashable {
        case body, heading1, heading2
    }

    @State private var isSaving = false

    @Environment(\.modelContext) private var context
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.appLanguageCode) private var language
    @Environment(\.libraryReplacing) private var libraryReplacing
    @ObservedObject private var session = ReviewEditorSession.shared
    @StateObject private var controller = ReviewRichTextController()

    @State private var game: Game?
    @State private var group: GameGroup?
    @State private var reviewTitle = ""
    @State private var initialReviewTitle = ""
    @State private var initialReviewBody = ""
    @State private var didSnapshotLoadedBody = false
    @State private var showingDiscardConfirm = false
    @State private var didFocusInitialTarget = false
    @FocusState private var isTaglineFocused: Bool

    private static let maxReadingWidth: CGFloat = 680

    private var hasLiveTarget: Bool {
        !libraryReplacing && ((game?.isLive == true) || (group?.isLive == true))
    }

    private var canFormatBody: Bool {
        hasLiveTarget && !isTaglineFocused
    }

    private var hasUnsavedChanges: Bool {
        guard hasLiveTarget else { return false }
        let currentTitle = game != nil ? Self.normalizedTitle(reviewTitle) : ""
        return currentTitle != initialReviewTitle || controller.markdown != initialReviewBody
    }

    private static func normalizedTitle(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedTitle: String {
        if let game, game.isLive {
            return game.displayName(for: language)
        }
        if let group, group.isLive {
            return group.name
        }
        return L10n.tr("review.editor", lang: language)
    }

    private var resolvedSubtitle: String {
        hasLiveTarget ? L10n.tr("review.editor", lang: language) : ""
    }

    private var paragraphStyleBinding: Binding<ParagraphStyle?> {
        Binding(
            get: {
                switch controller.activeKind {
                case .heading1: .heading1
                case .heading2, .heading3: .heading2
                case .body: .body
                case .list: nil
                }
            },
            set: { newValue in
                guard let newValue else { return }
                switch newValue {
                case .body: controller.setBody()
                case .heading1: controller.setHeading1()
                case .heading2: controller.setHeading2()
                }
            }
        )
    }

    var body: some View {
        applyReviewToolbar(to: editorRoot)
            .alert(
                L10n.tr("review.discardTitle", lang: language),
                isPresented: $showingDiscardConfirm
            ) {
                Button(L10n.tr("review.discardAction", lang: language), role: .destructive) {
                    dismissWindow()
                }
                Button(L10n.tr("common.cancel", lang: language), role: .cancel) {}
            } message: {
                Text(verbatim: L10n.tr("review.discardMessage", lang: language))
            }
            .task(id: session.targetID) { load() }
            .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
                guard libraryReplacing || game?.isLive == false || group?.isLive == false else { return }
                game = nil
                group = nil
                reviewTitle = ""
                initialReviewTitle = ""
                initialReviewBody = ""
                didSnapshotLoadedBody = false
                showingDiscardConfirm = false
                session.gameID = nil
                session.groupID = nil
                dismissWindow()
            }
            .disabled(isSaving)
            .interactiveDismissDisabled(isSaving)
    }

    private var editorRoot: some View {
        Group {
            if libraryReplacing {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let game, game.isLive {
                editorContent(showsTagline: true)
            } else if let group, group.isLive {
                editorContent(showsTagline: false)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .id(session.targetID) // 切换编辑目标时重建编辑器实例
        .frame(minWidth: 660, minHeight: 440)
        .background(Color.semantic(.textBackground))
        .navigationTitle(resolvedTitle)
        .navigationSubtitle(resolvedSubtitle)
    }

    @ViewBuilder
    private func applyReviewToolbar<Content: View>(to content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.toolbar {
                paragraphStyleToolbarItem
                ToolbarSpacer(.fixed, placement: .principal)
                inlineFormatToolbarGroup
                cancelToolbarItem
                saveToolbarItem
            }
        } else {
            content.toolbar {
                paragraphStyleToolbarItem
                inlineFormatToolbarGroup
                cancelToolbarItem
                saveToolbarItem
            }
        }
    }

    @ToolbarContentBuilder
    private var paragraphStyleToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(L10n.tr("review.paragraphStyle", lang: language), selection: paragraphStyleBinding) {
                Text(verbatim: L10n.tr("review.main", lang: language)).tag(ParagraphStyle?.some(.body))
                Text(verbatim: L10n.tr("review.title", lang: language)).tag(ParagraphStyle?.some(.heading1))
                Text(verbatim: L10n.tr("review.subtitle", lang: language)).tag(ParagraphStyle?.some(.heading2))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(L10n.tr("review.paragraphStyle", lang: language))
            .accessibilityLabel(L10n.tr("review.paragraphStyle", lang: language))
            .disabled(!canFormatBody)
        }
    }

    @ToolbarContentBuilder
    private var inlineFormatToolbarGroup: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            formatToggleButton(
                systemImage: "bold",
                label: L10n.tr("review.bold", lang: language),
                isActive: controller.isBold
            ) {
                controller.toggleBold()
            }
            .keyboardShortcut("b", modifiers: .command)

            formatToggleButton(
                systemImage: "italic",
                label: L10n.tr("review.italic", lang: language),
                isActive: controller.isItalic
            ) {
                controller.toggleItalic()
            }
            .keyboardShortcut("i", modifiers: .command)

            formatToggleButton(
                systemImage: "list.bullet",
                label: L10n.tr("review.list", lang: language),
                isActive: controller.activeKind == .list
            ) {
                controller.toggleList()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        }
    }

    @ToolbarContentBuilder
    private var cancelToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.tr("common.cancel", lang: language)) {
                handleCancel()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(isSaving)
        }
    }

    @ToolbarContentBuilder
    private var saveToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button(L10n.tr("review.save", lang: language)) {
                saveCurrent()
            }
            .keyboardShortcut("s", modifiers: .command)
            .appPrimaryButton()
            .disabled(isSaving || !hasLiveTarget)
        }
    }

    private func handleCancel() {
        if hasUnsavedChanges {
            showingDiscardConfirm = true
        } else {
            dismissWindow()
        }
    }

    private func load() {
        didFocusInitialTarget = false
        showingDiscardConfirm = false
        // Use FetchDescriptor lookup rather than context.model(for:) so deleted targets never fault.
        if let gid = session.groupID,
           let resolved = ((try? context.fetch(FetchDescriptor<GameGroup>())) ?? [])
                .first(where: { $0.persistentModelID == gid && $0.isLive }) {
            group = resolved
            game = nil
            reviewTitle = ""
            initialReviewTitle = ""
            controller.load(markdown: resolved.review)
            initialReviewBody = controller.markdown
            didSnapshotLoadedBody = controller.textView != nil
            focusBodyEditor()
            return
        }
        guard let id = session.gameID,
              let resolved = ((try? context.fetch(FetchDescriptor<Game>())) ?? [])
                .first(where: { $0.persistentModelID == id && $0.isLive }) else {
            game = nil
            group = nil
            reviewTitle = ""
            initialReviewTitle = ""
            initialReviewBody = ""
            didSnapshotLoadedBody = false
            controller.load(markdown: "")
            return
        }
        game = resolved
        group = nil
        reviewTitle = resolved.reviewTitle
        initialReviewTitle = Self.normalizedTitle(resolved.reviewTitle)
        controller.load(markdown: resolved.reviewBody)
        initialReviewBody = controller.markdown
        didSnapshotLoadedBody = controller.textView != nil
        focusBodyEditor()
    }

    /// Put initial focus directly in the body editor so macOS never auto-selects/highlights
    /// the tagline TextField when the review window opens or switches target.
    private func focusBodyEditor() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { applyBodyFocus() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated { applyBodyFocus() }
        }
    }

    @MainActor
    private func applyBodyFocus() {
        isTaglineFocused = false
        guard let tv = controller.textView, let window = tv.window else { return }
        window.initialFirstResponder = tv
        Self.clearSelectionInOtherTextViews(in: window.contentView, excluding: tv)
        if window.firstResponder !== tv {
            window.makeFirstResponder(tv)
        }
        if tv.selectedRange().length > 0 {
            tv.setSelectedRange(NSRange(location: tv.selectedRange().location, length: 0))
        }
        if window.isKeyWindow {
            didFocusInitialTarget = true
        }
    }

    @MainActor
    private static func clearSelectionInOtherTextViews(in view: NSView?, excluding bodyTextView: NSTextView) {
        guard let view else { return }
        if let textView = view as? NSTextView, textView !== bodyTextView, textView.selectedRange().length > 0 {
            textView.setSelectedRange(NSRange(location: textView.string.count, length: 0))
        }
        for subview in view.subviews {
            clearSelectionInOtherTextViews(in: subview, excluding: bodyTextView)
        }
    }

    @ViewBuilder
    private func editorContent(showsTagline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTagline {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(
                        L10n.tr("game.reviewTitleShortPlaceholder", lang: language),
                        text: $reviewTitle,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1...3)
                    .focused($isTaglineFocused)
                    .accessibilityLabel(L10n.tr("game.reviewTitle", lang: language))
                    .onSubmit {
                        isTaglineFocused = false
                        controller.textView?.window?.makeFirstResponder(controller.textView)
                    }
                    Divider()
                }
                .padding(.horizontal, 32)
                .padding(.top, 20)
                .frame(maxWidth: Self.maxReadingWidth + 64, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }

            ReviewRichEditorRepresentable(maxContentWidth: Self.maxReadingWidth) { textView in
                controller.register(textView)
                DispatchQueue.main.async {
                    if !didSnapshotLoadedBody {
                        initialReviewBody = controller.markdown
                        didSnapshotLoadedBody = true
                    }
                }
                focusBodyEditor()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            focusBodyEditor()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard !didFocusInitialTarget,
                  let window = notification.object as? NSWindow,
                  let tv = controller.textView,
                  tv.window === window else { return }
            didFocusInitialTarget = true
            focusBodyEditor()
        }
    }

    private func formatToggleButton(systemImage: String, label: String, isActive: Bool,
                                    action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(
            get: { isActive },
            set: { _ in action() }
        )) {
            Label(label, systemImage: systemImage)
        }
        .toggleStyle(.button)
        .help(label)
        .accessibilityLabel(label)
        .disabled(!canFormatBody)
    }

    /// 保存当前编辑目标：游戏写回 reviewTitle/reviewBody，分组写回单字段 review。
    /// 编辑期间目标被删除（主窗口级联删除）则放弃写回，只关窗。
    private func saveCurrent() {
        guard !isSaving else { return }
        isSaving = true
        let editedGame = game
        let editedGroup = group
        let title = Self.normalizedTitle(reviewTitle)
        let body = controller.markdown
        let targetID = session.targetID
            Persistence.perform {
                defer { isSaving = false }
                if let game = editedGame, game.isLive {
                    game.reviewTitle = title
                    game.reviewBody = body
                } else if let group = editedGroup, group.isLive {
                    group.review = body
                }
                guard Persistence.commit(context) else { return }
                if session.targetID == targetID { dismissWindow() }

            } onCancelled: { isSaving = false }
    }
}

#endif
