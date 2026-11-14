import Foundation

/// Currency of a collector amount. The legacy storage fields remain unchanged.
enum CollectorCurrency: String, CaseIterable, Identifiable {
    case cny = "CNY", jpy = "JPY", usd = "USD"
    var id: String { rawValue }
    static let preferenceKey = "collector.currency"

    var legacyLanguage: String {
        switch self {
        case .cny: "zh-Hans"
        case .jpy: "ja"
        case .usd: "en"
        }
    }

    static func defaultCurrency(for language: String) -> Self {
        switch language {
        case "zh-Hans": .cny
        case "ja": .jpy
        default: .usd
        }
    }

    /// Called at startup, before changing language. Existing choices are never overwritten.
    @discardableResult
    static func initialize(language: String, defaults: UserDefaults = .standard) -> Self {
        if let raw = defaults.string(forKey: preferenceKey), let currency = Self(rawValue: raw) {
            return currency
        }
        let currency = defaultCurrency(for: language)
        defaults.set(currency.rawValue, forKey: preferenceKey)
        return currency
    }
}
