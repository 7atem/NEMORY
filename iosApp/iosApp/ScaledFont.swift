import SwiftUI

/// System font with a fixed design size that still follows Dynamic Type.
///
/// At the default text size it renders exactly like `.font(.system(size:weight:design:))`,
/// so existing layouts are unchanged; when the user raises their text size, it grows
/// proportionally with the closest matching text style. Use it instead of fixed
/// `.system(size:)` fonts for any text a person needs to read.
private struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: ScaledFontStyle.textStyle(for: size))
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

/// Maps a design point size to the Dynamic Type style whose scaling curve it should follow.
enum ScaledFontStyle {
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
}
