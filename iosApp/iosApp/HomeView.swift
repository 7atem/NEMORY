import SwiftUI
import shared
import UIKit

// MARK: - Premium Home (Today) Dashboard

/// Today / Home screen for Nemory iOS.
/// Presents a proactive, glassmorphic personal vault dashboard backed by the
/// shared Kotlin Multiplatform domain, encrypted Room database, and on-device intelligence.
struct HomeView: View {
    private let bridge = IosVaultBridge.shared

    @StateObject private var clipboard = ClipboardWatcher.shared
    @StateObject private var calendar = CalendarConnector.shared
    @StateObject private var reminders = RemindersConnector.shared
    @StateObject private var health = HealthKitConnector.shared
    @StateObject private var watch = WatchBridge.shared
    @StateObject private var pulse = LifePulseEngine.shared
    @StateObject private var liveActivities = LiveActivityManager.shared
    @StateObject private var lockManager = VaultSecurityLockManager.shared
    @StateObject private var autoSync = AutoEcosystemSyncManager.shared
    @StateObject private var photoScanner = PhotoLibraryScanner.shared
    @StateObject private var diagnostics = LaunchDiagnostics.shared
    @AppStorage("nemory_hide_smart_setup") private var hideSmartSetup = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var items: [VaultItemSummary] = []
    @State private var collections: [CollectionSummary] = []
    @State private var briefing: BriefingSnapshot?
    @State private var didStartObserving = false
    /// False until the first database result, so counts and the setup card don't flash
    /// "0 items" at someone who already has a full vault.
    @State private var didLoadItems = false
    @State private var showingCaptureSheet = false
    @State private var quickQuery = ""
    @State private var navigateToBrain = false
    @State private var incomingBanner: String? = nil
    // UI-test hooks; only acted on in debug builds (see `applyUITestHooks`).
    @State private var uiTestReview: PendingCaptureReview? = nil
    @State private var didSeedUITestItem = false

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return String(localized: "Good morning")
        case 12..<17: return String(localized: "Good afternoon")
        default: return String(localized: "Good evening")
        }
    }

    private var formattedTodayDate: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "EEEEMMMMd", options: 0, locale: .current) ?? "EEEE, MMMM d"
        return formatter.string(from: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header Greeting
                    VStack(alignment: .leading, spacing: 6) {
                        Text(formattedTodayDate.uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .capsTracking(1.2)

                        let headerActions = HStack(spacing: 8) {
                            #if DEBUG
                            NavigationLink {
                                ContentView()
                            } label: {
                                Image(systemName: "text.bubble.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("openSample")
                            .accessibilityLabel("Open Sample")
                            #endif

                            NavigationLink {
                                SettingsDemoView()
                            } label: {
                                Image(systemName: "gearshape.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Settings")
                            .accessibilityIdentifier("openSettings")
                        }

                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(greetingText)
                                    .scaledFont(size: 32, weight: .bold, design: .rounded)
                                    .accessibilityAddTraits(.isHeader)
                                headerActions
                            }
                        } else {
                            HStack {
                                Text(greetingText)
                                    .scaledFont(size: 32, weight: .bold, design: .rounded)
                                    .accessibilityAddTraits(.isHeader)
                                Spacer()
                                headerActions
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    // Startup Safe Mode Diagnostic Banner (shown only after an unexpected startup crash)
                    if diagnostics.isSafeMode {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text("Safe Mode — Previous Startup Interrupted")
                                    .font(.footnote.weight(.bold))
                            }
                            Text(diagnostics.diagnosticSummary)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            HStack(spacing: 10) {
                                Button("Copy Log") {
                                    UIPasteboard.general.string = diagnostics.diagnosticSummary
                                    showIncomingBanner(String(localized: "Diagnostic copied"))
                                }
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.orange.opacity(0.18), in: Capsule())
                                .foregroundStyle(.orange)
                                .buttonStyle(.plain)

                                Button("Resume Normal") {
                                    diagnostics.exitSafeMode()
                                    didStartObserving = false
                                    startObserversIfNeeded()
                                }
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                        )
                        .padding(.horizontal, 20)
                    }

                    // Dynamic Island & Live Activities Display
                    if liveActivities.isFlightActivityActive, let state = liveActivities.activeFlightState {
                        DynamicIslandFlightView(state: state)
                            .padding(.horizontal, 20)
                            .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                    }

                    if liveActivities.isDeliveryActivityActive, let state = liveActivities.activeDeliveryState {
                        DynamicIslandDeliveryView(state: state)
                            .padding(.horizontal, 20)
                            .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                    }

                    // Quick Ask Brain Bar
                    NavigationLink {
                        BrainView()
                    } label: {
                        HStack(spacing: 12) {
                            // Decorative; dropped at accessibility sizes to give the prompt room.
                            if !dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: "sparkles")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(LinearGradient(
                                        colors: [Color.accentColor, Color.purple],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ))
                            }
                            Text("Ask your vault anything…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                                .flipsForRightToLeftLayoutDirection(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("homeAskBrainBar")

                    // Smart Clipboard Sentry Banner
                    if let snippet = clipboard.activeSnippet {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(Color.orange.opacity(0.18))
                                    .frame(width: 38, height: 38)
                                Image(systemName: "doc.on.clipboard.fill")
                                    .scaledFont(size: 16, weight: .bold)
                                    .foregroundStyle(.orange)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(snippet.category.uppercased())
                                        .scaledFont(size: 9, weight: .bold)
                                        .foregroundStyle(.orange)
                                    Text("COPIED ON IPHONE")
                                        .scaledFont(size: 9, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                }
                                Text(snippet.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                saveClipboardSnippet(snippet)
                            } label: {
                                Text("Save")
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: NemoryLayout.minTouchTarget)
                                    .background(Color.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                clipboard.dismiss()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .accessibilityLabel("Dismiss clipboard suggestion")
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.orange.opacity(0.25), lineWidth: 0.8)
                        )
                        .padding(.horizontal, 20)
                    }

                    // Primary 2x2 hub grid. Not lazy: off-screen cards must still exist for
                    // VoiceOver and UI tests. One column at accessibility sizes, where two
                    // columns broke words mid-syllable.
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(spacing: 14) {
                                vaultHubLink
                                collectionsHubLink
                                brainHubLink
                                briefingHubLink
                            }
                        } else {
                            VStack(spacing: 14) {
                                HStack(alignment: .top, spacing: 14) {
                                    vaultHubLink
                                    collectionsHubLink
                                }
                                HStack(alignment: .top, spacing: 14) {
                                    brainHubLink
                                    briefingHubLink
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)

                    // 1-Tap Smart Vault Setup (helps new users reach the full Life Hubs experience with lowest effort)
                    if didLoadItems && !hideSmartSetup && !lockManager.isDecoyMode && (items.count < 5 || !health.isAuthorized || !calendar.isAuthorized) {
                        smartVaultSetupCard
                            .padding(.horizontal, 20)
                    }

                    // Recent Captures
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Recent Captures")
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                Spacer()
                                NavigationLink {
                                    VaultListView()
                                } label: {
                                    Text("See all")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(items.prefix(5), id: \.id) { item in
                                        NavigationLink {
                                            VaultItemDetailView(itemId: item.id)
                                        } label: {
                                            RecentItemCard(item: item)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }

                    // Today's Life Pulse (only shown when there is real upcoming activity)
                    if !calendar.upcomingEvents.isEmpty || (briefing?.expiringSoon.isEmpty == false) {
                        VStack(alignment: .leading, spacing: 10) {
                            let pulseTitle = HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 8, height: 8)
                                Text("TODAY'S LIFE PULSE")
                                    .scaledFont(size: 11, weight: .bold)
                                    .capsTracking(1.0)
                                    .foregroundStyle(Color.green)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            let ecosystemLink = NavigationLink {
                                ConnectorsHubView()
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Ecosystem")
                                        .font(.caption.weight(.semibold))
                                    Image(systemName: "chevron.right")
                                        .scaledFont(size: 10, weight: .bold)
                                        .flipsForRightToLeftLayoutDirection(true)
                                }
                                .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)

                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 6) {
                                    pulseTitle
                                    ecosystemLink
                                }
                            } else {
                                HStack {
                                    pulseTitle
                                    Spacer()
                                    ecosystemLink
                                }
                            }

                            Text(pulse.proactiveInsight)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                    }

                    // Clean Grouped Life Hubs List (with live real-data badges)
                    let moneyCount = items.filter { $0.lensTags.contains("MONEY") }.count
                    let travelCount = items.filter { $0.lensTags.contains("TRAVEL") }.count
                    let healthCount = items.filter { $0.lensTags.contains("HEALTH") }.count
                    let activeDeliveriesCount = DeliveriesTrackerEngine.shared.activeDeliveries.count

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Life Hubs")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 20)

                        VStack(spacing: 0) {
                            NavigationLink { DayOneHubView() } label: {
                                HomeHubRow(
                                    title: "Import & Photos Scan",
                                    subtitle: "Photos, screenshots, PDFs & starter packs",
                                    icon: "sparkles.rectangle.stack.fill",
                                    tint: .purple,
                                    badge: items.isEmpty ? String(localized: "Start") : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubDayOne")
                            Divider().padding(.leading, 56)

                            NavigationLink { FinancialAnalyticsHubView() } label: {
                                HomeHubRow(
                                    title: "Finance & Spend",
                                    subtitle: "Spending, warranties & CSV export",
                                    icon: "chart.pie.fill",
                                    tint: .green,
                                    badge: moneyCount > 0 ? "\(moneyCount)" : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubFinance")
                            Divider().padding(.leading, 56)

                            NavigationLink { TravelTripHubView() } label: {
                                HomeHubRow(
                                    title: "Travel & Trips",
                                    subtitle: "Trip binders & boarding passes",
                                    icon: "airplane.circle.fill",
                                    tint: .blue,
                                    badge: travelCount > 0 ? "\(travelCount)" : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubTravel")
                            Divider().padding(.leading, 56)

                            NavigationLink { HealthHubView() } label: {
                                HomeHubRow(
                                    title: "Health & Medical",
                                    subtitle: "Vitals, prescriptions & records",
                                    icon: "heart.text.square.fill",
                                    tint: .red,
                                    badge: health.isAuthorized && health.todaySteps > 0
                                        ? "\(health.todaySteps)"
                                        : (healthCount > 0 ? "\(healthCount)" : nil)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubHealth")
                            Divider().padding(.leading, 56)

                            NavigationLink { DeliveriesTrackerHubView() } label: {
                                HomeHubRow(
                                    title: "Deliveries",
                                    subtitle: "Order tracking & arrivals",
                                    icon: "box.truck.fill",
                                    tint: .orange,
                                    badge: activeDeliveriesCount > 0 ? "\(activeDeliveriesCount)" : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubDeliveries")
                            Divider().padding(.leading, 56)

                            NavigationLink { ConnectorsHubView() } label: {
                                HomeHubRow(
                                    title: "Apple Ecosystem",
                                    subtitle: "Calendar, Reminders, Watch & Notes",
                                    icon: "antenna.radiowaves.left.and.right",
                                    tint: .teal,
                                    badge: (calendar.isAuthorized || health.isAuthorized) ? String(localized: "Synced") : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hubEcosystem")
                        }
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                    }

                }
                .padding(.bottom, 24)
                .readableWidth()
            }
            .refreshable {
                bridge.loadBriefing { snapshot in
                    briefing = snapshot
                    pulse.refresh(
                        calendarEvents: calendar.upcomingEvents,
                        reminders: [],
                        expiringCount: snapshot?.expiringSoon.count ?? 0
                    )
                }
            }
            .accessibilityIdentifier("homeScroll")
            .navigationBarHidden(true)
            // Docked rather than floating: the old floating button covered the setup card's
            // own buttons and list rows underneath it.
            .safeAreaInset(edge: .bottom, spacing: 0) { scanBar }
            .sheet(isPresented: $showingCaptureSheet) {
                CaptureSheet()
            }
            .sheet(item: $uiTestReview) { pending in
                CaptureReviewView(
                    image: pending.image,
                    sourceName: pending.source,
                    onSaveCompleted: { uiTestReview = nil },
                    onCancel: { uiTestReview = nil }
                )
            }
            .navigationDestination(isPresented: $navigateToBrain) {
                BrainView()
            }
            .onOpenURL { url in
                handleIncomingURL(url)
            }
            .onReceive(NotificationCenter.default.publisher(for: .nemoryOpenCapture)) { _ in
                guard !DecoySessionState.shared.isDecoy else { return }
                showingCaptureSheet = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .nemoryOpenBrain)) { _ in
                guard !DecoySessionState.shared.isDecoy else { return }
                navigateToBrain = true
            }
            .onChange(of: autoSync.lastAutoImportBanner) { _, newBanner in
                if let newBanner, !newBanner.isEmpty {
                    showIncomingBanner(newBanner)
                    autoSync.lastAutoImportBanner = nil
                }
            }
            .onChange(of: lockManager.isDecoyMode) { _, isDecoy in
                if isDecoy {
                    items = []
                    collections = []
                    briefing = nil
                } else {
                    didStartObserving = false
                    startObserversIfNeeded()
                }
            }
            .overlay(alignment: .top) {
                if let banner = incomingBanner {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.top, 10)
                }
            }
            .onAppear {
                LaunchDiagnostics.mark("3:home_onAppear")
                if !diagnostics.isSafeMode {
                    startObserversIfNeeded()
                }
                applyUITestHooks(loadedItems: nil)
            }
        }
    }

    private func startObserversIfNeeded() {
        guard !DecoySessionState.shared.isDecoy else {
            items = []
            collections = []
            briefing = nil
            return
        }
        if !didStartObserving {
            didStartObserving = true
            LaunchDiagnostics.mark("4:db_observe_items")
            bridge.startObservingItems { loaded in
                LaunchDiagnostics.mark("5:db_items_loaded")
                items = loaded
                didLoadItems = true
                applyUITestHooks(loadedItems: loaded)
            }
            LaunchDiagnostics.mark("5b:db_observe_collections")
            bridge.startObservingCollections { loaded in
                LaunchDiagnostics.mark("6:db_collections_loaded")
                collections = loaded
            }
        }
        LaunchDiagnostics.mark("6b:db_load_briefing")
        bridge.loadBriefing { snapshot in
            LaunchDiagnostics.mark("7:db_briefing_loaded")
            briefing = snapshot
            pulse.refresh(
                calendarEvents: calendar.upcomingEvents,
                reminders: [],
                expiringCount: snapshot?.expiringSoon.count ?? 0
            )
        }
    }

    /// Layout screenshot tests (`LayoutScreenshotTests`) need a vault item for the detail
    /// screen and a capture review without driving the camera or the photo picker.
    /// Debug builds only; release builds ignore these launch arguments.
    private func applyUITestHooks(loadedItems: [VaultItemSummary]?) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard !DecoySessionState.shared.isDecoy else { return }
        if loadedItems == nil, arguments.contains("-NemoryUITestCaptureReview"), uiTestReview == nil {
            uiTestReview = PendingCaptureReview(image: Self.uiTestReceiptImage(), source: "MANUAL")
        }
        if let loadedItems, loadedItems.isEmpty, !didSeedUITestItem,
           arguments.contains("-NemoryUITestSeedItem") {
            didSeedUITestItem = true
            seedUITestItem()
        }
        #endif
    }

    #if DEBUG
    private static func uiTestReceiptImage() -> UIImage {
        DocumentCardRenderer.renderCard(
            title: "Corner Cafe Receipt",
            category: "MONEY",
            metadata: [("Merchant", "Corner Cafe"), ("Total", "USD 12.50"), ("Date", "2026-12-01")],
            accentColor: .systemOrange
        )
    }

    private func seedUITestItem() {
        guard let jpeg = Self.uiTestReceiptImage().jpegData(compressionQuality: 0.85) else { return }
        let tempPath = NSTemporaryDirectory() + "uitest-\(UUID().uuidString).jpg"
        FileManager.default.createFile(atPath: tempPath, contents: jpeg, attributes: [.protectionKey: FileProtectionType.complete])
        let metadata = ["Merchant": "Corner Cafe", "Total": "USD 12.50", "Date": "2026-12-01"]
        let metaJson = (try? JSONSerialization.data(withJSONObject: metadata)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        bridge.importCapturedDocument(
            tempPath: tempPath,
            sourceName: "MANUAL",
            title: "Corner Cafe Receipt",
            summary: "Coffee and pastry, paid by card.",
            rawOcrText: "Corner Cafe\nTotal USD 12.50\nDate 2026-12-01",
            parsedMetadataJson: metaJson,
            lensTags: ["MONEY"],
            primaryLensId: "MONEY",
            expiryDateMillis: 0,
            evidenceCoordinatesJson: "{}"
        ) { _ in
            try? FileManager.default.removeItem(atPath: tempPath)
        }
    }
    #endif

    private func handleIncomingURL(_ url: URL) {
        guard !DecoySessionState.shared.isDecoy else { return }
        if url.isFileURL {
            Task {
                let count = await BatchFilesImporter.shared.importFiles(urls: [url])
                if count > 0 {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    showIncomingBanner(String(localized: "Imported into your encrypted vault"))
                }
            }
            return
        }
        guard url.scheme?.lowercased() == "nemory" else { return }
        switch url.host?.lowercased() {
        case "capture":
            showingCaptureSheet = true
        case "brain":
            navigateToBrain = true
        case "share":
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let text = components.queryItems?.first(where: { $0.name == "text" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                let classified = DocumentIntelligenceService.shared.classifyTextOnly(text)
                let snippet = ClipboardWatcher.ClipboardSnippet(
                    id: UUID().uuidString,
                    rawText: text,
                    category: classified.docType,
                    displayTitle: String(text.prefix(48)),
                    actionHint: "",
                    lens: classified.lens
                )
                saveClipboardSnippet(snippet)
                showIncomingBanner(String(localized: "Saved shared item to vault"))
            }
        default:
            break
        }
    }

    private func showIncomingBanner(_ message: String) {
        incomingBanner = message
        AccessibilityNotification.Announcement(message).post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            incomingBanner = nil
        }
    }

    private func saveClipboardSnippet(_ snippet: ClipboardWatcher.ClipboardSnippet) {
        let title = "Clipboard: \(snippet.displayTitle)"
        let metadataPairs: [(String, String)] = [
            ("Document Type", snippet.category),
            ("Date", Date().formatted(date: .abbreviated, time: .shortened)),
            ("Source", "iPhone Clipboard")
        ]
        var metaDict: [String: String] = [:]
        for (k, v) in metadataPairs { metaDict[k] = v }
        let metaData = (try? JSONSerialization.data(withJSONObject: metaDict, options: [])) ?? Data()
        let metaJson = String(data: metaData, encoding: .utf8) ?? "{}"

        let cardImage = DocumentCardRenderer.renderCard(
            title: title,
            category: snippet.lens,
            metadata: metadataPairs,
            accentColor: snippet.lens == "TRAVEL" ? .systemBlue : .systemOrange
        )

        guard let jpeg = cardImage.jpegData(compressionQuality: 0.85) else { return }
        let tempPath = NSTemporaryDirectory() + "clip-\(UUID().uuidString).jpg"
        FileManager.default.createFile(atPath: tempPath, contents: jpeg, attributes: [.protectionKey: FileProtectionType.complete])

        bridge.importCapturedDocument(
            tempPath: tempPath,
            sourceName: "MANUAL",
            title: title,
            summary: String(snippet.rawText.prefix(140)),
            rawOcrText: snippet.rawText,
            parsedMetadataJson: metaJson,
            lensTags: [snippet.lens],
            primaryLensId: snippet.lens,
            expiryDateMillis: 0,
            evidenceCoordinatesJson: "{}"
        ) { _ in
            try? FileManager.default.removeItem(atPath: tempPath)
            DispatchQueue.main.async {
                clipboard.dismiss()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    /// The one main action on Home, always reachable with a thumb and never over content.
    private var scanBar: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showingCaptureSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.viewfinder")
                    .font(.headline)
                Text("Scan Document")
                    .font(.headline)
            }
            // The bar is always on screen, so it must not grow without bound.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("homeFloatingCapture")
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .readableWidth(NemoryLayout.maxFormWidth)
        .background(.bar)
    }

    private var vaultHubLink: some View {
        NavigationLink {
            VaultListView()
        } label: {
            DashboardHubCard(
                title: "Vault",
                subtitle: didLoadItems ? LocalizedStringKey("\(items.count) items") : LocalizedStringKey("Loading…"),
                systemImage: "archivebox.fill",
                gradient: [Color.blue, Color.cyan]
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openVault")
    }

    private var collectionsHubLink: some View {
        NavigationLink {
            CollectionsListView()
        } label: {
            DashboardHubCard(
                title: "Collections",
                subtitle: "\(collections.count) folders",
                systemImage: "folder.fill",
                gradient: [Color.indigo, Color.purple]
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openCollections")
    }

    private var brainHubLink: some View {
        NavigationLink {
            BrainView()
        } label: {
            DashboardHubCard(
                title: "Brain",
                subtitle: "Ask about your documents",
                systemImage: "brain.head.profile",
                gradient: [Color.purple, Color.pink]
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openBrain")
    }

    private var briefingHubLink: some View {
        NavigationLink {
            BriefingView()
        } label: {
            DashboardHubCard(
                title: "Briefing",
                subtitle: "Daily digest",
                systemImage: "sunrise.fill",
                gradient: [Color.orange, Color.amberAccent]
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openBriefing")
    }

    private var smartVaultSetupCard: some View {
        let hasItems = items.count >= 5
        let completedSteps = (hasItems ? 1 : 0) + (health.isAuthorized ? 1 : 0) + (calendar.isAuthorized ? 1 : 0)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Quick Vault Setup")
                            .font(.subheadline.weight(.bold))
                        Text("\(completedSteps) of \(3) connected • Auto-fills Life Hubs")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    hideSmartSetup = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                }
                .accessibilityLabel("Dismiss quick setup")
                .buttonStyle(.plain)
            }

            // Step 1: Photos & Screenshots Auto-Import
            NavigationLink {
                DayOneHubView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: hasItems ? "checkmark.circle.fill" : "photo.stack.fill")
                        .font(.title3)
                        .foregroundStyle(hasItems ? .green : .blue)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-Scan Photos & Screenshots")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Finds receipts, boarding passes, IDs & prescriptions")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .flipsForRightToLeftLayoutDirection(true)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            Divider()

            // Step 2: 1-Tap Apple Health
            Button {
                Task {
                    await health.requestAuthorization()
                    AutoEcosystemSyncManager.shared.syncIfNeeded(force: true)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: health.isAuthorized ? "checkmark.circle.fill" : "heart.fill")
                        .font(.title3)
                        .foregroundStyle(health.isAuthorized ? .green : .red)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Connect Apple Health")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(health.isAuthorized ? LocalizedStringKey("Live vitals synced to Health Hub") : LocalizedStringKey("1-tap steps, heart rate, sleep & calories"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !health.isAuthorized {
                        Text("Connect")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            Divider()

            // Step 3: 1-Tap Calendar & Reminders
            Button {
                Task {
                    _ = await calendar.requestAccess()
                    _ = await reminders.requestAccess()
                    AutoEcosystemSyncManager.shared.syncIfNeeded(force: true)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: calendar.isAuthorized ? "checkmark.circle.fill" : "calendar.badge.clock")
                        .font(.title3)
                        .foregroundStyle(calendar.isAuthorized ? .green : .indigo)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sync Calendar & Reminders")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(calendar.isAuthorized ? LocalizedStringKey("Upcoming trips & bills auto-synced") : LocalizedStringKey("1-tap flights, renewals & due dates"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !calendar.isAuthorized {
                        Text("Sync")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            if photoScanner.isScanning {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        ProgressView(value: photoScanner.scanProgress)
                            .tint(Color.accentColor)
                        Button("Stop") {
                            photoScanner.cancelScan()
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .buttonStyle(.plain)
                    }
                    Text(photoScanner.statusMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.top, 4)
            } else if !hasItems || !health.isAuthorized || !calendar.isAuthorized {
                Button {
                    Task {
                        if !health.isAuthorized {
                            await health.requestAuthorization()
                        }
                        if !calendar.isAuthorized {
                            _ = await calendar.requestAccess()
                            _ = await reminders.requestAccess()
                        }
                        photoScanner.checkAuthorization()
                        if !photoScanner.isAuthorized {
                            _ = await photoScanner.requestAccess()
                        }
                        if photoScanner.isAuthorized {
                            photoScanner.autoImportEnabled = true
                            photoScanner.startScan()
                        }
                        AutoEcosystemSyncManager.shared.syncIfNeeded(force: true)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.caption.weight(.bold))
                        Text("Auto-Fill My Vault (1 Tap)")
                            .font(.caption.weight(.bold))
                    }
                    // Tinted, not filled: Scan Document is the screen's main action.
                    .frame(maxWidth: .infinity, minHeight: NemoryLayout.minTouchTarget)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.accentColor.opacity(0.18), lineWidth: 0.8)
        )
    }
}

// MARK: - Subviews

private struct DashboardHubCard: View {
    // LocalizedStringKey so literal arguments are looked up in Localizable.xcstrings.
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    let gradient: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 3)
    }
}

private struct RecentItemCard: View {
    let item: VaultItemSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CaptureThumbnail(path: item.capturedImageUri)
                .frame(width: 140, height: 95)
                .clipped()
                .cornerRadius(12)

            Text(item.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(width: 140, alignment: .leading)

            if let firstLens = item.lensTags.first {
                Text(nemoryLensDisplayName(firstLens))
                    .scaledFont(size: 10, weight: .semibold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

private struct CapabilityRow: View {
    let title: LocalizedStringKey
    let icon: String
    let subtitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .flipsForRightToLeftLayoutDirection(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }
}

private struct HomeHubRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    let tint: Color
    var badge: String? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }

            Spacer()

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.15), in: Capsule())
                    .foregroundStyle(tint)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .flipsForRightToLeftLayoutDirection(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

private struct SettingsDemoView: View {
    var body: some View {
        AboutView()
    }
}

private extension Color {
    static let amberAccent = Color(red: 0.96, green: 0.62, blue: 0.04)
}

struct VaultHealthAuditCardView: View {
    @StateObject private var auditor = VaultHealthAuditor.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.title3)
                        .foregroundStyle(Color.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Vault Health & Completeness")
                            .font(.subheadline.weight(.bold))
                        Text("Life coverage audit • 5 Core Pillars")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(auditor.report.scorePercentage)%")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.blue)
            }

            // Progress Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.blue.opacity(0.15))
                        .frame(height: 8)
                    Capsule()
                        .fill(LinearGradient(colors: [.blue, .teal], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(auditor.report.scorePercentage) / 100.0, height: 8)
                }
            }
            .frame(height: 8)

            if let notice = auditor.report.criticalActionNotice {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(notice)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                if reduceMotion {
                    isExpanded.toggle()
                } else {
                    withAnimation(.spring(response: 0.3)) {
                        isExpanded.toggle()
                    }
                }
            } label: {
                HStack {
                    Text(isExpanded ? LocalizedStringKey("Hide Pillar Breakdown") : LocalizedStringKey("View 5 Pillars Breakdown"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .foregroundStyle(Color.blue)
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(spacing: 8) {
                    ForEach(auditor.report.pillars) { p in
                        HStack(spacing: 8) {
                            Image(systemName: p.icon)
                                .font(.caption)
                                .foregroundStyle(p.isComplete ? Color.green : Color.orange)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name)
                                    .font(.caption.weight(.bold))
                                Text(p.advice)
                                    .scaledFont(size: 10)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: p.isComplete ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.caption)
                                .foregroundStyle(p.isComplete ? Color.green : Color.orange)
                        }
                        .padding(8)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.blue.opacity(0.2), lineWidth: 0.8)
        )
    }
}

#Preview {
    HomeView()
}
