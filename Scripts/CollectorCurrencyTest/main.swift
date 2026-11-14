import Foundation

let suite = "CollectorCurrencyTest.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
precondition(CollectorCurrency.initialize(language: "ja", defaults: defaults) == .jpy)
precondition(CollectorCurrency.initialize(language: "en", defaults: defaults) == .jpy)
defaults.set("USD", forKey: CollectorCurrency.preferenceKey)
precondition(CollectorCurrency.initialize(language: "zh-Hans", defaults: defaults) == .usd)
precondition(PriceFormat.string(nil, currency: .usd) == nil)
precondition(PriceFormat.string(0, currency: .usd)?.contains("0") == true)
precondition(PriceFormat.string(12.34, currency: .usd)?.contains("12.34") == true)
precondition(PriceFormat.string(12.34, currency: .cny)?.contains("12.34") == true)
precondition(PriceFormat.string(12.34, currency: .jpy)?.contains(".") == false)
print("Collector currency tests passed")
