package com.vaultbrain.feature.lenstravel

import com.vaultbrain.core.common.metadata.MetadataValueNormalizer
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem

/** Whether the user's saved passport covers the trip with the common six-month validity margin. */
enum class PassportReadiness { MISSING, VALID, EXPIRES_TOO_SOON, EXPIRY_UNKNOWN }

/**
 * The user's next trip, assembled only from their own saved flights, hotels, and travel
 * documents. Fields stay null when the vault does not contain the value; nothing is filled in.
 */
data class VaultTrip(
    val startMillis: Long,
    val endMillis: Long,
    val isInProgress: Boolean,
    val originIata: String?,
    val destinationIata: String?,
    val flightNumber: String?,
    val seat: String?,
    /** The outbound flight, for the gate pass. Null when the trip has only hotel bookings. */
    val primaryFlight: TripDocItem?,
    val flightCount: Int,
    val hotelCount: Int,
    val hasInsurance: Boolean,
    val passport: PassportReadiness,
    val itemIds: List<String>
)

/** Builds [VaultTrip] from vault items. Pure and deterministic; the caller supplies the clock. */
object VaultTripBuilder {
    private const val DAY = 24L * 60 * 60 * 1000
    /** Bookings within three weeks of the first one belong to the same trip. */
    private const val CLUSTER_WINDOW = 21 * DAY
    /** Look this far ahead for the next trip. */
    private const val HORIZON = 180 * DAY
    /** Many countries require a passport valid for six months beyond the stay. */
    private const val PASSPORT_MARGIN = 183 * DAY

    /**
     * [documents] are other vault items (passports and insurance are filed under Bureaucracy)
     * used only for the readiness checks, never as bookings.
     */
    fun build(items: List<VaultItem>, now: Long, documents: List<VaultItem> = emptyList()): VaultTrip? {
        val active = items.filterNot { it.isArchived || it.isStealth }
        val readinessPool = (active + documents.filterNot { it.isArchived || it.isStealth }).distinctBy { it.id }
        val bookings = active
            .filter { isFlight(it) || isHotel(it) }
            .mapNotNull { item -> bookingDate(item)?.let { item to it } }
            .filter { (_, date) -> date >= now - DAY && date <= now + HORIZON }
            .sortedBy { it.second }
        if (bookings.isEmpty()) return null

        val anchor = bookings.first().second
        val cluster = bookings.filter { it.second <= anchor + CLUSTER_WINDOW }
        val start = cluster.first().second
        val end = cluster.last().second
        val flights = cluster.map { it.first }.filter(::isFlight)
        val hotels = cluster.map { it.first }.filter { !isFlight(it) && isHotel(it) }

        val primary = flights.firstOrNull()
        val info = primary?.let(::travelInfo)

        return VaultTrip(
            startMillis = start,
            endMillis = end,
            isInProgress = start < now,
            originIata = info?.originIata,
            destinationIata = info?.destinationIata,
            flightNumber = info?.flightNumber,
            seat = info?.seat,
            primaryFlight = primary?.let { item ->
                TripDocItem(
                    id = item.id,
                    title = item.title,
                    subtitle = item.summary.orEmpty(),
                    category = "Flight",
                    refCode = info?.pnr ?: info?.flightNumber,
                    originIata = info?.originIata,
                    destinationIata = info?.destinationIata,
                    seat = info?.seat,
                    gate = info?.gate,
                    terminal = item.customFields["terminal"],
                    passengerName = item.customFields["passenger"] ?: item.parsedMetadata["passenger"]
                )
            },
            flightCount = flights.size,
            hotelCount = hotels.size,
            hasInsurance = readinessPool.any(::isTravelInsurance),
            passport = passportReadiness(readinessPool, end),
            itemIds = cluster.map { it.first.id }
        )
    }

    internal fun travelInfo(item: VaultItem): TravelParsedInfo {
        val parsed = item.rawOcrText?.let { PnrParser.parse(it) } ?: TravelParsedInfo()
        val route = (item.parsedMetadata["route"] ?: item.customFields["route"])?.let(::splitRoute)
        return parsed.copy(
            pnr = item.customFields["pnr"] ?: item.parsedMetadata["pnr"] ?: parsed.pnr,
            flightNumber = item.customFields["flight_number"] ?: item.parsedMetadata["flight_number"] ?: parsed.flightNumber,
            seat = item.customFields["seat"] ?: item.parsedMetadata["seat"] ?: parsed.seat,
            gate = item.customFields["gate"] ?: item.parsedMetadata["gate"] ?: parsed.gate,
            originIata = item.customFields["origin"] ?: route?.first ?: parsed.originIata,
            destinationIata = item.customFields["destination"] ?: route?.second ?: parsed.destinationIata
        )
    }

    private val ROUTE_PATTERN = Regex("""\b([A-Z]{3})\s*(?:-|–|—|→|➔|>|/|\bto\b)\s*([A-Z]{3})\b""")

    internal fun splitRoute(route: String): Pair<String, String>? =
        ROUTE_PATTERN.find(route.uppercase().replace(" TO ", " to "))?.let { it.groupValues[1] to it.groupValues[2] }

    /** The day the booking happens: its parsed travel date, else the 24-hour alert plus a day. */
    internal fun bookingDate(item: VaultItem): Long? {
        val labelled = listOf("departure_date", "check_in", "date")
            .firstNotNullOfOrNull { key -> item.parsedMetadata[key] ?: item.customFields[key] }
            ?.let(MetadataValueNormalizer::parseDateToEpochMillis)
        return labelled ?: item.secondaryAlertDate?.plus(DAY) ?: item.expiryDate
    }

    internal fun isFlight(item: VaultItem): Boolean {
        if (item.effectiveClassification == Classification.TICKET) return true
        val text = "${item.title} ${item.subtype.orEmpty()}".lowercase()
        return "flight" in text || "boarding" in text || "رحلة" in text || "طيران" in text ||
            item.parsedMetadata.containsKey("flight_number")
    }

    internal fun isHotel(item: VaultItem): Boolean {
        if (item.effectiveClassification == Classification.HOTEL) return true
        val text = "${item.title} ${item.subtype.orEmpty()}".lowercase()
        return "hotel" in text || "airbnb" in text || "فندق" in text || item.parsedMetadata.containsKey("check_in")
    }

    private fun isPassport(item: VaultItem): Boolean =
        item.effectiveClassification == Classification.PASSPORT ||
            item.title.contains("passport", ignoreCase = true) || item.title.contains("جواز")

    private fun isTravelInsurance(item: VaultItem): Boolean {
        val title = item.title.lowercase()
        val travel = "TRAVEL" in item.lensTags || item.primaryLensId == "TRAVEL" || "travel" in title || "سفر" in title
        return travel && ("insurance" in title || "تأمين" in title)
    }

    private fun passportReadiness(items: List<VaultItem>, tripEnd: Long): PassportReadiness {
        val passports = items.filter(::isPassport)
        if (passports.isEmpty()) return PassportReadiness.MISSING
        val expiries = passports.mapNotNull { it.expiryDate }
        if (expiries.isEmpty()) return PassportReadiness.EXPIRY_UNKNOWN
        return if (expiries.max() >= tripEnd + PASSPORT_MARGIN) PassportReadiness.VALID else PassportReadiness.EXPIRES_TOO_SOON
    }
}
