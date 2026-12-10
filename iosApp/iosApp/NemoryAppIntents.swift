import SwiftUI
import AppIntents
import shared
import UIKit

extension Notification.Name {
    static let nemoryOpenCapture = Notification.Name("nemoryOpenCapture")
    static let nemoryOpenBrain = Notification.Name("nemoryOpenBrain")
}

// MARK: - 0. Quick Scan Document Intent (iPhone 16 Pro Action Button + Siri)

struct QuickScanDocumentIntent: AppIntent {
    static var title: LocalizedStringResource { "Scan Document in Nemory" }
    static var description: IntentDescription { IntentDescription("Opens Nemory straight to document capture for receipts, boarding passes, prescriptions, and IDs.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !DecoySessionState.shared.isDecoy else {
            return .result(dialog: "Open Nemory to capture a document.")
        }
        NotificationCenter.default.post(name: .nemoryOpenCapture, object: nil)
        return .result(dialog: "Opening Nemory capture.")
    }
}

// MARK: - 1. Show Flight Gate Pass Intent

struct ShowGatePassIntent: AppIntent {
    static var title: LocalizedStringResource { "Show Flight Gate Pass" }
    static var description: IntentDescription { IntentDescription("Opens your active flight boarding pass with boosted brightness.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !DecoySessionState.shared.isDecoy else {
            return .result(dialog: "No active boarding passes found.")
        }
        await TripClusteringEngine.shared.loadFromVault()
        guard let flight = TripClusteringEngine.shared.activeTrip?.flightItems.first else {
            return .result(dialog: "No saved boarding passes found in your vault yet. Scan a flight pass to enable Gate Pass.")
        }
        let flightNo = flight.flightNumber ?? flight.title
        let origin = flight.originCode ?? "DEP"
        let destination = flight.destinationCode ?? "ARR"
        let gate = flight.gate ?? "—"
        let seat = flight.seat ?? "—"
        LiveActivityManager.shared.startFlightLiveActivity(
            flightNumber: flightNo,
            origin: origin,
            destination: destination,
            gate: gate,
            seat: seat
        )
        return .result(dialog: "Showing your \(flightNo) boarding pass (\(origin) to \(destination), Gate \(gate), Seat \(seat)).")
    }
}

// MARK: - 2. Log Medication Dose Intent

struct LogMedicationDoseIntent: AppIntent {
    static var title: LocalizedStringResource { "Log Medication Dose" }
    static var description: IntentDescription { IntentDescription("Logs your daily prescription or supplement dose in Nemory.") }
    static var openAppWhenRun: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !DecoySessionState.shared.isDecoy else {
            return .result(dialog: "Open Nemory to log a medication dose.")
        }
        let firstHealthId: (id: String, title: String)? = await withCheckedContinuation { continuation in
            final class Once: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func claim() -> Bool {
                    lock.lock(); defer { lock.unlock() }
                    if done { return false }
                    done = true
                    return true
                }
            }
            let once = Once()
            IosVaultBridge.shared.startObservingItems { loaded in
                if once.claim() {
                    let med = loaded.first { $0.lensTags.contains("HEALTH") }
                    continuation.resume(returning: med.map { ($0.id, $0.title) })
                }
            }
        }
        if let firstHealthId {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            let doseKey = "nemory_dose_\(firstHealthId.id)_\(fmt.string(from: Date()))"
            UserDefaults.standard.set(true, forKey: doseKey)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return .result(dialog: "Logged today's dose for \(firstHealthId.title) in Nemory.")
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return .result(dialog: "No saved prescriptions found yet. Add a medication in the Health Hub first.")
    }
}

// MARK: - 3. Track Package Delivery Intent

struct TrackDeliveryIntent: AppIntent {
    static var title: LocalizedStringResource { "Track Package Delivery" }
    static var description: IntentDescription { IntentDescription("Checks the arrival estimate for your incoming order.") }
    static var openAppWhenRun: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !DecoySessionState.shared.isDecoy else {
            return .result(dialog: "No active deliveries found in your vault.")
        }
        await DeliveriesTrackerEngine.shared.loadFromVault()
        guard let active = DeliveriesTrackerEngine.shared.activeDeliveries.first else {
            return .result(dialog: "No active deliveries found in your vault.")
        }

        return .result(dialog: "\(active.title) is currently \(active.status.rawValue). Estimated arrival: \(active.estimatedDelivery).")
    }
}

// MARK: - 4. Search Nemory Vault Intent

struct SearchVaultIntent: AppIntent {
    static var title: LocalizedStringResource { "Search Nemory Vault" }
    static var description: IntentDescription { IntentDescription("Searches your secure on-device documents and intelligence.") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Query", description: "Keyword or document name to search")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !DecoySessionState.shared.isDecoy else {
            return .result(dialog: "Open Nemory to search.")
        }
        NotificationCenter.default.post(name: .nemoryOpenBrain, object: nil)
        return .result(dialog: "Opening Nemory Brain for \"\(query)\".")
    }
}

// MARK: - 5. System App Shortcuts Provider

struct NemoryShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickScanDocumentIntent(),
            phrases: [
                "Scan document in \(.applicationName)",
                "Capture receipt in \(.applicationName)",
                "Quick scan with \(.applicationName)"
            ],
            shortTitle: "Quick Scan",
            systemImageName: "doc.viewfinder.fill"
        )

        AppShortcut(
            intent: ShowGatePassIntent(),
            phrases: [
                "Show my gate pass in \(.applicationName)",
                "Open boarding pass in \(.applicationName)",
                "Show flight pass in \(.applicationName)"
            ],
            shortTitle: "Gate Pass",
            systemImageName: "airplane.departure"
        )

        AppShortcut(
            intent: LogMedicationDoseIntent(),
            phrases: [
                "Log medication in \(.applicationName)",
                "Take my medicine in \(.applicationName)",
                "I took my pills in \(.applicationName)"
            ],
            shortTitle: "Log Medicine",
            systemImageName: "pills.fill"
        )

        AppShortcut(
            intent: TrackDeliveryIntent(),
            phrases: [
                "Track my package in \(.applicationName)",
                "Where is my package in \(.applicationName)",
                "Check delivery in \(.applicationName)"
            ],
            shortTitle: "Track Delivery",
            systemImageName: "box.truck.fill"
        )

        AppShortcut(
            intent: SearchVaultIntent(),
            phrases: [
                "Search vault in \(.applicationName)",
                "Find in \(.applicationName)"
            ],
            shortTitle: "Search Vault",
            systemImageName: "magnifyingglass"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .purple }
}

// MARK: - Siri Shortcuts Card View for In-App Dashboard

struct SiriShortcutsHubCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didTriggerSiriDemo = false
    @State private var feedbackMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.purple)
                    Text("SIRI SHORTCUTS & ACTION BUTTON")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color.purple)
                }
                Spacer()
                Text("HANDS-FREE")
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.purple.opacity(0.18), in: Capsule())
                    .foregroundStyle(Color.purple)
            }

            Text("Nemory exposes native App Shortcuts to Siri, Spotlight, and the iPhone Action Button with zero cloud communication.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                siriCommandRow(
                    phrase: "\"Hey Siri, show my gate pass in Nemory\"",
                    icon: "airplane.departure",
                    color: .blue
                ) {
                    Task {
                        _ = try? await ShowGatePassIntent().perform()
                        showFeedback("Opened Boarding Pass with boosted brightness!")
                    }
                }

                siriCommandRow(
                    phrase: "\"Hey Siri, log medication in Nemory\"",
                    icon: "pills.fill",
                    color: .red
                ) {
                    Task {
                        _ = try? await LogMedicationDoseIntent().perform()
                        showFeedback("Logged daily prescription dose!")
                    }
                }

                siriCommandRow(
                    phrase: "\"Hey Siri, track my package in Nemory\"",
                    icon: "box.truck.fill",
                    color: .orange
                ) {
                    Task {
                        _ = try? await TrackDeliveryIntent().perform()
                        showFeedback("Queried Amazon delivery arrival estimate!")
                    }
                }
            }

            if didTriggerSiriDemo {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text(feedbackMessage)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.purple.opacity(0.25), lineWidth: 0.8)
        )
    }

    private func siriCommandRow(
        phrase: String,
        icon: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.15))
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(color)
                }

                Text(phrase)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Image(systemName: "play.circle.fill")
                    .font(.caption)
                    .foregroundStyle(color)
            }
            .padding(8)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func showFeedback(_ msg: String) {
        feedbackMessage = msg
        if reduceMotion {
            didTriggerSiriDemo = true
        } else {
            withAnimation { didTriggerSiriDemo = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if reduceMotion {
                didTriggerSiriDemo = false
            } else {
                withAnimation { didTriggerSiriDemo = false }
            }
        }
    }
}
