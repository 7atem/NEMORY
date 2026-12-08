import SwiftUI
import shared
import UIKit

// MARK: - Models

enum DeliveryStatus: String, Sendable {
    case ordered = "Ordered"
    case shipped = "Shipped"
    case outForDelivery = "Out for Delivery"
    case delivered = "Delivered"

    var stepIndex: Int {
        switch self {
        case .ordered: return 0
        case .shipped: return 1
        case .outForDelivery: return 2
        case .delivered: return 3
        }
    }
}

struct DeliveryItem: Identifiable, Sendable {
    let id: String
    let merchant: String
    let orderNumber: String
    let title: String
    var status: DeliveryStatus
    let carrier: String
    let trackingNumber: String
    let estimatedDelivery: String
    let deliveryDate: Date
    let price: String
    let icon: String
    let merchantColorHex: String
}

// MARK: - Deliveries Tracker Engine

@MainActor
final class DeliveriesTrackerEngine: ObservableObject {
    static let shared = DeliveriesTrackerEngine()

    @Published var activeDeliveries: [DeliveryItem] = []
    @Published var deliveredPast: [DeliveryItem] = []
    @Published var isLoading: Bool = false

    private let bridge = IosVaultBridge.shared

    private struct DeliveryItemSnapshot: Sendable {
        let id: String
        let title: String
        let summary: String?
        let rawOcrText: String?
        let parsedMetadataJson: String
        let createdAtMillis: Int64
        let expiryDateMillis: Int64
    }

    func clear() {
        activeDeliveries = []
        deliveredPast = []
    }

    func loadFromVault() async {
        guard !DecoySessionState.shared.isDecoy else {
            clear()
            return
        }
        isLoading = true
        defer { isLoading = false }

        let allEntries: [(id: String, createdAt: Int64)] = await withCheckedContinuation { continuation in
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
                    continuation.resume(returning: loaded.map { ($0.id, $0.createdAtMillis) })
                }
            }
        }

        var active: [DeliveryItem] = []
        var past: [DeliveryItem] = []
        let now = Date()
        let dateFmt = DateFormatter()
        dateFmt.dateStyle = .medium

        for entry in allEntries {
            let snap: DeliveryItemSnapshot? = await withCheckedContinuation { continuation in
                bridge.loadItemDetail(id: entry.id) { detail in
                    guard let detail else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: DeliveryItemSnapshot(
                        id: detail.id,
                        title: detail.title,
                        summary: detail.summary,
                        rawOcrText: detail.rawOcrText,
                        parsedMetadataJson: detail.parsedMetadataJson,
                        createdAtMillis: entry.createdAt,
                        expiryDateMillis: detail.expiryDateMillis
                    ))
                }
            }
            guard let snap else { continue }
            let meta = Self.parseMetadata(snap.parsedMetadataJson)
            let blob = "\(snap.title) \(meta["Document Type"] ?? "") \(snap.summary ?? "") \(snap.rawOcrText?.prefix(300) ?? "")".lowercased()

            let isDelivery = meta["Tracking Number"] != nil
                || meta["Carrier"] != nil
                || meta["Order Number"] != nil
                || blob.contains("tracking")
                || blob.contains("shipment")
                || blob.contains("out for delivery")
                || blob.contains("order confirmation")
                || blob.contains("package")
                || blob.contains("aramex")
                || blob.contains("dhl")
                || blob.contains("fedex")
                || blob.contains("ups")
                || blob.contains("شحنة")
                || blob.contains("تتبع")
                || blob.contains("توصيل")

            guard isDelivery else { continue }

            let merchant = meta["Merchant / Issuer"] ?? meta["Merchant"] ?? String(localized: "Online Retailer")
            let orderNumber = meta["Order Number"] ?? meta["Reference"] ?? String(snap.id.suffix(8)).uppercased()
            let tracking = meta["Tracking Number"] ?? Self.extractTracking(in: snap.rawOcrText ?? "") ?? orderNumber
            let carrier = meta["Carrier"] ?? Self.inferCarrier(tracking: tracking, blob: blob)
            let price = meta["Total Amount"] ?? meta["Amount"] ?? meta["Price"] ?? "—"
            let etaDate = snap.expiryDateMillis > 0
                ? Date(timeIntervalSince1970: Double(snap.expiryDateMillis) / 1000.0)
                : Date(timeIntervalSince1970: Double(snap.createdAtMillis) / 1000.0).addingTimeInterval(3 * 86400)

            let rawStatus = (meta["Delivery Status"] ?? "").lowercased()
            let status: DeliveryStatus
            if rawStatus.contains("delivered") || blob.contains("delivered") || etaDate < now.addingTimeInterval(-86400) {
                status = .delivered
            } else if rawStatus.contains("out for delivery") || blob.contains("out for delivery") {
                status = .outForDelivery
            } else if rawStatus.contains("shipped") || blob.contains("shipped") || blob.contains("in transit") {
                status = .shipped
            } else {
                status = .ordered
            }

            let etaText = status == .delivered
                ? String(localized: "Delivered \(dateFmt.string(from: etaDate))")
                : dateFmt.string(from: etaDate)

            let item = DeliveryItem(
                id: snap.id,
                merchant: merchant,
                orderNumber: orderNumber,
                title: snap.title,
                status: status,
                carrier: carrier,
                trackingNumber: tracking,
                estimatedDelivery: etaText,
                deliveryDate: etaDate,
                price: price,
                icon: "shippingbox.fill",
                merchantColorHex: merchant.lowercased().contains("amazon") ? "orange" : "blue"
            )

            if status == .delivered {
                past.append(item)
            } else {
                active.append(item)
            }
        }

        self.activeDeliveries = active.sorted { $0.deliveryDate < $1.deliveryDate }
        self.deliveredPast = past.sorted { $0.deliveryDate > $1.deliveryDate }
    }

    func loadDemoPreview() {
        let now = Date()
        self.activeDeliveries = [
            DeliveryItem(
                id: "demo-amz-1",
                merchant: "Amazon Prime",
                orderNumber: "114-8920193-4829104",
                title: "Anker Prime 100W GaN Fast Charger & USB-C Cable",
                status: .outForDelivery,
                carrier: "Amazon Logistics",
                trackingNumber: "TBA309482019482",
                estimatedDelivery: "Today by 8:00 PM",
                deliveryDate: now,
                price: "$64.99",
                icon: "bolt.fill",
                merchantColorHex: "orange"
            ),
            DeliveryItem(
                id: "demo-apl-1",
                merchant: "Apple Store",
                orderNumber: "W904810294",
                title: "AirPods Pro (2nd Gen) MagSafe Case",
                status: .shipped,
                carrier: "FedEx Express",
                trackingNumber: "782019482019",
                estimatedDelivery: "In 2 days",
                deliveryDate: now.addingTimeInterval(2 * 86400),
                price: "$249.00",
                icon: "airpodspro",
                merchantColorHex: "blue"
            )
        ]
        self.deliveredPast = [
            DeliveryItem(
                id: "demo-past-1",
                merchant: "Amazon Prime",
                orderNumber: "112-9842103-8472910",
                title: "Logitech MX Master 3S Wireless Mouse",
                status: .delivered,
                carrier: "Amazon Logistics",
                trackingNumber: "TBA194028104820",
                estimatedDelivery: "Delivered 2 days ago",
                deliveryDate: now.addingTimeInterval(-2 * 86400),
                price: "$99.99",
                icon: "computermouse.fill",
                merchantColorHex: "orange"
            )
        ]
    }

    func markDelivered(itemId: String) async {
        guard !DecoySessionState.shared.isDecoy else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            bridge.setMetadataField(id: itemId, key: "Delivery Status", value: "Delivered") {
                continuation.resume()
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        await loadFromVault()
    }

    nonisolated static func looksLikeOrderClipboard(_ text: String) -> Bool {
        let lower = text.lowercased()
        let signals = ["tba", "1z", "order #", "order number", "tracking", "amazon", "noon", "aramex", "dhl", "fedex", "ups", "شحنة", "تتبع", "طلب"]
        return text.count >= 8 && text.count <= 4000 && signals.contains(where: { lower.contains($0) })
    }

    func parseAndSaveEmail(text: String) async -> DeliveryItem? {
        guard !DecoySessionState.shared.isDecoy else { return nil }
        let normalized = Self.normalizeDigits(text)
        let lower = normalized.lowercased()

        let orderNumber = Self.extractMatch(pattern: #"\b\d{3}-\d{7}-\d{7}\b"#, in: normalized)
            ?? Self.extractMatch(pattern: #"(?i)(?:order|طلب)\s*[#:№]?\s*([A-Z0-9\-]{5,22})"#, in: normalized)
            ?? "ORD-\(Int.random(in: 100000...999999))"

        let merchant: String
        if lower.contains("amazon") || orderNumber.contains("-") {
            merchant = "Amazon"
        } else if lower.contains("noon") || lower.contains("نون") {
            merchant = "Noon"
        } else if lower.contains("apple") {
            merchant = "Apple Store"
        } else if lower.contains("aliexpress") {
            merchant = "AliExpress"
        } else {
            merchant = String(localized: "Online Retailer")
        }

        let tracking = Self.extractTracking(in: normalized) ?? orderNumber
        let carrier = Self.inferCarrier(tracking: tracking, blob: lower)
        let price = Self.extractMatch(pattern: #"(?:[\$€£]|EGP|AED|SAR)\s*\d+(?:,\d{3})*(?:\.\d{2})?"#, in: normalized) ?? "—"

        let lines = normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let title = lines.first(where: { $0.count > 8 && !$0.lowercased().contains("http") && !$0.lowercased().hasPrefix("order #") })
            ?? "\(merchant) Order \(orderNumber)"

        let status: DeliveryStatus = lower.contains("delivered") ? .delivered : (lower.contains("out for delivery") ? .outForDelivery : .shipped)
        let etaDate = Date().addingTimeInterval(2 * 86400)

        let card = DocumentCardRenderer.renderCard(
            title: title,
            category: "Package Delivery",
            metadata: [
                ("Merchant", merchant),
                ("Carrier", carrier),
                ("Tracking", tracking),
                ("Total", price)
            ],
            accentColor: .systemOrange
        )
        if let jpeg = card.jpegData(compressionQuality: 0.85) {
            let tempPath = NSTemporaryDirectory() + "delivery-\(UUID().uuidString).jpg"
            if FileManager.default.createFile(
                atPath: tempPath,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) {
                let metaDict: [String: String] = [
                    "Document Type": "Order Confirmation",
                    "Merchant / Issuer": merchant,
                    "Order Number": orderNumber,
                    "Tracking Number": tracking,
                    "Carrier": carrier,
                    "Total Amount": price,
                    "Delivery Status": status.rawValue
                ]
                let metaJson = (try? JSONSerialization.data(withJSONObject: metaDict))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let etaMillis = Int64(etaDate.timeIntervalSince1970 * 1000)

                let _: String? = await withCheckedContinuation { continuation in
                    bridge.importCapturedDocument(
                        tempPath: tempPath,
                        sourceName: "EMAIL_DELIVERY",
                        title: title,
                        summary: "\(merchant) • \(carrier) (\(tracking))",
                        rawOcrText: normalized,
                        parsedMetadataJson: metaJson,
                        lensTags: ["MONEY"],
                        primaryLensId: "MONEY",
                        expiryDateMillis: etaMillis,
                        evidenceCoordinatesJson: "{}"
                    ) { itemId in
                        try? FileManager.default.removeItem(atPath: tempPath)
                        continuation.resume(returning: itemId)
                    }
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }

        await loadFromVault()
        return activeDeliveries.first ?? deliveredPast.first
    }

    private nonisolated static func parseMetadata(_ json: String) -> [String: String] {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: String] = [:]
        for (k, v) in dict { out[k] = String(describing: v) }
        return out
    }

    private nonisolated static func normalizeDigits(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x0660 && scalar.value <= 0x0669 {
                out.append(Character(UnicodeScalar(scalar.value - 0x0660 + 0x30)!))
            } else if scalar.value >= 0x06F0 && scalar.value <= 0x06F9 {
                out.append(Character(UnicodeScalar(scalar.value - 0x06F0 + 0x30)!))
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private nonisolated static func extractTracking(in text: String) -> String? {
        extractMatch(pattern: #"\bTBA\d{12}\b"#, in: text)
            ?? extractMatch(pattern: #"\b1Z[0-9A-Z]{16}\b"#, in: text)
            ?? extractMatch(pattern: #"\b\d{12,22}\b"#, in: text)
    }

    private nonisolated static func inferCarrier(tracking: String, blob: String) -> String {
        if tracking.hasPrefix("TBA") || blob.contains("amazon logistics") { return "Amazon Logistics" }
        if tracking.hasPrefix("1Z") || blob.contains("ups") { return "UPS" }
        if blob.contains("aramex") { return "Aramex" }
        if blob.contains("dhl") { return "DHL" }
        if blob.contains("fedex") { return "FedEx" }
        return "Courier"
    }

    private nonisolated static func extractMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if let match = regex.firstMatch(in: text, options: [], range: range) {
            let groupIndex = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? 1 : 0
            if let swiftRange = Range(match.range(at: groupIndex), in: text) {
                return String(text[swiftRange])
            }
        }
        return nil
    }
}

// MARK: - Deliveries Tracker Hub View

struct DeliveriesTrackerHubView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @StateObject private var engine = DeliveriesTrackerEngine.shared
    @StateObject private var liveActivities = LiveActivityManager.shared
    @State private var showingScanEmailSheet = false
    @State private var detectedClipboardOrder: String? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // 1-Tap Clipboard Order Detection Banner (lowest-effort import)
                if !isDemoMode, let clipOrder = detectedClipboardOrder {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Order detected in clipboard")
                                .font(.subheadline.weight(.bold))
                            Text(clipOrder.prefix(64).replacingOccurrences(of: "\n", with: " "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Track") {
                            let textToParse = clipOrder
                            detectedClipboardOrder = nil
                            Task {
                                _ = await engine.parseAndSaveEmail(text: textToParse)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.orange.opacity(0.3), lineWidth: 0.8))
                }

                if !engine.activeDeliveries.isEmpty || !engine.deliveredPast.isEmpty {
                    // Next Arrival Highlight Hero
                    if let nextArrival = engine.activeDeliveries.first {
                        nextArrivalHero(item: nextArrival)
                    }

                    // Active Deliveries List
                    if !engine.activeDeliveries.isEmpty {
                        activeDeliveriesSection
                    }

                    // Delivered Past Orders
                    if !engine.deliveredPast.isEmpty {
                        pastDeliveredSection
                    }
                } else {
                    ContentUnavailableView {
                        Label("No tracked deliveries yet", systemImage: "box.truck")
                    } description: {
                        Text("Tap Scan Email above to paste an order confirmation or tracking number. Saved deliveries are stored privately in your vault.")
                    } actions: {
                        Button {
                            showingScanEmailSheet = true
                        } label: {
                            Label("Scan Order Email", systemImage: "envelope.badge.shield.half.filled")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 48)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .readableWidth()
        }
        .navigationTitle("Package Deliveries")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingScanEmailSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "envelope.badge.shield.half.filled")
                        Text("Scan Email")
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(Color.orange)
                }
            }
        }
        .sheet(isPresented: $showingScanEmailSheet) {
            ScanEmailDeliveriesSheet { emailText in
                Task {
                    _ = await engine.parseAndSaveEmail(text: emailText)
                }
            }
        }
        .task(id: isDemoMode) {
            if isDemoMode {
                engine.loadDemoPreview()
            } else {
                await engine.loadFromVault()
                if UIPasteboard.general.hasStrings,
                   let clip = UIPasteboard.general.string,
                   DeliveriesTrackerEngine.looksLikeOrderClipboard(clip) {
                    detectedClipboardOrder = clip
                }
            }
        }
        .refreshable {
            if isDemoMode {
                engine.loadDemoPreview()
            } else {
                await engine.loadFromVault()
            }
        }
    }

    // MARK: - Next Arrival Hero Card

    private func nextArrivalHero(item: DeliveryItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "box.truck.fill")
                        .font(.caption.weight(.bold))
                    Text("NEXT PACKAGE ARRIVAL")
                        .scaledFont(size: 10, weight: .bold)
                        .tracking(1.0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.2), in: Capsule())
                .foregroundStyle(.white)

                Spacer()

                Text(item.status.rawValue.uppercased())
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green, in: Capsule())
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(item.merchant)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("•")
                        .foregroundStyle(.white.opacity(0.6))
                    Text(item.estimatedDelivery)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }

            // Stepper Progress Bar
            deliveryStepperView(status: item.status)

            Divider()
                .overlay(Color.white.opacity(0.2))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TRACKING NUMBER")
                        .scaledFont(size: 8, weight: .bold)
                        .foregroundStyle(.white.opacity(0.7))
                    Text("\(item.carrier): \(item.trackingNumber)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                Button {
                    openTrackingUrl(for: item)
                } label: {
                    Text("Track")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.plain)
            }

            Divider()
                .overlay(Color.white.opacity(0.2))

            Button {
                if liveActivities.isDeliveryActivityActive {
                    liveActivities.stopDeliveryLiveActivity()
                } else {
                    liveActivities.startDeliveryLiveActivity(
                        merchant: item.merchant,
                        itemTitle: item.title,
                        orderNumber: item.orderNumber
                    )
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: liveActivities.isDeliveryActivityActive ? "stop.fill" : "platter.2.filled.iphone")
                        .font(.caption.weight(.bold))
                    Text(liveActivities.isDeliveryActivityActive ? LocalizedStringKey("End Dynamic Island Live Activity") : LocalizedStringKey("Stream Delivery to Dynamic Island & Lock Screen"))
                        .font(.caption.weight(.bold))
                    Spacer()
                    Image(systemName: liveActivities.isDeliveryActivityActive ? "checkmark.circle.fill" : "arrow.right.circle.fill")
                        .font(.caption)
                        .flipsForRightToLeftLayoutDirection(!liveActivities.isDeliveryActivityActive)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(liveActivities.isDeliveryActivityActive ? 0.35 : 0.2), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color.orange, Color(red: 0.85, green: 0.35, blue: 0.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .shadow(color: Color.orange.opacity(0.25), radius: 8, y: 4)
    }

    // MARK: - Delivery Stepper View

    private func deliveryStepperView(status: DeliveryStatus) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<4) { index in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(index <= status.stepIndex ? Color.white : Color.white.opacity(0.25))
                        .frame(height: 5)

                    Text(stepLabel(index))
                        .scaledFont(size: 8, weight: index == status.stepIndex ? .heavy : .medium)
                        .foregroundStyle(index <= status.stepIndex ? .white : .white.opacity(0.5))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func stepLabel(_ index: Int) -> String {
        switch index {
        case 0: return "Ordered"
        case 1: return "Shipped"
        case 2: return "Out for Delivery"
        case 3: return "Delivered"
        default: return ""
        }
    }

    // MARK: - Active Deliveries Section

    private var activeDeliveriesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Incoming Packages", systemImage: "shippingbox.fill")
                    .font(.headline)
                    .foregroundStyle(Color.orange)
                Spacer()
                Text("\(engine.activeDeliveries.count) Packages")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(engine.activeDeliveries) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.orange.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Image(systemName: item.icon)
                                .scaledFont(size: 18)
                                .foregroundStyle(Color.orange)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)

                            HStack(spacing: 6) {
                                Text(item.merchant)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.orange)
                                Text("•")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(item.estimatedDelivery)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.primary)
                            }
                        }

                        Spacer()

                        Text(item.price)
                            .font(.subheadline.weight(.heavy))
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task {
                                let title = "Package Arrival: \(item.title.prefix(30))"
                                let notes = "Merchant: \(item.merchant)\nCarrier: \(item.carrier)\nTracking: \(item.trackingNumber)"
                                _ = await RemindersConnector.shared.createReminder(
                                    title: title,
                                    dueDate: item.deliveryDate,
                                    notes: notes
                                )
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checklist")
                                    .font(.caption2)
                                Text("Remind Me")
                                    .font(.caption2.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(Color.orange)
                        }
                        .buttonStyle(.plain)

                        Button {
                            openTrackingUrl(for: item)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "safari.fill")
                                    .font(.caption2)
                                Text("Track")
                                    .font(.caption2.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)

                        if !isDemoMode {
                            Button {
                                Task {
                                    await engine.markDelivered(itemId: item.id)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                    Text("Delivered")
                                        .font(.caption2.weight(.bold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(Color.green)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
        }
    }

    // MARK: - Past Delivered Orders Section

    private var pastDeliveredSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Delivered Orders & Proof of Receipt", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(Color.green)

            ForEach(engine.deliveredPast) { item in
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.green.opacity(0.12))
                            .frame(width: 38, height: 38)
                        Image(systemName: "checkmark")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Color.green)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(item.merchant) • \(item.estimatedDelivery)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(item.price)
                        .font(.subheadline.weight(.bold))
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
        }
    }

    private func openTrackingUrl(for item: DeliveryItem) {
        if item.merchant.contains("Amazon") {
            if let url = URL(string: "https://www.amazon.com/progress-tracker/package/ref=ppx_yo_dt_b_track_package?itemId=\(item.orderNumber)") {
                UIApplication.shared.open(url)
                return
            }
        }
        if item.carrier.contains("UPS") {
            if let url = URL(string: "https://www.ups.com/track?tracknum=\(item.trackingNumber)") {
                UIApplication.shared.open(url)
                return
            }
        }
        if item.carrier.contains("FedEx") {
            if let url = URL(string: "https://www.fedex.com/fedextrack/?trknbr=\(item.trackingNumber)") {
                UIApplication.shared.open(url)
                return
            }
        }
        if let url = URL(string: "https://www.google.com/search?q=\(item.carrier)+\(item.trackingNumber)") {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Scan Email Sheet

struct ScanEmailDeliveriesSheet: View {
    let onParsed: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var emailText: String = ""

    private let sampleAmazonEmail = """
    Amazon.com Order Confirmation
    Order #114-9842103-8472910
    Arriving: Friday, Oct 24
    Your package is on its way with Amazon Logistics (TBA309482019482).
    Item: Anker MagGo Wireless Power Bank 10,000mAh
    Total: $49.99
    """

    var body: some View {
        NavigationStack {
            Form {
                Section("Email Text or Tracking Link") {
                    TextEditor(text: $emailText)
                        .frame(minHeight: 140)
                        .overlay(alignment: .topLeading) {
                            if emailText.isEmpty {
                                Text("Paste Amazon order email, tracking number, or shipping notification...")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                            }
                        }

                    Button {
                        if let clip = UIPasteboard.general.string, !clip.isEmpty {
                            emailText = clip
                        }
                    } label: {
                        HStack {
                            Image(systemName: "doc.on.clipboard")
                            Text("Paste from Clipboard")
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }
            }
            .navigationTitle("Scan Order Email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import Order") {
                        onParsed(emailText)
                        dismiss()
                    }
                    .disabled(emailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
