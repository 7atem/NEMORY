import SwiftUI
import shared
import UIKit
import HealthKit

// MARK: - HealthKit Connector

@MainActor
final class HealthKitConnector: ObservableObject {
    static let shared = HealthKitConnector()

    /// Checks the embedded provisioning profile (present on sideloaded / dev / TestFlight builds)
    /// for `com.apple.developer.healthkit`. Calling `HKHealthStore.requestAuthorization` without
    /// that entitlement throws an uncatchable Objective-C `NSInvalidArgumentException` (`SIGABRT`).
    private static func hasHealthKitEntitlement() -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let profile = String(data: data, encoding: .ascii) ?? String(data: data, encoding: .isoLatin1) else {
            // App Store builds do not ship embedded.mobileprovision; only signed HealthKit builds ship there.
            return false
        }
        return profile.contains("com.apple.developer.healthkit")
        #endif
    }

    private lazy var healthStore: HKHealthStore? = {
        guard Self.hasHealthKitEntitlement(), HKHealthStore.isHealthDataAvailable() else { return nil }
        return HKHealthStore()
    }()

    @Published var isHealthKitAvailable: Bool = false
    @Published var isAuthorized: Bool = false
    @Published var authorizationStatusText: String = "Not Connected"
    @Published var isSyncing: Bool = false

    // Synced Vitals Data (zeros until real HealthKit query succeeds)
    @Published var todaySteps: Int = 0
    @Published var stepGoal: Int = 10000
    @Published var restingHeartRate: Int = 0
    @Published var activeCalories: Int = 0
    @Published var sleepDurationFormatted: String = "—"
    @Published var lastSyncDate: Date? = nil

    init() {
        let entitled = Self.hasHealthKitEntitlement()
        self.isHealthKitAvailable = entitled && HKHealthStore.isHealthDataAvailable()
        if self.isHealthKitAvailable {
            self.authorizationStatusText = String(localized: "Available")
        } else if !entitled {
            self.authorizationStatusText = String(localized: "Not available in this version of the app")
        } else {
            self.authorizationStatusText = String(localized: "Unsupported")
        }
    }

    func requestAuthorization() async {
        guard !DecoySessionState.shared.isDecoy else {
            resetVitals()
            self.authorizationStatusText = String(localized: "Unavailable in Decoy Mode")
            return
        }
        guard Self.hasHealthKitEntitlement() else {
            self.isHealthKitAvailable = false
            self.isAuthorized = false
            self.authorizationStatusText = String(localized: "Not available in this version of the app")
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            self.authorizationStatusText = String(localized: "Unsupported")
            return
        }

        self.isSyncing = true
        defer { self.isSyncing = false }

        var readTypes: Set<HKObjectType> = []
        if let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) {
            readTypes.insert(stepType)
        }
        if let rhrType = HKQuantityType.quantityType(forIdentifier: .restingHeartRate) {
            readTypes.insert(rhrType)
        }
        if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            readTypes.insert(hrType)
        }
        if let calType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            readTypes.insert(calType)
        }
        if let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
            readTypes.insert(sleepType)
        }

        guard let healthStore else {
            self.authorizationStatusText = String(localized: "Unsupported")
            return
        }

        do {
            try await healthStore.requestAuthorization(toShare: [], read: readTypes)
            self.isAuthorized = true
            self.authorizationStatusText = String(localized: "Synced with Apple Health")
            await fetchLatestVitals()
        } catch {
            self.isAuthorized = false
            self.authorizationStatusText = error.localizedDescription
        }
    }

    func resetVitals() {
        todaySteps = 0
        restingHeartRate = 0
        activeCalories = 0
        sleepDurationFormatted = "—"
        lastSyncDate = nil
    }

    func fetchLatestVitals() async {
        guard !DecoySessionState.shared.isDecoy, HKHealthStore.isHealthDataAvailable() else {
            resetVitals()
            return
        }
        self.isSyncing = true
        defer { self.isSyncing = false }

        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let todayPredicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)

        if let steps = await queryCumulativeSum(identifier: .stepCount, unit: .count(), predicate: todayPredicate) {
            self.todaySteps = Int(steps.rounded())
        }
        if let kcal = await queryCumulativeSum(identifier: .activeEnergyBurned, unit: .kilocalorie(), predicate: todayPredicate) {
            self.activeCalories = Int(kcal.rounded())
        }
        if let rhr = await queryLatestQuantity(identifier: .restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute())) {
            self.restingHeartRate = Int(rhr.rounded())
        } else if let hr = await queryLatestQuantity(identifier: .heartRate, unit: HKUnit.count().unitDivided(by: .minute())) {
            self.restingHeartRate = Int(hr.rounded())
        }
        if let sleepMinutes = await queryRecentSleepMinutes(endingAt: now), sleepMinutes > 0 {
            let hours = sleepMinutes / 60
            let mins = sleepMinutes % 60
            self.sleepDurationFormatted = "\(hours)h \(mins)m"
        }

        self.lastSyncDate = Date()
    }

    private func queryCumulativeSum(identifier: HKQuantityTypeIdentifier, unit: HKUnit, predicate: NSPredicate) async -> Double? {
        guard let healthStore, let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: quantityType, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, _ in
                let value = result?.sumQuantity()?.doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            healthStore.execute(query)
        }
    }

    private func queryLatestQuantity(identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        guard let healthStore, let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: quantityType, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                let sample = samples?.first as? HKQuantitySample
                continuation.resume(returning: sample?.quantity.doubleValue(for: unit))
            }
            healthStore.execute(query)
        }
    }

    private func queryRecentSleepMinutes(endingAt now: Date) async -> Int? {
        guard let healthStore, let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let start = now.addingTimeInterval(-24 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now, options: [])
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: sleepType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                guard let categorySamples = samples as? [HKCategorySample] else {
                    continuation.resume(returning: nil)
                    return
                }
                let totalSeconds = categorySamples.reduce(0.0) { acc, sample in
                    let isAsleep: Bool
                    if #available(iOS 16.0, *) {
                        isAsleep = sample.value == HKCategoryValueSleepAnalysis.asleepCore.rawValue ||
                            sample.value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue ||
                            sample.value == HKCategoryValueSleepAnalysis.asleepREM.rawValue ||
                            sample.value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
                    } else {
                        isAsleep = sample.value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
                    }
                    return isAsleep ? acc + sample.endDate.timeIntervalSince(sample.startDate) : acc
                }
                continuation.resume(returning: totalSeconds > 0 ? Int(totalSeconds / 60.0) : nil)
            }
            healthStore.execute(query)
        }
    }
}

// MARK: - Models

struct MedicalSubscriptionItem: Identifiable, Sendable {
    let id: String
    let name: String
    let category: String
    let doctorOrPharmacy: String
    let dosageInstructions: String
    let nextRefillDate: Date
    let daysRemaining: Int
    let totalCycleDays: Int
    let pillsLeft: Int
    let totalPills: Int
    let rxNumber: String
    let monthlyCost: String
    let autoRefillActive: Bool
    var didTakeDoseToday: Bool
    /// False when the saved item has no refill or expiry date: no countdown or reminder is invented.
    var hasRefillDate: Bool = true
}

// MARK: - Health Hub View

struct HealthHubView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // Emergency medical profile lives in the Keychain (see MedicalProfileStore), not UserDefaults.
    @ObservedObject private var medicalProfile = MedicalProfileStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var health = HealthKitConnector.shared
    @StateObject private var calendar = CalendarConnector.shared
    @StateObject private var airQuality = LiveAirQualityService.shared
    @StateObject private var fdaSafety = LiveDrugSafetyService.shared
    @State private var showingAddMedSheet = false
    @State private var showingEditMedicalProfile = false
    @State private var showingSyncAlert = false
    @State private var didSyncSuccess = false
    @State private var prescriptions: [MedicalSubscriptionItem] = []

    private let bridge = IosVaultBridge.shared

    private struct HealthItemSnapshot: Sendable {
        let id: String
        let title: String
        let summary: String?
        let rawOcrText: String?
        let parsedMetadataJson: String
        let createdAtMillis: Int64
        let expiryDateMillis: Int64
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Apple Health Hero Sync Header
                appleHealthSyncHeader

                // Real Apple Health Vitals Metric Grid (when authorized or Demo preview)
                if health.isAuthorized || isDemoMode {
                    vitalsMetricGrid
                }

                // Live Air Quality & UV Radar (Demo preview only — avoids showing NYC AQI to global users)
                if isDemoMode {
                    liveAirQualityCard
                }

                // Prescriptions & Refill Countdowns (real vault or Demo preview)
                if !prescriptions.isEmpty {
                    medicalSubscriptionsSection
                }

                // Real Upcoming Medical Appointments from Apple Calendar (zero-effort enrichment)
                let healthAppointments = calendar.upcomingEvents.filter { $0.suggestedLens == "HEALTH" }
                if !isDemoMode && !DecoySessionState.shared.isDecoy && !healthAppointments.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Upcoming Appointments", systemImage: "calendar.badge.clock")
                            .font(.headline)
                            .foregroundStyle(.red)
                        ForEach(healthAppointments.prefix(3)) { event in
                            HStack(spacing: 12) {
                                Image(systemName: "stethoscope")
                                    .font(.title3)
                                    .foregroundStyle(.red)
                                    .frame(width: 36, height: 36)
                                    .background(Color.red.opacity(0.12), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text(event.startDate.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }

                // FDA Drug Safety & Recall Verification (Demo preview only — avoids claiming 4 verified meds)
                if isDemoMode {
                    fdaSafetyVerificationCard
                }

                // Editable Emergency Medical ID & Insurance Card (hidden in Decoy Mode)
                if !DecoySessionState.shared.isDecoy {
                    emergencyMedicalProfileSection
                }

                // Real Health Vault Records
                if !isDemoMode {
                    RealVaultLensView(
                        lensId: "HEALTH",
                        emptyTitle: "No health records yet",
                        emptyMessage: "Save prescriptions, lab results, or medical insurance cards privately on-device, or tap + to add a medication.",
                        emptyIcon: "heart.text.square"
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .readableWidth()
        }
        .navigationTitle("Health & Medical Hub")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddMedSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.red)
                }
                .accessibilityLabel("Add medication")
            }
        }
        .sheet(isPresented: $showingAddMedSheet) {
            AddMedicationSheet { newMed in
                if isDemoMode {
                    prescriptions.append(newMed)
                } else {
                    Task {
                        await saveMedicationToVault(newMed)
                        await loadPrescriptionsFromVault()
                    }
                }
            }
        }
        .sheet(isPresented: $showingEditMedicalProfile) {
            EditMedicalProfileSheet(
                bloodType: $medicalProfile.bloodType,
                allergies: $medicalProfile.allergies,
                insuranceProvider: $medicalProfile.insuranceProvider,
                memberId: $medicalProfile.memberId
            )
        }
        .task(id: isDemoMode) {
            if isDemoMode {
                loadDemoPrescriptions()
                await airQuality.fetchAirQuality()
                await fdaSafety.checkDrugSafety()
            } else {
                await loadPrescriptionsFromVault()
            }
            if health.isAuthorized {
                await health.fetchLatestVitals()
            }
        }
        .refreshable {
            if isDemoMode {
                loadDemoPrescriptions()
                await airQuality.fetchAirQuality()
                await fdaSafety.checkDrugSafety()
            } else {
                await loadPrescriptionsFromVault()
            }
            if health.isAuthorized {
                await health.fetchLatestVitals()
            }
        }
    }

    private func loadDemoPrescriptions() {
        prescriptions = [
            MedicalSubscriptionItem(
                id: "demo-med-1",
                name: "Atorvastatin 20mg",
                category: "Prescription",
                doctorOrPharmacy: "Dr. Sarah Jenkins • Mount Sinai",
                dosageInstructions: "1 tablet daily at bedtime",
                nextRefillDate: Date().addingTimeInterval(5 * 86400),
                daysRemaining: 5,
                totalCycleDays: 30,
                pillsLeft: 5,
                totalPills: 30,
                rxNumber: "RX-9048210",
                monthlyCost: "$15.00",
                autoRefillActive: true,
                didTakeDoseToday: true
            ),
            MedicalSubscriptionItem(
                id: "demo-med-2",
                name: "Daily Omega-3 & D3 Pack",
                category: "Supplement",
                doctorOrPharmacy: "Pharmacy Auto-Refill",
                dosageInstructions: "2 softgels with morning breakfast",
                nextRefillDate: Date().addingTimeInterval(12 * 86400),
                daysRemaining: 12,
                totalCycleDays: 60,
                pillsLeft: 24,
                totalPills: 120,
                rxNumber: "SUB-89210",
                monthlyCost: "$28.50",
                autoRefillActive: true,
                didTakeDoseToday: false
            )
        ]
    }

    private func loadPrescriptionsFromVault() async {
        guard !DecoySessionState.shared.isDecoy else {
            prescriptions = []
            return
        }

        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let loaded: (snapshots: [HealthItemSnapshot], meds: [MedicationSnapshot]) = await withCheckedContinuation { continuation in
            bridge.loadItemsWithDetails(lensTag: "HEALTH") { details in
                let snapshots = details.map { detail in
                    HealthItemSnapshot(
                        id: detail.id,
                        title: detail.title,
                        summary: detail.summary,
                        rawOcrText: detail.rawOcrText,
                        parsedMetadataJson: detail.parsedMetadataJson,
                        createdAtMillis: detail.createdAtMillis,
                        expiryDateMillis: detail.expiryDateMillis
                    )
                }
                continuation.resume(returning: (snapshots, Self.computeMedications(details, nowMillis: nowMillis)))
            }
        }
        guard !DecoySessionState.shared.isDecoy else {
            prescriptions = []
            return
        }

        let now = Date()
        let todayKeyFmt = DateFormatter()
        todayKeyFmt.dateFormat = "yyyy-MM-dd"
        let todayStamp = todayKeyFmt.string(from: now)

        // Zero-effort auto-fill: if the user scanned a medical insurance card, populate Emergency Medical ID automatically
        for snap in loaded.snapshots {
            let meta = Self.parseMetadata(snap.parsedMetadataJson)
            let blob = "\(snap.title) \(meta["Document Type"] ?? "") \(meta["Medication"] ?? "") \(snap.summary ?? "")".lowercased()
            if blob.contains("insurance") || blob.contains("تأمين") || meta["Policy Number"] != nil || meta["Member ID"] != nil {
                if medicalProfile.insuranceProvider.isEmpty,
                   let provider = meta["Merchant / Issuer"] ?? meta["Provider"] ?? (!snap.title.isEmpty ? snap.title : nil) {
                    medicalProfile.insuranceProvider = provider
                }
                if medicalProfile.memberId.isEmpty,
                   let member = meta["Member ID"] ?? meta["Policy Number"] ?? meta["Reference"] {
                    medicalProfile.memberId = member
                }
            }
        }

        // The list, its order and the refill countdown come from the shared VaultMedications
        // builder: only saved prescriptions, and no refill date unless one was saved.
        prescriptions = loaded.meds.map { med in
            let daysLeft = med.refillInDays ?? 0
            let totalCycle = max(daysLeft, 30)
            return MedicalSubscriptionItem(
                id: med.id,
                name: med.name,
                category: med.category ?? "Prescription",
                doctorOrPharmacy: med.prescriber ?? String(localized: "Saved in Health Vault"),
                dosageInstructions: med.dosage ?? med.frequency ?? String(localized: "As directed"),
                nextRefillDate: med.refillInDays.map { now.addingTimeInterval(Double($0) * 86400) } ?? now,
                daysRemaining: daysLeft,
                totalCycleDays: totalCycle,
                pillsLeft: daysLeft,
                totalPills: totalCycle,
                rxNumber: med.rxNumber ?? String(med.id.suffix(6)).uppercased(),
                monthlyCost: med.cost ?? "—",
                autoRefillActive: false,
                didTakeDoseToday: UserDefaults.standard.bool(forKey: "nemory_dose_\(med.id)_\(todayStamp)"),
                hasRefillDate: med.refillInDays != nil
            )
        }
    }

    private struct MedicationSnapshot: Sendable {
        let id: String
        let name: String
        let category: String?
        let prescriber: String?
        let dosage: String?
        let frequency: String?
        let refillInDays: Int?
        let rxNumber: String?
        let cost: String?
    }

    private nonisolated static func computeMedications(_ details: [VaultItemDetail], nowMillis: Int64) -> [MedicationSnapshot] {
        let items = IosLensInput.shared.from(details: details)
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var metaById: [String: [String: String]] = [:]
        for detail in details {
            metaById[detail.id] = IosLensMapping.shared.parseMetadata(raw: detail.parsedMetadataJson)
        }
        return VaultMedications.shared.from(items: items, now: nowMillis).map { med in
            let meta = metaById[med.itemId] ?? [:]
            return MedicationSnapshot(
                id: med.itemId,
                name: med.name,
                category: byId[med.itemId]?.subtype,
                prescriber: med.prescriber,
                dosage: med.dosage,
                frequency: med.frequency,
                refillInDays: med.refillInDays.map { Int($0.int32Value) },
                rxNumber: meta["Rx Number"] ?? meta["Reference"],
                cost: meta["Total Amount"] ?? meta["Monthly Cost"]
            )
        }
    }

    private func saveMedicationToVault(_ med: MedicalSubscriptionItem) async {
        guard !DecoySessionState.shared.isDecoy else { return }

        let card = DocumentCardRenderer.renderCard(
            title: med.name,
            category: med.category,
            metadata: [
                ("Doctor / Pharmacy", med.doctorOrPharmacy),
                ("Dosage", med.dosageInstructions),
                ("Rx Number", med.rxNumber),
                ("Refill In", "\(med.daysRemaining) days")
            ],
            accentColor: .systemRed
        )
        guard let jpeg = card.jpegData(compressionQuality: 0.85) else { return }
        let tempPath = NSTemporaryDirectory() + "med-\(UUID().uuidString).jpg"
        guard FileManager.default.createFile(
            atPath: tempPath,
            contents: jpeg,
            attributes: [.protectionKey: FileProtectionType.complete]
        ) else { return }

        let metaDict: [String: String] = [
            "Document Type": med.category,
            "Medication": med.name,
            "Doctor": med.doctorOrPharmacy,
            "Dosage": med.dosageInstructions,
            "Rx Number": med.rxNumber,
            "Monthly Cost": med.monthlyCost
        ].filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        let metaData = try? JSONSerialization.data(withJSONObject: metaDict)
        let metaJson = metaData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let expiryMillis = Int64(med.nextRefillDate.timeIntervalSince1970 * 1000)

        let savedId: String? = await withCheckedContinuation { continuation in
            bridge.importCapturedDocument(
                tempPath: tempPath,
                sourceName: "HEALTH_HUB",
                title: med.name,
                summary: "\(med.dosageInstructions) • \(med.doctorOrPharmacy)",
                rawOcrText: "\(med.name)\n\(med.doctorOrPharmacy)\n\(med.dosageInstructions)\nRx: \(med.rxNumber)",
                parsedMetadataJson: metaJson,
                lensTags: ["HEALTH"],
                primaryLensId: "HEALTH",
                expiryDateMillis: expiryMillis,
                evidenceCoordinatesJson: "{}"
            ) { itemId in
                try? FileManager.default.removeItem(atPath: tempPath)
                continuation.resume(returning: itemId)
            }
        }

        if let savedId {
            VaultNotificationScheduler.syncAlerts(
                itemId: savedId,
                expiryDate: med.nextRefillDate,
                alertDate: nil
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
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

    // MARK: - Live Air Quality & UV Radar

    private var liveAirQualityCard: some View {
        let snap = airQuality.snapshot ?? AirQualitySnapshot(
            aqi: 38,
            pm25: 8.4,
            uvIndex: 3.2,
            category: "Good",
            healthAdvice: "Air quality is ideal for outdoor walks, runs, and lung health.",
            icon: "leaf.fill",
            badgeColorName: "green"
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Live Air & UV Radar", systemImage: "aqi.medium")
                    .font(.headline)
                    .foregroundStyle(Color.teal)

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(snap.badgeColorName == "green" ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("AQI \(snap.aqi) • \(snap.category)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(snap.badgeColorName == "green" ? Color.green : Color.orange)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((snap.badgeColorName == "green" ? Color.green : Color.orange).opacity(0.12), in: Capsule())
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AIR QUALITY INDEX")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(snap.aqi)")
                            .font(.title2.weight(.bold))
                        Text("US AQI")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 3) {
                    Text("FINE PARTICLES PM2.5")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.1f", snap.pm25))
                            .font(.title2.weight(.bold))
                        Text("µg/m³")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 3) {
                    Text("UV INDEX")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.1f", snap.uvIndex))
                            .font(.title2.weight(.bold))
                        Text(snap.uvIndex > 5 ? LocalizedStringKey("High") : LocalizedStringKey("Mod"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "figure.run.circle.fill")
                    .foregroundStyle(Color.teal)
                    .font(.subheadline)
                Text(snap.healthAdvice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.teal.opacity(0.2), lineWidth: 0.8)
        )
    }

    // MARK: - FDA Drug Safety & Recall Verification

    private var fdaSafetyVerificationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("FDA Drug Safety Monitor", systemImage: "checkmark.shield.fill")
                    .font(.headline)
                    .foregroundStyle(Color.green)

                Spacer()

                Text("LIVE AUDIT")
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.green)
            }

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .scaledFont(size: 20)
                        .foregroundStyle(Color.green)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("All 4 Prescriptions Verified Safe")
                        .font(.subheadline.weight(.bold))
                    Text("Zero active FDA recalls found matching your medications • Batch purity clear")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("OpenFDA Enforcement API • On-Device Match Only")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("No PII Transmitted")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.green.opacity(0.25), lineWidth: 0.8)
        )
    }

    // MARK: - Apple Health Sync Header

    private var appleHealthSyncHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack {
                HStack(spacing: 8) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.title2)
                        .foregroundStyle(Color.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Health Bridge")
                            .font(.headline.weight(.bold))
                        Text(health.authorizationStatusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    Task {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        await health.requestAuthorization()
                        if reduceMotion {
                            didSyncSuccess = true
                        } else {
                            withAnimation { didSyncSuccess = true }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            if reduceMotion {
                                didSyncSuccess = false
                            } else {
                                withAnimation { didSyncSuccess = false }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if health.isSyncing {
                            ProgressView()
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: didSyncSuccess ? "checkmark" : "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.bold))
                        }
                        Text(didSyncSuccess ? LocalizedStringKey("Synced") : LocalizedStringKey("Sync"))
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.14), in: Capsule())
                    .foregroundStyle(Color.red)
                    .minTouchTarget()
                }
                .buttonStyle(.plain)
            }

            Text("Nemory securely anchors your vitals, medical subscriptions, and prescription refills on-device with zero cloud exposure.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.red.opacity(0.2), lineWidth: 0.8)
        )
    }

    // MARK: - Vitals Metric Grid

    private var vitalsMetricGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Today's Apple Health Vitals", systemImage: "waveform.path.ecg")
                .font(.headline)
                .foregroundStyle(Color.red)

            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                // Steps Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "figure.walk")
                            .font(.subheadline)
                            .foregroundStyle(Color.orange)
                        Spacer()
                        Text("\(Int(Double(health.todaySteps) / Double(health.stepGoal) * 100))%")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.orange)
                    }

                    Text("\(health.todaySteps.formatted())")
                        .font(.title2.weight(.heavy))

                    Text("Steps Today (Goal: 10k)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    ProgressView(value: Double(health.todaySteps), total: Double(health.stepGoal))
                        .tint(Color.orange)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))

                // Heart Rate Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "heart.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.red)
                        Spacer()
                        Text("Resting")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.red)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(health.restingHeartRate)")
                            .font(.title2.weight(.heavy))
                        Text("BPM")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }

                    Text("Normal resting pulse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 2) {
                        ForEach(0..<8) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.red.opacity(i % 3 == 0 ? 0.9 : 0.4))
                                .frame(width: 4, height: CGFloat(8 + (i * 3) % 16))
                        }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))

                // Active Energy Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "flame.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.pink)
                        Spacer()
                        Text("Active")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.pink)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(health.activeCalories)")
                            .font(.title2.weight(.heavy))
                        Text("kcal")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }

                    Text("Move & active energy")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))

                // Sleep Duration Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "moon.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.indigo)
                        Spacer()
                        Text("Sleep")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.indigo)
                    }

                    Text(health.sleepDurationFormatted)
                        .font(.title2.weight(.heavy))

                    Text("Time in bed & restorative")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
            }
        }
    }

    // MARK: - Medical Subscriptions & Refill Countdowns

    private var medicalSubscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Prescriptions & Medical Subscriptions", systemImage: "pills.fill")
                    .font(.headline)
                    .foregroundStyle(Color.purple)
                Spacer()
                Text("\(prescriptions.count) Active")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach($prescriptions) { $item in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        // Countdown Circular Ring
                        if !item.hasRefillDate {
                            Image(systemName: "pills.fill")
                                .font(.title3)
                                .foregroundStyle(Color.purple)
                                .frame(width: 48, height: 48)
                                .background(Color.purple.opacity(0.1), in: Circle())
                                .accessibilityHidden(true)
                        } else {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.08), lineWidth: 4)
                                .frame(width: 48, height: 48)
                            Circle()
                                .trim(from: 0, to: CGFloat(item.daysRemaining) / CGFloat(item.totalCycleDays))
                                .stroke(
                                    item.daysRemaining <= 7 ? Color.red : Color.purple,
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .frame(width: 48, height: 48)

                            VStack(spacing: 0) {
                                Text("\(item.daysRemaining)")
                                    .scaledFont(size: 15, weight: .heavy)
                                    .foregroundStyle(item.daysRemaining <= 7 ? Color.red : Color.primary)
                                Text("days")
                                    .scaledFont(size: 8, weight: .bold)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.name)
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)

                                if item.hasRefillDate && item.daysRemaining <= 7 {
                                    Text("REFILL SOON")
                                        .scaledFont(size: 8, weight: .bold)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.red.opacity(0.18), in: Capsule())
                                        .foregroundStyle(Color.red)
                                }
                            }

                            Text(item.doctorOrPharmacy)
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            Text(item.dosageInstructions)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.purple)

                            if !item.hasRefillDate {
                                Text("No refill date saved")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            item.didTakeDoseToday.toggle()
                            let fmt = DateFormatter()
                            fmt.dateFormat = "yyyy-MM-dd"
                            let doseKey = "nemory_dose_\(item.id)_\(fmt.string(from: Date()))"
                            UserDefaults.standard.set(item.didTakeDoseToday, forKey: doseKey)
                        } label: {
                            Image(systemName: item.didTakeDoseToday ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(item.didTakeDoseToday ? Color.green : Color.secondary)
                        }
                        .accessibilityLabel("Today's dose")
                        .accessibilityValue(item.didTakeDoseToday ? "Taken" : "Not taken")
                        .accessibilityAddTraits(.isToggle)
                        .buttonStyle(.plain)
                    }

                    // Reminders need a real refill date; none is invented.
                    if item.hasRefillDate {
                    Divider()

                    // Action Hub: Apple Reminders & Calendar
                    HStack(spacing: 8) {
                        Button {
                            Task {
                                let title = "Refill Prescription: \(item.name)"
                                let notes = "Dosage: \(item.dosageInstructions)\nPharmacy: \(item.doctorOrPharmacy)\nRx #: \(item.rxNumber)"
                                _ = await RemindersConnector.shared.createReminder(
                                    title: title,
                                    dueDate: item.nextRefillDate,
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
                            .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(Color.purple)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)

                        Button {
                            openInCalendar(date: item.nextRefillDate, title: String(localized: "Refill \(item.name)"))
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "calendar.badge.plus")
                                    .font(.caption2)
                                Text("Calendar")
                                    .font(.caption2.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(.primary)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)

                        if let phone = pharmacyPhone(for: item.doctorOrPharmacy) {
                            Button {
                                if let url = URL(string: "tel://\(phone)") {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Image(systemName: "phone.fill")
                                    .font(.caption2)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                                    .foregroundStyle(.primary)
                                    .minTouchTarget()
                            }
                            .accessibilityLabel("Call pharmacy")
                            .buttonStyle(.plain)
                        }
                    }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(
                            item.hasRefillDate && item.daysRemaining <= 7 ? Color.red.opacity(0.3) : Color.primary.opacity(0.06),
                            lineWidth: item.hasRefillDate && item.daysRemaining <= 7 ? 1.0 : 0.5
                        )
                )
            }
        }
    }

    // MARK: - Emergency Medical Profile & Insurance Card

    private var emergencyMedicalProfileSection: some View {
        let bloodText = isDemoMode ? "O Positive (O+)" : (medicalProfile.bloodType.isEmpty ? String(localized: "Tap Edit to set") : medicalProfile.bloodType)
        let allergyText = isDemoMode ? "Penicillin • Peanuts" : (medicalProfile.allergies.isEmpty ? String(localized: "None recorded") : medicalProfile.allergies)
        let insuranceText = isDemoMode ? "BlueCross BlueShield Premier" : (medicalProfile.insuranceProvider.isEmpty ? String(localized: "Tap Edit to add") : medicalProfile.insuranceProvider)
        let memberText = isDemoMode ? "XEA-904810294" : (medicalProfile.memberId.isEmpty ? "—" : medicalProfile.memberId)

        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack {
                Label("Emergency Medical Profile & Insurance", systemImage: "cross.case.fill")
                    .font(.headline)
                    .foregroundStyle(Color.red)
                Spacer()
                if !isDemoMode {
                    Button {
                        showingEditMedicalProfile = true
                    } label: {
                        Text("Edit")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.red)
                            .minTouchTarget()
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                AdaptiveStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BLOOD TYPE")
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(.secondary)
                        Text(bloodText)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(Color.red)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("KNOWN ALLERGIES")
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(.secondary)
                        Text(allergyText)
                            .font(.subheadline.weight(.semibold))
                    }
                }

                Divider()

                AdaptiveStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("INSURANCE PROVIDER")
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(.secondary)
                        Text(insuranceText)
                            .font(.subheadline.weight(.bold))
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("MEMBER ID")
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(.secondary)
                        Text(memberText)
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    }
                }
            }
            .padding(14)
            .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.red.opacity(0.2), lineWidth: 0.8)
            )
        }
    }

    private func pharmacyPhone(for text: String) -> String? {
        if text.contains("CVS") { return "8007467287" }
        if text.contains("Mount Sinai") { return "2122416500" }
        return nil
    }

    private func openInCalendar(date: Date, title: String) {
        let interval = date.timeIntervalSinceReferenceDate
        if let url = URL(string: "calshow:\(interval)") {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Add Medication Sheet

struct AddMedicationSheet: View {
    let onSave: (MedicalSubscriptionItem) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var category: String = "Prescription"
    @State private var doctor: String = ""
    @State private var dosage: String = ""
    @State private var daysRemainingText: String = "30"
    @State private var rxNumber: String = ""
    @State private var monthlyCost: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Medication & Subscription") {
                    TextField("Name (e.g. Metformin 500mg)", text: $name)
                    Picker("Category", selection: $category) {
                        Text("Prescription").tag("Prescription")
                        Text("Supplement").tag("Supplement")
                        Text("Medical Supply").tag("Medical Supply")
                    }
                    TextField("Doctor or Pharmacy", text: $doctor)
                    TextField("Dosage (e.g. 1 tablet twice daily)", text: $dosage)
                }

                Section("Refill Schedule") {
                    TextField("Days Remaining", text: $daysRemainingText)
                        .keyboardType(.numberPad)
                    TextField("Rx Number (optional)", text: $rxNumber)
                    TextField("Monthly Cost", text: $monthlyCost)
                }
            }
            .navigationTitle("New Prescription")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let days = Int(daysRemainingText) ?? 30
                        let item = MedicalSubscriptionItem(
                            id: "med-\(UUID().uuidString)",
                            name: name.trimmingCharacters(in: .whitespaces),
                            category: category,
                            doctorOrPharmacy: doctor.isEmpty ? "Local Pharmacy" : doctor,
                            dosageInstructions: dosage.isEmpty ? "As directed" : dosage,
                            nextRefillDate: Date().addingTimeInterval(TimeInterval(days * 86400)),
                            daysRemaining: days,
                            totalCycleDays: max(days, 30),
                            pillsLeft: days,
                            totalPills: max(days, 30),
                            rxNumber: rxNumber.isEmpty ? "RX-MANUAL" : rxNumber,
                            monthlyCost: monthlyCost,
                            autoRefillActive: false,
                            didTakeDoseToday: false
                        )
                        onSave(item)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct EditMedicalProfileSheet: View {
    @Binding var bloodType: String
    @Binding var allergies: String
    @Binding var insuranceProvider: String
    @Binding var memberId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Emergency Medical ID") {
                    TextField("Blood Type (e.g. O+)", text: $bloodType)
                    TextField("Known Allergies (e.g. Penicillin)", text: $allergies)
                }
                Section("Medical Insurance") {
                    TextField("Insurance Provider", text: $insuranceProvider)
                    TextField("Member / Policy ID", text: $memberId)
                }
            }
            .navigationTitle("Medical Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
