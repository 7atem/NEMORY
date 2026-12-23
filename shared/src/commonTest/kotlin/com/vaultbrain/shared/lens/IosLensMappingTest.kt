package com.vaultbrain.shared.lens

import com.vaultbrain.shared.data.VaultItemDetail
import com.vaultbrain.shared.model.Classification
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class IosLensMappingTest {

    /** Test stand-in for NSDateFormatter: ISO dates only, at UTC midnight. */
    private fun isoDate(text: String): Long? {
        val parts = text.split("-").mapNotNull { it.toIntOrNull() }
        return if (parts.size == 3) utcMillis(parts[0], parts[1], parts[2]) else null
    }

    private fun detail(
        meta: String,
        title: String = "Item",
        expiry: Long = 0,
        classification: String? = null,
        lens: String? = null
    ) = VaultItemDetail(
        id = "id",
        title = title,
        summary = null,
        rawOcrText = null,
        sourceTypeName = "CAMERA",
        lensTags = listOfNotNull(lens),
        createdAtMillis = 1L,
        updatedAtMillis = 1L,
        expiryDateMillis = expiry,
        parsedMetadataJson = meta,
        primaryLensId = lens,
        aiClassificationName = classification
    )

    private fun map(detail: VaultItemDetail) = IosLensMapping.map(detail, ::isoDate)

    @Test
    fun mapsAReceiptsAmountCurrencyAndDate() {
        val item = map(detail("""{"Document Type":"Receipt","Total Amount":"EGP ١٬٢٠٠٫٥٠","Date":"2026-12-03","Merchant / Issuer":"Carrefour"}"""))
        assertEquals(Classification.RECEIPT, item.classification)
        assertClose(1200.5, item.amount)
        assertEquals("EGP", item.currencyCode)
        assertEquals(utcMillis(2026, 12, 3), item.documentDate)
        assertEquals("Carrefour", item.merchant)
    }

    @Test
    fun aMedicineBoxCountsAsASavedMedicine() {
        val item = map(detail("""{"Document Type":"Medicine","Medication":"Algidol 500 mg"}"""))
        assertEquals(Classification.PRESCRIPTION, item.classification)
        assertEquals("Algidol 500 mg", item.medication)
    }

    @Test
    fun anAmountWithoutACurrencyMarkerIsNeverDollars() {
        val item = map(detail("""{"Total Amount":"48.20"}"""))
        assertClose(48.2, item.amount)
        assertNull(item.currencyCode)
        assertEquals("USD", map(detail("""{"Total Amount":"$48.20"}""")).currencyCode)
        assertEquals("AED", map(detail("""{"Total Amount":"48.20","Currency":"د.إ"}""")).currencyCode)
    }

    @Test
    fun detectsCurrencyCodesAndSymbols() {
        val m = IosLensMapping
        assertEquals("AED", m.detectCurrency("Total: AED 245.50"))
        assertEquals("AED", m.detectCurrency("245.50 د.إ"))
        assertEquals("EGP", m.detectCurrency("EGP 1,200"))
        assertEquals("EGP", m.detectCurrency("١٢٠ جنيه"))
        assertEquals("SAR", m.detectCurrency("SAR 99"))
        assertEquals("EUR", m.detectCurrency("€12.00"))
        assertEquals("GBP", m.detectCurrency("£8"))
        assertEquals("USD", m.detectCurrency("$49.99"))
        assertEquals("JPY", m.detectCurrency("JPY"))
        assertNull(m.detectCurrency("245.50"))
        assertNull(m.detectCurrency(""))
    }

    @Test
    fun anUnparseableDateIsLeftOut() {
        assertNull(map(detail("""{"Date":"sometime"}""")).documentDate)
    }

    @Test
    fun mapsTravelFields() {
        val item = map(detail("""{"Document Type":"Boarding Pass","Flight Number":"EK 203","Route":"DXB ➔ JFK","Seat":"14A","Date":"2027-01-05"}"""))
        assertEquals(Classification.TICKET, item.classification)
        assertTrue(item.hasFlightNumberField)
        assertEquals("EK 203", item.flightNumber)
        assertEquals(utcMillis(2027, 1, 5), item.travelDate)
        assertEquals("Boarding Pass", item.subtype)
        assertEquals("DXB" to "JFK", VaultTripBuilder.splitRoute(item.route!!))
    }

    @Test
    fun prescriptionsUseTheSavedRefillDateAndNothingElse() {
        val saved = map(detail("""{"Document Type":"Prescription","Medication":"Metformin","Dosage":"500mg","Doctor":"Dr. Aziz"}""", expiry = 99L))
        assertEquals(Classification.PRESCRIPTION, saved.classification)
        assertEquals(99L, saved.secondaryAlertDate)
        assertEquals("Dr. Aziz", saved.prescriber)

        val undated = map(detail("""{"Medication":"Zinc"}"""))
        assertEquals(Classification.PRESCRIPTION, undated.classification)
        assertNull(undated.secondaryAlertDate)

        // An expiry on a non-prescription is not a refill.
        assertNull(map(detail("""{"Document Type":"Passport"}""", expiry = 99L)).secondaryAlertDate)
    }

    @Test
    fun aSavedClassificationWinsOverTheDocumentType() {
        val item = map(detail("""{"Document Type":"Receipt"}""", classification = "WARRANTY_CARD"))
        assertEquals(Classification.WARRANTY_CARD, item.classification)
        assertNull(map(detail("""{"Document Type":"Saved Note"}""")).classification)
    }

    @Test
    fun badMetadataIsIgnored() {
        val item = map(detail("not json", lens = "MONEY"))
        assertNull(item.amount)
        assertEquals("MONEY", item.primaryLensId)
        assertFalse(item.hasCheckInField)
    }

    @Test
    fun theIosMappingFeedsTheSharedMonthTotals() {
        val window = MonthWindow(utcMillis(2026, 11, 1), utcMillis(2026, 12, 1), utcMillis(2027, 1, 1))
        val items = listOf(
            """{"Document Type":"Receipt","Total Amount":"AED 100","Date":"2026-12-02"}""",
            """{"Document Type":"Utility Bill","Total Amount":"AED 50","Date":"2026-12-09"}""",
            """{"Document Type":"Receipt","Total Amount":"$30","Date":"2026-12-10"}""",
            """{"Document Type":"Receipt","Total Amount":"AED 900","Date":"2026-10-10"}"""
        ).map { map(detail(it)) }
        val spend = VaultMoneyInsights.monthlySpend(items, window)!!
        assertClose(150.0, spend.total)
        assertEquals("AED", spend.currencyCode)
        assertEquals(1, spend.otherCurrencyCount)
        assertEquals(listOf(SpendBucket.PURCHASES, SpendBucket.BILLS), spend.buckets.map { it.bucket })
    }
}
