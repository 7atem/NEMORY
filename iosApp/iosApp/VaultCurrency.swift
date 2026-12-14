import Foundation

/// Currency handling for totals built from the user's own saved items.
/// A total is only ever shown in one currency; amounts in other currencies are left out
/// and counted, never converted or relabelled. An amount with no currency marker is shown
/// as a plain number rather than guessed as dollars.
enum VaultCurrency {
    /// ISO code for the first currency marker found in `text`, or nil when there is none.
    static func detect(_ text: String) -> String? {
        let upper = text.uppercased()
        if upper.contains("EGP") || text.contains("ج.م") || text.contains("جنيه") { return "EGP" }
        if upper.contains("AED") || text.contains("د.إ") || text.contains("درهم") { return "AED" }
        if upper.contains("SAR") || text.contains("ر.س") || text.contains("ريال") { return "SAR" }
        if upper.contains("EUR") || text.contains("€") { return "EUR" }
        if upper.contains("GBP") || text.contains("£") { return "GBP" }
        if upper.contains("USD") || text.contains("$") { return "USD" }
        let trimmed = text.trimmingCharacters(in: .whitespaces).uppercased()
        if trimmed.count == 3, trimmed.allSatisfy({ $0.isLetter && $0.isASCII }) { return trimmed }
        return nil
    }

    /// Formats in the given currency for the user's locale, or as a plain number when nil.
    static func format(_ value: Double, code: String?) -> String {
        if let code {
            return value.formatted(.currency(code: code))
        }
        return value.formatted(.number.precision(.fractionLength(2)))
    }

    /// The most common currency among `codes`, ignoring unknown (nil) entries.
    static func dominant(_ codes: [String?]) -> String? {
        var counts: [String: Int] = [:]
        for case let code? in codes { counts[code, default: 0] += 1 }
        return counts.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key
    }
}
