import SwiftUI
import shared
import UIKit

// MARK: - Models

struct ExpenseCategoryItem: Identifiable, Sendable {
    let id: String
    let name: String
    let totalFormatted: String
    let amount: Double
    let percentage: Double
    let icon: String
    let color: Color
}

struct WarrantyCardItem: Identifiable, Sendable {
    let id: String
    let title: String
    let issuer: String
    let category: String
    let daysRemaining: Int
    let totalDays: Int
    let progress: Double
    let expirationFormatted: String
    let policyNumber: String
    let isUrgent: Bool
}

struct TaxDeductibleItem: Identifiable, Sendable {
    let id: String
    let title: String
    let merchant: String
    let date: String
    let amount: String
    let category: String
}

struct DetectedSubscriptionItem: Identifiable, Sendable {
    let id: String
    let name: String
    let priceFormatted: String
    let reference: String
}

// MARK: - Spending Analytics Engine

@MainActor
final class SpendingAnalyticsEngine: ObservableObject {
    static let shared = SpendingAnalyticsEngine()

    @Published var isLoading: Bool = false
    @Published var hasRealData: Bool = false
    @Published var totalReceiptCount: Int = 0
    @Published var currentMonthTotal: String = "$0.00"
    @Published var previousMonthTotal: String = "$0.00"
    @Published var monthlyChangePercentage: String = "0%"
    @Published var isChangeNegative: Bool = false
    @Published var categories: [ExpenseCategoryItem] = []
    @Published var warranties: [WarrantyCardItem] = []
    @Published var taxItems: [TaxDeductibleItem] = []
    @Published var detectedSubscriptions: [DetectedSubscriptionItem] = []
    @Published var totalTaxDeductible: String = "$0.00"
    /// This month's priced items in another currency, left out of the totals.
    @Published var otherCurrencyCount: Int = 0
    /// True when some saved item has an amount, even if none is dated this month.
    @Published var hasAnyAmounts: Bool = false

    private let bridge = IosVaultBridge.shared

    private struct MoneyItemSnapshot: Sendable {
        let id: String
        let title: String
        let summary: String?
        let rawOcrText: String?
        let parsedMetadataJson: String
        let createdAtMillis: Int64
        let expiryDateMillis: Int64
    }

    func clear() {
        hasRealData = false
        totalReceiptCount = 0
        currentMonthTotal = "$0.00"
        previousMonthTotal = "$0.00"
        monthlyChangePercentage = "0%"
        isChangeNegative = false
        categories = []
        warranties = []
        taxItems = []
        detectedSubscriptions = []
        totalTaxDeductible = "$0.00"
        otherCurrencyCount = 0
        hasAnyAmounts = false
    }

    func loadFromVault() async {
        guard !DecoySessionState.shared.isDecoy else {
            clear()
            return
        }
        isLoading = true
        defer { isLoading = false }

        let snapshots: [MoneyItemSnapshot] = await withCheckedContinuation { continuation in
            bridge.loadItemsWithDetails(lensTag: "MONEY") { details in
                let mapped = details.map { detail in
                    MoneyItemSnapshot(
                        id: detail.id,
                        title: detail.title,
                        summary: detail.summary,
                        rawOcrText: detail.rawOcrText,
                        parsedMetadataJson: detail.parsedMetadataJson,
                        createdAtMillis: detail.createdAtMillis,
                        expiryDateMillis: detail.expiryDateMillis
                    )
                }
                continuation.resume(returning: mapped)
            }
        }

        guard !snapshots.isEmpty else {
            clear()
            return
        }

        let cal = Calendar.current
        let now = Date()
        let prevMonthDate = cal.date(byAdding: .month, value: -1, to: now) ?? now

        struct Priced {
            let value: Double
            let code: String?
            let date: Date
            let bucket: String
        }
        var priced: [Priced] = []
        var computedWarranties: [WarrantyCardItem] = []
        var computedTaxItems: [TaxDeductibleItem] = []
        var computedSubs: [DetectedSubscriptionItem] = []

        let expiryFormatter = DateFormatter()
        expiryFormatter.dateStyle = .medium
        let monthFormatter = DateFormatter()
        monthFormatter.dateFormat = "MMM yyyy"

        for snap in snapshots {
            let meta = Self.parseMetadata(snap.parsedMetadataJson)
            let merchant = meta["Merchant / Issuer"] ?? meta["Merchant"] ?? meta["Vendor"] ?? snap.title
            let docType = meta["Document Type"] ?? "Receipt"
            let rawAmount = meta["Total Amount"] ?? meta["Amount"] ?? meta["Total"] ?? meta["Price"] ?? meta["Balance"]
            let parsedAmount = Self.extractAmountAndCurrency(from: rawAmount ?? snap.summary ?? snap.rawOcrText ?? "")

            // When the money was spent: the document's own date, else when it was saved.
            let itemDate = Self.documentDate(meta) ?? Date(timeIntervalSince1970: Double(snap.createdAtMillis) / 1000.0)

            if let parsed = parsedAmount {
                let code = meta["Currency"].flatMap(VaultCurrency.detect) ?? parsed.code
                let bucket = Self.classifySpendBucket(title: snap.title, merchant: merchant, docType: docType, ocr: snap.rawOcrText ?? "")
                priced.append(Priced(value: parsed.value, code: code, date: itemDate, bucket: bucket))

                let formattedAmt = VaultCurrency.format(parsed.value, code: code)
                computedTaxItems.append(TaxDeductibleItem(
                    id: snap.id,
                    title: snap.title,
                    merchant: merchant,
                    date: meta["Date"] ?? monthFormatter.string(from: itemDate),
                    amount: formattedAmt,
                    category: bucket
                ))

                let subBlob = "\(snap.title) \(merchant) \(docType)".lowercased()
                let subKeywords = ["subscription", "membership", "monthly", "renewal", "netflix", "spotify", "adobe", "icloud", "gym", "vodafone", "etisalat", "orange", "telecom", "internet", "plan", "اشتراك", "تجديد", "باقة"]
                if subKeywords.contains(where: { subBlob.contains($0) }) {
                    let ref = meta["Account Number"] ?? meta["Policy Number"] ?? meta["Invoice Number"] ?? meta["Receipt Number"] ?? String(snap.id.suffix(6)).uppercased()
                    computedSubs.append(DetectedSubscriptionItem(
                        id: snap.id,
                        name: snap.title,
                        priceFormatted: formattedAmt,
                        reference: ref
                    ))
                }
            }

            if snap.expiryDateMillis > 0 {
                let expiryDate = Date(timeIntervalSince1970: Double(snap.expiryDateMillis) / 1000.0)
                let daysLeft = max(0, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: expiryDate)).day ?? 0)
                let totalCycle = daysLeft > 90 ? 365 : (daysLeft > 30 ? 90 : 30)
                let progress = min(1.0, max(0.05, Double(daysLeft) / Double(totalCycle)))
                let ref = meta["Policy Number"] ?? meta["Receipt Number"] ?? meta["Invoice Number"] ?? meta["Reference"] ?? String(snap.id.suffix(6)).uppercased()
                computedWarranties.append(WarrantyCardItem(
                    id: snap.id,
                    title: snap.title,
                    issuer: merchant,
                    category: docType,
                    daysRemaining: daysLeft,
                    totalDays: totalCycle,
                    progress: progress,
                    expirationFormatted: expiryFormatter.string(from: expiryDate),
                    policyNumber: ref,
                    isUrgent: daysLeft <= 14
                ))
            }
        }

        // Totals cover this calendar month only, in its most common currency. Amounts in
        // another currency are counted and disclosed, never converted or relabelled.
        let current = priced.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }
        let currency = VaultCurrency.dominant(current.map(\.code)) ?? VaultCurrency.dominant(priced.map(\.code))
        func sameCurrency(_ p: Priced) -> Bool { currency == nil || p.code == nil || p.code == currency }
        let counted = current.filter(sameCurrency)
        let currentSum = counted.reduce(0) { $0 + $1.value }
        let prevSum = priced
            .filter { cal.isDate($0.date, equalTo: prevMonthDate, toGranularity: .month) && sameCurrency($0) }
            .reduce(0) { $0 + $1.value }

        self.hasAnyAmounts = !priced.isEmpty
        self.otherCurrencyCount = current.count - counted.count
        self.totalReceiptCount = counted.count
        self.currentMonthTotal = VaultCurrency.format(currentSum, code: currency)
        self.previousMonthTotal = VaultCurrency.format(prevSum, code: currency)

        if prevSum > 0 {
            let pct = ((currentSum - prevSum) / prevSum) * 100.0
            self.isChangeNegative = pct < 0
            self.monthlyChangePercentage = String(format: "%@%.1f%%", pct >= 0 ? "+" : "", pct)
        } else {
            self.isChangeNegative = false
            self.monthlyChangePercentage = String(localized: "\(counted.count) saved")
        }

        var bucketTotals: [String: Double] = [:]
        for p in counted { bucketTotals[p.bucket, default: 0] += p.value }
        let totalForBars = max(currentSum, 1.0)
        self.categories = bucketTotals
            .sorted { $0.value > $1.value }
            .map { (name, value) in
                let style = Self.bucketStyle(for: name)
                return ExpenseCategoryItem(
                    id: "cat-\(name)",
                    name: name,
                    totalFormatted: VaultCurrency.format(value, code: currency),
                    amount: value,
                    percentage: min(1.0, value / totalForBars),
                    icon: style.icon,
                    color: style.color
                )
            }

        self.warranties = computedWarranties.sorted { $0.daysRemaining < $1.daysRemaining }
        self.taxItems = computedTaxItems
        self.detectedSubscriptions = computedSubs
        // No combined "deductible" total for real data: Nemory cannot know tax status and
        // the records may be in several currencies. The export section shows a record count.
        self.totalTaxDeductible = ""
        self.hasRealData = true
    }

    func loadDemoPreview() {
        self.detectedSubscriptions = [
            DetectedSubscriptionItem(id: "sub-1", name: "Gym Nation Elite Membership", priceFormatted: "$85.00/mo", reference: "GN-9182049"),
            DetectedSubscriptionItem(id: "sub-2", name: "Adobe Creative Cloud All Apps", priceFormatted: "$54.99/mo", reference: "AD-4819024"),
            DetectedSubscriptionItem(id: "sub-3", name: "Crunchyroll Mega Fan Annual", priceFormatted: "$9.99/mo", reference: "CR-1029481")
        ]
        self.hasRealData = true
        self.totalReceiptCount = 14
        self.currentMonthTotal = "$1,420.50"
        self.previousMonthTotal = "$1,185.20"
        self.monthlyChangePercentage = "+19.8%"
        self.isChangeNegative = false
        self.totalTaxDeductible = "$1,085.45"
        self.otherCurrencyCount = 0
        self.hasAnyAmounts = true
        self.categories = [
            ExpenseCategoryItem(id: "cat-travel", name: "Travel & Flights", totalFormatted: "$520.00", amount: 520.00, percentage: 0.36, icon: "airplane", color: .blue),
            ExpenseCategoryItem(id: "cat-groceries", name: "Groceries & Markets", totalFormatted: "$412.30", amount: 412.30, percentage: 0.29, icon: "cart.fill", color: .green),
            ExpenseCategoryItem(id: "cat-utilities", name: "Home & Utilities", totalFormatted: "$245.45", amount: 245.45, percentage: 0.17, icon: "bolt.fill", color: .orange),
            ExpenseCategoryItem(id: "cat-dining", name: "Dining & Cafes", totalFormatted: "$138.75", amount: 138.75, percentage: 0.10, icon: "cup.and.saucer.fill", color: .purple),
            ExpenseCategoryItem(id: "cat-health", name: "Health & Pharmacy", totalFormatted: "$104.00", amount: 104.00, percentage: 0.08, icon: "cross.fill", color: .red)
        ]
        self.warranties = [
            WarrantyCardItem(id: "war-1", title: "Apple MacBook Pro 16\"", issuer: "AppleCare+ Coverage", category: "Electronics", daysRemaining: 214, totalDays: 365, progress: 0.58, expirationFormatted: "28 May 2027", policyNumber: "AC-918204-MBP", isUrgent: false),
            WarrantyCardItem(id: "war-2", title: "Nike Fifth Avenue Shoes", issuer: "Store Return Window", category: "30-Day Return Window", daysRemaining: 4, totalDays: 30, progress: 0.13, expirationFormatted: "27 Oct 2026", policyNumber: "RET-49102-NK", isUrgent: true),
            WarrantyCardItem(id: "war-3", title: "Sony WH-1000XM5 Headphones", issuer: "Manufacturer Warranty", category: "Hardware Warranty", daysRemaining: 142, totalDays: 365, progress: 0.39, expirationFormatted: "15 Mar 2027", policyNumber: "SNY-849201", isUrgent: false)
        ]
        self.taxItems = [
            TaxDeductibleItem(id: "tax-1", title: "Professional CPA & Tax Consultation", merchant: "Sarah Jenkins, CPA", date: "Oct 2026", amount: "$450.00", category: "Accounting & Legal"),
            TaxDeductibleItem(id: "tax-2", title: "Emirates Airline Business Travel", merchant: "Emirates Airlines", date: "Nov 2026", amount: "$520.00", category: "Business Travel"),
            TaxDeductibleItem(id: "tax-3", title: "Medical Clinic Checkup Co-Pay", merchant: "Metropolitan Health", date: "Oct 2026", amount: "$115.45", category: "Healthcare Deduction")
        ]
    }

    func generateTaxCsvReport() -> String {
        var csv = "Date,Title,Merchant,Category,Amount\n"
        for item in taxItems {
            let safeTitle = item.title.replacingOccurrences(of: "\"", with: "\"\"")
            let safeMerchant = item.merchant.replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\"\(item.date)\",\"\(safeTitle)\",\"\(safeMerchant)\",\"\(item.category)\",\"\(item.amount)\"\n"
        }
        return csv
    }

    private nonisolated static func parseMetadata(_ json: String) -> [String: String] {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (k, v) in dict {
            result[k] = String(describing: v)
        }
        return result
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

    private nonisolated static func extractAmountAndCurrency(from raw: String) -> (value: Double, code: String?)? {
        let normalized = normalizeDigits(raw)
        let code = VaultCurrency.detect(normalized)

        let pattern = #"(?:[\$€£]|EGP|AED|SAR|USD|EUR|GBP)?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        for match in regex.matches(in: normalized, range: nsRange) {
            if let r = Range(match.range(at: 1), in: normalized) {
                let cleaned = normalized[r].replacingOccurrences(of: ",", with: "")
                if let val = Double(cleaned), val > 0, val < 10_000_000 {
                    return (val, code)
                }
            }
        }
        return nil
    }

    /// The document's own date from its metadata, when it parses.
    private nonisolated static func documentDate(_ meta: [String: String]) -> Date? {
        let raw = meta["Purchase Date"] ?? meta["Date"] ?? meta["Invoice Date"] ?? meta["Due Date"]
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for pattern in ["yyyy-MM-dd", "dd/MM/yyyy", "d MMM yyyy", "MMM d, yyyy"] {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: normalizeDigits(raw)) { return date }
        }
        return nil
    }

    private nonisolated static func classifySpendBucket(title: String, merchant: String, docType: String, ocr: String) -> String {
        let blob = "\(title) \(merchant) \(docType) \(ocr.prefix(300))".lowercased()
        if blob.contains("flight") || blob.contains("airline") || blob.contains("hotel") || blob.contains("uber") || blob.contains("taxi") || blob.contains("طيران") {
            return "Travel & Transport"
        }
        if blob.contains("grocery") || blob.contains("market") || blob.contains("carrefour") || blob.contains("lulu") || blob.contains("supermarket") || blob.contains("سوبر ماركت") {
            return "Groceries & Markets"
        }
        if blob.contains("electric") || blob.contains("water") || blob.contains("internet") || blob.contains("telecom") || blob.contains("vodafone") || blob.contains("etisalat") || blob.contains("rent") || blob.contains("utility") || blob.contains("فاتورة") {
            return "Home & Utilities"
        }
        if blob.contains("coffee") || blob.contains("cafe") || blob.contains("restaurant") || blob.contains("starbucks") || blob.contains("dining") || blob.contains("مطعم") {
            return "Dining & Cafes"
        }
        if blob.contains("pharmacy") || blob.contains("clinic") || blob.contains("hospital") || blob.contains("medical") || blob.contains("صيدلية") {
            return "Health & Pharmacy"
        }
        if blob.contains("bank") || blob.contains("transfer") || blob.contains("instapay") || blob.contains("statement") || blob.contains("تحويل") || blob.contains("بنك") {
            return "Banking & Transfers"
        }
        return "Shopping & Receipts"
    }

    private nonisolated static func bucketStyle(for name: String) -> (icon: String, color: Color) {
        switch name {
        case "Travel & Transport": return ("airplane", .blue)
        case "Groceries & Markets": return ("cart.fill", .green)
        case "Home & Utilities": return ("bolt.fill", .orange)
        case "Dining & Cafes": return ("cup.and.saucer.fill", .purple)
        case "Health & Pharmacy": return ("cross.fill", .red)
        case "Banking & Transfers": return ("building.columns.fill", .teal)
        default: return ("bag.fill", .indigo)
        }
    }
}

// MARK: - Financial Analytics Hub View

struct FinancialAnalyticsHubView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @StateObject private var engine = SpendingAnalyticsEngine.shared
    @StateObject private var currency = LiveCurrencyService.shared
    @StateObject private var assetRates = LiveAssetRatesService.shared
    @State private var selectedTab: Int = 0
    @State private var selectedCancelTarget: String? = nil
    @State private var showingCancelModal: Bool = false
    @State private var showingCaptureSheet: Bool = false

    private var tabPicker: some View {
        Picker("View", selection: $selectedTab) {
            Text("Breakdown").tag(0)
            Text("Warranties").tag(1)
            if isDemoMode {
                Text("Tax CSV").tag(2)
            } else {
                Text("Export").tag(2)
            }
            Text("Markets").tag(3)
            Text("Records").tag(4)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if engine.hasRealData {
                    // Hero Spend Summary Card (real vault receipts or Demo preview)
                    heroSpendCard

                    // Tab Switcher: five segments truncate at accessibility sizes, so use a menu there.
                    if dynamicTypeSize.isAccessibilitySize {
                        tabPicker
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        tabPicker
                            .pickerStyle(.segmented)
                    }

                    switch selectedTab {
                    case 0:
                        if engine.categories.isEmpty && engine.hasAnyAmounts {
                            ContentUnavailableView(
                                "No spending saved this month",
                                systemImage: "calendar",
                                description: Text("Receipts and bills dated this month will be broken down here.")
                            )
                            .padding(.vertical, 24)
                        } else if engine.categories.isEmpty {
                            ContentUnavailableView(
                                "No amounts detected yet",
                                systemImage: "chart.pie",
                                description: Text("Your saved financial items don't have parsed totals yet. Open any record to edit its amount.")
                            )
                            .padding(.vertical, 24)
                        } else {
                            categoryBreakdownSection
                        }
                    case 1:
                        if engine.warranties.isEmpty && engine.detectedSubscriptions.isEmpty {
                            ContentUnavailableView(
                                "No expiring warranties or bills",
                                systemImage: "shield.checkerboard",
                                description: Text("Add an expiry or due date to any receipt or policy to track its countdown here.")
                            )
                            .padding(.vertical, 24)
                        } else {
                            if !engine.warranties.isEmpty {
                                warrantiesSection
                            }
                            if !engine.detectedSubscriptions.isEmpty {
                                cancellationSection
                            }
                        }
                    case 2:
                        taxExportSection
                    case 3:
                        liveCurrencySection
                    case 4:
                        RealVaultLensView(
                            lensId: "MONEY",
                            emptyTitle: "No receipts or invoices yet",
                            emptyMessage: "Scan receipts, bills, or warranties to track your spending privately on-device.",
                            emptyIcon: "chart.pie"
                        )
                    default:
                        EmptyView()
                    }
                } else {
                    RealVaultLensView(
                        lensId: "MONEY",
                        emptyTitle: "No receipts or invoices yet",
                        emptyMessage: "Scan receipts, bills, or warranties to track your spending privately on-device.",
                        emptyIcon: "chart.pie"
                    )

                    liveCurrencySection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .readableWidth()
        }
        .navigationTitle("Finance & Spend Hub")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingCaptureSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.green)
                }
                .accessibilityLabel("Scan receipt")
            }
        }
        .sheet(isPresented: $showingCaptureSheet, onDismiss: {
            Task {
                if !isDemoMode {
                    await engine.loadFromVault()
                }
            }
        }) {
            CaptureSheet()
        }
        .task(id: isDemoMode) {
            if isDemoMode {
                engine.loadDemoPreview()
            } else {
                await engine.loadFromVault()
            }
            await currency.fetchLatestRates()
            await assetRates.fetchLatestRates()
        }
        .refreshable {
            if isDemoMode {
                engine.loadDemoPreview()
            } else {
                await engine.loadFromVault()
            }
            await currency.fetchLatestRates()
            await assetRates.fetchLatestRates()
        }
        .sheet(isPresented: $showingCancelModal) {
            cancellationNoticeSheet
        }
    }

    // MARK: - Subviews

    private var heroSpendCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveStack {
                HStack(spacing: 6) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.caption.weight(.bold))
                    Text("MONTHLY SPEND PULSE")
                        .scaledFont(size: 10, weight: .bold)
                        .capsTracking(1.0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.2), in: Capsule())
                .foregroundStyle(.white)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: engine.isChangeNegative ? "arrow.down.right" : "arrow.up.right")
                        .scaledFont(size: 10, weight: .bold)
                    Text(engine.monthlyChangePercentage)
                        .font(.caption.weight(.bold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((engine.isChangeNegative ? Color.teal : Color.orange).opacity(0.9), in: Capsule())
                .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(engine.currentMonthTotal)
                    .scaledFont(size: 36, weight: .heavy, design: .rounded)
                    .foregroundStyle(.white)
                Text("Total across \(engine.totalReceiptCount) recognized vault receipts")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                if engine.otherCurrencyCount > 0 {
                    Text("\(engine.otherCurrencyCount) items in another currency not included")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }

            Divider()
                .overlay(Color.white.opacity(0.2))

            AdaptiveStack {
                Text("Last Month: \(engine.previousMonthTotal)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))

                Spacer()

                Text("\(engine.categories.count) Active Categories")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color.green, Color(red: 0.1, green: 0.5, blue: 0.3)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .shadow(color: Color.green.opacity(0.25), radius: 10, y: 5)
    }

    private var categoryBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveStack {
                Label("Spending by Category", systemImage: "chart.pie.fill")
                    .font(.headline)
                Spacer()
                Text("100% On-Device")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }

            ForEach(engine.categories) { cat in
                VStack(alignment: .leading, spacing: 8) {
                    AdaptiveStack {
                        HStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(cat.color.opacity(0.15))
                                    .frame(width: 32, height: 32)
                                Image(systemName: cat.icon)
                                    .scaledFont(size: 14)
                                    .foregroundStyle(cat.color)
                            }
                            // Bucket names double as identifiers; translate them only for display.
                            Text(LocalizedStringKey(cat.name))
                                .font(.subheadline.weight(.semibold))
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(cat.totalFormatted)
                                .font(.subheadline.weight(.bold))
                            Text("\(Int(cat.percentage * 100))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Progress Bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 7)
                            Capsule()
                                .fill(cat.color)
                                .frame(width: geo.size.width * CGFloat(cat.percentage), height: 7)
                        }
                    }
                    .frame(height: 7)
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

    private var warrantiesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Warranties & Return Windows", systemImage: "shield.checkerboard")
                    .font(.headline)
                Spacer()
                Text("\(engine.warranties.count) Tracked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(engine.warranties) { war in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(war.title)
                                .font(.subheadline.weight(.bold))
                            Text(war.issuer)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(war.daysRemaining) days left")
                                .font(.caption.weight(.heavy))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    war.isUrgent ? Color.red.opacity(0.18) : Color.green.opacity(0.18),
                                    in: Capsule()
                                )
                                .foregroundStyle(war.isUrgent ? Color.red : Color.green)
                        }
                    }

                    HStack(spacing: 8) {
                        Label(war.expirationFormatted, systemImage: "calendar")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Spacer()

                        Text("Ref: \(war.policyNumber)")
                            .scaledFont(size: 10, design: .monospaced)
                            .foregroundStyle(.secondary)
                    }

                    // Progress Bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 6)
                            Capsule()
                                .fill(war.isUrgent ? Color.red : Color.green)
                                .frame(width: geo.size.width * CGFloat(war.progress), height: 6)
                        }
                    }
                    .frame(height: 6)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(war.isUrgent ? Color.red.opacity(0.3) : Color.primary.opacity(0.08), lineWidth: 0.8)
                )
            }
        }
    }

    private var taxExportSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if isDemoMode {
                    Label("Tax-Deductible Receipts", systemImage: "doc.text.badge.plus")
                        .font(.headline)
                    Text("Export formatted CSV of qualified receipts and expenses for tax season.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    // Real data: no "deductible" claim and no cross-currency total.
                    Label("Export your records", systemImage: "doc.text.badge.plus")
                        .font(.headline)
                    Text("A CSV of your saved receipts and bills, with each amount in its own currency.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if isDemoMode {
                        Text("TOTAL DEDUCTIBLE QUALIFIED")
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(.secondary)
                        Text(engine.totalTaxDeductible)
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(.green)
                    } else {
                        Text("\(engine.taxItems.count) records ready to export")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                Spacer()

                ShareLink(item: engine.generateTaxCsvReport(), preview: SharePreview(isDemoMode ? "Nemory-Tax-Deductions.csv" : "Nemory-Records.csv")) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Export CSV")
                            .font(.subheadline.weight(.bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.green, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.green.opacity(0.25), lineWidth: 0.8)
            )

            ForEach(engine.taxItems) { item in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 6) {
                            Text(item.merchant)
                            Text("•")
                            Text(item.category)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(item.amount)
                            .font(.subheadline.weight(.bold))
                        Text(item.date)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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

    private var liveCurrencySection: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Live FX Rates
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Live FX Converter", systemImage: "coloncurrencysign.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Color.indigo)
                    Spacer()
                    Text("ECB LIVE")
                        .scaledFont(size: 9, weight: .bold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.indigo.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.indigo)
                }

                VStack(spacing: 8) {
                    currencyRow(currencyCode: "EUR", name: "Euro (€)", rate: currency.rates["EUR"] ?? 0.92)
                    currencyRow(currencyCode: "AED", name: "UAE Dirham (AED)", rate: currency.rates["AED"] ?? 3.6725)
                    currencyRow(currencyCode: "GBP", name: "British Pound (£)", rate: currency.rates["GBP"] ?? 0.78)
                    currencyRow(currencyCode: "SAR", name: "Saudi Riyal (SAR)", rate: currency.rates["SAR"] ?? 3.75)
                    currencyRow(currencyCode: "JPY", name: "Japanese Yen (¥)", rate: currency.rates["JPY"] ?? 154.5)
                }
            }

            // Live Crypto & Digital Asset Valuation
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Digital Asset Valuation Radar", systemImage: "bitcoinsign.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Color.orange)
                    Spacer()
                    Text("COINGECKO LIVE")
                        .scaledFont(size: 9, weight: .bold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.orange)
                }

                VStack(spacing: 8) {
                    ForEach(assetRates.assets) { asset in
                        cryptoAssetRow(asset: asset)
                    }
                }
            }
        }
    }

    private func cryptoAssetRow(asset: CryptoAssetRate) -> some View {
        HStack {
            HStack(spacing: 10) {
                Image(systemName: asset.iconName)
                    .font(.title2)
                    .foregroundStyle(Color.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.name)
                        .font(.subheadline.weight(.heavy))
                    Text(asset.symbol)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("$\(String(format: "%.2f", asset.priceUsd))")
                    .font(.subheadline.weight(.bold))
                HStack(spacing: 4) {
                    Text("\(String(format: "%.0f", asset.priceAed)) AED")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(asset.change24h >= 0 ? "+" : "")\(String(format: "%.2f", asset.change24h))%")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(asset.change24h >= 0 ? Color.green : Color.red)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.orange.opacity(0.2), lineWidth: 0.8)
        )
    }

    private func currencyRow(currencyCode: String, name: String, rate: Double) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(currencyCode)
                    .font(.subheadline.weight(.heavy))
                Text(name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("1 USD = \(String(format: "%.3f", rate)) \(currencyCode)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.indigo)
                Text("Live European Central Bank FX")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.indigo.opacity(0.18), lineWidth: 0.8)
        )
    }

    private var cancellationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Subscription Cancellation Concierge", systemImage: "xmark.shield.fill")
                    .font(.headline)
                    .foregroundStyle(Color.red)
                Spacer()
                Text("1-TAP NOTICE")
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.red)
            }

            Text("Auto-generate formal, legally structured cancellation notices with your member reference code to stop unwanted recurring charges.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(engine.detectedSubscriptions) { sub in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sub.name)
                            .font(.subheadline.weight(.bold))
                        Text("\(sub.priceFormatted) • Ref: \(sub.reference)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        selectedCancelTarget = sub.name
                        showingCancelModal = true
                    } label: {
                        Text("Cancel")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.white)
                            .minTouchTarget()
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.red.opacity(0.2), lineWidth: 0.8)
                )
            }
        }
    }

    private var cancellationNoticeSheet: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack {
                    Text("Subscription Termination Notice")
                        .font(.headline.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") {
                        showingCancelModal = false
                    }
                    .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                }
                .padding(.top, 16)

                VStack(alignment: .leading, spacing: 12) {
                    Text("PRE-FILLED LEGAL CANCELLATION LETTER")
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(.secondary)

                    let noticeText = """
                    Subject: Formal Notice of Subscription Cancellation - \(selectedCancelTarget ?? "Membership")

                    Dear Customer Support Team,

                    Please accept this communication as formal notice to terminate my subscription for \(selectedCancelTarget ?? "my service"), effective immediately.

                    Please ensure that no further recurring payments are debited from my payment method on file, and send written confirmation of this termination to my email.

                    Sincerely,
                    [Your Name]
                    Account Reference: [Your Account Reference]
                    """

                    Text(noticeText)
                        .font(.system(.caption, design: .monospaced))
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                    Button {
                        let encoded = noticeText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                        if let mailUrl = URL(string: "mailto:?subject=Subscription%20Cancellation&body=\(encoded)") {
                            UIApplication.shared.open(mailUrl)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "envelope.fill")
                            Text("Send via Mail App")
                                .font(.subheadline.weight(.bold))
                        }
                        .frame(maxWidth: .infinity, minHeight: NemoryLayout.minTouchTarget)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .readableWidth(NemoryLayout.maxFormWidth)
        }
    }
}
