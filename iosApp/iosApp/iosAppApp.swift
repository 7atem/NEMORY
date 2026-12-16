import SwiftUI

@main
struct iosAppApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var lockManager = VaultSecurityLockManager.shared

    init() {
        AppleIntelligenceBridge.shared.register()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                HomeView()
                    .blur(radius: (scenePhase != .active && lockManager.isPrivacyBlurEnabled) ? 18 : 0)
                    .accessibilityHidden(lockManager.isLocked)

                if lockManager.isLocked {
                    VaultLockOverlayView(lockManager: lockManager)
                        .transition(.opacity)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    lockManager.lockIfEnabled()
                } else if newPhase == .active, !lockManager.isLocked {
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !lockManager.isLocked else { return }
                        AutoEcosystemSyncManager.shared.syncIfNeeded()
                    }
                }
            }
            .task {
                // Defer WatchConnectivity and background ecosystem sync until after the first UI frame renders.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                WatchBridge.shared.activate()
                if !lockManager.isLocked {
                    AutoEcosystemSyncManager.shared.syncIfNeeded()
                }
            }
        }
    }
}
