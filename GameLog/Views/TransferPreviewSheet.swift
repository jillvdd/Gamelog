import SwiftUI
import SwiftData

struct TransferFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct TransferFileOpenPresenter: ViewModifier {
    @State private var file: TransferFile?
    @State private var waiting: [TransferFile] = []

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard url.isFileURL else { return }
                if file == nil {
                    file = TransferFile(url: url)
                } else {
                    waiting.append(TransferFile(url: url))
                }
            }
            .sheet(item: $file, onDismiss: {
                if !waiting.isEmpty { file = waiting.removeFirst() }
            }) { selected in
                TransferPreviewSheet(file: selected)
            }
    }
}

struct TransferPreviewSheet: View {
    let file: TransferFile
    @Environment(\.modelContext) private var context
    @Environment(\.appLanguageCode) private var language
    @Environment(\.dismiss) private var dismiss

    @State private var preview: CrossDeviceTransfer.Preview?
    @State private var replacing = false
    @State private var confirmReplace = false
    @State private var decisions: [String: TransferMerge.Side] = [:]
    @State private var applying = false
    @State private var finished = false
    @State private var resolutionHint: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if finished {
                    Label(label("done"), systemImage: "checkmark.circle")
                } else if let failure {
                    ScrollView {
                        Text(verbatim: failure).textSelection(.enabled).padding()
                    }
                } else if applying {
                    ProgressView(label("applying"))
                } else if let preview {
                    details(preview)
                } else {
                    ProgressView(label("preparing"))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(label("title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.tr(finished || failure != nil ? "common.close" : "common.cancel", lang: language)) {
                        dismiss()
                    }
                    .disabled(applying)
                }
                if let preview, !applying, !finished, failure == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(label(replacing ? "replace" : "merge"), role: replacing ? .destructive : nil) {
                            if replacing { confirmReplace = true } else { apply(preview) }
                        }
                        .disabled(replacing ? !preview.canReplace : !canMerge(preview))
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 440, idealHeight: 600)
        #endif
        .interactiveDismissDisabled(applying)
        .confirmationDialog(label("confirmTitle"), isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(label("replace"), role: .destructive) {
                if let preview, preview.canReplace { apply(preview) }
            }
            Button(L10n.tr("common.cancel", lang: language), role: .cancel) {}
        } message: {
            Text(verbatim: label("replaceHint"))
        }
        .task(id: file.id) {
            do {
                let result = try await CrossDeviceTransfer.prepare(url: file.url, context: context, requestAccess: true)
                try Task.checkCancellation()
                preview = result
            } catch {
                if !Task.isCancelled { failure = errorMessage(error) }
            }
        }
    }

    private func details(_ preview: CrossDeviceTransfer.Preview) -> some View {
        List {
            Section {
                if let resolutionHint {
                    Text(verbatim: resolutionHint).foregroundStyle(.orange)
                }
                Text(verbatim: file.url.lastPathComponent).font(.headline)
                Text(verbatim: L10n.tr("transferUI.games", [preview.incomingGameCount], lang: language))
                Picker(label("method"), selection: Binding(get: { replacing }, set: {
                    replacing = $0 && preview.canReplace
                })) {
                    Text(verbatim: label("merge")).tag(false)
                    Text(verbatim: label("replace")).tag(true).disabled(!preview.canReplace)
                }
                .pickerStyle(.segmented)
                if !preview.canReplace {
                    Text(verbatim: label("emptyMergeOnly")).font(.callout)
                }
                Text(verbatim: label(replacing ? "replaceHint" : "mergeHint"))
                    .font(.callout)
            }
            ForEach(TransferDifferences.Category.allCases, id: \.self) { category in
                let entries = preview.differences.entries[category] ?? []
                Section {
                    if entries.isEmpty {
                        Text(verbatim: label("noItems")).foregroundStyle(.secondary)
                    } else {
                        if category == .unresolved {
                            Text(verbatim: label("identityHint")).font(.callout)
                        }
                        ForEach(entries) { entry in
                            DisclosureGroup {
                                differenceValue(entry.local, key: "localValue")
                                differenceValue(entry.incoming, key: "incomingValue")
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(verbatim: pathTitle(entry.path))
                                    if let summary = entry.summary {
                                        Text(verbatim: L10n.tr("transferUI.gameContents",
                                            [summary.completions, summary.copies, summary.photos], lang: language))
                                            .font(.caption).foregroundStyle(.secondary)
                                        if summary.hasReview {
                                            Text(verbatim: label("review")).font(.caption)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text(verbatim: label(category.rawValue) + " (\(entries.count))")
                }
            }
            if !replacing && !preview.plan.conflicts.isEmpty {
                Section(label("conflicts")) {
                    ForEach(preview.plan.conflicts, id: \.id) { conflict in
                        TransferConflictRow(conflict: conflict,
                                            title: pathTitle(preview.differences.displayPath(conflict.path)),
                                            decision: $decisions[conflict.id])
                    }
                }
            }
        }
    }

    private func pathTitle(_ path: [TransferDifferences.Component]) -> String {
        path.map { component in
            switch component {
            case .name(let name): return name
            case .field(let key):
                let translation = label("field." + key)
                return translation == "transferUI.field." + key ? key : translation
            }
        }.joined(separator: " › ")
    }

    @ViewBuilder private func differenceValue(_ value: TransferDifferences.Value?, key: String) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: label(key)).font(.caption).foregroundStyle(.secondary)
                TransferValueView(value: value)
            }
        }
    }

    private func canMerge(_ preview: CrossDeviceTransfer.Preview) -> Bool {
        preview.plan.conflicts.allSatisfy { decisions[$0.id] != nil }
    }

    private func apply(_ preview: CrossDeviceTransfer.Preview) {
        guard !applying, replacing ? preview.canReplace : canMerge(preview) else { return }
        resolutionHint = nil
        applying = true
        Task { @MainActor in
            defer { applying = false }
            do {
                try await CrossDeviceTransfer.apply(preview: preview, decisions: replacing ? [:] : decisions,
                                                    context: context, replace: replacing)
                finished = true
            } catch TransferMerge.MergeError.unresolvedRelationship {
                resolutionHint = label("relationshipHint")
            } catch {
                failure = errorMessage(error)
            }
        }
    }

    private func errorMessage(_ error: Error) -> String {
        error is ImportError ? importFailMessageForUser(error, lang: language) : error.localizedDescription
    }

    private func label(_ suffix: String) -> String { L10n.tr("transferUI.\(suffix)", lang: language) }
}

private struct TransferValueView: View {
    let value: TransferDifferences.Value
    @Environment(\.appLanguageCode) private var language

    var body: some View {
        switch value {
        case .text(let text):
            Text(verbatim: text.isEmpty ? L10n.tr("transferUI.empty", lang: language) : text)
                .textSelection(.enabled)
        case .fields(let fields):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(fields.indices, id: \.self) { index in
                    let (key, child) = fields[index]
                    let lookup = "transferUI.field." + key
                    let name = L10n.tr(lookup, lang: language)
                    field(name == lookup ? key : name, value: child)
                }
            }
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items.indices, id: \.self) { index in
                    field("#\(index + 1)", value: items[index])
                }
            }
        }
    }

    @ViewBuilder private func field(_ title: String, value: TransferDifferences.Value) -> some View {
        switch value {
        case .text:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
                TransferValueView(value: value)
            }
        case .fields(let fields):
            DisclosureGroup(title + " (\(fields.count))") { TransferValueView(value: value) }
        case .list(let items):
            if !items.isEmpty {
                DisclosureGroup(title + " (\(items.count))") { TransferValueView(value: value) }
            } else {
                Text(verbatim: title + " (0)").font(.caption)
            }
        }
    }
}

private struct TransferConflictRow: View {
    let conflict: TransferMerge.Conflict
    let title: String
    @Binding var decision: TransferMerge.Side?
    @Environment(\.appLanguageCode) private var language
    @State private var draft = ""

    private enum Choice { case local, incoming, custom }

    private var selected: Choice? {
        switch decision {
        case .local: .local
        case .incoming: .incoming
        case .custom: .custom
        case nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title).font(.headline)
            if conflict.kind == .deleteEdit {
                Text(verbatim: label("deleteEdit")).font(.callout)
            }
            option(.local, key: "local", value: conflict.local)
            option(.incoming, key: "incoming", value: conflict.incoming)
            if conflict.allowsCustomText {
                Button {
                    if selected != .custom { decision = .custom(draft) }
                } label: {
                    choiceLabel(.custom, "custom")
                }
                .buttonStyle(.borderless)
                if case let .custom(text) = decision {
                    TextField(label("custom"), text: Binding(get: { text }, set: {
                        draft = $0
                        decision = .custom($0)
                    }), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func option(_ choice: Choice, key: String, value: Any?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                if case let .custom(text) = decision { draft = text }
                decision = choice == .local ? .local : .incoming
            } label: {
                choiceLabel(choice, key)
            }
            .buttonStyle(.borderless)
            Text(verbatim: display(value)).font(.callout).textSelection(.enabled)
        }
    }

    private func choiceLabel(_ choice: Choice, _ key: String) -> some View {
        Label(label(key), systemImage: selected == choice ? "checkmark.circle.fill" : "circle")
            .accessibilityAddTraits(selected == choice ? .isSelected : [])
    }

    private func display(_ value: Any?) -> String {
        guard let value else { return label("absent") }
        if let text = value as? String { return text.isEmpty ? label("empty") : text }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) { return text }
        return String(describing: value)
    }

    private func label(_ suffix: String) -> String { L10n.tr("transferUI.\(suffix)", lang: language) }
}
