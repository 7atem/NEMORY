import Foundation
import SwiftUI
import UIKit

/// Lightweight on-device startup breadcrumb recorder and Safe Mode guard.
/// Records each startup milestone synchronously to UserDefaults and captures any uncaught
/// Objective-C NSException so if a physical device crashes right after opening, the next launch
/// stays open in Safe Mode and displays the exact last step reached.
@MainActor
final class LaunchDiagnostics: ObservableObject {
    static let shared = LaunchDiagnostics()

    nonisolated private static let inFlightKey = "nemory_diag_in_flight"
    nonisolated private static let lastStepKey = "nemory_diag_last_step"
    private static let lastExceptionKey = "nemory_diag_last_exception"
    private static let crashCountKey = "nemory_diag_crash_count"

    @Published var isSafeMode: Bool = false
    @Published var previousCrashStep: String? = nil
    @Published var previousException: String? = nil

    private var healthyTimer: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        let wasInFlight = defaults.bool(forKey: Self.inFlightKey)
        let savedStep = defaults.string(forKey: Self.lastStepKey)
        let savedEx = defaults.string(forKey: Self.lastExceptionKey)

        if wasInFlight {
            let count = defaults.integer(forKey: Self.crashCountKey) + 1
            defaults.set(count, forKey: Self.crashCountKey)
            self.isSafeMode = true
            self.previousCrashStep = savedStep ?? "unknown"
            self.previousException = savedEx
        }

        // Install Obj-C uncaught exception handler to record NSException name & reason before abort.
        NSSetUncaughtExceptionHandler { exception in
            let summary = "\(exception.name.rawValue): \(exception.reason ?? "no reason")"
            let topFrames = exception.callStackSymbols.prefix(6).joined(separator: "\n")
            let d = UserDefaults.standard
            d.set("\(summary)\n\(topFrames)", forKey: "nemory_diag_last_exception")
            d.synchronize()
        }

        if !self.isSafeMode {
            defaults.set(true, forKey: Self.inFlightKey)
            defaults.removeObject(forKey: Self.lastExceptionKey)
            defaults.set("1:app_init", forKey: Self.lastStepKey)
            defaults.synchronize()
        }
    }

    nonisolated static func mark(_ step: String) {
        let d = UserDefaults.standard
        if d.bool(forKey: inFlightKey) {
            d.set(step, forKey: lastStepKey)
            d.synchronize()
        }
    }

    func scheduleHealthyMark() {
        guard !isSafeMode else { return }
        healthyTimer?.cancel()
        healthyTimer = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            let d = UserDefaults.standard
            d.set("13:healthy", forKey: Self.lastStepKey)
            d.set(false, forKey: Self.inFlightKey)
            d.set(0, forKey: Self.crashCountKey)
            d.synchronize()
        }
    }

    func exitSafeMode() {
        let d = UserDefaults.standard
        d.set(false, forKey: Self.inFlightKey)
        d.set(0, forKey: Self.crashCountKey)
        d.removeObject(forKey: Self.lastExceptionKey)
        d.synchronize()
        isSafeMode = false
        previousCrashStep = nil
        previousException = nil
    }

    var diagnosticSummary: String {
        var lines: [String] = []
        lines.append("Nemory iOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("iOS \(UIDevice.current.systemVersion) • \(UIDevice.current.model)")
        lines.append("Last step: \(previousCrashStep ?? "unknown")")
        if let ex = previousException, !ex.isEmpty {
            lines.append("Exception: \(ex)")
        }
        return lines.joined(separator: "\n")
    }
}
