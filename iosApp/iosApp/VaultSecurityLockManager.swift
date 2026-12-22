import Foundation
import SwiftUI
import LocalAuthentication
import shared

/// Manages Face ID / Touch ID / Passcode App Lock, app-switcher privacy blur, and Decoy Mode on iOS.
@MainActor
final class VaultSecurityLockManager: ObservableObject {
    static let shared = VaultSecurityLockManager()

    private static let appLockKey = "nemory_app_lock_enabled"
    private static let privacyBlurKey = "nemory_privacy_blur_enabled"

    @Published var isAppLockEnabled: Bool {
        didSet { UserDefaults.standard.set(isAppLockEnabled, forKey: Self.appLockKey) }
    }
    @Published var isPrivacyBlurEnabled: Bool {
        didSet { UserDefaults.standard.set(isPrivacyBlurEnabled, forKey: Self.privacyBlurKey) }
    }

    @Published var isLocked: Bool = false
    @Published var isDecoyMode: Bool = false
    @Published var authErrorMessage: String? = nil

    private init() {
        let lockEnabled = UserDefaults.standard.bool(forKey: Self.appLockKey)
        let blurEnabled = UserDefaults.standard.object(forKey: Self.privacyBlurKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.privacyBlurKey)
        self.isAppLockEnabled = lockEnabled
        self.isPrivacyBlurEnabled = blurEnabled
        self.isDecoyMode = DecoySessionState.shared.isDecoy
        if lockEnabled {
            self.isLocked = true
        }
    }

    func lockIfEnabled() {
        if isAppLockEnabled {
            isLocked = true
        }
    }

    /// Requires Face ID / passcode before disabling App Lock so Decoy sessions cannot bypass lock.
    func requestSetAppLock(_ enabled: Bool) {
        if enabled {
            isAppLockEnabled = true
            return
        }
        guard isAppLockEnabled else { return }
        authenticate(reason: String(localized: "Authenticate to disable Nemory App Lock.")) { [weak self] ok in
            if ok {
                self?.isAppLockEnabled = false
            }
        }
    }

    /// Requires Face ID / passcode before exiting Decoy Mode when App Lock is enabled.
    func requestSetDecoyMode(_ enabled: Bool) {
        if enabled {
            setDecoyMode(true)
            return
        }
        if isAppLockEnabled && isDecoyMode {
            authenticate(reason: String(localized: "Authenticate to exit Decoy Mode and access your vault.")) { [weak self] ok in
                if ok {
                    self?.setDecoyMode(false)
                }
            }
        } else {
            setDecoyMode(false)
        }
    }

    private func authenticate(reason: String, onComplete: @escaping (Bool) -> Void) {
        authErrorMessage = nil
        Task {
            let context = LAContext()
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                authErrorMessage = error?.localizedDescription ?? String(localized: "Device authentication is unavailable.")
                onComplete(false)
                return
            }
            do {
                let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                onComplete(success)
            } catch {
                authErrorMessage = error.localizedDescription
                onComplete(false)
            }
        }
    }

    func setDecoyMode(_ enabled: Bool) {
        if enabled {
            DecoySessionState.shared.enterDecoyMode()
            IosVaultBridge.shared.clearForDecoyMode()
            PhotoLibraryScanner.shared.clearForDecoyMode()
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
            PhotoLibraryScanner.shared.refreshScanHistoryCount()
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
