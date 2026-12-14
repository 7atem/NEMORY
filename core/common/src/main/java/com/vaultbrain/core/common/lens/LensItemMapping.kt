package com.vaultbrain.core.common.lens

import com.vaultbrain.core.common.metadata.MetadataValueNormalizer
import com.vaultbrain.shared.lens.LensAmounts
import com.vaultbrain.shared.lens.LensItem
import com.vaultbrain.shared.lens.MonthWindow
import com.vaultbrain.shared.model.VaultItem
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

/**
 * The Android mapping into the shared [LensItem] used by the real-data lens builders in
 * `shared/commonMain` (`com.vaultbrain.shared.lens`). Android metadata keys are snake_case
 * (`total`, `currency`, `purchase_date`); custom fields the user typed win where Android did before.
 */
private val AMOUNT_KEYS = listOf("total", "amount_due", "amount", "value", "price", "sum")
private val DOCUMENT_DATE_KEYS = listOf("purchase_date", "date", "invoice_date", "due_date")
private val TRAVEL_DATE_KEYS = listOf("departure_date", "check_in", "date")

fun VaultItem.toLensItem(): LensItem {
    val meta = parsedMetadata
    return LensItem(
        id = id,
        title = title,
        summary = summary,
        rawOcrText = rawOcrText,
        classification = effectiveClassification,
        subtype = subtype,
        primaryLensId = primaryLensId,
        lensTags = lensTags,
        createdAt = createdAt,
        expiryDate = expiryDate,
        secondaryAlertDate = secondaryAlertDate,
        recurringRule = recurringRule,
        isArchived = isArchived,
        isStealth = isStealth,
        amount = LensAmounts.firstAmount(AMOUNT_KEYS.map { meta[it] }),
        currencyCode = LensAmounts.currencyCode(meta["currency"]),
        documentDate = DOCUMENT_DATE_KEYS.firstNotNullOfOrNull { meta[it] }
            ?.let(MetadataValueNormalizer::parseDateToEpochMillis),
        travelDate = TRAVEL_DATE_KEYS.firstNotNullOfOrNull { key -> meta[key] ?: customFields[key] }
            ?.let(MetadataValueNormalizer::parseDateToEpochMillis),
        merchant = meta["merchant"] ?: meta["supplier"],
        pnr = customFields["pnr"] ?: meta["pnr"],
        flightNumber = customFields["flight_number"] ?: meta["flight_number"],
        seat = customFields["seat"] ?: meta["seat"],
        gate = customFields["gate"] ?: meta["gate"],
        route = meta["route"] ?: customFields["route"],
        origin = customFields["origin"],
        destination = customFields["destination"],
        terminal = customFields["terminal"],
        passenger = customFields["passenger"] ?: meta["passenger"],
        hasFlightNumberField = meta.containsKey("flight_number"),
        hasCheckInField = meta.containsKey("check_in"),
        medication = meta["medication"],
        dosage = meta["dosage"],
        frequency = meta["frequency"],
        prescriber = meta["doctor"] ?: meta["pharmacy"]
    )
}

fun List<VaultItem>.toLensItems(): List<LensItem> = map { it.toLensItem() }

/** This, last and next calendar month starts for [now] in [zone]. */
fun monthWindow(now: Long, zone: ZoneId = ZoneId.systemDefault()): MonthWindow {
    val thisMonth = YearMonth.from(Instant.ofEpochMilli(now).atZone(zone))
    fun start(month: YearMonth) = month.atDay(1).atStartOfDay(zone).toInstant().toEpochMilli()
    return MonthWindow(
        lastMonthStart = start(thisMonth.minusMonths(1)),
        thisMonthStart = start(thisMonth),
        nextMonthStart = start(thisMonth.plusMonths(1))
    )
}
