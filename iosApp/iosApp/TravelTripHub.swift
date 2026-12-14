import SwiftUI
import shared
import UIKit
import MapKit
import CoreImage.CIFilterBuiltins

// MARK: - Models

struct TripPlaceItem: Identifiable, Sendable {
    let id: String
    let name: String
    let category: String
    let address: String
    let latitude: Double
    let longitude: Double
    let etaMinutes: Int
    let icon: String
    let pinColorHex: String
    let photoLabel: String
}

struct TripBinder: Identifiable, Sendable {
    let id: String
    let destination: String
    let countryCode: String
    let title: String
    let dateRangeText: String
    let departureDate: Date
    let returnDate: Date
    let isUpcoming: Bool
    let totalSpendFormatted: String
    let flightItems: [TripDocItem]
    let lodgingItems: [TripDocItem]
    let identityItems: [TripDocItem]
    let expenseItems: [TripDocItem]
    let places: [TripPlaceItem]
    /// Passport readiness for the next trip from the shared builder; nil in Demo Mode.
    var passportStatus: TripPassportStatus? = nil
    /// Travel insurance saved for the next trip; nil in Demo Mode.
    var hasTravelInsurance: Bool? = nil
}

/// Mirrors the shared `PassportReadiness` as a Sendable Swift value for the views.
enum TripPassportStatus: Sendable {
    case valid, expiresTooSoon, expiryUnknown, missing
}

struct TripDocItem: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let category: String
    let date: String?
    let amount: String?
    let refCode: String?
    let icon: String
    let airline: String?
    let flightNumber: String?
    let originCode: String?
    let destinationCode: String?
    let seat: String?
    let gate: String?
    let barcodePayload: String?

    init(
        id: String,
        title: String,
        subtitle: String,
        category: String,
        date: String?,
        amount: String?,
        refCode: String?,
        icon: String,
        airline: String? = nil,
        flightNumber: String? = nil,
        originCode: String? = nil,
        destinationCode: String? = nil,
        seat: String? = nil,
        gate: String? = nil,
        barcodePayload: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.date = date
        self.amount = amount
        self.refCode = refCode
        self.icon = icon
        self.airline = airline
        self.flightNumber = flightNumber
        self.originCode = originCode
        self.destinationCode = destinationCode
        self.seat = seat
        self.gate = gate
        self.barcodePayload = barcodePayload
    }
}

// MARK: - Trip Clustering Engine

@MainActor
final class TripClusteringEngine: ObservableObject {
    static let shared = TripClusteringEngine()

    @Published var trips: [TripBinder] = []
    @Published var activeTrip: TripBinder?
    @Published var isLoading: Bool = false

    private let bridge = IosVaultBridge.shared

    /// Sendable results of the shared trip builder and the binder lists, computed in the bridge callback.
    private struct TravelLoad: Sendable {
        struct Trip: Sendable {
            let start: Date
            let end: Date
            let destination: String?
            let passport: TripPassportStatus
            let hasInsurance: Bool
        }
        var flights: [TripDocItem] = []
        var lodging: [TripDocItem] = []
        var identity: [TripDocItem] = []
        var expenses: [TripDocItem] = []
        // Spend per currency; a trip paid in AED and USD shows both, never one relabelled sum.
        var spendByCurrency: [String: Double] = [:]
        var destination: String?
        var trip: Trip?
    }

    func clear() {
        trips = []
        activeTrip = nil
    }

    func loadFromVault() async {
        guard !DecoySessionState.shared.isDecoy else {
            clear()
            return
        }
        isLoading = true
        defer { isLoading = false }

        let nowMillis = Int64(Date().timeIntervalSince1970 * 1000)
        let load: TravelLoad = await withCheckedContinuation { continuation in
            bridge.loadItemsWithDetails(lensTag: nil) { details in
                continuation.resume(returning: Self.computeTravel(details, nowMillis: nowMillis))
            }
        }
        guard !DecoySessionState.shared.isDecoy else {
            clear()
            return
        }

        let calendarTravelEvents: [CalendarConnector.UpcomingLifeEvent] = CalendarConnector.shared.isAuthorized
            ? CalendarConnector.shared.upcomingEvents.filter { $0.suggestedLens == "TRAVEL" }
            : []

        var flights = load.flights
        var lodging = load.lodging
        var detectedDestination = load.trip?.destination ?? load.destination
        var calendarStart: Date? = nil
        var calendarEnd: Date? = nil

        let dateFmt = DateFormatter()
        dateFmt.dateStyle = .medium

        // Zero-effort Calendar enrichment: surface real upcoming flights & hotels from Apple Calendar
        for event in calendarTravelEvents {
            let lowerTitle = event.title.lowercased()
            if calendarStart == nil || event.startDate < calendarStart! { calendarStart = event.startDate }
            if calendarEnd == nil || event.endDate > calendarEnd! { calendarEnd = event.endDate }
            let route = Self.extractRoute(from: "\(event.title) \(event.location ?? "")")
            let routeCodes = Self.splitRoute(route)
            if detectedDestination == nil {
                detectedDestination = routeCodes.destination ?? event.location ?? event.title
            }
            let flightNo = Self.extractFlightNumber(from: event.title)
            let isFlightEvent = lowerTitle.contains("flight") || lowerTitle.contains("airline") || lowerTitle.contains("طيران") || flightNo != nil || route != nil
            if isFlightEvent {
                flights.append(TripDocItem(
                    id: "cal-\(event.id)",
                    title: event.title,
                    subtitle: event.location ?? String(localized: "Synced from Apple Calendar"),
                    category: "Calendar Flight",
                    date: dateFmt.string(from: event.startDate),
                    amount: nil,
                    refCode: flightNo,
                    icon: "airplane.departure",
                    airline: nil,
                    flightNumber: flightNo,
                    originCode: routeCodes.origin,
                    destinationCode: routeCodes.destination
                ))
            } else {
                lodging.append(TripDocItem(
                    id: "cal-\(event.id)",
                    title: event.title,
                    subtitle: event.location ?? String(localized: "Synced from Apple Calendar"),
                    category: event.matchedCategory,
                    date: dateFmt.string(from: event.startDate),
                    amount: nil,
                    refCode: nil,
                    icon: "bed.double.fill"
                ))
            }
        }

        guard !(flights.isEmpty && lodging.isEmpty && load.identity.isEmpty && load.expenses.isEmpty) else {
            clear()
            return
        }

        // Dates come only from the user's next trip (shared builder) or real calendar events;
        // with neither, the binder says so instead of showing a made-up range.
        let start = load.trip?.start ?? calendarStart
        let end = load.trip?.end ?? calendarEnd ?? start
        let rangeText: String
        if let start, let end {
            rangeText = Calendar.current.isDate(start, inSameDayAs: end)
                ? start.formatted(date: .abbreviated, time: .omitted)
                : "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))"
        } else {
            rangeText = String(localized: "No upcoming trip saved")
        }

        let totalSpendStr = load.spendByCurrency.isEmpty ? "—" : load.spendByCurrency
            .sorted { $0.value > $1.value }
            .map { VaultCurrency.format($0.value, code: $0.key.isEmpty ? nil : $0.key) }
            .joined(separator: " + ")

        let binder = TripBinder(
            id: "vault-trip-binder",
            destination: detectedDestination ?? String(localized: "My Travel Binder"),
            countryCode: "",
            title: detectedDestination ?? String(localized: "My Travel Binder"),
            dateRangeText: rangeText,
            departureDate: start ?? Date(),
            returnDate: end ?? Date(),
            isUpcoming: start != nil && (end ?? Date()) >= Date(),
            totalSpendFormatted: totalSpendStr,
            flightItems: flights,
            lodgingItems: lodging,
            identityItems: load.identity,
            expenseItems: load.expenses,
            places: [],
            passportStatus: load.trip?.passport,
            hasTravelInsurance: load.trip?.hasInsurance
        )

        self.trips = [binder]
        self.activeTrip = binder
    }

    /// The next trip, flight/hotel detection, route, seat and passport/insurance readiness all
    /// come from the shared Kotlin `VaultTripBuilder` (tested once for Android and iOS).
    /// This only sorts the user's items into the binder's lists.
    private nonisolated static func computeTravel(_ details: [VaultItemDetail], nowMillis: Int64) -> TravelLoad {
        var load = TravelLoad()
        let builder = VaultTripBuilder.shared
        let all = IosLensInput.shared.from(details: details)
        var metaById: [String: [String: String]] = [:]
        for detail in details {
            metaById[detail.id] = IosLensMapping.shared.parseMetadata(raw: detail.parsedMetadataJson)
        }
        func isVisa(_ item: LensItem) -> Bool {
            let text = "\(item.title) \(item.subtype ?? "")".lowercased()
            return text.contains("visa") || text.contains("تأشيرة")
        }
        func isIdentity(_ item: LensItem) -> Bool {
            builder.isPassport(item: item) || builder.isTravelInsurance(item: item) || isVisa(item)
        }

        let travel = all.filter { $0.primaryLensId == "TRAVEL" || $0.lensTags.contains("TRAVEL") }
        let travelIds = Set(travel.map(\.id))
        // Passports, visas and insurance filed under another lens (usually Bureaucracy) count
        // for readiness and the identity list only, never as bookings or trip expenses.
        let documents = all.filter { !travelIds.contains($0.id) && isIdentity($0) }

        if let trip = builder.build(items: travel, now: nowMillis, documents: documents) {
            load.trip = TravelLoad.Trip(
                start: Date(timeIntervalSince1970: Double(trip.startMillis) / 1000.0),
                end: Date(timeIntervalSince1970: Double(trip.endMillis) / 1000.0),
                destination: trip.destinationIata,
                passport: passportStatus(trip.passport),
                hasInsurance: trip.hasInsurance
            )
        }

        let dateFmt = DateFormatter()
        dateFmt.dateStyle = .medium

        for item in travel + documents {
            let meta = metaById[item.id] ?? [:]
            let isBooking = travelIds.contains(item.id)
            let docType = item.subtype ?? "Travel Document"
            let merchant = item.merchant ?? meta["Airline"] ?? meta["Hotel"] ?? ""
            let amountText = item.amount.map { VaultCurrency.format($0.doubleValue, code: item.currencyCode) }
            if isBooking, let amount = item.amount?.doubleValue {
                load.spendByCurrency[item.currencyCode ?? "", default: 0] += amount
            }
            let expiry = item.expiryDate.map { Date(timeIntervalSince1970: Double($0.int64Value) / 1000.0) }
            let dateText = meta["Date"] ?? expiry.map { dateFmt.string(from: $0) }
            let refCode = meta["Booking Reference"] ?? meta["PNR"] ?? meta["Flight Number"] ?? meta["Reference"] ?? meta["Receipt Number"]
            let barcode = meta["Barcode / QR"]

            if isBooking && builder.isFlight(item: item) {
                let info = builder.travelInfo(item: item)
                let route: String? = if let origin = info.originIata, let dest = info.destinationIata {
                    "\(origin) ➔ \(dest)"
                } else {
                    item.route
                }
                if load.destination == nil { load.destination = info.destinationIata }
                let subParts = [route, info.seat.map { "Seat \($0)" }, info.gate.map { "Gate \($0)" }, merchant.isEmpty ? nil : merchant].compactMap { $0 }
                load.flights.append(TripDocItem(
                    id: item.id,
                    title: item.title,
                    subtitle: subParts.isEmpty ? (item.summary ?? docType) : subParts.joined(separator: " • "),
                    category: docType,
                    date: dateText,
                    amount: amountText,
                    refCode: refCode ?? info.pnr ?? info.flightNumber,
                    icon: "airplane.departure",
                    airline: merchant.isEmpty ? nil : merchant,
                    flightNumber: info.flightNumber,
                    originCode: info.originIata,
                    destinationCode: info.destinationIata,
                    seat: info.seat,
                    gate: info.gate,
                    barcodePayload: barcode
                ))
            } else if isBooking && builder.isHotel(item: item) {
                if load.destination == nil { load.destination = merchant.isEmpty ? item.title : merchant }
                load.lodging.append(TripDocItem(
                    id: item.id,
                    title: item.title,
                    subtitle: item.summary ?? (merchant.isEmpty ? docType : merchant),
                    category: docType,
                    date: dateText,
                    amount: amountText,
                    refCode: refCode,
                    icon: "bed.double.fill",
                    barcodePayload: barcode
                ))
            } else if !isBooking || isIdentity(item) {
                let isInsurance = item.title.lowercased().contains("insurance") || item.title.contains("تأمين")
                load.identity.append(TripDocItem(
                    id: item.id,
                    title: item.title,
                    subtitle: item.summary ?? (dateText.map { "Valid until \($0)" } ?? docType),
                    category: docType,
                    date: dateText,
                    amount: amountText,
                    refCode: refCode,
                    icon: isInsurance ? "shield.checkerboard" : "person.text.rectangle.fill",
                    barcodePayload: barcode
                ))
            } else {
                load.expenses.append(TripDocItem(
                    id: item.id,
                    title: item.title,
                    subtitle: item.summary ?? (merchant.isEmpty ? docType : merchant),
                    category: docType,
                    date: dateText,
                    amount: amountText,
                    refCode: refCode,
                    icon: "doc.text.fill",
                    barcodePayload: barcode
                ))
            }
        }
        return load
    }

    private nonisolated static func passportStatus(_ readiness: PassportReadiness) -> TripPassportStatus {
        if readiness == PassportReadiness.valid { return .valid }
        if readiness == PassportReadiness.expiresTooSoon { return .expiresTooSoon }
        if readiness == PassportReadiness.expiryUnknown { return .expiryUnknown }
        return .missing
    }

    func loadDemoPreview() {
        let now = Date()
        let nyDeparture = now.addingTimeInterval(3 * 86400)
        let nyReturn = now.addingTimeInterval(10 * 86400)

        let nyTrip = TripBinder(
            id: "trip-ny-preview",
            destination: "New York, USA",
            countryCode: "US",
            title: "New York Business & Travel",
            dateRangeText: "\(nyDeparture.formatted(date: .abbreviated, time: .omitted)) – \(nyReturn.formatted(date: .abbreviated, time: .omitted))",
            departureDate: nyDeparture,
            returnDate: nyReturn,
            isUpcoming: true,
            totalSpendFormatted: "$1,280.45",
            flightItems: [
                TripDocItem(
                    id: "flight-1",
                    title: "Emirates Flight EK 203",
                    subtitle: "Dubai (DXB) ➔ New York (JFK) • Seat 14A",
                    category: "Boarding Pass",
                    date: nyDeparture.formatted(date: .abbreviated, time: .omitted),
                    amount: "$840.00",
                    refCode: "EK-203-JFK",
                    icon: "airplane.departure",
                    airline: "Emirates Airlines",
                    flightNumber: "EK 203",
                    originCode: "DXB",
                    destinationCode: "JFK",
                    seat: "14A",
                    gate: "B22",
                    barcodePayload: "ETKT-1762849102847"
                )
            ],
            lodgingItems: [
                TripDocItem(
                    id: "hotel-1",
                    title: "The Manhattan Grand Hotel",
                    subtitle: "140 Park Ave • Check-in 3:00 PM",
                    category: "Hotel Booking",
                    date: nyDeparture.formatted(date: .abbreviated, time: .omitted),
                    amount: "$1,120.00",
                    refCode: "HTL-94021",
                    icon: "bed.double.fill"
                )
            ],
            identityItems: [
                TripDocItem(
                    id: "doc-pass",
                    title: "International Passport",
                    subtitle: "Valid > 6 months",
                    category: "Identity",
                    date: "Nov 2030",
                    amount: nil,
                    refCode: "PASSPORT",
                    icon: "person.text.rectangle.fill"
                ),
                TripDocItem(
                    id: "doc-ins",
                    title: "Allianz Global Travel Insurance",
                    subtitle: "Worldwide Medical & Evacuation Coverage",
                    category: "Insurance",
                    date: "Active",
                    amount: "$65.00",
                    refCode: "ALZ-89210-TRV",
                    icon: "shield.checkerboard"
                )
            ],
            expenseItems: [
                TripDocItem(
                    id: "exp-1",
                    title: "JFK Airport Transfer",
                    subtitle: "Airport transfer to Manhattan",
                    category: "Receipt",
                    date: "Recent",
                    amount: "$68.50",
                    refCode: "NYC-TX-492",
                    icon: "car.fill"
                )
            ],
            places: []
        )
        self.trips = [nyTrip]
        self.activeTrip = nyTrip
    }

    nonisolated static func coordinates(forAirportCode code: String?) -> (lat: Double, lon: Double)? {
        guard let code = code?.uppercased() else { return nil }
        let table: [String: (Double, Double)] = [
            "DXB": (25.2532, 55.3657), "AUH": (24.4330, 54.6511), "CAI": (30.1219, 31.4056),
            "JFK": (40.6413, -73.7781), "LAX": (33.9416, -118.4085), "SFO": (37.6213, -122.3790),
            "MIA": (25.7959, -80.2870), "LHR": (51.4700, -0.4543), "CDG": (49.0097, 2.5479),
            "RUH": (24.9576, 46.6988), "JED": (21.6796, 39.1565), "IST": (41.2753, 28.7519),
            "DOH": (25.2731, 51.6081), "AMM": (31.7226, 35.9932), "FRA": (50.0379, 8.5622),
            "AMS": (52.3105, 4.7683), "BCN": (41.2974, 2.0833), "FCO": (41.8003, 12.2389),
            "SIN": (1.3644, 103.9915), "HND": (35.5494, 139.7798), "NRT": (35.7720, 140.3929),
            "KWI": (29.2266, 47.9689), "MUC": (48.3538, 11.7861), "ZRH": (47.4647, 8.5492),
            "MAD": (40.4983, -3.5676)
        ]
        return table[code]
    }

    private nonisolated static func extractRoute(from text: String) -> String? {
        let pattern = #"\b([A-Z]{3})\s*(?:->|➔|→|to|-)\s*([A-Z]{3})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text) else { return nil }
        return "\(text[r1]) ➔ \(text[r2])"
    }

    private nonisolated static func splitRoute(_ route: String?) -> (origin: String?, destination: String?) {
        guard let route else { return (nil, nil) }
        let pattern = #"\b([A-Z]{3})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (nil, nil) }
        let matches = regex.matches(in: route, range: NSRange(route.startIndex..<route.endIndex, in: route))
        let codes = matches.compactMap { Range($0.range(at: 1), in: route).map { String(route[$0]) } }
        return (codes.first, codes.count >= 2 ? codes[1] : nil)
    }

    private nonisolated static func extractFlightNumber(from text: String) -> String? {
        extractField(pattern: #"\b([A-Z]{2}\s?[0-9]{2,4})\b"#, in: text)
    }

    private nonisolated static func extractField(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

// MARK: - Travel Trip Hub View

struct TravelTripHubView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @StateObject private var engine = TripClusteringEngine.shared
    @StateObject private var liveActivities = LiveActivityManager.shared
    @StateObject private var weather = LiveWeatherService.shared
    @StateObject private var holidays = LiveHolidayService.shared
    @State private var showingGatePassModal = false
    @State private var showingCaptureSheet = false
    @State private var selectedFlightItem: TripDocItem?
    @State private var selectedPlace: TripPlaceItem?

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let trip = engine.activeTrip {
                    // Hero Trip Card (powered by real vault travel documents or Demo preview)
                    heroTripCard(trip: trip)

                    // Live Destination Weather (auto-resolved from real destination airport or location)
                    if weather.currentWeather != nil {
                        liveWeatherCard(trip: trip)
                    }

                    // Real Public Holidays & Long Weekends for user's region
                    if !holidays.upcomingHolidays.isEmpty {
                        upcomingHolidaysCard
                    }

                    // Skyscanner Fare Check for real saved flight route
                    if let flight = trip.flightItems.first, flight.originCode != nil, flight.destinationCode != nil {
                        skyscannerDealsSection(trip: trip)
                    }

                    // Section 1: Flights & Boarding Passes
                    if !trip.flightItems.isEmpty {
                        flightsSection(trip: trip)
                    }

                    // Section 2: Lodging & Accommodation
                    if !trip.lodgingItems.isEmpty {
                        lodgingSection(trip: trip)
                    }

                    // Section 3: Identity, Passports & Visas
                    if !trip.identityItems.isEmpty {
                        identitySection(trip: trip)
                    }

                    // Section 4: Other Travel Records
                    if !trip.expenseItems.isEmpty {
                        expensesSection(trip: trip)
                    }

                    // Section 5: Dynamic Offline Departure Checklist (auto-checked from real vault)
                    checklistSection(trip: trip)

                    // Full tappable vault records list
                    if !isDemoMode {
                        RealVaultLensView(
                            lensId: "TRAVEL",
                            emptyTitle: "No travel documents yet",
                            emptyMessage: "Save boarding passes, hotel confirmations, or visas to organize your trips offline.",
                            emptyIcon: "airplane"
                        )
                    }
                } else {
                    RealVaultLensView(
                        lensId: "TRAVEL",
                        emptyTitle: "No travel documents yet",
                        emptyMessage: "Save boarding passes, hotel confirmations, or visas to organize your trips offline.",
                        emptyIcon: "airplane"
                    )

                    if !holidays.upcomingHolidays.isEmpty {
                        upcomingHolidaysCard
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .readableWidth()
        }
        .navigationTitle("Trip Binders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingCaptureSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.blue)
                }
                .accessibilityLabel("Add travel document")
            }
        }
        .sheet(item: $selectedFlightItem) { item in
            GatePassModalView(flightItem: item)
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
            if let destCode = engine.activeTrip?.flightItems.first?.destinationCode,
               let coords = TripClusteringEngine.coordinates(forAirportCode: destCode) {
                await weather.fetchWeather(latitude: coords.lat, longitude: coords.lon)
            }
            let region = Locale.current.region?.identifier ?? "US"
            await holidays.fetchUpcomingHolidays(countryCode: region)
        }
        .refreshable {
            if isDemoMode {
                engine.loadDemoPreview()
            } else {
                await engine.loadFromVault()
            }
        }
    }

    // MARK: - Subviews

    private var upcomingHolidaysCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack {
                Label("Public Holidays & Long Weekends", systemImage: "calendar.badge.clock")
                    .font(.headline)
                    .foregroundStyle(Color.indigo)
                Spacer()
                Text("NAGER.DATE LIVE")
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.indigo.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.indigo)
            }

            VStack(spacing: 8) {
                ForEach(holidays.upcomingHolidays.prefix(3)) { holiday in
                    AdaptiveStack {
                        VStack(alignment: .leading, spacing: 2) {
                            AdaptiveStack(spacing: 6) {
                                // The local name is in the holiday country's language, which
                                // matches a non-English UI far more often than the English name.
                                Text(Locale.current.language.languageCode == .english ? holiday.name : holiday.localName)
                                    .font(.subheadline.weight(.semibold))
                                if holiday.isLongWeekend {
                                    Text("LONG WEEKEND")
                                        .scaledFont(size: 8, weight: .bold)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.15), in: Capsule())
                                        .foregroundStyle(Color.green)
                                }
                            }
                            Text("\(holiday.dayOfWeek) • \(holiday.date)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            let url = SkyscannerDeepLinker.makeEverywhereUrl(origin: "DXB")
                            UIApplication.shared.open(url)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "airplane.circle.fill")
                                    .font(.caption)
                                Text("Getaway")
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.indigo.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.indigo)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.indigo.opacity(0.15), lineWidth: 0.8)
                    )
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.indigo.opacity(0.2), lineWidth: 0.8)
        )
    }

    private func liveWeatherCard(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Destination Weather", systemImage: "cloud.sun.fill")
                    .font(.headline)
                    .foregroundStyle(Color.orange)
                Spacer()
                Text("OPEN-METEO LIVE")
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.orange)
            }

            if let w = weather.currentWeather {
                HStack(spacing: 16) {
                    Image(systemName: w.conditionIcon)
                        .font(.system(size: 38))
                        .foregroundStyle(Color.orange)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(Int(round(w.temperatureCelsius)))°C")
                                .font(.title2.weight(.heavy))
                            Text(w.conditionText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text("Humidity: \(w.humidity)% • Wind: \(Int(round(w.windSpeedKmh))) km/h")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(w.packingAdvice)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.orange)
                    }
                    Spacer()
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.orange.opacity(0.2), lineWidth: 0.8)
                )
            }
        }
    }

    private func skyscannerDealsSection(trip: TripBinder) -> some View {
        let origin = trip.flightItems.first?.originCode ?? "DXB"
        let destination = trip.flightItems.first?.destinationCode ?? "JFK"
        let isoFmt = DateFormatter()
        isoFmt.dateFormat = "yyMMdd"
        let departIso = isoFmt.string(from: trip.departureDate)
        let returnIso = isoFmt.string(from: trip.returnDate)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Skyscanner Flight Intelligence", systemImage: "magnifyingglass.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.teal)
                Spacer()
                Text("LIVE FARES")
                    .scaledFont(size: 9, weight: .bold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.teal.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.teal)
            }

            VStack(spacing: 8) {
                Button {
                    let url = SkyscannerDeepLinker.makeFlightSearchUrl(
                        origin: origin,
                        destination: destination,
                        departDateIso: departIso,
                        returnDateIso: returnIso
                    )
                    UIApplication.shared.open(url)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.line.downtrend.xyaxis")
                            .font(.title3)
                            .foregroundStyle(Color.teal)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Compare \(origin) ➔ \(destination) on Skyscanner")
                                .font(.subheadline.weight(.bold))
                            Text("Check for price dips on your saved route")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.title3)
                            .foregroundStyle(Color.teal)
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.teal.opacity(0.2), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    let url = SkyscannerDeepLinker.makeEverywhereUrl(origin: origin)
                    UIApplication.shared.open(url)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "globe.europe.africa.fill")
                            .font(.caption.weight(.bold))
                        Text("Explore Weekend Getaways to \"Everywhere\"")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .flipsForRightToLeftLayoutDirection(true)
                    }
                    .padding(12)
                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Color.teal)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func heroTripCard(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "airplane")
                        .font(.caption.weight(.bold))
                    Text("ACTIVE TRIP BINDER")
                        .scaledFont(size: 10, weight: .bold)
                        .capsTracking(1.0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.2), in: Capsule())
                .foregroundStyle(.white)

                Spacer()

                Text("\(trip.flightItems.count + trip.lodgingItems.count + trip.identityItems.count + trip.expenseItems.count) Saved")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.9), in: Capsule())
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(trip.destination)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                Text(trip.dateRangeText)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
            }

            Divider()
                .overlay(Color.white.opacity(0.2))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DOCUMENTS LINKED")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(.white.opacity(0.7))
                    Text("\(trip.flightItems.count + trip.lodgingItems.count + trip.identityItems.count + trip.expenseItems.count) Vault Items")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("TRIP EXPENSES SUM")
                        .scaledFont(size: 9, weight: .bold)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(trip.totalSpendFormatted)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }

            if let primaryFlight = trip.flightItems.first {
                Divider()
                    .overlay(Color.white.opacity(0.2))

                Button {
                    if liveActivities.isFlightActivityActive {
                        liveActivities.stopFlightLiveActivity()
                    } else {
                        liveActivities.startFlightLiveActivity(
                            flightNumber: primaryFlight.flightNumber ?? primaryFlight.title,
                            origin: primaryFlight.originCode ?? "DEP",
                            destination: primaryFlight.destinationCode ?? "ARR",
                            gate: primaryFlight.gate ?? "—",
                            seat: primaryFlight.seat ?? "—"
                        )
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: liveActivities.isFlightActivityActive ? "stop.fill" : "platter.2.filled.iphone")
                            .font(.caption.weight(.bold))
                        Text(liveActivities.isFlightActivityActive ? LocalizedStringKey("End Dynamic Island Live Activity") : LocalizedStringKey("Stream to Dynamic Island & Lock Screen"))
                            .font(.caption.weight(.bold))
                        Spacer()
                        Image(systemName: liveActivities.isFlightActivityActive ? "checkmark.circle.fill" : "arrow.right.circle.fill")
                            .font(.caption)
                            .flipsForRightToLeftLayoutDirection(!liveActivities.isFlightActivityActive)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(liveActivities.isFlightActivityActive ? 0.35 : 0.2), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color.blue, Color(red: 0.1, green: 0.35, blue: 0.8)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .shadow(color: Color.blue.opacity(0.3), radius: 10, y: 5)
    }

    private func flightsSection(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Flights & Boarding Passes", systemImage: "airplane.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.blue)
                Spacer()
                Text("\(trip.flightItems.count) Passes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(trip.flightItems) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.blue.opacity(0.12))
                                .frame(width: 40, height: 40)
                            Image(systemName: item.icon)
                                .scaledFont(size: 18)
                                .foregroundStyle(Color.blue)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.weight(.bold))
                            Text(item.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            selectedFlightItem = item
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "qrcode")
                                Text("Gate Pass")
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue, in: Capsule())
                            .foregroundStyle(.white)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
        }
    }

    private func lodgingSection(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Hotel & Lodging", systemImage: "bed.double.circle.fill")
                .font(.headline)
                .foregroundStyle(Color.indigo)

            ForEach(trip.lodgingItems) { item in
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.indigo.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: item.icon)
                            .scaledFont(size: 18)
                            .foregroundStyle(Color.indigo)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                        Text(item.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let amt = item.amount {
                        Text(amt)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.indigo.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.indigo)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
        }
    }

    private func placesAndMapsSection(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Maps & Places Enrichment", systemImage: "map.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.teal)
                Spacer()
                Text("\(trip.places.count) Locations")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            // Interactive Map View with Destination Pins
            Map(coordinateRegion: .constant(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 40.7516, longitude: -73.9772),
                span: MKCoordinateSpan(latitudeDelta: 0.18, longitudeDelta: 0.18)
            )), annotationItems: trip.places) { place in
                MapAnnotation(coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)) {
                    Button {
                        selectedPlace = place
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        VStack(spacing: 2) {
                            ZStack {
                                Circle()
                                    .fill(colorForHex(place.pinColorHex))
                                    .frame(
                                        width: (selectedPlace?.id == place.id) ? 36 : 28,
                                        height: (selectedPlace?.id == place.id) ? 36 : 28
                                    )
                                    .shadow(color: colorForHex(place.pinColorHex).opacity(0.4), radius: 4)
                                Image(systemName: place.icon)
                                    .scaledFont(size: (selectedPlace?.id == place.id) ? 16 : 12, weight: .bold)
                                    .foregroundStyle(.white)
                            }
                            Text(place.name.prefix(16))
                                .scaledFont(size: 8, weight: .bold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.teal.opacity(0.2), lineWidth: 1)
            )

            // Active Place Focus Card
            if let activePlace = selectedPlace ?? trip.places.first {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(LinearGradient(
                                    colors: [colorForHex(activePlace.pinColorHex), colorForHex(activePlace.pinColorHex).opacity(0.7)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                                .frame(width: 48, height: 48)
                            Image(systemName: activePlace.icon)
                                .scaledFont(size: 22, weight: .bold)
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(activePlace.name)
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                Text(activePlace.category.uppercased())
                                    .scaledFont(size: 8, weight: .bold)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(colorForHex(activePlace.pinColorHex).opacity(0.18), in: Capsule())
                                    .foregroundStyle(colorForHex(activePlace.pinColorHex))
                            }
                            Text(activePlace.address)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("ETA: ~\(activePlace.etaMinutes) mins from Midtown • \(activePlace.photoLabel)")
                                .scaledFont(size: 10, weight: .medium)
                                .foregroundStyle(Color.teal)
                                .lineLimit(1)
                        }
                    }

                    // Navigation Action Buttons (Apple Maps & Google Maps)
                    HStack(spacing: 10) {
                        Button {
                            openInAppleMaps(activePlace)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "map.fill")
                                    .font(.caption2)
                                Text("Apple Maps")
                                    .font(.caption2.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.white)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)

                        Button {
                            openInGoogleMaps(activePlace)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                    .font(.caption2)
                                Text("Google Maps")
                                    .font(.caption2.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.primary)
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }

            // Horizontal Place Selector Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(trip.places) { p in
                        Button {
                            selectedPlace = p
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: p.icon)
                                    .scaledFont(size: 11)
                                Text(p.name)
                                    .font(.caption2.weight(.semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                (selectedPlace?.id == p.id)
                                    ? Color.teal.opacity(0.2)
                                    : Color(.secondarySystemBackground),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        (selectedPlace?.id == p.id) ? Color.teal : Color.clear,
                                        lineWidth: 1.2
                                    )
                            )
                            .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func colorForHex(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "indigo": return .indigo
        case "green": return .green
        case "purple": return .purple
        case "orange": return .orange
        case "red": return .red
        default: return .teal
        }
    }

    private func openInAppleMaps(_ place: TripPlaceItem) {
        let coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let placemark = MKPlacemark(coordinate: coordinate)
        let mapItem = MKMapItem(placemark: placemark)
        mapItem.name = place.name
        mapItem.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ])
    }

    private func openInGoogleMaps(_ place: TripPlaceItem) {
        if let appUrl = URL(string: "comgooglemaps://?q=\(place.latitude),\(place.longitude)&center=\(place.latitude),\(place.longitude)"),
           UIApplication.shared.canOpenURL(appUrl) {
            UIApplication.shared.open(appUrl)
        } else if let webUrl = URL(string: "https://www.google.com/maps/search/?api=1&query=\(place.latitude),\(place.longitude)") {
            UIApplication.shared.open(webUrl)
        }
    }

    private func identitySection(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Passports & Travel Insurance", systemImage: "shield.lefthalf.filled")
                .font(.headline)
                .foregroundStyle(Color.purple)

            ForEach(trip.identityItems) { item in
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.purple.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: item.icon)
                            .scaledFont(size: 18)
                            .foregroundStyle(Color.purple)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                        Text(item.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
        }
    }

    private func expensesSection(trip: TripBinder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Trip Expenses & Receipts", systemImage: "creditcard.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.teal)
                Spacer()
                Text("Total: \(trip.totalSpendFormatted)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.teal)
            }

            ForEach(trip.expenseItems) { item in
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.teal.opacity(0.12))
                            .frame(width: 36, height: 36)
                        Image(systemName: item.icon)
                            .scaledFont(size: 16)
                            .foregroundStyle(Color.teal)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                        Text(item.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let amt = item.amount {
                        Text(amt)
                            .font(.subheadline.weight(.bold))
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

    private func checklistSection(trip: TripBinder) -> some View {
        let savedPassport = trip.identityItems.contains { $0.title.lowercased().contains("passport") || $0.title.contains("جواز") || $0.category.lowercased().contains("identity") }
        let hasFlight = !trip.flightItems.isEmpty
        let hasHotel = !trip.lodgingItems.isEmpty
        // Real trips use the shared readiness rules (six-month passport margin, travel insurance
        // from any lens); the Demo Mode preview has no status and keeps its sample checks.
        let hasPassport = trip.passportStatus.map { $0 == .valid } ?? savedPassport
        let passportTitle: LocalizedStringKey = switch trip.passportStatus {
        case .valid: "Passport valid for this trip"
        case .expiresTooSoon: "Passport expires within 6 months of return"
        case .expiryUnknown: "Check passport expiry date"
        case .missing: "No passport saved"
        case nil: "Passport / ID saved offline"
        }
        let hasInsurance = trip.hasTravelInsurance ?? trip.identityItems.contains { $0.title.lowercased().contains("insurance") || $0.category.lowercased().contains("insurance") }

        return VStack(alignment: .leading, spacing: 12) {
            Label("Offline Departure Checklist", systemImage: "checklist")
                .font(.headline)

            VStack(spacing: 8) {
                checklistItem(title: passportTitle, isChecked: hasPassport)
                checklistItem(title: "Boarding pass & flight details saved", isChecked: hasFlight)
                checklistItem(title: "Hotel confirmation saved", isChecked: hasHotel)
                checklistItem(title: "Travel medical insurance saved", isChecked: hasInsurance)
            }
            .padding(14)
            .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.green.opacity(0.2), lineWidth: 0.8)
            )
        }
    }

    private func checklistItem(title: LocalizedStringKey, isChecked: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isChecked ? .green : .secondary)
            Text(title)
                .font(.subheadline)
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isChecked ? Text("Saved") : Text("Not saved yet"))
    }
}

// MARK: - Fullscreen Gate Pass Modal

struct GatePassModalView: View {
    let flightItem: TripDocItem
    @Environment(\.dismiss) private var dismiss
    @State private var previousBrightness: CGFloat?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                // Top Close Bar
                HStack {
                    Text("BRIGHTNESS BOOSTED FOR SCANNING")
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(minWidth: NemoryLayout.minTouchTarget, minHeight: NemoryLayout.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                // Boarding Pass Boarding Card (from real vault flight item)
                VStack(spacing: 0) {
                    // Header Stripe
                    HStack {
                        Image(systemName: "airplane")
                            .font(.title3.weight(.bold))
                        Text((flightItem.airline ?? flightItem.title).uppercased())
                            .font(.headline.weight(.heavy))
                            .capsTracking(1.2)
                            .lineLimit(1)
                        Spacer()
                        if let flightNo = flightItem.flightNumber ?? flightItem.refCode {
                            Text(flightNo.uppercased())
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .padding(16)
                    .background(Color.blue)
                    .foregroundStyle(.white)

                    // Airport Route
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(flightItem.originCode ?? "DEP")
                                .font(.system(size: 38, weight: .heavy, design: .rounded))
                            Text("ORIGIN")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "arrow.right")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .flipsForRightToLeftLayoutDirection(true)

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(flightItem.destinationCode ?? "ARR")
                                .font(.system(size: 38, weight: .heavy, design: .rounded))
                            Text("DESTINATION")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                    .background(Color(.systemBackground))

                    // Details & Seat Specs
                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("REFERENCE")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                            Text(flightItem.refCode ?? "—")
                                .font(.subheadline.weight(.heavy))
                        }
                        Spacer()
                        VStack(alignment: .center, spacing: 2) {
                            Text("GATE")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                            Text(flightItem.gate ?? "—")
                                .font(.title3.weight(.heavy))
                                .foregroundStyle(Color.accentColor)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("SEAT")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                            Text(flightItem.seat ?? "—")
                                .font(.title3.weight(.heavy))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color(.systemBackground))

                    // Date & Category
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("DATE")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                            Text(flightItem.date ?? "—")
                                .font(.caption.weight(.bold))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("DOCUMENT")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                            Text(flightItem.category.uppercased())
                                .font(.caption.weight(.bold))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemBackground))

                    // High-Contrast Real Scannable QR Code (CoreImage)
                    VStack(spacing: 10) {
                        let payload = flightItem.barcodePayload ?? flightItem.refCode ?? flightItem.title
                        if let qrImage = Self.generateQRCode(from: payload) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 150, height: 150)
                        } else {
                            Image(systemName: "qrcode")
                                .font(.system(size: 90))
                                .foregroundStyle(.black)
                        }
                        Text(payload)
                            .scaledFont(size: 10, weight: .bold, design: .monospaced)
                            .foregroundStyle(.black.opacity(0.8))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .background(Color.white)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 16)

                Spacer()
            }
        }
        .onAppear {
            previousBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.95
        }
        .onDisappear {
            if let previous = previousBrightness {
                UIScreen.main.brightness = previous
            }
        }
    }

    private static func generateQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgimg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgimg)
    }
}
