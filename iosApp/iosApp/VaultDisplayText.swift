import Foundation

/// Turns stored values into text a person can read, without changing what is stored.
enum VaultDisplayText {
    /// ISO dates (`2026-12-01`) are shown in the user's own date format. Anything else,
    /// including ambiguous dates such as `03-04-2026`, is shown exactly as it was saved.
    static func metadataValue(_ value: String, locale: Locale = .current) -> String {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return value }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.isLenient = false
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: value) else { return value }
        let output = DateFormatter()
        output.locale = locale
        output.timeZone = TimeZone(identifier: "UTC")
        output.dateStyle = .medium
        output.timeStyle = .none
        return output.string(from: date)
    }

    /// Readable name for the shared `SourceType`.
    static func source(_ name: String) -> String {
        switch name.uppercased() {
        case "CAMERA": return String(localized: "Camera")
        case "GALLERY": return String(localized: "Photo library")
        case "SCREENSHOT_SHARE": return String(localized: "Screenshot")
        case "APP_SHARE": return String(localized: "Shared from another app")
        case "TEXT_PASTE": return String(localized: "Pasted text")
        case "VOICE": return String(localized: "Voice note")
        case "MANUAL": return String(localized: "Added by you")
        default: return name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
