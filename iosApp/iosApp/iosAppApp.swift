import SwiftUI

@main
struct iosAppApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var lockManager = VaultSecurityLockManager.shared

    init() {
        AppleIntelligenceBridge.shared.register()
        WatchBridge.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                HomeView()
                    .blur(radius: (scenePhase != .active && lockManager.isPrivacyBlurEnabled) ? 18 : 0)

                if lockManager.isLocked {
                    VaultLockOverlayView(lockManager: lockManager)
                        .transition(.opacity)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    lockManager.lockIfEnabled()
                } else if newPhase == .active {
                    AutoEcosystemSyncManager.shared.syncIfNeeded()
                }
            }
            .onAppear {
                AutoEcosystemSyncManager.shared.syncIfNeeded()
            }
        }
    }
}
