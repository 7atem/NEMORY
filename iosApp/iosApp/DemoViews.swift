import SwiftUI
import shared

// MARK: - Haptics

struct HapticsDemoView: View {
    private let bridge = IosHomeBridge.shared

    var body: some View {
        List {
            Section("Impact feedback") {
                Button("Light impact") { bridge.impactLight() }
                    .accessibilityIdentifier("hapticLight")
                Button("Medium impact") { bridge.impactMedium() }
                Button("Heavy impact") { bridge.impactHeavy() }
            }
            Section("Notification feedback") {
                Button("Success") { bridge.notifySuccess() }
                    .accessibilityIdentifier("hapticSuccess")
                Button("Error") { bridge.notifyError() }
            }
        }
        .navigationTitle("Haptics")
    }
}

// MARK: - Notifications

struct NotificationsDemoView: View {
    private let bridge = IosHomeBridge.shared
    @State private var permissionStatus: String = String(localized: "Unknown")

    var body: some View {
        List {
            Section("Permission") {
                Text("Status: \(permissionStatus)")
                    .accessibilityIdentifier("notificationPermissionStatus")
                Button("Request permission") {
                    bridge.requestNotificationPermission { granted in
                        permissionStatus = granted.boolValue
                            ? String(localized: "Granted")
                            : String(localized: "Denied")
                    }
                }
                .accessibilityIdentifier("requestNotificationPermission")
            }
            Section("Demo") {
                Button("Send test notification in 1s") {
                    bridge.scheduleDemoNotification()
                }
                .accessibilityIdentifier("sendTestNotification")
                Button("Cancel test notification") {
                    bridge.cancelDemoNotification()
                }
            }
        }
        .navigationTitle("Notifications")
    }
}

// MARK: - Authentication

struct AuthDemoView: View {
    private let bridge = IosHomeBridge.shared
    @State private var availability: String = String(localized: "Checking…")
    @State private var lastResult: String = "—"

    var body: some View {
        List {
            Section("Availability") {
                Text("Biometrics: \(availability)")
                    .accessibilityIdentifier("authAvailability")
            }
            Section("Demo") {
                Button("Authenticate with Face ID / Touch ID") {
                    bridge.authenticate { result in
                        lastResult = result
                    }
                }
                .accessibilityIdentifier("runAuth")
                Text("Last result: \(lastResult)")
                    .accessibilityIdentifier("authLastResult")
            }
        }
        .navigationTitle("Biometrics")
        .onAppear {
            availability = bridge.canAuthenticate()
                ? String(localized: "Available")
                : String(localized: "Not available")
        }
    }
}

// MARK: - About

struct AboutView: View {
    var body: some View {
        List {
            Section("Privacy & Security") {
                Label("Hardware-Backed On-Device Vault", systemImage: "lock.shield.fill")
                    .foregroundStyle(.primary, .green)
                Text("SQLCipher AES-256 + Apple Keychain. Zero cloud sync.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Nemory iOS") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            }
            Section("Diagnostics & Demos") {
                NavigationLink {
                    HapticsDemoView()
                } label: {
                    Label("Tactile Haptics Engine", systemImage: "waveform.path")
                }
                NavigationLink {
                    NotificationsDemoView()
                } label: {
                    Label("Private Notifications", systemImage: "bell.badge")
                }
                NavigationLink {
                    AuthDemoView()
                } label: {
                    Label("Biometric & Decoy Auth", systemImage: "faceid")
                }
                NavigationLink {
                    ContentView()
                } label: {
                    Label("Bilingual Engine", systemImage: "globe")
                }
            }
        }
        .navigationTitle("Settings")
    }
}
