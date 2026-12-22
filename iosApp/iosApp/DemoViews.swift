import SwiftUI
import UIKit
import UniformTypeIdentifiers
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
            bridge.startObservingItems { loaded in
                items = loaded
            }
        }
    }
}

struct AboutView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @StateObject private var lockManager = VaultSecurityLockManager.shared
    @StateObject private var backupManager = VaultBackupManager.shared
    @StateObject private var autoSync = AutoEcosystemSyncManager.shared
    @State private var showingExportPassphrase = false
    @State private var showingImportPassphrase = false
    @State private var showingFileExporter = false
    @State private var showingFileImporter = false
    @State private var passphrase = ""
    @State private var pendingExportDoc = EncryptedVaultBackupDocument()
    @State private var pendingImportURL: URL?
    @State private var backupAlertMessage: String?
    @State private var isReenrichingVault = false
    @State private var reenrichStatus: String? = nil
    @State private var showingReenrichConfirm = false

    var body: some View {
        List {
            Section {
                Toggle(
                    "App Lock (Face ID / Passcode)",
                    isOn: Binding(
                        get: { lockManager.isAppLockEnabled },
                        set: { lockManager.requestSetAppLock($0) }
                    )
                )
                Toggle("App Switcher Privacy Blur", isOn: $lockManager.isPrivacyBlurEnabled)
                Toggle(
                    "Decoy Mode",
                    isOn: Binding(
                        get: { lockManager.isDecoyMode },
                        set: { lockManager.requestSetDecoyMode($0) }
                    )
                )
            } header: {
                Text("Security & Privacy")
            } footer: {
                Text("Lock Nemory with Face ID or device passcode when returning from background, blur previews in the app switcher, or hide all vault contents in Decoy Mode.")
            }

            Section {
                Button {
                    passphrase = ""
                    showingExportPassphrase = true
                } label: {
                    Label("Export Encrypted Backup", systemImage: "square.and.arrow.up")
                }
                .disabled(backupManager.isBusy)

                Button {
                    showingFileImporter = true
                } label: {
                    Label("Restore Encrypted Backup", systemImage: "square.and.arrow.down")
                }
                .disabled(backupManager.isBusy)

                if let status = backupManager.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Encrypted Backup")
            } footer: {
                Text("Creates a passphrase-protected AES-256-GCM archive (.nemorybackup) stored wherever you choose.")
            }

            Section {
                Button {
                    showingReenrichConfirm = true
                } label: {
                    HStack {
                        Label("Read All Documents Again", systemImage: "sparkles")
                        Spacer()
                        if isReenrichingVault {
                            ProgressView().scaleEffect(0.85)
                        }
                    }
                }
                .disabled(isReenrichingVault)

                if let status = reenrichStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Auto-Sync Connected Services", isOn: $autoSync.isAutoSyncEnabled)

                if let lastSync = autoSync.lastAutoSyncDate {
                    Text("Last auto-synced: \(lastSync.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("On-Device Intelligence")
            } footer: {
                Text("Reads every saved photo again to update its title, details and category. Everything stays on this iPhone.")
            }

            Section {
                Toggle("Demo Mode", isOn: $isDemoMode)
            } header: {
                Text("Preview")
            } footer: {
                Text("Preview the full target Life Hubs experience with sample trips, spending, health records, and deliveries.")
            }
            Section("Privacy & Security") {
                Label("Your vault stays on this iPhone", systemImage: "lock.shield.fill")
                    .foregroundStyle(.primary, .green)
                Text("Encrypted with a key kept in the Apple Keychain. Nothing is synced to a cloud.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Nemory iOS") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            }
            #if DEBUG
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
            #endif
        }
        .navigationTitle("Settings")
        .confirmationDialog("Read all documents again?", isPresented: $showingReenrichConfirm, titleVisibility: .visible) {
            Button("Read Again") {
                Task { await reenrichExistingVaultItems() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Titles, summaries and details you edited may be replaced. Notes and reminders are kept.")
        }
        .alert("Export Encrypted Backup", isPresented: $showingExportPassphrase) {
            SecureField("Passphrase (min 8 chars)", text: $passphrase)
            Button("Export") {
                let phrase = passphrase
                passphrase = ""
                Task {
                    do {
                        let data = try await backupManager.exportEncryptedBackup(passphrase: phrase)
                        pendingExportDoc = EncryptedVaultBackupDocument(data: data)
                        showingFileExporter = true
                    } catch {
                        backupAlertMessage = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) { passphrase = "" }
        } message: {
            Text("Choose a strong passphrase to encrypt your vault archive. You will need it to restore.")
        }
        .alert("Restore Encrypted Backup", isPresented: $showingImportPassphrase) {
            SecureField("Passphrase", text: $passphrase)
            Button("Restore") {
                let phrase = passphrase
                let url = pendingImportURL
                passphrase = ""
                pendingImportURL = nil
                guard let url else { return }
                Task {
                    do {
                        let restored = try await backupManager.importEncryptedBackup(from: url, passphrase: phrase)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        backupAlertMessage = String(localized: "\(restored) items restored to your vault.")
                    } catch {
                        backupAlertMessage = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                passphrase = ""
                pendingImportURL = nil
            }
        } message: {
            Text("Enter the passphrase used when creating this backup.")
        }
        .alert("Backup", isPresented: Binding(
            get: { backupAlertMessage != nil },
            set: { if !$0 { backupAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { backupAlertMessage = nil }
        } message: {
            if let msg = backupAlertMessage { Text(msg) }
        }
        .fileExporter(
            isPresented: $showingFileExporter,
            document: pendingExportDoc,
            contentType: .data,
            defaultFilename: "nemory-vault.nemorybackup"
        ) { result in
            if case .failure(let error) = result {
                backupAlertMessage = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    pendingImportURL = first
                    passphrase = ""
                    showingImportPassphrase = true
                }
            case .failure(let error):
                backupAlertMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func reenrichExistingVaultItems() async {
        guard !DecoySessionState.shared.isDecoy else {
            reenrichStatus = String(localized: "Unavailable in Decoy Mode.")
            return
        }
        guard !isReenrichingVault else { return }
        isReenrichingVault = true
        reenrichStatus = String(localized: "Loading vault items…")
        defer { isReenrichingVault = false }

        let bridge = IosVaultBridge.shared
        let itemIds: [String] = await withCheckedContinuation { continuation in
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
            bridge.startObservingItems { loaded in
                if once.claim() {
                    continuation.resume(returning: loaded.map { $0.id })
                }
            }
        }

        if itemIds.isEmpty {
            reenrichStatus = String(localized: "No items in vault to enrich.")
            return
        }

        var updatedCount = 0
        for (index, itemId) in itemIds.enumerated() {
            guard !DecoySessionState.shared.isDecoy else { break }
            reenrichStatus = String(localized: "Enriching \(index + 1) of \(itemIds.count)…")

            let (imagePath, savedAlertMillis): (String?, Int64) = await withCheckedContinuation { continuation in
                bridge.loadItemDetail(id: itemId) { detail in
                    continuation.resume(returning: (detail?.capturedImageUri, detail?.secondaryAlertDateMillis ?? 0))
                }
            }
            guard let imagePath, !imagePath.isEmpty else { continue }

            let image: UIImage? = await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: imagePath)
            }.value
            guard let image else { continue }

            let result = await DocumentIntelligenceService.shared.analyze(image: image)
            let newTitle: String? = (result.inferredTitle.isEmpty || result.inferredTitle == "Document" || result.inferredTitle == "Photo")
                ? nil
                : result.inferredTitle

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                bridge.updateExtractedIntelligence(
                    id: itemId,
                    parsedMetadataJson: result.metadataJson,
                    rawOcrText: result.rawText,
                    evidenceCoordinatesJson: result.coordinatesJson,
                    primaryLensId: result.inferredLens,
                    summary: result.inferredSummary,
                    title: newTitle
                ) {
                    continuation.resume()
                }
            }
            if let expiry = result.detectedExpiryDate {
                let expiryMs = Int64(expiry.timeIntervalSince1970 * 1000)
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    bridge.setItemDates(id: itemId, expiryMillis: expiryMs, alertMillis: savedAlertMillis) {
                        continuation.resume()
                    }
                }
                VaultNotificationScheduler.syncAlerts(
                    itemId: itemId,
                    expiryDate: expiry,
                    alertDate: savedAlertMillis > 0
                        ? Date(timeIntervalSince1970: TimeInterval(savedAlertMillis) / 1000.0)
                        : nil
                )
            }
            updatedCount += 1
            await Task.yield()
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        reenrichStatus = String(localized: "Enriched \(updatedCount) items with updated lenses, titles, and evidence.")
    }
}
