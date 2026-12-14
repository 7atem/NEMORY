package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class VaultTripBuilderTest {

    private val day = 24L * 60 * 60 * 1000
    private val now = 1_800_000_000_000L

    private fun flight(id: String, departsInDays: Long, route: String = "DXB-CAI", ocr: String? = null) = LensItem(
        id = id,
        title = "Boarding pass $id",
        classification = Classification.TICKET,
        route = route,
        flightNumber = "EK 927",
        seat = "14A",
        hasFlightNumberField = true,
        rawOcrText = ocr,
        // The heuristic extractor sets the alert 24 hours before departure.
        secondaryAlertDate = now + departsInDays * day - day
    )

    private fun hotel(id: String, inDays: Long) = LensItem(
        id = id,
        title = "Hotel booking",
        classification = Classification.HOTEL,
        secondaryAlertDate = now + inDays * day - day
    )

    private fun passport(expiresInDays: Long?) = LensItem(
        id = "passport",
        title = "Passport",
        classification = Classification.PASSPORT,
        expiryDate = expiresInDays?.let { now + it * day }
    )

    @Test
    fun noTripWhenTheVaultHasNoUpcomingBookings() {
        assertNull(VaultTripBuilder.build(emptyList(), now))
        assertNull(VaultTripBuilder.build(listOf(flight("old", departsInDays = -10)), now))
        assertNull(VaultTripBuilder.build(listOf(passport(900)), now))
    }

    @Test
    fun buildsTheNextTripFromTheUsersOwnFlight() {
        val trip = VaultTripBuilder.build(listOf(flight("f1", departsInDays = 12)), now)!!

        assertEquals("DXB", trip.originIata)
        assertEquals("CAI", trip.destinationIata)
        assertEquals("EK 927", trip.flightNumber)
        assertEquals("14A", trip.seat)
        assertEquals(1, trip.flightCount)
        assertFalse(trip.isInProgress)
        assertEquals("f1", trip.primaryFlight?.id)
        assertEquals("EK 927", trip.primaryFlight?.refCode)
        assertEquals(now + 12 * day, trip.startMillis)
    }

    @Test
    fun clustersBookingsWithinThreeWeeksAndLeavesLaterTripsOut() {
        val items = listOf(
            flight("out", departsInDays = 10),
            hotel("h1", inDays = 10),
            flight("back", departsInDays = 17, route = "CAI-DXB"),
            flight("later", departsInDays = 90)
        )
        val trip = VaultTripBuilder.build(items, now)!!

        assertEquals(setOf("out", "h1", "back"), trip.itemIds.toSet())
        assertEquals(3, trip.itemIds.size)
        assertEquals(2, trip.flightCount)
        assertEquals(1, trip.hotelCount)
        assertEquals("CAI", trip.destinationIata)
        assertEquals(now + 17 * day, trip.endMillis)
    }

    @Test
    fun passportsFiledUnderAnotherLensCountForReadinessButNeverAsBookings() {
        val booking = flight("f1", 10)
        val trip = VaultTripBuilder.build(listOf(booking), now, documents = listOf(passport(400), hotel("h-elsewhere", 12)))!!
        assertEquals(PassportReadiness.VALID, trip.passport)
        assertEquals(0, trip.hotelCount)
        assertNull(VaultTripBuilder.build(emptyList(), now, documents = listOf(passport(400))))
    }

    @Test
    fun travelInsuranceFromAnotherLensCountsForReadiness() {
        val insurance = LensItem(id = "ins", title = "Travel insurance policy", primaryLensId = "BUREAUCRACY")
        val carInsurance = LensItem(id = "car", title = "Car insurance", primaryLensId = "BUREAUCRACY")
        assertTrue(VaultTripBuilder.build(listOf(flight("f1", 10)), now, documents = listOf(insurance))!!.hasInsurance)
        assertFalse(VaultTripBuilder.build(listOf(flight("f1", 10)), now, documents = listOf(carInsurance))!!.hasInsurance)
    }

    @Test
    fun passportReadinessUsesTheSixMonthMarginAfterReturn() {
        val booking = flight("f1", departsInDays = 30)
        assertEquals(PassportReadiness.MISSING, VaultTripBuilder.build(listOf(booking), now)!!.passport)
        assertEquals(PassportReadiness.VALID, VaultTripBuilder.build(listOf(booking, passport(400)), now)!!.passport)
        assertEquals(PassportReadiness.EXPIRES_TOO_SOON, VaultTripBuilder.build(listOf(booking, passport(120)), now)!!.passport)
        assertEquals(PassportReadiness.EXPIRY_UNKNOWN, VaultTripBuilder.build(listOf(booking, passport(null)), now)!!.passport)
    }

    @Test
    fun archivedAndStealthItemsNeverFormATrip() {
        val items = listOf(
            flight("a", departsInDays = 5).copy(isArchived = true),
            flight("s", departsInDays = 6).copy(isStealth = true)
        )
        assertNull(VaultTripBuilder.build(items, now))
    }

    @Test
    fun hotelOnlyTripHasNoGatePassAndNoInventedRoute() {
        val trip = VaultTripBuilder.build(listOf(hotel("h", inDays = 3)), now)!!
        assertNull(trip.primaryFlight)
        assertNull(trip.originIata)
        assertNull(trip.destinationIata)
        assertEquals(1, trip.hotelCount)
    }

    @Test
    fun aLabelledTravelDateWinsOverTheReminder() {
        val item = flight("f1", departsInDays = 40).copy(travelDate = now + 5 * day)
        assertEquals(now + 5 * day, VaultTripBuilder.build(listOf(item), now)!!.startMillis)
    }

    @Test
    fun savedFieldsWinOverOcr() {
        val item = flight("f1", 10, route = "LHR → JFK", ocr = "PNR: AB12CD Flight: BA 117 Seat 3C Gate: A1 DXB CAI")
            .copy(origin = "LGW")
        val info = VaultTripBuilder.travelInfo(item)
        assertEquals("LGW", info.originIata)
        assertEquals("JFK", info.destinationIata)
        assertEquals("AB12CD", info.pnr)
        assertEquals("EK 927", info.flightNumber)
        assertEquals("A1", info.gate)
    }

    @Test
    fun splitsCommonRouteSpellings() {
        assertEquals("DXB" to "JFK", VaultTripBuilder.splitRoute("DXB → JFK"))
        assertEquals("DXB" to "JFK", VaultTripBuilder.splitRoute("DXB ➔ JFK"))
        assertEquals("CAI" to "LHR", VaultTripBuilder.splitRoute("cai to lhr"))
        assertNull(VaultTripBuilder.splitRoute("Dubai"))
    }
}
