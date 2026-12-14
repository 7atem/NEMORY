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

    /// Sendable results of the shared money builders, computed in the bridge callback.
    private struct MoneyLoad: Sendable {
        struct Bucket: Sendable {
            let name: String
            let amount: Double
            let share: Double
        }
        struct Warranty: Sendable {
            let id: String
            let title: String
            let issuer: String
            let reference: String
            let expiry: Date
            let daysRemaining: Int
            let elapsed: Double
            let isUrgent: Bool
        }
        struct Record: Sendable {
            let id: String
            let title: String
            let merchant: String
            let dateText: String?
            let date: Date
            let amount: Double
            let code: String?
            let bucket: String
            let isSubscription: Bool
            let reference: String
        }
        var hasItems = false
        var hasAnyAmounts = false
        var total: Double = 0
        var previousTotal: Double = 0
        var currency: String?
        var change: Double?
        var counted = 0
        var otherCurrency = 0
        var buckets: [Bucket] = []
        var warranties: [Warranty] = []
        var records: [Record] = []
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

        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let load: MoneyLoad = await withCheckedContinuation { continuation in
            bridge.loadItemsWithDetails(lensTag: nil) { details in
                continuation.resume(returning: Self.computeMoney(details, nowMillis: nowMillis))
            }
        }

        guard load.hasItems, !DecoySessionState.shared.isDecoy else {
            clear()
            return
        }

        let expiryFormatter = DateFormatter()
        expiryFormatter.dateStyle = .medium
        let monthFormatter = DateFormatter()
        monthFormatter.dateFormat = "MMM yyyy"

        // Totals cover this calendar month only, in its most common currency. Amounts in
        // another currency are counted and disclosed, never converted or relabelled.
        self.hasAnyAmounts = load.hasAnyAmounts
        self.otherCurrencyCount = load.otherCurrency
        self.totalReceiptCount = load.counted
        self.currentMonthTotal = VaultCurrency.format(load.total, code: load.currency)
        self.previousMonthTotal = VaultCurrency.format(load.previousTotal, code: load.currency)

        if let change = load.change {
            let pct = change * 100.0
            self.isChangeNegative = pct < 0
            self.monthlyChangePercentage = String(format: "%@%.1f%%", pct >= 0 ? "+" : "", pct)
        } else {
            self.isChangeNegative = false
            self.monthlyChangePercentage = String(localized: "\(load.counted) saved")
        }

        self.categories = load.buckets.map { bucket in
            let style = Self.bucketStyle(for: bucket.name)
            return ExpenseCategoryItem(
                id: "cat-\(bucket.name)",
                name: bucket.name,
                totalFormatted: VaultCurrency.format(bucket.amount, code: load.currency),
                amount: bucket.amount,
                percentage: min(1.0, bucket.share),
                icon: style.icon,
                color: style.color
            )
        }

        self.warranties = load.warranties.map { war in
            WarrantyCardItem(
                id: war.id,
                title: war.title,
                issuer: war.issuer,
                category: String(localized: "Warranty"),
                daysRemaining: war.daysRemaining,
                totalDays: war.elapsed < 1 ? Int((Double(war.daysRemaining) / (1 - war.elapsed)).rounded()) : war.daysRemaining,
                progress: min(1.0, max(0.05, 1 - war.elapsed)),
                expirationFormatted: expiryFormatter.string(from: war.expiry),
                policyNumber: war.reference,
                isUrgent: war.isUrgent
            )
        }

        self.taxItems = load.records.map { record in
            TaxDeductibleItem(
                id: record.id,
                title: record.title,
                merchant: record.merchant,
                date: record.dateText ?? monthFormatter.string(from: record.date),
                amount: VaultCurrency.format(record.amount, code: record.code),
                category: record.bucket
            )
        }
        self.detectedSubscriptions = load.records.filter(\.isSubscription).map { record in
            DetectedSubscriptionItem(
                id: record.id,
                name: record.title,
                priceFormatted: VaultCurrency.format(record.amount, code: record.code),
                reference: record.reference
            )
        }
        // No combined "deductible" total for real data: Nemory cannot know tax status and
        // the records may be in several currencies. The export section shows a record count.
        self.totalTaxDeductible = ""
        self.hasRealData = true
    }

    /// Every money rule (amounts, currency, this month only, buckets, warranties) comes from
    /// the shared Kotlin builders in shared/commonMain, tested once for Android and iOS.
    /// This only reshapes their results into Sendable values for the views.
    private nonisolated static func computeMoney(_ details: [VaultItemDetail], nowMillis: Int64) -> MoneyLoad {
        var load = MoneyLoad()
        let all = IosLensInput.shared.from(details: details)
        let money = all.filter { $0.primaryLensId == "MONEY" || $0.lensTags.contains("MONEY") }
        // Warranty cards are often filed under Bureaucracy; they count only for warranty checks.
        let related = all.filter { $0.primaryLensId == "BUREAUCRACY" || $0.lensTags.contains("BUREAUCRACY") }
        var seen = Set<String>()
        let warrantyPool = (money + related).filter { seen.insert($0.id).inserted }

        var metaById: [String: [String: String]] = [:]
        for detail in details {
            metaById[detail.id] = IosLensMapping.shared.parseMetadata(raw: detail.parsedMetadataJson)
        }
        func reference(_ id: String, _ keys: [String]) -> String {
            let meta = metaById[id] ?? [:]
            return keys.lazy.compactMap { meta[$0] }.first ?? String(id.suffix(6)).uppercased()
        }

        let window = IosLensInput.shared.monthWindow(nowMillis: nowMillis)
        if let spend = VaultMoneyInsights.shared.monthlySpend(items: money, window: window) {
            load.total = spend.total
            load.previousTotal = spend.previousMonthTotal
            load.currency = spend.currencyCode
            load.change = spend.changeVsLastMonth?.doubleValue
            load.counted = Int(spend.countedItems)
            load.otherCurrency = Int(spend.otherCurrencyCount)
            load.buckets = spend.buckets.map {
                MoneyLoad.Bucket(name: bucketName($0.bucket), amount: $0.amount, share: Double($0.share))
            }
        }

        load.warranties = VaultMoneyInsights.shared.warranties(items: warrantyPool, now: nowMillis).map { war in
            MoneyLoad.Warranty(
                id: war.itemId,
                title: war.title,
                issuer: war.issuer ?? "",
                reference: reference(war.itemId, ["Policy Number", "Receipt Number", "Invoice Number", "Reference", "Serial Number"]),
                expiry: Date(timeIntervalSince1970: Double(war.expiryMillis) / 1000.0),
                daysRemaining: Int(war.daysRemaining),
                elapsed: Double(war.elapsed),
                isUrgent: war.isUrgent
            )
        }

        for item in money where !item.isArchived {
            guard let amount = item.amount?.doubleValue else { continue }
            let bucket = VaultMoneyInsights.shared.bucketOf(item: item)
            load.records.append(MoneyLoad.Record(
                id: item.id,
                title: item.title,
                merchant: item.merchant ?? item.title,
                dateText: metaById[item.id]?["Date"],
                date: Date(timeIntervalSince1970: Double(VaultMoneyInsights.shared.spendDate(item: item)) / 1000.0),
                amount: amount,
                code: item.currencyCode,
                bucket: bucketName(bucket),
                isSubscription: bucket == SpendBucket.subscriptions,
                reference: reference(item.id, ["Account Number", "Policy Number", "Invoice Number", "Receipt Number"])
            ))
        }
        load.hasAnyAmounts = !load.records.isEmpty
        load.hasItems = !money.isEmpty || !load.warranties.isEmpty
        return load
    }

    /// Display names for the shared spending buckets (the same buckets as Android).
    /// They double as catalog keys, so the views translate them with LocalizedStringKey.
    private nonisolated static func bucketName(_ bucket: SpendBucket) -> String {
        if bucket == SpendBucket.purchases { return "Purchases & receipts" }
        if bucket == SpendBucket.bills { return "Bills & utilities" }
        if bucket == SpendBucket.invoices { return "Invoices" }
        if bucket == SpendBucket.subscriptions { return "Subscriptions" }
        return "Other"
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

    private nonisolated static func bucketStyle(for name: String) -> (icon: String, color: Color) {
        switch name {
        case "Purchases & receipts": return ("bag.fill", .green)
        case "Bills & utilities": return ("bolt.fill", .orange)
        case "Invoices": return ("doc.text.fill", .blue)
        case "Subscriptions": return ("repeat", .purple)
        default: return ("square.grid.2x2.fill", .gray)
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
