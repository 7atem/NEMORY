package com.vaultbrain.shared.lens

import com.vaultbrain.shared.data.VaultItemDetail
import com.vaultbrain.shared.model.Classification
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The iOS mapping into [LensItem]. iOS capture (`DocumentIntelligenceService.swift`) saves
 * metadata under display keys ("Total Amount", "Currency", "Date", "Document Type") and no
 * machine classification, so this translates those keys and the document type. It lives in
 * commonMain so the JVM tests cover it; date strings are parsed by the caller's [parseDate]
 * (`NSDateFormatter` in the user's time zone on iOS, see `IosLensInput`).
 */
object IosLensMapping {
    private val AMOUNT_KEYS = listOf("Total Amount", "Amount Due", "Amount", "Total", "Price")
    private val DOCUMENT_DATE_KEYS = listOf("Purchase Date", "Date", "Invoice Date", "Due Date")
    private val TRAVEL_DATE_KEYS = listOf("Departure Date", "Check-in", "Check-in Date", "Date")
    private val json = Json { ignoreUnknownKeys = true }

    /** iOS document types (see `CaptureClassifier`). */
    private val DOCUMENT_TYPES = mapOf(
        "boarding pass" to Classification.TICKET,
        "flight ticket" to Classification.TICKET,
        "hotel booking" to Classification.HOTEL,
        "passport" to Classification.PASSPORT,
        "id card" to Classification.IDENTITY_DOCUMENT,
        "driver's license" to Classification.DRIVERS_LICENSE,
        "prescription" to Classification.PRESCRIPTION,
        "medicine" to Classification.PRESCRIPTION,
        "lab result" to Classification.LAB_RESULT,
        "medical record" to Classification.MEDICAL_RECORD,
        "receipt" to Classification.RECEIPT,
        "order confirmation" to Classification.RECEIPT,
        "invoice" to Classification.INVOICE,
        "utility bill" to Classification.UTILITY_BILL,
        "bank statement" to Classification.BANK_STATEMENT,
        "bank transfer" to Classification.BANK_STATEMENT,
        "contract" to Classification.LEGAL_DOCUMENT,
        "warranty" to Classification.WARRANTY_CARD,
        "recipe" to Classification.RECIPE,
        "film or series" to Classification.MOVIE,
        "book" to Classification.BOOK
    )

    fun map(detail: VaultItemDetail, parseDate: (String) -> Long?): LensItem {
        val meta = parseMetadata(detail.parsedMetadataJson)
        fun field(vararg keys: String): String? =
            keys.firstNotNullOfOrNull { key -> meta[key]?.trim()?.takeIf { it.isNotEmpty() } }
        fun date(keys: List<String>): Long? =
            keys.firstNotNullOfOrNull { key -> meta[key]?.trim()?.takeIf { it.isNotEmpty() } }
                ?.let { parseDate(normalizeDigits(it)) }

        val documentType = field("Document Type")
        val classification = detail.aiClassificationName
            ?.let { name -> Classification.entries.firstOrNull { it.name == name } }
            ?: documentType?.let { DOCUMENT_TYPES[it.lowercase()] }
            ?: if (field("Medication", "Dosage", "Rx Number") != null) Classification.PRESCRIPTION else null

        val amountTexts = AMOUNT_KEYS.map { key -> meta[key]?.let(::normalizeDigits) }
        val amount = LensAmounts.firstAmount(amountTexts)
        val amountText = amountTexts.firstOrNull { LensAmounts.parse(it) != null }
        val currency = field("Currency")?.let(::detectCurrency) ?: amountText?.let(::detectCurrency)

        val expiry = detail.expiryDateMillis.takeIf { it > 0 }
        // The Health hub saves a medication's next refill as the item's expiry date.
        val refill = detail.secondaryAlertDateMillis.takeIf { it > 0 }
            ?: expiry.takeIf { classification == Classification.PRESCRIPTION }

        return LensItem(
            id = detail.id,
            title = detail.title,
            summary = detail.summary,
            rawOcrText = detail.rawOcrText,
            classification = classification,
            subtype = documentType,
            primaryLensId = detail.primaryLensId,
            lensTags = detail.lensTags.toSet(),
            createdAt = detail.createdAtMillis,
            expiryDate = expiry,
            secondaryAlertDate = refill,
            isArchived = detail.isArchived,
            amount = amount,
            currencyCode = currency,
            documentDate = date(DOCUMENT_DATE_KEYS),
            travelDate = date(TRAVEL_DATE_KEYS),
            merchant = field("Merchant / Issuer", "Merchant", "Vendor", "Supplier"),
            pnr = field("PNR", "Booking Reference"),
            flightNumber = field("Flight Number", "Flight #", "Flight"),
            seat = field("Seat"),
            gate = field("Gate"),
            route = field("Route"),
            origin = field("Origin"),
            destination = field("Destination"),
            terminal = field("Terminal"),
            passenger = field("Passenger"),
            hasFlightNumberField = field("Flight Number") != null,
            hasCheckInField = field("Check-in", "Check-in Date") != null,
            medication = field("Medication"),
            dosage = field("Dosage"),
            frequency = field("Frequency"),
            prescriber = field("Doctor", "Pharmacy", "Doctor / Pharmacy")
        )
    }

    fun parseMetadata(raw: String): Map<String, String> = try {
        (json.parseToJsonElement(raw) as? JsonObject)?.mapValues { (_, value) ->
            (value as? JsonPrimitive)?.content ?: value.toString()
        } ?: emptyMap()
    } catch (e: Exception) {
        emptyMap()
    }

    /**
     * ISO code for the first currency marker in [text], or null when there is none.
     * A bare amount is never assumed to be dollars.
     */
    fun detectCurrency(text: String): String? {
        val upper = text.uppercase()
        return when {
            "EGP" in upper || "ج.م" in text || "جنيه" in text -> "EGP"
            "AED" in upper || "د.إ" in text || "درهم" in text -> "AED"
            "SAR" in upper || "ر.س" in text || "ريال" in text -> "SAR"
            "EUR" in upper || "€" in text -> "EUR"
            "GBP" in upper || "£" in text -> "GBP"
            "USD" in upper || "$" in text -> "USD"
            else -> LensAmounts.currencyCode(text)?.takeIf { code -> code.all { it in 'A'..'Z' } }
        }
    }

    /** Arabic-Indic and Extended Arabic-Indic digits and separators to ASCII. */
    fun normalizeDigits(text: String): String = buildString(text.length) {
        for (c in text) {
            append(
                when (c) {
                    in '٠'..'٩' -> '0' + (c - '٠')
                    in '۰'..'۹' -> '0' + (c - '۰')
                    '٫' -> '.'
                    '٬' -> ','
                    else -> c
                }
            )
        }
    }
}
