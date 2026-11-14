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

    func coverageText(language: String, priced: Int, estimated: Int, total: Int) -> String {
        switch language {
        case "zh-Hans": "\(rawValue) · 花费已填 \(priced)/\(total) 项 · 估值已填 \(estimated)/\(total) 项；未填写金额不计入"
        case "ja": "\(rawValue) · 支出入力 \(priced)/\(total) 件 · 評価額入力 \(estimated)/\(total) 件。未入力額は含みません"
        default: "\(rawValue) · Cost entered \(priced)/\(total) · Value entered \(estimated)/\(total). Missing amounts are excluded."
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
