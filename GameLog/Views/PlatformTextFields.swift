import SwiftUI

/// 单行输入框：macOS 用 NSTextField 封装（规避 SwiftUI TextField 在 macOS 丢尾随空格 bug），
/// iOS 用系统 TextField。圆角描边由系统控件提供。
struct BorderedTextField: View {
    @Binding var text: String
    var placeholder: String = ""
    var isEnabled: Bool = true
    /// 回车提交回调（macOS 仅在按下回车时经 `doCommandBy(insertNewline:)` 触发，失焦不误触发；iOS 为键盘提交）。
    var onSubmit: (() -> Void)? = nil

    @Environment(\.isEnabled) private var envIsEnabled

    init(
        text: Binding<String>,
        placeholder: String = "",
        isEnabled: Bool = true,
        onSubmit: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.isEnabled = isEnabled
        self.onSubmit = onSubmit
    }

    private var effectiveIsEnabled: Bool {
        isEnabled && envIsEnabled
    }

    var body: some View {
        #if os(macOS)
        BorderedTextFieldMac(text: $text, placeholder: placeholder, isEnabled: effectiveIsEnabled, onSubmit: onSubmit)
        #else
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .disabled(!effectiveIsEnabled)
            .opacity(effectiveIsEnabled ? 1 : 0.45)
            .onSubmit { onSubmit?() }
        #endif
    }
}

/// 带圆角边框的文本编辑框：macOS 用 NSTextView 封装（高度随内容增长、封顶约 20 行后内部滚动），
/// iOS 用系统 TextEditor。圆角背景与描边都在 SwiftUI 层。
struct BorderedTextEditor: View {
    @Binding var text: String
    var minHeight: CGFloat
    var maxHeight: CGFloat
    /// NSTextView 就绪钩子（仅 macOS 有效）。入参需在 macOS 分支 cast 成 NSTextView。
    var onTextViewReady: ((Any) -> Void)?

    @Environment(\.isEnabled) private var envIsEnabled
    #if os(macOS)
    @State private var isFocused = false
    #endif

    init(text: Binding<String>, minHeight: CGFloat, maxHeight: CGFloat? = nil,
         onTextViewReady: ((Any) -> Void)? = nil) {
        self._text = text
        self.minHeight = minHeight
        self.maxHeight = maxHeight ?? Self.defaultMaxHeight
        self.onTextViewReady = onTextViewReady
    }

    /// 约 20 行的最大高度：系统正文字号行高 × 20 + 上下内边距。
    static var defaultMaxHeight: CGFloat {
        #if os(macOS)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: NSFont.systemFont(ofSize: NSFont.systemFontSize))
        return lineHeight * 20 + 12
        #else
        return 320
        #endif
    }

    private var borderShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
    }

    var body: some View {
        #if os(macOS)
        let showFocusBorder = isFocused && envIsEnabled
        TextEditorNSView(
            text: $text,
            minHeight: minHeight,
            maxHeight: maxHeight,
            isFocused: $isFocused,
            onTextViewReady: onTextViewReady
        )
        .background(borderShape.fill(Color.semantic(.textBackground)))
        .clipShape(borderShape)
        .overlay(
            borderShape.stroke(
                showFocusBorder ? Color.accentColor.opacity(0.85) : Color.semantic(.separator),
                lineWidth: showFocusBorder ? 1.5 : 1
            )
        )
        #else
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .frame(minHeight: minHeight, maxHeight: maxHeight)
            .background(borderShape.fill(Color.semantic(.textBackground)))
            .clipShape(borderShape)
            .overlay(borderShape.stroke(Color.semantic(.separator)))
            .opacity(envIsEnabled ? 1 : 0.45)
        #endif
    }
}

#if os(macOS)
import AppKit

/// 单行输入框（NSTextField 封装）。
/// 规避 macOS SwiftUI TextField 在父视图重渲染时丢失尾随空格的 bug（空格输入不显示、直到下一字符才出现）：
/// 只在外部绑定值真正变化时才回写字段文本，用户输入过程中（绑定已同步、值相同）不重置字段。
struct BorderedTextFieldMac: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var isEnabled: Bool = true
    /// 回车提交回调：通过 `NSTextFieldDelegate.control(_:textView:doCommandBy:)` 仅响应回车，失焦不误触发。
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderString = placeholder
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.isEnabled = isEnabled && context.environment.isEnabled
        // 让字段在 Form 行/父级提案下横向撑满（与 SwiftUI TextField 行为一致）。
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.onSubmit = onSubmit
        nsView.isEnabled = isEnabled && context.environment.isEnabled
        nsView.placeholderString = placeholder
        let isComposing = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        // 关键：仅外部值变化且非 IME 组词才回写，避免输入途中被重置。
        if !isComposing, nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BorderedTextFieldMac
        var onSubmit: (() -> Void)?

        init(_ parent: BorderedTextFieldMac) {
            self.parent = parent
            self.onSubmit = parent.onSubmit
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)),
                  !textView.hasMarkedText(),
                  let onSubmit else {
                return false
            }
            if let field = control as? NSTextField {
                parent.text = field.stringValue
            }
            onSubmit()
            return true
        }
    }
}

/// 透明的 NSTextView 滚动容器，背景由外层 BorderedTextEditor 提供。
private struct TextEditorNSView: NSViewRepresentable {
    @Binding var text: String
    var minHeight: CGFloat
    var maxHeight: CGFloat
    @Binding var isFocused: Bool
    /// 通用钩子：NSTextView 就绪后暴露引用，供外部（如格式工具条）执行插入/选区操作。
    var onTextViewReady: ((NSTextView) -> Void)?

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TextEditorNSView
        weak var textView: FocusReportingTextView?
        var frameObservation: NSKeyValueObservation?

        init(_ parent: TextEditorNSView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
        }

        func textDidBeginEditing(_ notification: Notification) {
            updateFocus(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            updateFocus(false)
        }

        func updateFocus(_ focused: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent.isFocused != focused else { return }
                self.parent.isFocused = focused
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let isEnabled = context.environment.isEnabled
        let scrollView = AutoGrowScrollView(minHeight: minHeight, maxHeight: maxHeight)
        let textView = FocusReportingTextView(frame: NSRect(x: 0, y: 0, width: 0, height: 0))
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isEditable = isEnabled
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: minHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        textView.drawsBackground = false
        textView.delegate = context.coordinator
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.updateFocus(focused)
        }

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.alphaValue = isEnabled ? 1.0 : 0.5

        context.coordinator.textView = textView
        context.coordinator.frameObservation = textView.observe(\.frame, options: [.new]) { [weak scrollView] _, _ in
            scrollView?.invalidateIntrinsicContentSize()
        }
        textView.string = text
        onTextViewReady?(textView)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let isEnabled = context.environment.isEnabled
        if let scroll = nsView as? AutoGrowScrollView {
            scroll.minHeight = minHeight
            scroll.maxHeight = maxHeight
        }
        nsView.alphaValue = isEnabled ? 1.0 : 0.5
        guard let textView = context.coordinator.textView else { return }
        textView.isEditable = isEnabled
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
        }
    }
}

/// 汇报第一响应者切换的 `NSTextView`（补足 `textDidBeginEditing` 仅在首次键入时才触发的缺口）。
private final class FocusReportingTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChange?(false)
        }
        return resigned
    }
}

/// 高度随文档内容自适应、封顶 maxHeight 的 NSScrollView。
private final class AutoGrowScrollView: NSScrollView {
    var minHeight: CGFloat
    var maxHeight: CGFloat

    init(minHeight: CGFloat, maxHeight: CGFloat) {
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        let docHeight = documentView?.frame.height ?? 0
        let h = min(maxHeight, max(minHeight, docHeight))
        return NSSize(width: NSView.noIntrinsicMetric, height: h)
    }
}
#endif
