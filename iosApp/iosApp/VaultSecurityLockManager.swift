import Foundation
import SwiftUI
import LocalAuthentication
import shared

/// Manages Face ID / Touch ID / Passcode App Lock, app-switcher privacy blur, and Decoy Mode on iOS.
@MainActor
final class VaultSecurityLockManager: ObservableObject {
    static let shared = VaultSecurityLockManager()

    @AppStorage("nemory_app_lock_enabled") var isAppLockEnabled: Bool = false
    @AppStorage("nemory_privacy_blur_enabled") var isPrivacyBlurEnabled: Bool = true

    @Published var isLocked: Bool = false
    @Published var isDecoyMode: Bool = false
    @Published var authErrorMessage: String? = nil

    private init() {
        isDecoyMode = DecoySessionState.shared.isDecoy
        if isAppLockEnabled {
            isLocked = true
        }
    }

    func lockIfEnabled() {
        if isAppLockEnabled {
            isLocked = true
        }
    }

    func setDecoyMode(_ enabled: Bool) {
        if enabled {
            DecoySessionState.shared.enterDecoyMode()
            IosVaultBridge.shared.clearForDecoyMode()
            ClipboardWatcher.shared.dismiss()
            CalendarConnector.shared.upcomingEvents = []
            HealthKitConnector.shared.resetVitals()
            LiveActivityManager.shared.stopAllActivities()
            SpendingAnalyticsEngine.shared.clear()
            TripClusteringEngine.shared.clear()
            DeliveriesTrackerEngine.shared.clear()
            WatchBridge.shared.syncVaultToWatch(urgentCount: 0, expiringSoonTitles: [])
        } else {
            DecoySessionState.shared.exitDecoyMode()
        }
        isDecoyMode = DecoySessionState.shared.isDecoy
    }

    func enterDecoyFromLockScreen() {
        setDecoyMode(true)
        authErrorMessage = nil
        isLocked = false
    }

    func unlock() {
        authErrorMessage = nil
        let reason = String(localized: "Unlock Nemory to access your encrypted vault.")
        Task {
            let context = LAContext()
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                authErrorMessage = error?.localizedDescription ?? String(localized: "Device authentication is unavailable.")
                return
            }
            do {
                let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                if success {
                    setDecoyMode(false)
                    isLocked = false
                }
            } catch {
                authErrorMessage = error.localizedDescription
            }
        }
    }
}

struct VaultLockOverlayView: View {
    @ObservedObject var lockManager: VaultSecurityLockManager

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text("Nemory is Locked")
                        .scaledFont(size: 24, weight: .bold)
                        .multilineTextAlignment(.center)
                    Text("Authenticate to access your private vault.")
                        .scaledFont(size: 15, weight: .regular)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)

                if let error = lockManager.authErrorMessage {
                    Text(error)
                        .scaledFont(size: 13, weight: .medium)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Button {
                    lockManager.unlock()
                } label: {
                    Label("Unlock Vault", systemImage: "faceid")
                        .scaledFont(size: 16, weight: .semibold)
                        .frame(maxWidth: 280, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("vaultUnlockButton")

                Button {
                    lockManager.enterDecoyFromLockScreen()
                } label: {
                    Text("Open Decoy Session")
                        .scaledFont(size: 14, weight: .medium)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)

                Spacer()
            }
        }
        .onAppear {
            lockManager.unlock()
        }
    }
}
