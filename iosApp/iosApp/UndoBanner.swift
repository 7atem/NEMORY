import Accessibility
import SwiftUI
import UIKit

/// A short message with one action, shown above the bottom edge after something changed.
/// Announced by VoiceOver, and it stays longer while VoiceOver is running so the action
/// can still be reached.
struct UndoBanner: View {
    let message: LocalizedStringKey
    let announcement: String
    let onUndo: () -> Void
    let onExpire: () -> Void

    var body: some View {
        AdaptiveStack(spacing: 12) {
            Text(message)
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            Button(action: onUndo) {
                Text("Undo")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .minTouchTarget()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("undoBannerAction")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .readableWidth(NemoryLayout.maxFormWidth)
        .task {
            AccessibilityNotification.Announcement(announcement).post()
            let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 20 : 6
            do {
                try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                onExpire()
            } catch {
                // Cancelled because the banner was replaced or removed.
            }
        }
    }
}
