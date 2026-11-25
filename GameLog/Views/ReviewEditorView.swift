import SwiftUI
import SwiftData

#if os(macOS)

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

/// macOS 独立评价编辑窗口：一个仿系统备忘录入的全屏富文本编辑器（所见即所得）。
/// 顶栏只留「取消 / 保存」——「保存」才把富文本转回 Markdown 写回 `game` 并关闭；
/// 取消 / 直接关窗不写回。写作时看到的是富文本（加粗/标题/列表就在原地显示），
/// 详情页展示时 `MarkdownReviewView` 再把同一份 Markdown 渲染成文章（编辑 / 展示分离）。
struct ReviewEditorView: View {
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

    var body: some View {
        Group {
            if libraryReplacing {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let game, game.isLive {
                editorContent(game)
            } else if let group, group.isLive {
                editorContent(group)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .id(session.targetID) // 切换编辑目标时重建内部状态
        .task(id: session.targetID) { load() }
        .onReceive(NotificationCenter.default.publisher(for: UserCustomization.libraryReplacedNotification)) { _ in
            guard libraryReplacing || game?.isLive == false || group?.isLive == false else { return }
            game = nil
            group = nil
            session.gameID = nil
            session.groupID = nil
            dismissWindow()
        }
        .background(WindowSizer()) // 打开即放大到可用屏幕，营造备忘录式沉浸写作
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    private func load() {
        // 分组编辑：单字段 review，无题眼。编辑窗口开着时目标可能在主窗口被删（级联），
        // 已销毁的对象不加载，避免读已失效模型。
        // ⚠️ 判据是 `isLive`，不是 `isDeleted` —— 后者在 save() 之后会翻回 false（见 Game.isLive）。
        if let gid = session.groupID,
           let resolved = context.model(for: gid) as? GameGroup,
           resolved.isLive {
            group = resolved
            game = nil
            reviewTitle = ""
            controller.load(markdown: resolved.review)
            return
        }
        // 游戏编辑（默认路径，不破坏既有行为）。
        guard let id = session.gameID,
              let resolved = context.model(for: id) as? Game,
              resolved.isLive else {
            game = nil
            group = nil
            return
        }
        game = resolved
        group = nil
        reviewTitle = resolved.reviewTitle
        controller.load(markdown: resolved.reviewBody)
    }

    @ViewBuilder
    private func editorContent(_ game: Game) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶栏：当前游戏名 + 保存 / 取消
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: game.displayName(for: language))
                    .font(.title2.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                // 一句话评价（tagline）轻量标注
                if !reviewTitle.isEmpty {
                    Text(verbatim: "·  \(reviewTitle)")
                        .font(.body)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                Button(L10n.tr("common.cancel", lang: language)) {
                    dismissWindow()
                }
                .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(L10n.tr("review.save", lang: language)) {
                    saveCurrent()
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            // 格式工具条：仿系统备忘录顶部，直接改选中文字样式（所见即所得）。
            formatToolbar
                .padding(.vertical, 4)

            Divider()

            // 大富文本书写区：占满剩余空间，像备忘录一样连续滚动。
            ReviewRichEditorRepresentable { textView in
                controller.register(textView)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    /// 分组版编辑内容：单字段 review，无题眼输入框。
    @ViewBuilder
    private func editorContent(_ group: GameGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶栏：当前分组名 + 保存 / 取消
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: group.name)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Button(L10n.tr("common.cancel", lang: language)) {
                    dismissWindow()
                }
                .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(L10n.tr("review.save", lang: language)) {
                    saveCurrent()
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            // 格式工具条（与游戏版一致）
            formatToolbar
                .padding(.vertical, 4)

            Divider()

            // 大富文本书写区
            ReviewRichEditorRepresentable { textView in
                controller.register(textView)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    /// 格式工具条：把选中文字直接改样式（所见即所得），仿系统备忘录顶部。
    /// 段落样式用文字标签（正文 / 大标题 / 副标题），比纯图标更直白；
    /// 行内样式沿用备忘录的 B / I 字母按钮。
    private var formatToolbar: some View {
        HStack(spacing: 8) {
            styleLabelButton(L10n.tr("review.main", lang: language)) { controller.setBody() }
            styleLabelButton(L10n.tr("review.title", lang: language)) { controller.setHeading1() }
            styleLabelButton(L10n.tr("review.subtitle", lang: language)) { controller.setHeading2() }
            Divider().frame(height: 16)
            toolbarLetterButton("B", L10n.tr("review.bold", lang: language)) { controller.toggleBold() }
            toolbarLetterButton("I", L10n.tr("review.italic", lang: language)) { controller.toggleItalic() }
            Divider().frame(height: 16)
            toolbarIconButton("list.bullet", L10n.tr("review.list", lang: language)) { controller.toggleList() }
            Spacer()
        }
        .padding(.horizontal, 20)
    }

    /// 段落样式标签按钮：带字号的文字标签，直观表明「点了变多大」。
    private func styleLabelButton(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(height: 22)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(text)
    }

    private func toolbarIconButton(_ systemImage: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(help)
    }

    private func toolbarLetterButton(_ text: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .italic()
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(help)
    }

    /// 保存当前编辑目标：游戏写回 reviewTitle/reviewBody，分组写回单字段 review。
    /// 编辑期间目标被删除（主窗口级联删除）则放弃写回，只关窗。
    private func saveCurrent() {
        guard !isSaving else { return }
        isSaving = true
        let editedGame = game
        let editedGroup = group
        let title = reviewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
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

/// 窗口打开即放大到可用屏幕区域（仿备忘录沉浸写作）。
private struct WindowSizer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window?.sheetParent ?? view.window {
                window.setFrame(window.screen?.visibleFrame ?? window.frame, display: true)
            }
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

#endif
