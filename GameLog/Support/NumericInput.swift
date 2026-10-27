import Foundation

enum NumericInput {
    // High enough for existing collections and lifetime playtime, while keeping
    // aggregation and formatting safely within finite, useful values.
    static let maximum: Double = 1_000_000_000_000

    static func isValid(_ value: Double) -> Bool {
        value.isFinite && value >= 0 && value <= maximum
    }

    static func parse(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              isValid(value) else { return nil }
        return value
    }

    static func isValidOptionalText(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parse(text) != nil
    }

    static func editableText(_ value: Double) -> String {
        guard isValid(value) else { return String(value) }
        return value == value.rounded() ? String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value) : String(value)
    }
}
