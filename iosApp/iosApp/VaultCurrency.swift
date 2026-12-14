import Foundation

/// Formatting for totals built from the user's own saved items. The rules themselves (which
/// currency an item is in, this month only, most common currency, others counted and left out)
/// live in the shared Kotlin lens builders (`shared/.../lens`), used by Android and iOS alike.
/// An amount with no currency marker is shown as a plain number rather than guessed as dollars.
enum VaultCurrency {
    /// Formats in the given currency for the user's locale, or as a plain number when nil.
    static func format(_ value: Double, code: String?) -> String {
        if let code {
            return value.formatted(.currency(code: code))
        }
        return value.formatted(.number.precision(.fractionLength(2)))
    }
}
