package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification

/**
 * Platform-neutral input for the real-data lens builders ([VaultMoneyInsights],
 * [VaultTripBuilder], [VaultMedications]).
 *
 * Android and iOS store metadata under different keys (Android `total`/`currency`/
 * `purchase_date`, iOS `Total Amount`/`Currency`/`Date`), and only the platform can parse
 * its own date strings in the user's time zone. Each platform therefore has exactly one
 * mapping into this model (Android: `VaultItem.toLensItem()` in core/common; iOS:
 * [com.vaultbrain.shared.lens.IosLensInput]); the rules themselves live only in the builders.
 *
 * Every field is the user's own saved value or null. Nothing here is guessed or defaulted.
 */
data class LensItem(
    val id: String,
    val title: String,
    val summary: String? = null,
    val rawOcrText: String? = null,
    /** The user's correction if any, else the machine classification. */
    val classification: Classification? = null,
    /** Free-text subtype (e.g. "Boarding Pass"); used only as a flight/hotel hint. */
    val subtype: String? = null,
    val primaryLensId: String? = null,
    val lensTags: Set<String> = emptySet(),
    val createdAt: Long = 0,
    val expiryDate: Long? = null,
    /** Secondary reminder (refill reminder, 24 hours before a flight). */
    val secondaryAlertDate: Long? = null,
    val recurringRule: String? = null,
    val isArchived: Boolean = false,
    val isStealth: Boolean = false,
    /** The item's own positive amount, or null. Parse with [LensAmounts.firstAmount]. */
    val amount: Double? = null,
    /** ISO 4217 code saved with the amount, or null when none was saved (never assumed). */
    val currencyCode: String? = null,
    /** The document's own date (purchase, invoice, due date), parsed by the platform. */
    val documentDate: Long? = null,
    /** A labelled travel date (departure, check-in, date), parsed by the platform. */
    val travelDate: Long? = null,
    /** Merchant or supplier. */
    val merchant: String? = null,
    val pnr: String? = null,
    val flightNumber: String? = null,
    val seat: String? = null,
    val gate: String? = null,
    /** A saved route such as "DXB-CAI" or "DXB ➔ JFK". */
    val route: String? = null,
    /** Explicit origin/destination fields the user entered, which win over [route]. */
    val origin: String? = null,
    val destination: String? = null,
    val terminal: String? = null,
    val passenger: String? = null,
    /** The extracted metadata itself has a flight number (a flight hint). */
    val hasFlightNumberField: Boolean = false,
    /** The extracted metadata itself has a check-in date (a hotel hint). */
    val hasCheckInField: Boolean = false,
    val medication: String? = null,
    val dosage: String? = null,
    val frequency: String? = null,
    /** Prescribing doctor, else the pharmacy. */
    val prescriber: String? = null
)

/** One amount rule for both platforms. */
object LensAmounts {
    private val NON_AMOUNT = Regex("[^0-9.]")

    /** "AED 1,200.50" -> 1200.5. Null when nothing numeric is left. */
    fun parse(text: String?): Double? =
        text?.replace(",", "")?.replace(NON_AMOUNT, "")?.toDoubleOrNull()

    /**
     * The first of [values] that parses as a number, kept only when positive. Platforms pass
     * their metadata values in key priority order.
     */
    fun firstAmount(values: List<String?>): Double? =
        values.firstNotNullOfOrNull { parse(it) }?.takeIf { it > 0 }

    /** A saved currency marker, accepted only as a three-letter code. */
    fun currencyCode(text: String?): String? =
        text?.trim()?.uppercase()?.takeIf { it.length == 3 && it.all(Char::isLetter) }
}
