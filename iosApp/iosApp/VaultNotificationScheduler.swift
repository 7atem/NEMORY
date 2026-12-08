import Foundation
import UserNotifications
import shared

/// Privacy-safe local notification scheduler for iOS vault item expiry and reminder dates.
/// Uses generic lock-screen-safe copy (never exposing private document titles) and enforces
/// fail-closed Decoy Mode isolation.
enum VaultNotificationScheduler {
    private static func expiryIdentifier(for itemId: String) -> String { "nemory.expiry.\(itemId)" }
    private static func alertIdentifier(for itemId: String) -> String { "nemory.alert.\(itemId)" }

    /// Synchronizes local notifications for an item's expiry and reminder dates.
    static func syncAlerts(itemId: String, expiryDate: Date?, alertDate: Date?) {
        cancelAlerts(itemId: itemId)
        guard !DecoySessionState.shared.isDecoy else { return }

        let now = Date()
        let pendingExpiry = expiryDate.flatMap { date -> Date? in
            guard date > now else { return nil }
            // Prefer 24 hours ahead when there is at least 1 day left; otherwise at the target date.
            let dayBefore = date.addingTimeInterval(-86_400)
            return dayBefore > now ? dayBefore : date
        }
        let pendingAlert = alertDate.flatMap { $0 > now ? $0 : nil }
        guard pendingExpiry != nil || pendingAlert != nil else { return }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted, !DecoySessionState.shared.isDecoy else { return }
            let center = UNUserNotificationCenter.current()
            if let fireDate = pendingExpiry {
                schedule(
                    center: center,
                    identifier: expiryIdentifier(for: itemId),
                    title: String(localized: "Nemory Expiry Reminder"),
                    body: String(localized: "A saved document is expiring soon. Open Nemory to review."),
                    fireDate: fireDate
                )
            }
            if let fireDate = pendingAlert {
                schedule(
                    center: center,
                    identifier: alertIdentifier(for: itemId),
                    title: String(localized: "Nemory Reminder"),
                    body: String(localized: "A scheduled document reminder is due. Open Nemory to review."),
                    fireDate: fireDate
                )
            }
        }
    }

    /// Cancels all pending local notifications for the given item (e.g., on archive, delete, or clear).
    static func cancelAlerts(itemId: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [expiryIdentifier(for: itemId), alertIdentifier(for: itemId)]
        )
    }

    private static func schedule(
        center: UNUserNotificationCenter,
        identifier: String,
        title: String,
        body: String,
        fireDate: Date
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request, withCompletionHandler: nil)
    }
}
