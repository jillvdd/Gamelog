import SwiftUI
import SwiftData

#if os(iOS)

/// iOS 评价编辑 sheet：顶部一句话（tagline）+ 底部长评（Markdown）。
/// 长评是基础可用的纯文本 Markdown 输入（用户习惯在备忘录写好复制进来）。
/// 不做预览（要预览直接看详情页渲染，双端用同一个 `MarkdownReviewView`）。
/// 保存才写回，取消 / 关闭不写回。
struct ReviewEditSheet: View {
    private enum FocusField: Hashable {
        case title, body
    }

    private static let maxReadingWidth: CGFloat = 680

    @State private var isSaving = false

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguageCode) private var language
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let game: Game

    @State private var reviewTitle = ""
    @State private var reviewBody = ""
    @State private var bodySelection: TextSelection?
    @State private var loadedGameID: PersistentIdentifier?
    @FocusState private var focusedField: FocusField?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                // 一句话评价（tagline）
                TextField(
                    L10n.tr("game.reviewTitleShortPlaceholder", lang: language),
                    text: $reviewTitle,
                    axis: .vertical
                )
                .font(.title3.weight(.semibold))
                .lineLimit(1...3)
                .submitLabel(.next)
                .focused($focusedField, equals: .title)
                .onSubmit { focusedField = .body }
                .accessibilityLabel(L10n.tr("game.reviewTitle", lang: language))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider()
                    .padding(.horizontal, 16)

                // 长评正文（Markdown 纯文本输入；12pt 外距 + TextEditor 内置约 4pt lineFragmentPadding 与顶栏 16pt 对齐）
                TextEditor(text: $reviewBody, selection: $bodySelection)
                    .font(.body)
                    .focused($focusedField, equals: .body)
                    .accessibilityLabel(L10n.tr("game.reviewBody", lang: language))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            .frame(
                maxWidth: horizontalSizeClass == .regular ? Self.maxReadingWidth : .infinity,
                maxHeight: .infinity,
                alignment: .topLeading
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.tr("review.edit", lang: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr("common.cancel", lang: language)) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("review.save", lang: language)) { save() }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(isSaving)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button {
                        applyLinePrefix("# ")
                    } label: {
                        Text(verbatim: "H1")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel(L10n.tr("review.title", lang: language))
                    .disabled(focusedField != .body)

                    Button {
                        applyLinePrefix("## ")
                    } label: {
                        Text(verbatim: "H2")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel(L10n.tr("review.subtitle", lang: language))
                    .disabled(focusedField != .body)

                    Button {
                        applyInlineMarkdown("**")
                    } label: {
                        Image(systemName: "bold")
                    }
                    .accessibilityLabel(L10n.tr("review.bold", lang: language))
                    .disabled(focusedField != .body)

                    Button {
                        applyInlineMarkdown("*")
                    } label: {
                        Image(systemName: "italic")
                    }
                    .accessibilityLabel(L10n.tr("review.italic", lang: language))
                    .disabled(focusedField != .body)

                    Button {
                        applyLinePrefix("- ")
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                    .accessibilityLabel(L10n.tr("review.list", lang: language))
                    .disabled(focusedField != .body)

                    Spacer()

                    Button {
                        focusedField = nil
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel(L10n.tr("review.hideKeyboard", lang: language))
                }
            }
        }
        .onAppear {
            guard game.isLive, loadedGameID != game.persistentModelID else { return }
            loadedGameID = game.persistentModelID
            reviewTitle = game.reviewTitle
            reviewBody = game.reviewBody
            bodySelection = nil
        }
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
    }

    private func validSelectedRange(in text: String) -> Range<String.Index> {
        guard let selection = bodySelection else {
            return text.endIndex..<text.endIndex
        }
        let raw: Range<String.Index>?
        switch selection.indices {
        case .selection(let range):
            raw = range
        case .multiSelection(let rangeSet):
            raw = rangeSet.ranges.first
        @unknown default:
            raw = nil
        }
        guard let raw,
              raw.lowerBound >= text.startIndex,
              raw.upperBound <= text.endIndex,
              raw.lowerBound <= raw.upperBound else {
            return text.endIndex..<text.endIndex
        }
        return raw
    }

    private func applyLinePrefix(_ prefix: String) {
        let range = validSelectedRange(in: reviewBody)
        let cursorOffset = reviewBody.distance(from: reviewBody.startIndex, to: range.lowerBound)
        let lineStart: String.Index
        if let newline = reviewBody[..<range.lowerBound].lastIndex(of: "\n") {
            lineStart = reviewBody.index(after: newline)
        } else {
            lineStart = reviewBody.startIndex
        }
        let lineStartOffset = reviewBody.distance(from: reviewBody.startIndex, to: lineStart)
        let lineSuffix = reviewBody[lineStart...]
        let knownPrefixes = ["### ", "## ", "# ", "- "]
        if let existing = knownPrefixes.first(where: { lineSuffix.hasPrefix($0) }) {
            let existingEnd = reviewBody.index(lineStart, offsetBy: existing.count)
            let newPrefix = (existing == prefix) ? "" : prefix
            reviewBody.replaceSubrange(lineStart..<existingEnd, with: newPrefix)
            let delta = newPrefix.count - existing.count
            let targetOffset = max(lineStartOffset + newPrefix.count, min(reviewBody.count, cursorOffset + delta))
            let targetIndex = reviewBody.index(reviewBody.startIndex, offsetBy: targetOffset)
            bodySelection = TextSelection(insertionPoint: targetIndex)
        } else {
            reviewBody.insert(contentsOf: prefix, at: lineStart)
            let targetOffset = min(reviewBody.count, cursorOffset + prefix.count)
            let targetIndex = reviewBody.index(reviewBody.startIndex, offsetBy: targetOffset)
            bodySelection = TextSelection(insertionPoint: targetIndex)
        }
    }

    private func applyInlineMarkdown(_ marker: String) {
        let range = validSelectedRange(in: reviewBody)
        let startOffset = reviewBody.distance(from: reviewBody.startIndex, to: range.lowerBound)
        if range.isEmpty {
            reviewBody.insert(contentsOf: marker + marker, at: range.lowerBound)
            let cursorIndex = reviewBody.index(reviewBody.startIndex, offsetBy: startOffset + marker.count)
            bodySelection = TextSelection(insertionPoint: cursorIndex)
        } else {
            let selected = String(reviewBody[range])
            let replacement = marker + selected + marker
            reviewBody.replaceSubrange(range, with: replacement)
            let afterEnd = reviewBody.index(reviewBody.startIndex, offsetBy: startOffset + replacement.count)
            bodySelection = TextSelection(insertionPoint: afterEnd)
        }
    }

    private func save() {
        guard !isSaving, game.isLive else { return }
        isSaving = true
        let cleanedTitle = reviewTitle
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        Persistence.perform {
            defer { isSaving = false }
            guard game.isLive else { return }
            game.reviewTitle = cleanedTitle
            game.reviewBody = reviewBody
            guard Persistence.commit(context) else { return }
            dismiss()

        } onCancelled: { isSaving = false }
    }
}

#endif
