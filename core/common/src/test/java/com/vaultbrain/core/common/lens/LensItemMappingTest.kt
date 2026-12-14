package com.vaultbrain.core.common.lens

import com.vaultbrain.shared.lens.VaultMedications
import com.vaultbrain.shared.lens.VaultMoneyInsights
import com.vaultbrain.shared.lens.VaultTripBuilder
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LensItemMappingTest {
    private val zone = ZoneOffset.UTC
    private val day = 24L * 60 * 60 * 1000
    private fun millis(date: LocalDate) = date.atStartOfDay(zone).toInstant().toEpochMilli()

    @Test
    fun mapsMoneyKeys() {
        val item = VaultItem(
            id = "r",
            title = "Receipt",
            aiClassification = Classification.RECEIPT,
            userClassificationOverride = Classification.INVOICE,
            parsedMetadata = mapOf("amount_due" to "AED 1,200.50", "currency" to "aed", "purchase_date" to "2026-11-28", "supplier" to "DEWA")
        ).toLensItem()

        assertEquals(Classification.INVOICE, item.classification)
        assertEquals(1200.5, item.amount!!, 0.001)
        assertEquals("AED", item.currencyCode)
        assertEquals(millis(LocalDate.of(2026, 11, 28)), item.documentDate)
        assertEquals("DEWA", item.merchant)
    }

    @Test
    fun theFirstParsableAmountKeyWinsAndMustBePositive() {
        assertNull(VaultItem(id = "a", title = "t", parsedMetadata = mapOf("total" to "0", "amount" to "5")).toLensItem().amount)
        assertNull(VaultItem(id = "b", title = "t", parsedMetadata = mapOf("currency" to "$")).toLensItem().currencyCode)
    }

    @Test
    fun customFieldsWinForTravelExceptTheRoute() {
        val item = VaultItem(
            id = "f",
            title = "Flight",
            parsedMetadata = mapOf("flight_number" to "EK 1", "route" to "DXB-CAI", "departure_date" to "2027-01-05"),
            customFields = mapOf("flight_number" to "EK 2", "route" to "LHR-JFK", "origin" to "DWC")
        ).toLensItem()

        assertEquals("EK 2", item.flightNumber)
        assertEquals("DXB-CAI", item.route)
        assertEquals("DWC", item.origin)
        assertTrue(item.hasFlightNumberField)
        assertFalse(item.hasCheckInField)
        assertEquals(millis(LocalDate.of(2027, 1, 5)), item.travelDate)
    }

    @Test
    fun mapsPrescriptionFields() {
        val item = VaultItem(
            id = "rx",
            title = "Rx",
            aiClassification = Classification.PRESCRIPTION,
            parsedMetadata = mapOf("medication" to "Metformin", "pharmacy" to "Boots"),
            secondaryAlertDate = 5L
        ).toLensItem()
        assertEquals("Boots", item.prescriber)
        assertEquals(5L, item.secondaryAlertDate)
        assertEquals("Metformin", VaultMedications.from(listOf(item), 0L).single().name)
    }

    @Test
    fun monthWindowMatchesTheCalendarMonth() {
        val now = millis(LocalDate.of(2026, 12, 15))
        val window = monthWindow(now, zone)
        assertEquals(millis(LocalDate.of(2026, 11, 1)), window.lastMonthStart)
        assertEquals(millis(LocalDate.of(2026, 12, 1)), window.thisMonthStart)
        assertEquals(millis(LocalDate.of(2027, 1, 1)), window.nextMonthStart)

        val receipt = VaultItem(id = "a", title = "Receipt", parsedMetadata = mapOf("total" to "40"), createdAt = millis(LocalDate.of(2026, 12, 31)))
        assertEquals(40.0, VaultMoneyInsights.monthlySpend(listOf(receipt.toLensItem()), window)!!.total, 0.001)
    }

    @Test
    fun aTripBuildsFromAndroidItems() {
        val now = 1_800_000_000_000L
        val flight = VaultItem(
            id = "f1", title = "Boarding pass", aiClassification = Classification.TICKET,
            parsedMetadata = mapOf("route" to "DXB-CAI"), secondaryAlertDate = now + 11 * day
        )
        val trip = VaultTripBuilder.build(listOf(flight.toLensItem()), now)!!
        assertEquals("CAI", trip.destinationIata)
        assertEquals(now + 12 * day, trip.startMillis)
    }
}
