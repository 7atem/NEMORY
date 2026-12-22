import Foundation
import UIKit
import shared
@preconcurrency import EventKit
@preconcurrency import WatchConnectivity
import UserNotifications

// MARK: - Apple Reminders & Alarms Connector

@MainActor
final class RemindersConnector: NSObject, ObservableObject {
    static let shared = RemindersConnector()

    private let eventStore = EKEventStore()
    @Published var isAuthorized = false
    @Published var authorizationStatus: String = String(localized: "Checking…")
    @Published var syncedCount = 0

    struct ImportedReminder: Identifiable, Sendable {
        let id: String
        let title: String
        let dueDate: Date?
        let isCompleted: Bool
    }

    override init() {
        super.init()
        checkAuthorization()
    }

    func checkAuthorization() {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .authorized, .fullAccess:
            isAuthorized = true
            authorizationStatus = String(localized: "Connected")
        case .denied, .restricted:
            isAuthorized = false
            authorizationStatus = String(localized: "Access Denied")
        case .notDetermined:
            isAuthorized = false
            authorizationStatus = String(localized: "Not Connected")
        case .writeOnly:
            isAuthorized = true
            authorizationStatus = String(localized: "Write Only")
        @unknown default:
            isAuthorized = false
            authorizationStatus = String(localized: "Unknown")
        }
    }

    func requestAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToReminders { [weak self] granted, error in
                    Task { @MainActor in
                        self?.isAuthorized = granted
                        self?.authorizationStatus = granted ? String(localized: "Connected") : (error != nil ? String(localized: "Error") : String(localized: "Access Denied"))
                        continuation.resume(returning: granted)
                    }
                }
            } else {
                eventStore.requestAccess(to: .reminder) { [weak self] granted, error in
                    Task { @MainActor in
                        self?.isAuthorized = granted
                        self?.authorizationStatus = granted ? String(localized: "Connected") : (error != nil ? String(localized: "Error") : String(localized: "Access Denied"))
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
    }

    /// Exports a document alert / due date into the native Apple Reminders app with an alarm.
    func createReminder(title: String, dueDate: Date, notes: String? = nil, priority: Int = 1) async -> Bool {
        guard !DecoySessionState.shared.isDecoy else { return false }
        checkAuthorization()
        if !isAuthorized {
            let granted = await requestAccess()
            guard granted else { return false }
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = "Nemory: \(title)"
        reminder.notes = notes ?? "Created from your Nemory Vault"
        reminder.calendar = eventStore.defaultCalendarForNewReminders()

        // Set due date components
        let calendar = Calendar.current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
        reminder.dueDateComponents = components

        // Add Alarm (1 day before, and on the day)
        let alarm = EKAlarm(absoluteDate: dueDate)
        reminder.addAlarm(alarm)

        do {
            try eventStore.save(reminder, commit: true)
            syncedCount += 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return true
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
    }

    /// Fetches pending reminders from Apple Reminders matching life admin keywords.
    func fetchLifeAdminReminders() async -> [ImportedReminder] {
        guard !DecoySessionState.shared.isDecoy else { return [] }
        checkAuthorization()
        if !isAuthorized {
            let granted = await requestAccess()
            guard granted else { return [] }
        }

        return await withCheckedContinuation { continuation in
            let predicate = eventStore.predicateForIncompleteReminders(
                withDueDateStarting: nil,
                ending: nil,
                calendars: nil
            )

            // EventKit calls this back on a background queue. Without `@Sendable` the closure would
            // inherit this class's main-actor isolation and Swift 6 aborts the app when it runs.
            eventStore.fetchReminders(matching: predicate) { @Sendable reminders in
                continuation.resume(returning: Self.lifeAdminReminders(from: reminders ?? []))
            }
        }
    }

    /// Picks up to six reminders, preferring life-admin ones. `nonisolated` because EventKit
    /// delivers its results off the main thread.
    nonisolated static func lifeAdminReminders(from reminders: [EKReminder]) -> [ImportedReminder] {
        let adminKeywords = [
            "bill", "pay", "renew", "passport", "visa", "license", "doctor",
            "dentist", "tax", "car", "insurance", "flight", "warranty",
            "فاتورة", "دفع", "تجديد", "جواز", "تأشيرة", "رخصة", "طبيب",
            "دكتور", "ضريبة", "سيارة", "تأمين", "رحلة", "ضمان"
        ]
        let filtered = reminders.filter { r in
            let lower = (r.title ?? "").lowercased()
            return adminKeywords.contains { lower.contains($0) }
        }

        return (filtered.isEmpty ? reminders : filtered).prefix(6).map { r in
            let safeTitle = (r.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ImportedReminder(
                id: r.calendarItemIdentifier,
                title: safeTitle.isEmpty ? String(localized: "Reminder") : safeTitle,
                dueDate: r.dueDateComponents?.date,
                isCompleted: r.isCompleted
            )
        }
    }
}

// MARK: - Apple Watch Connectivity Bridge

final class WatchBridge: NSObject, WCSessionDelegate, ObservableObject, @unchecked Sendable {
    static let shared = WatchBridge()

    @Published var isSupported: Bool = false
    @Published var isPaired: Bool = false
    @Published var isWatchAppInstalled: Bool = false
    @Published var lastSyncTimestamp: Date? = nil

    private override init() {
        super.init()
        isSupported = WCSession.isSupported()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
        }
        if session.activationState == .notActivated {
            session.activate()
        }
    }

    /// Syncs urgent life admin alerts and recent documents to Apple Watch glance/complication.
    func syncVaultToWatch(urgentCount: Int, expiringSoonTitles: [String], todayTotalSpent: String? = nil) {
        guard !DecoySessionState.shared.isDecoy else { return }
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        let context: [String: Any] = [
            "urgentCount": urgentCount,
            "expiringSoonTitles": expiringSoonTitles,
            "todayTotalSpent": todayTotalSpent ?? "$0.00",
            "lastSync": Date().timeIntervalSince1970
        ]

        do {
            try session.updateApplicationContext(context)
            DispatchQueue.main.async {
                self.lastSyncTimestamp = Date()
            }
        } catch {
            print("[WatchBridge] Error updating Watch context: \(error)")
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        DispatchQueue.main.async { [weak self] in
            self?.isPaired = paired
            self?.isWatchAppInstalled = installed
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
}

// MARK: - Smart Email / Invoice Ingestion Parser

struct EmailIngestionResult: Sendable {
    let sender: String?
    let subject: String?
    let detectedAmount: String?
    let detectedDate: String?
    let confirmationNumber: String?
    let bodyText: String
    let inferredLens: String
}

enum EmailConnector {
    /// Parses an incoming forwarded email or receipt text into a structured document.
    static func parseEmailText(_ text: String) -> EmailIngestionResult {
        let lines = text.components(separatedBy: .newlines)
        var sender: String?
        var subject: String?
        var confirmationNumber: String?

        // 1. Detect headers like "From:", "Subject:"
        for line in lines.prefix(15) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("from:") {
                sender = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("subject:") {
                subject = trimmed.dropFirst(8).trimmingCharacters(in: .whitespaces)
            }
        }

        // 2. Detect Confirmation / Order #
        let codePattern = #"(?i)\b(?:order|confirmation|booking|invoice|ticket|ref)[\s#:]*([A-Z0-9-]{5,20})\b"#
        if let regex = try? NSRegularExpression(pattern: codePattern) {
            let ns = text as NSString
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges >= 2 {
                confirmationNumber = ns.substring(with: match.range(at: 1))
            }
        }

        // 3. Detect Amount
        let amountPattern = #"(?:[$€£¥₹]|SAR|AED|USD|EUR)\s*([0-9]{1,3}(?:[,\.][0-9]{3})*(?:[,\.][0-9]{2}))"#
        var detectedAmount: String?
        if let regex = try? NSRegularExpression(pattern: amountPattern, options: [.caseInsensitive]) {
            let ns = text as NSString
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                detectedAmount = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
            }
        }

        // 4. Detect Date
        let datePattern = #"\b(\d{1,2}[-\/\.]\d{1,2}[-\/\.]\d{2,4}|\d{4}[-\/\.]\d{1,2}[-\/\.]\d{1,2})\b"#
        var detectedDate: String?
        if let regex = try? NSRegularExpression(pattern: datePattern) {
            let ns = text as NSString
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                detectedDate = ns.substring(with: match.range)
            }
        }

        // 5. Inferred Lens (bilingual EN + AR)
        let lower = text.lowercased()
        let lens: String
        if lower.contains("flight") || lower.contains("boarding") || lower.contains("airline") || lower.contains("hotel") ||
            lower.contains("رحلة") || lower.contains("طيران") || lower.contains("فندق") || lower.contains("حجز") {
            lens = "TRAVEL"
        } else if lower.contains("prescription") || lower.contains("doctor") || lower.contains("clinic") || lower.contains("pharmacy") ||
            lower.contains("وصفة") || lower.contains("طبيب") || lower.contains("عيادة") || lower.contains("صيدلية") || lower.contains("مستشفى") {
            lens = "HEALTH"
        } else if lower.contains("invoice") || lower.contains("receipt") || lower.contains("payment") || lower.contains("total") || lower.contains("order") ||
            lower.contains("فاتورة") || lower.contains("إيصال") || lower.contains("دفع") || lower.contains("طلب") || lower.contains("تحويل") {
            lens = "MONEY"
        } else if lower.contains("contract") || lower.contains("agreement") || lower.contains("license") || lower.contains("policy") ||
            lower.contains("عقد") || lower.contains("رخصة") || lower.contains("تأمين") || lower.contains("جواز") || lower.contains("هوية") {
            lens = "BUREAUCRACY"
        } else {
            lens = "GENERAL"
        }

        return EmailIngestionResult(
            sender: sender,
            subject: subject,
            detectedAmount: detectedAmount,
            detectedDate: detectedDate,
            confirmationNumber: confirmationNumber,
            bodyText: text,
            inferredLens: lens
        )
    }
}

// MARK: - Apple Notes & Messages Bridge

enum NotesAndMessagesBridge {
    /// Formats a complete structured markdown note suitable for Apple Notes or Messages.
    static func formatNote(title: String, summary: String?, metadata: [(String, String)], ocrText: String?, notes: String?) -> String {
        var parts: [String] = []
        parts.append("# \(title)")
        if let summary, !summary.isEmpty {
            parts.append("\n\(summary)")
        }
        if !metadata.isEmpty {
            parts.append("\n## Key Details")
            for (k, v) in metadata {
                parts.append("• **\(k)**: \(v)")
            }
        }
        if let notes, !notes.isEmpty {
            parts.append("\n## User Notes\n\(notes)")
        }
        if let ocrText, !ocrText.isEmpty {
            parts.append("\n## Recognized Document Text\n\(ocrText)")
        }
        return parts.joined(separator: "\n")
    }

    /// Formats an SMS / iMessage summary.
    static func formatMessage(title: String, total: String?, date: String?, ref: String?) -> String {
        var str = "📄 Nemory Document: \(title)"
        if let total { str += "\n💰 Total: \(total)" }
        if let date { str += "\n📅 Date: \(date)" }
        if let ref { str += "\n🔢 Ref: \(ref)" }
        return str
    }
}

// MARK: - Apple Calendar Connector

@MainActor
final class CalendarConnector: NSObject, ObservableObject {
    static let shared = CalendarConnector()

    private let eventStore = EKEventStore()
    @Published var isAuthorized = false
    @Published var authorizationStatus: String = String(localized: "Checking…")
    @Published var upcomingEvents: [UpcomingLifeEvent] = []
    @Published var isLoading = false

    struct UpcomingLifeEvent: Identifiable, Sendable {
        let id: String
        let title: String
        let startDate: Date
        let endDate: Date
        let location: String?
        let matchedCategory: String
        let suggestedLens: String
    }

    override init() {
        super.init()
        checkAuthorization()
        if !isAuthorized && isDemoModeEnabled && !DecoySessionState.shared.isDecoy {
            self.upcomingEvents = demoEvents()
        }
    }

    func checkAuthorization() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .authorized, .fullAccess:
            isAuthorized = true
            authorizationStatus = String(localized: "Connected")
        case .denied, .restricted:
            isAuthorized = false
            authorizationStatus = String(localized: "Access Denied")
        case .notDetermined:
            isAuthorized = false
            authorizationStatus = String(localized: "Not Connected")
        case .writeOnly:
            isAuthorized = true
            authorizationStatus = String(localized: "Write Only")
        @unknown default:
            isAuthorized = false
            authorizationStatus = String(localized: "Unknown")
        }
    }

    func requestAccess() async -> Bool {
        let granted: Bool = await withCheckedContinuation { continuation in
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToEvents { [weak self] granted, error in
                    Task { @MainActor in
                        self?.isAuthorized = granted
                        self?.authorizationStatus = granted ? String(localized: "Connected") : (error != nil ? String(localized: "Error") : String(localized: "Access Denied"))
                        continuation.resume(returning: granted)
                    }
                }
            } else {
                eventStore.requestAccess(to: .event) { [weak self] granted, error in
                    Task { @MainActor in
                        self?.isAuthorized = granted
                        self?.authorizationStatus = granted ? String(localized: "Connected") : (error != nil ? String(localized: "Error") : String(localized: "Access Denied"))
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
        return granted
    }

    private var isDemoModeEnabled: Bool {
        UserDefaults.standard.bool(forKey: "nemory_demo_mode")
    }

    func fetchUpcomingEvents() async -> [UpcomingLifeEvent] {
        guard !DecoySessionState.shared.isDecoy else {
            self.upcomingEvents = []
            return []
        }

        checkAuthorization()
        if !isAuthorized {
            let granted = await requestAccess()
            guard granted else {
                let fallback = isDemoModeEnabled ? demoEvents() : []
                self.upcomingEvents = fallback
                return fallback
            }
        }

        isLoading = true
        defer { isLoading = false }

        let start = Date()
        let end = Calendar.current.date(byAdding: .day, value: 30, to: start) ?? start.addingTimeInterval(30 * 86400)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let rawEvents = eventStore.events(matching: predicate)

        if rawEvents.isEmpty {
            let fallback = isDemoModeEnabled ? demoEvents() : []
            self.upcomingEvents = fallback
            return fallback
        }

        let mapped = rawEvents.compactMap { e -> UpcomingLifeEvent? in
            guard let startDate = e.startDate else { return nil }
            let endDate = e.endDate ?? startDate
            let title = (e.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let safeTitle = title.isEmpty ? String(localized: "Event") : title
            let (category, lens) = categorizeEventTitle(safeTitle)
            let safeId = e.eventIdentifier ?? "\(safeTitle)-\(Int(startDate.timeIntervalSince1970))"
            return UpcomingLifeEvent(
                id: safeId,
                title: safeTitle,
                startDate: startDate,
                endDate: endDate,
                location: e.location,
                matchedCategory: category,
                suggestedLens: lens
            )
        }

        let sorted = mapped.sorted { $0.startDate < $1.startDate }
        self.upcomingEvents = sorted
        return sorted
    }

    private func loadInitialEvents() {
        guard !DecoySessionState.shared.isDecoy else {
            self.upcomingEvents = []
            return
        }
        if isAuthorized {
            Task {
                _ = await fetchUpcomingEvents()
            }
        } else {
            self.upcomingEvents = isDemoModeEnabled ? demoEvents() : []
        }
    }

    private func categorizeEventTitle(_ title: String) -> (String, String) {
        let lower = title.lowercased()
        if lower.contains("flight") || lower.contains("airline") || lower.contains("airport") || lower.contains("trip") ||
            lower.contains("رحلة") || lower.contains("طيران") || lower.contains("مطار") {
            return (String(localized: "Travel & Flights"), "TRAVEL")
        } else if lower.contains("hotel") || lower.contains("stay") || lower.contains("airbnb") || lower.contains("booking") ||
            lower.contains("فندق") || lower.contains("حجز") {
            return (String(localized: "Lodging & Stay"), "TRAVEL")
        } else if lower.contains("doctor") || lower.contains("dentist") || lower.contains("clinic") || lower.contains("prescription") ||
            lower.contains("طبيب") || lower.contains("دكتور") || lower.contains("عيادة") || lower.contains("مستشفى") {
            return (String(localized: "Health & Medical"), "HEALTH")
        } else if lower.contains("car") || lower.contains("vehicle") || lower.contains("service") || lower.contains("oil") ||
            lower.contains("سيارة") || lower.contains("صيانة") {
            return (String(localized: "Automotive"), "MONEY")
        } else if lower.contains("renew") || lower.contains("passport") || lower.contains("visa") || lower.contains("license") ||
            lower.contains("تجديد") || lower.contains("جواز") || lower.contains("تأشيرة") || lower.contains("رخصة") {
            return (String(localized: "Identity & Bureaucracy"), "BUREAUCRACY")
        } else if lower.contains("tax") || lower.contains("bill") || lower.contains("payment") || lower.contains("insurance") ||
            lower.contains("فاتورة") || lower.contains("دفع") || lower.contains("تأمين") || lower.contains("ضريبة") {
            return (String(localized: "Finance & Insurance"), "MONEY")
        } else {
            return (String(localized: "Life Admin Event"), "GENERAL")
        }
    }

    private func demoEvents() -> [UpcomingLifeEvent] {
        let now = Date()
        return [
            UpcomingLifeEvent(
                id: "demo-event-1",
                title: "Emirates Flight EK 203 to JFK",
                startDate: now.addingTimeInterval(3 * 86400),
                endDate: now.addingTimeInterval(3 * 86400 + 46800),
                location: "Dubai Intl (DXB) Terminal 3",
                matchedCategory: "Travel & Flights",
                suggestedLens: "TRAVEL"
            ),
            UpcomingLifeEvent(
                id: "demo-event-2",
                title: "Vehicle Registration & Insurance Renewal",
                startDate: now.addingTimeInterval(12 * 86400),
                endDate: now.addingTimeInterval(12 * 86400 + 3600),
                location: "Department of Motor Vehicles",
                matchedCategory: "Automotive & Insurance",
                suggestedLens: "MONEY"
            ),
            UpcomingLifeEvent(
                id: "demo-event-3",
                title: "Dr. Marcus Vance — Annual Medical Checkup",
                startDate: now.addingTimeInterval(18 * 86400),
                endDate: now.addingTimeInterval(18 * 86400 + 3600),
                location: "Metropolitan Health Clinic",
                matchedCategory: "Health & Medical",
                suggestedLens: "HEALTH"
            )
        ]
    }
}

// MARK: - Smart Clipboard Sentry

@MainActor
final class ClipboardWatcher: ObservableObject {
    static let shared = ClipboardWatcher()

    @Published var activeSnippet: ClipboardSnippet?
    @Published var lastIgnoredText: String = ""

    struct ClipboardSnippet: Identifiable, Sendable {
        let id: String
        let rawText: String
        let category: String
        let displayTitle: String
        let actionHint: String
        let lens: String
    }

    func checkClipboard() {
        guard !DecoySessionState.shared.isDecoy else {
            activeSnippet = nil
            return
        }
        guard UIPasteboard.general.hasStrings,
              let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clip.isEmpty,
              clip.count >= 4,
              clip != lastIgnoredText else {
            return
        }

        let lower = clip.lowercased()

        // 1. Booking code / PNR / Ticket Number
        if let match = clip.range(of: #"(?:booking|confirmation|ref|pnr|order|ticket|etkt)\s*[:#]?\s*([A-Z0-9-]{5,14})"#, options: [.regularExpression, .caseInsensitive]) {
            let code = String(clip[match])
            activeSnippet = ClipboardSnippet(
                id: UUID().uuidString,
                rawText: clip,
                category: "Reference Code",
                displayTitle: "\(code.uppercased())",
                actionHint: "Tap to save confirmation to Travel or Money lens",
                lens: lower.contains("flight") || lower.contains("hotel") ? "TRAVEL" : "MONEY"
            )
        }
        // 2. Pricing / Total Amount
        else if let match = clip.range(of: #"(?:\b(?:usd|eur|gbp|aed|sar|egp)\b|\$|€|£)\s*[0-9]+(?:[.,][0-9]{2})?"#, options: [.regularExpression, .caseInsensitive]) {
            let amount = String(clip[match])
            activeSnippet = ClipboardSnippet(
                id: UUID().uuidString,
                rawText: clip,
                category: "Expense / Bill",
                displayTitle: "Invoice: \(amount)",
                actionHint: "Tap to record receipt in Money lens",
                lens: "MONEY"
            )
        }
        // 3. Web URL / Invoice Link
        else if clip.range(of: #"\b(?:https?://[^\s]+)"#, options: [.regularExpression]) != nil {
            let urlHost = URL(string: clip)?.host ?? "Web Link"
            activeSnippet = ClipboardSnippet(
                id: UUID().uuidString,
                rawText: clip,
                category: "Document Link",
                displayTitle: "\(urlHost)",
                actionHint: "Tap to bookmark in Nemory Vault",
                lens: "GENERAL"
            )
        }
        // 4. Copied Multi-Line Note
        else if clip.count > 25 {
            let firstLine = clip.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? "Copied Note"
            activeSnippet = ClipboardSnippet(
                id: UUID().uuidString,
                rawText: clip,
                category: "Clipboard Note",
                displayTitle: String(firstLine.prefix(30)),
                actionHint: "Tap to save into encrypted vault",
                lens: "GENERAL"
            )
        }
    }

    func dismiss() {
        if let s = activeSnippet {
            lastIgnoredText = s.rawText
        }
        activeSnippet = nil
    }
}

// MARK: - Document Card Thumbnail Generator

enum DocumentCardRenderer {
    /// Dynamically draws a visual card thumbnail representing any text, email, or clipboard document.
    @MainActor
    static func renderCard(title: String, category: String, metadata: [(String, String)], accentColor: UIColor) -> UIImage {
        let size = CGSize(width: 800, height: 1000)
        let renderer = UIGraphicsImageRenderer(size: size)

        return renderer.image { ctx in
            let bounds = CGRect(origin: .zero, size: size)

            // 1. Dark Gradient Background
            let colors = [
                UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0).cgColor,
                UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0).cgColor
            ] as CFArray
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
                ctx.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }

            // 2. Top Color Banner / Accent Stripe
            let bannerRect = CGRect(x: 40, y: 40, width: size.width - 80, height: 8)
            let bannerPath = UIBezierPath(roundedRect: bannerRect, cornerRadius: 4)
            accentColor.setFill()
            bannerPath.fill()

            // 3. Category Chip
            let chipRect = CGRect(x: 40, y: 64, width: 220, height: 36)
            let chipPath = UIBezierPath(roundedRect: chipRect, cornerRadius: 18)
            accentColor.withAlphaComponent(0.2).setFill()
            chipPath.fill()

            let chipFont = UIFont.systemFont(ofSize: 14, weight: .bold)
            let chipAttrs: [NSAttributedString.Key: Any] = [
                .font: chipFont,
                .foregroundColor: accentColor
            ]
            let chipText = category.uppercased()
            let chipSize = chipText.size(withAttributes: chipAttrs)
            chipText.draw(at: CGPoint(x: 40 + (220 - chipSize.width) / 2, y: 64 + (36 - chipSize.height) / 2), withAttributes: chipAttrs)

            // 4. Document Title
            let titleFont = UIFont.systemFont(ofSize: 32, weight: .heavy)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: UIColor.white
            ]
            let titleRect = CGRect(x: 40, y: 120, width: size.width - 80, height: 90)
            (title as NSString).draw(in: titleRect, withAttributes: titleAttrs)

            // 5. Divider
            ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.12).cgColor)
            ctx.cgContext.setLineWidth(1.5)
            ctx.cgContext.move(to: CGPoint(x: 40, y: 225))
            ctx.cgContext.addLine(to: CGPoint(x: size.width - 40, y: 225))
            ctx.cgContext.strokePath()

            // 6. Metadata Rows
            var currentY: CGFloat = 250
            let keyFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
            let valFont = UIFont.systemFont(ofSize: 20, weight: .bold)

            for (key, val) in metadata.prefix(6) {
                // Card for each key-value
                let rowRect = CGRect(x: 40, y: currentY, width: size.width - 80, height: 75)
                let rowPath = UIBezierPath(roundedRect: rowRect, cornerRadius: 12)
                UIColor.white.withAlphaComponent(0.04).setFill()
                rowPath.fill()

                let keyAttrs: [NSAttributedString.Key: Any] = [
                    .font: keyFont,
                    .foregroundColor: UIColor.lightGray
                ]
                (key.uppercased() as NSString).draw(at: CGPoint(x: 58, y: currentY + 12), withAttributes: keyAttrs)

                let valAttrs: [NSAttributedString.Key: Any] = [
                    .font: valFont,
                    .foregroundColor: UIColor.white
                ]
                (val as NSString).draw(at: CGPoint(x: 58, y: currentY + 36), withAttributes: valAttrs)

                currentY += 90
            }

            // 7. Security / Privacy Footnote
            let footerText = "🔒 NEMORY SECURE VAULT • ON-DEVICE ENCRYPTED"
            let footerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: UIColor.systemGreen
            ]
            let footerSize = (footerText as NSString).size(withAttributes: footerAttrs)
            (footerText as NSString).draw(at: CGPoint(x: (size.width - footerSize.width) / 2, y: size.height - 60), withAttributes: footerAttrs)
        }
    }
}

// MARK: - Today Life Pulse Engine

@MainActor
final class LifePulseEngine: ObservableObject {
    static let shared = LifePulseEngine()

    @Published var upcomingEventsCount: Int = 0
    @Published var nextEvent: CalendarConnector.UpcomingLifeEvent?
    @Published var pendingRemindersCount: Int = 0
    @Published var expiringSoonCount: Int = 0
    @Published var proactiveInsight: String = String(localized: "Vault is healthy & synchronized")

    func refresh(calendarEvents: [CalendarConnector.UpcomingLifeEvent], reminders: [RemindersConnector.ImportedReminder], expiringCount: Int) {
        self.upcomingEventsCount = calendarEvents.count
        self.nextEvent = calendarEvents.first
        self.pendingRemindersCount = reminders.filter { !$0.isCompleted }.count
        self.expiringSoonCount = expiringCount

        if let next = calendarEvents.first {
            let days = Calendar.current.dateComponents([.day], from: Date(), to: next.startDate).day ?? 0
            if days <= 1 {
                self.proactiveInsight = String(localized: "Upcoming tomorrow: \(next.title)")
            } else if days <= 7 {
                self.proactiveInsight = String(localized: "In \(days) days: \(next.title) (\(next.matchedCategory))")
            } else {
                self.proactiveInsight = String(localized: "Next scheduled: \(next.title)")
            }
        } else if expiringCount > 0 {
            self.proactiveInsight = String(localized: "\(expiringCount) documents expiring soon in your vault")
        } else if pendingRemindersCount > 0 {
            self.proactiveInsight = String(localized: "\(pendingRemindersCount) life admin reminders pending")
        } else {
            self.proactiveInsight = String(localized: "All documents up to date & protected on-device")
        }
    }
}

// MARK: - Automatic Foreground Ecosystem Sync

/// Automatically refreshes already-authorized Apple Calendar, Reminders, Apple Health,
/// Life Pulse, and Apple Watch data when the app becomes active (throttled to 15 min).
/// Never triggers unsolicited permission dialogs and fails closed in Decoy Mode.
@MainActor
final class AutoEcosystemSyncManager: ObservableObject {
    static let shared = AutoEcosystemSyncManager()

    private static let autoSyncKey = "nemory_auto_sync_enabled"

    @Published var isAutoSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isAutoSyncEnabled, forKey: Self.autoSyncKey)
        }
    }
    @Published var isSyncing: Bool = false
    @Published var lastAutoSyncDate: Date? = nil
    @Published var lastAutoImportBanner: String? = nil

    private let minIntervalSeconds: TimeInterval = 15 * 60

    private init() {
        if UserDefaults.standard.object(forKey: Self.autoSyncKey) == nil {
            self.isAutoSyncEnabled = true
        } else {
            self.isAutoSyncEnabled = UserDefaults.standard.bool(forKey: Self.autoSyncKey)
        }
    }

    func syncIfNeeded(force: Bool = false) {
        guard isAutoSyncEnabled || force else { return }
        guard !DecoySessionState.shared.isDecoy else { return }
        guard !isSyncing else { return }
        if !force, let last = lastAutoSyncDate, Date().timeIntervalSince(last) < minIntervalSeconds {
            return
        }

        Task {
            await performSync()
        }
    }

    func performSync() async {
        guard !DecoySessionState.shared.isDecoy else { return }
        guard !isSyncing else { return }
        isSyncing = true
        LaunchDiagnostics.shared.beginTracking()
        defer {
            isSyncing = false
            LaunchDiagnostics.shared.markHealthyIfIdle()
        }

        // 0. Silently scan newest unscanned Camera photos & Screenshots (already authorized only — never prompts)
        LaunchDiagnostics.mark("10:photo_scan")
        let newlyImportedPhotos = await PhotoLibraryScanner.shared.scanLatestPhotosSilently(maxAssets: 15)
        if newlyImportedPhotos > 0 {
            lastAutoImportBanner = String(localized: "Auto-imported \(newlyImportedPhotos) new items from Photos")
        }

        // 1. Calendar (only if already authorized)
        LaunchDiagnostics.mark("11:calendar_sync")
        let calendar = CalendarConnector.shared
        calendar.checkAuthorization()
        let events: [CalendarConnector.UpcomingLifeEvent] = calendar.isAuthorized
            ? await calendar.fetchUpcomingEvents()
            : []

        // 2. Reminders (only if already authorized)
        LaunchDiagnostics.mark("12:reminders_sync")
        let remindersConnector = RemindersConnector.shared
        remindersConnector.checkAuthorization()
        let reminders: [RemindersConnector.ImportedReminder] = remindersConnector.isAuthorized
            ? await remindersConnector.fetchLifeAdminReminders()
            : []

        // 3. Apple Health (only if already authorized)
        let health = HealthKitConnector.shared
        if health.isAuthorized && health.isHealthKitAvailable {
            await health.fetchLatestVitals()
        }

        guard !DecoySessionState.shared.isDecoy else { return }

        // 4. Refresh Today Life Pulse + sync real expiring items to Apple Watch
        let bridge = IosVaultBridge.shared
        let expiringTitles: [String] = await withCheckedContinuation { continuation in
            bridge.loadBriefing { snapshot in
                let titles = snapshot?.expiringSoon.map { $0.title } ?? []
                continuation.resume(returning: titles)
            }
        }

        guard !DecoySessionState.shared.isDecoy else { return }

        LifePulseEngine.shared.refresh(
            calendarEvents: events,
            reminders: reminders,
            expiringCount: expiringTitles.count
        )

        let watch = WatchBridge.shared
        if watch.isPaired {
            watch.syncVaultToWatch(
                urgentCount: expiringTitles.count,
                expiringSoonTitles: Array(expiringTitles.prefix(5))
            )
        }

        lastAutoSyncDate = Date()
    }
}


