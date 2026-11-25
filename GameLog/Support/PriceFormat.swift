import Foundation

/// 按语言把金额格式化为货币字符串。
/// zh-Hans → 人民币（¥），ja → 日元（¥），其余 → 美元（$）。
/// 传入 nil 或 0 以下不调用（调用方负责「未填显示 —」）。
enum PriceFormat {
    private final class FormatterBox: @unchecked Sendable {
        private let lock = NSLock()
        /// 语言 locale code → 货币格式化器（缓存避免重复构造）。
        private var formatters: [String: NumberFormatter] = [:]

        func format(_ value: Double, language: String) -> String? {
            lock.lock()
            defer { lock.unlock() }
            let formatter: NumberFormatter
            if let cached = formatters[language] {
                formatter = cached
            } else {
                let locale: Locale
                switch language {
                case "zh-Hans": locale = Locale(identifier: "zh_CN")
                case "ja":       locale = Locale(identifier: "ja_JP")
                default:         locale = Locale(identifier: "en_US")
                }
                let f = NumberFormatter()
                f.numberStyle = .currency
                f.locale = locale
                f.minimumFractionDigits = 0
                f.maximumFractionDigits = language == "ja" ? 0 : 2
                formatters[language] = f
                formatter = f
            }
            return formatter.string(from: NSNumber(value: value))
        }
    }

    private static let formatterBox = FormatterBox()

    static func string(_ value: Double?, currency: CollectorCurrency, includeCode: Bool = true) -> String? {
        string(value, language: currency.legacyLanguage).map { includeCode ? "\(currency.rawValue) \($0)" : $0 }
    }

    /// 格式化金额（nil 时返回 nil，调用方显示「—」）。
    static func string(_ value: Double?, language: String) -> String? {
        guard let value else { return nil }
        return formatterBox.format(value, language: language)
    }
}
