import SwiftUI

/// System font with a fixed design size that still follows Dynamic Type.
///
/// At the default text size it renders like `.font(.system(size:weight:design:))`, except
/// that sizes below Apple's 11pt legibility minimum are raised to 11pt. When the user raises
/// their text size, it grows proportionally with the closest matching text style. Use it
/// instead of fixed `.system(size:)` fonts for any text a person needs to read.
private struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        let readable = ScaledFontStyle.readableSize(size)
        _size = ScaledMetric(wrappedValue: readable, relativeTo: ScaledFontStyle.textStyle(for: readable))
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

/// Maps a design point size to the Dynamic Type style whose scaling curve it should follow.
enum ScaledFontStyle {
    /// Apple's Human Interface Guidelines minimum for legible text (caption2).
    static let minimumReadableSize: CGFloat = 11

    static func readableSize(_ size: CGFloat) -> CGFloat {
        max(size, minimumReadableSize)
    }

    static func textStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12: return .caption2
        case ..<13: return .caption
        case ..<14: return .footnote
        case ..<16: return .subheadline
        case ..<17: return .callout
        case ..<20: return .body
        case ..<22: return .title3
        case ..<26: return .title2
        case ..<32: return .title
        default: return .largeTitle
        }
    }
}

extension View {
    /// Dynamic Type–aware replacement for `.font(.system(size:weight:design:))`.
    func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, design: design))
    }

    /// Constrains content width on iPad/wide screens while remaining full-width on iPhone.
    func readableWidth(_ maxWidth: CGFloat = NemoryLayout.maxReadableWidth) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

/// Shared layout and accessibility constants for Nemory iOS.
enum NemoryLayout {
    static let maxReadableWidth: CGFloat = 840
    static let maxFormWidth: CGFloat = 720
    /// Apple HIG / WCAG 2.2 AA minimum interactive target size.
    static let minTouchTarget: CGFloat = 44
}

extension View {
    /// Grows a compact control's tappable area to the 44pt minimum without changing how it
    /// looks. Apply it last inside a `Button` label, after the background, so the extra
    /// transparent space belongs to the button.
    func minTouchTarget() -> some View {
        frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
            .contentShape(Rectangle())
    }
}

/// A row that becomes a leading-aligned column at accessibility text sizes, where a
/// title and a trailing value side by side crush each other letter by letter.
struct AdaptiveStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout(content)
    }
}

private struct CapsTracking: ViewModifier {
    let amount: CGFloat
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        content.tracking(layoutDirection == .rightToLeft ? 0 : amount)
    }
}

extension View {
    /// Letter spacing for small all-caps labels. Arabic letters join, so spacing them
    /// apart breaks the word; right-to-left layouts get none.
    func capsTracking(_ amount: CGFloat) -> some View {
        modifier(CapsTracking(amount: amount))
    }
}

/// Localized lens names as plain text, for places that need a `String`.
func nemoryLensDisplayString(_ id: String) -> String {
    switch id.uppercased() {
    case "MONEY": return String(localized: "Money")
    case "HEALTH": return String(localized: "Health")
    case "TRAVEL": return String(localized: "Travel")
    case "BUREAUCRACY": return String(localized: "Bureaucracy")
    case "MEDIA": return String(localized: "Watchlist")
    case "GENERAL": return String(localized: "General")
    default: return id.capitalized
    }
}

/// Localized lens names, matching Android's `lensDisplayName` (MEDIA is "Watchlist").
func nemoryLensDisplayName(_ id: String) -> LocalizedStringKey {
    switch id.uppercased() {
    case "MONEY": return "Money"
    case "HEALTH": return "Health"
    case "TRAVEL": return "Travel"
    case "BUREAUCRACY": return "Bureaucracy"
    case "MEDIA": return "Watchlist"
    case "GENERAL": return "General"
    default: return LocalizedStringKey(id.capitalized)
    }
}
