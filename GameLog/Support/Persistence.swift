import SwiftUI
import SwiftData
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class AppErrors: ObservableObject {
    static let shared = AppErrors()
    struct Issue: Identifiable { let id = UUID(); let key: String }
    @Published var issue: Issue?
    private var presentingID: UUID?

    func report(_ error: Error, key: String = "common.saveFailed") {
        // UI never includes arbitrary model/credential payloads from an Error.
        issue = Issue(key: key)
    }

    /// A root SwiftUI alert cannot present over an editor sheet. Present from
    /// the actual top window/controller, sharing one claim across all scenes.
    func presentIfNeeded(language: String) {
        presentIfNeeded(language: language, retriesLeft: 4)
    }

    private func presentIfNeeded(language: String, retriesLeft: Int) {
        guard let issue, presentingID == nil else { return }
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.presentingID = nil
            if self.issue?.id == issue.id { self.issue = nil }
            else { self.presentIfNeeded(language: language) }
        }
        #if os(macOS)
        guard let application = NSApp,
              var window = application.keyWindow ?? application.mainWindow else { return }
        while let sheet = window.attachedSheet { window = sheet }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("common.error", lang: language)
        alert.informativeText = L10n.tr(issue.key, lang: language)
        alert.addButton(withTitle: L10n.tr("common.ok", lang: language))
        presentingID = issue.id
        alert.beginSheetModal(for: window) { _ in finish() }
        #else
        guard let anchor = topPresentedViewController(),
              anchor.view.window != nil,
              !anchor.isBeingDismissed,
              !anchor.isBeingPresented,
              anchor.presentedViewController == nil,
              !(anchor is UIAlertController) else {
            if retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.presentIfNeeded(language: language, retriesLeft: retriesLeft - 1)
                }
            }
            return
        }
        let alert = UIAlertController(title: L10n.tr("common.error", lang: language),
            message: L10n.tr(issue.key, lang: language), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.tr("common.ok", lang: language), style: .default) { _ in finish() })
        presentingID = issue.id
        anchor.present(alert, animated: true)
        if anchor.presentedViewController !== alert {
            presentingID = nil
            if retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.presentIfNeeded(language: language, retriesLeft: retriesLeft - 1)
                }
            }
        }
        #endif
    }
}

@MainActor
enum Persistence {
    private static var generation = 0
    static func invalidateQueuedEdits() {
        generation &+= 1
        LibraryIOGate.shared.invalidateQueuedWork()
    }
    /// Snapshot capture briefly queues commits, rather than freezing the UI thread.
    static func perform(
        _ operation: @escaping @MainActor () -> Void,
        onCancelled: (@MainActor () -> Void)? = nil
    ) {
        let requestedGeneration = generation
        Task { @MainActor in
            await LibraryIOGate.shared.acquire()
            defer { LibraryIOGate.shared.release() }
            guard requestedGeneration == generation else {
                onCancelled?()
                return
            }
            operation()
        }
    }

    static func createGroup(_ name: String, in context: ModelContext) -> Bool {
        do {
            let existing = try context.fetch(FetchDescriptor<GameGroup>())
            guard !existing.contains(where: { $0.name == name }) else { return false }
            context.insert(GameGroup(name: name))
            return commit(context)
        } catch { AppErrors.shared.report(error); return false }
    }

    @discardableResult
    static func commit(_ context: ModelContext) -> Bool {
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--gamelog-test-reject-save") {
                throw CocoaError(.fileWriteNoPermission)
            }
            #endif
            // Only UI writes use this path; sync/backup preserve the user's edit time.
            let changes = context.changedModelsArray + context.insertedModelsArray + context.deletedModelsArray
            for model in context.changedModelsArray + context.insertedModelsArray {
                if let completion = model as? Completion {
                    if let hours = completion.playtime, !NumericInput.isValid(hours) { throw BackupValidation.fail("playtime") }
                    guard completion.scoreValues.allSatisfy({ $0.isFinite && (1...10).contains($0) }) else { throw BackupValidation.fail("scores") }
                }
                if let copy = model as? PhysicalCopy {
                    let values = [copy.priceZh, copy.priceJa, copy.priceEn, copy.estValueZh, copy.estValueJa, copy.estValueEn].compactMap { $0 }
                    guard values.allSatisfy(NumericInput.isValid) else { throw BackupValidation.fail("price") }
                }
            }
            let games = changes.compactMap { model -> Game? in
                if let game = model as? Game { return game }
                if let completion = model as? Completion { return completion.game }
                if let copy = model as? PhysicalCopy { return copy.game }
                return nil
            }
            let now = Date()
            for game in games where game.isLive && !game.isDeleted { game.updatedAt = now }
            BackupDirty.mark()
            try context.save()
            return true
        } catch {
            // Editors use local drafts, so rolling back only the failed UI batch
            // leaves their text intact and permits a clean retry.
            context.rollback()
            ImageDecodeCache.bump()
            AppErrors.shared.report(error)
            return false
        }
    }
}

struct AppErrorPresenter: ViewModifier {
    @ObservedObject private var errors = AppErrors.shared
    @Environment(\.appLanguageCode) private var language

    func body(content: Content) -> some View {
        content
            .onAppear { errors.presentIfNeeded(language: language) }
            .onChange(of: errors.issue?.id) { _, _ in errors.presentIfNeeded(language: language) }
    }
}
