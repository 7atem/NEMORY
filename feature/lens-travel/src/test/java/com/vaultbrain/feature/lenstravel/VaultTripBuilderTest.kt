package com.vaultbrain.feature.lenstravel

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import org.junit.Test

class VaultTripBuilderTest {

    private val day = 24L * 60 * 60 * 1000
    private val now = 1_800_000_000_000L

    private fun flight(id: String, departsInDays: Long, route: String = "DXB-CAI", ocr: String? = null) = VaultItem(
        id = id,
        title = "Boarding pass $id",
        aiClassification = Classification.TICKET,
        parsedMetadata = mapOf("route" to route, "flight_number" to "EK 927", "seat" to "14A"),
        rawOcrText = ocr,
        // The heuristic extractor sets the alert 24 hours before departure.
        secondaryAlertDate = now + departsInDays * day - day
    )

    private fun hotel(id: String, inDays: Long) = VaultItem(
        id = id,
        title = "Hotel booking",
        aiClassification = Classification.HOTEL,
        secondaryAlertDate = now + inDays * day - day
    )

    private fun passport(expiresInDays: Long?) = VaultItem(
        id = "passport",
        title = "Passport",
        aiClassification = Classification.PASSPORT,
        expiryDate = expiresInDays?.let { now + it * day }
    )

    @Test
    fun `no trip when the vault has no upcoming bookings`() {
        assertThat(VaultTripBuilder.build(emptyList(), now)).isNull()
        assertThat(VaultTripBuilder.build(listOf(flight("old", departsInDays = -10)), now)).isNull()
        assertThat(VaultTripBuilder.build(listOf(passport(900)), now)).isNull()
    }

    @Test
    fun `builds the next trip from the user's own flight`() {
        val trip = VaultTripBuilder.build(listOf(flight("f1", departsInDays = 12)), now)!!

        assertThat(trip.originIata).isEqualTo("DXB")
        assertThat(trip.destinationIata).isEqualTo("CAI")
        assertThat(trip.flightNumber).isEqualTo("EK 927")
        assertThat(trip.seat).isEqualTo("14A")
        assertThat(trip.flightCount).isEqualTo(1)
        assertThat(trip.isInProgress).isFalse()
        assertThat(trip.primaryFlight?.id).isEqualTo("f1")
        assertThat(trip.primaryFlight?.isSample).isFalse()
        assertThat(trip.startMillis).isEqualTo(now + 12 * day)
    }

    @Test
    fun `clusters bookings within three weeks and leaves later trips out`() {
        val items = listOf(
            flight("out", departsInDays = 10),
            hotel("h1", inDays = 10),
            flight("back", departsInDays = 17, route = "CAI-DXB"),
            flight("later", departsInDays = 90)
        )
        val trip = VaultTripBuilder.build(items, now)!!

        assertThat(trip.itemIds).containsExactly("out", "h1", "back")
        assertThat(trip.flightCount).isEqualTo(2)
        assertThat(trip.hotelCount).isEqualTo(1)
        assertThat(trip.destinationIata).isEqualTo("CAI")
        assertThat(trip.endMillis).isEqualTo(now + 17 * day)
    }

    @Test
    fun `passports filed under another lens count for readiness but never as bookings`() {
        val booking = flight("f1", 10)
        val trip = VaultTripBuilder.build(listOf(booking), now, documents = listOf(passport(400), hotel("h-elsewhere", 12)))!!
        assertThat(trip.passport).isEqualTo(PassportReadiness.VALID)
        assertThat(trip.hotelCount).isEqualTo(0)
        assertThat(VaultTripBuilder.build(emptyList(), now, documents = listOf(passport(400)))).isNull()
    }

    @Test
    fun `passport readiness uses the six month margin after return`() {
        val booking = flight("f1", departsInDays = 30)
        assertThat(VaultTripBuilder.build(listOf(booking), now)!!.passport).isEqualTo(PassportReadiness.MISSING)
        assertThat(VaultTripBuilder.build(listOf(booking, passport(400)), now)!!.passport).isEqualTo(PassportReadiness.VALID)
        assertThat(VaultTripBuilder.build(listOf(booking, passport(120)), now)!!.passport).isEqualTo(PassportReadiness.EXPIRES_TOO_SOON)
        assertThat(VaultTripBuilder.build(listOf(booking, passport(null)), now)!!.passport).isEqualTo(PassportReadiness.EXPIRY_UNKNOWN)
    }

    @Test
    fun `archived and stealth items never form a trip`() {
        val items = listOf(
            flight("a", departsInDays = 5).copy(isArchived = true),
            flight("s", departsInDays = 6).copy(isStealth = true)
        )
        assertThat(VaultTripBuilder.build(items, now)).isNull()
    }

    @Test
    fun `hotel-only trip has no gate pass and no invented route`() {
        val trip = VaultTripBuilder.build(listOf(hotel("h", inDays = 3)), now)!!
        assertThat(trip.primaryFlight).isNull()
        assertThat(trip.originIata).isNull()
        assertThat(trip.destinationIata).isNull()
        assertThat(trip.hotelCount).isEqualTo(1)
    }

    @Test
    fun `splits common route spellings`() {
        assertThat(VaultTripBuilder.splitRoute("DXB → JFK")).isEqualTo("DXB" to "JFK")
        assertThat(VaultTripBuilder.splitRoute("cai to lhr")).isEqualTo("CAI" to "LHR")
        assertThat(VaultTripBuilder.splitRoute("Dubai")).isNull()
    }
}
