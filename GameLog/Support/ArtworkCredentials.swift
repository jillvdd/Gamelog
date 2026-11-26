import SwiftUI

/// Observable keychain-backed value, keeping the existing API-key field and
/// live validation UX. The old preference is removed only after verified migration.
@MainActor
final class ArtworkCredentials: ObservableObject {
    static let shared = ArtworkCredentials()
    static let owner = "service.steamgriddb"
    static let kind = "apiKey"
    @Published private(set) var value = ""

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == "--gamelog-preview-demo" || $0 == "-gamelog-preview-demo" }) {
            return
        }
        #endif
        let legacy = UserDefaults.standard.string(forKey: "steamGridDBKey")
        do {
            if let stored = try KeychainStore.get(owner: Self.owner, kind: Self.kind) {
                value = stored
                UserDefaults.standard.removeObject(forKey: "steamGridDBKey")
            } else if let legacy, !legacy.isEmpty {
                try persist(legacy)
                value = legacy
                UserDefaults.standard.removeObject(forKey: "steamGridDBKey")
            }
        } catch {
            value = legacy ?? ""
            AppErrors.shared.report(error, key: "links.keySaveFailed")
        }
    }

    var binding: Binding<String> {
        Binding(get: { self.value }, set: { self.set($0) })
    }

    func set(_ value: String) {
        self.value = value
        do {
            try persist(value)
            UserDefaults.standard.removeObject(forKey: "steamGridDBKey")
        } catch { AppErrors.shared.report(error, key: "links.keySaveFailed") }
    }

    private func persist(_ value: String) throws {
        if value.isEmpty {
            try KeychainStore.deleteAll(owner: Self.owner, kinds: [Self.kind])
        } else {
            try KeychainStore.set(value, owner: Self.owner, kind: Self.kind)
            guard try KeychainStore.get(owner: Self.owner, kind: Self.kind) == value else {
                throw KeychainError.invalidPayload
            }
        }
    }
}
