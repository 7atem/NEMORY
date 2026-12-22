import SwiftUI

@main
struct iosAppApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var lockManager = VaultSecurityLockManager.shared
    @StateObject private var diagnostics = LaunchDiagnostics.shared

    init() {
        _ = LaunchDiagnostics.shared
        AppleIntelligenceBridge.shared.register()
        LaunchDiagnostics.mark("1b:bridge_registered")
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
                    diagnostics.markHealthy()
                    lockManager.lockIfEnabled()
                } else if newPhase == .active, !lockManager.isLocked, !diagnostics.isSafeMode {
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !lockManager.isLocked, !diagnostics.isSafeMode else { return }
                        LaunchDiagnostics.mark("9:autosync_active")
                        AutoEcosystemSyncManager.shared.syncIfNeeded()
                    }
                }
            }
            .task {
                diagnostics.scheduleHealthyMark()
                guard !diagnostics.isSafeMode else { return }
                // Defer WatchConnectivity and background ecosystem sync until after the first UI frame renders.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !diagnostics.isSafeMode else { return }
                LaunchDiagnostics.mark("8:watch_activate")
                WatchBridge.shared.activate()
                if !lockManager.isLocked {
                    LaunchDiagnostics.mark("9:autosync_task")
                    AutoEcosystemSyncManager.shared.syncIfNeeded()
                }
            }
        }
    }
}
