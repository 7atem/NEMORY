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

struct RealVaultLensView: View {
    let lensId: String
    let emptyTitle: LocalizedStringKey
    let emptyMessage: LocalizedStringKey
    let emptyIcon: String

    private let bridge = IosVaultBridge.shared
    @State private var items: [VaultItemSummary] = []
    @State private var didStart = false
    @State private var showingCapture = false

    private var filtered: [VaultItemSummary] {
        items.filter { item in
            item.primaryLensId?.uppercased() == lensId ||
            item.lensTags.contains { $0.uppercased() == lensId }
        }
    }

    var body: some View {
        Group {
            if filtered.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: emptyIcon)
                } description: {
                    Text(emptyMessage)
                } actions: {
                    Button {
                        showingCapture = true
                    } label: {
                        Label("Scan Document", systemImage: "doc.viewfinder")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 48)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(filtered, id: \.id) { item in
                        NavigationLink {
                            VaultItemDetailView(itemId: item.id)
                        } label: {
                            VaultCardRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(isPresented: $showingCapture) {
            CaptureSheet()
        }
        .onAppear {
            guard !didStart else { return }
            didStart = true
            bridge.startObservingActiveItems { loaded in
                items = loaded
            }
        }
    }
}

struct AboutView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false

    var body: some View {
        List {
            Section {
                Toggle("Demo Mode", isOn: $isDemoMode)
            } header: {
                Text("Preview")
            } footer: {
                Text("Show sample trips, spending, health records, and deliveries inside Life Hubs for previewing.")
            }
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
