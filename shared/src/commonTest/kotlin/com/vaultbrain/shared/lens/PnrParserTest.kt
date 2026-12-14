package com.vaultbrain.shared.lens

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class PnrParserTest {

    @Test
    fun extractsLabeledPNRAndFlightNumber() {
        val ocr = """
            BOARDING PASS
            Passenger: John Doe
            Flight: EK 927
            PNR: AB12CD
            Gate: B22 Seat: 14A
            From: DXB To: CAI
        """.trimIndent()

        val result = PnrParser.parse(ocr)

        assertEquals("AB12CD", result.pnr)
        assertEquals("EK 927", result.flightNumber)
        assertEquals("14A", result.seat)
        assertEquals("B22", result.gate)
        assertEquals("DXB", result.originIata)
        assertEquals("CAI", result.destinationIata)
    }

    @Test
    fun extractsStandalonePNRContainingDigitsAndLetters() {
        val ocr = """
            E-Ticket Receipt
            Airline: British Airways BA123
            Booking Ref: K7X9P2
            LHR to JFK
        """.trimIndent()

        val result = PnrParser.parse(ocr)

        assertEquals("K7X9P2", result.pnr)
        assertEquals("BA123", result.flightNumber)
        assertEquals("LHR", result.originIata)
        assertEquals("JFK", result.destinationIata)
    }

    @Test
    fun returnsEmptyInfoOnUnstructuredNonTravelText() {
        val result = PnrParser.parse("Just a grocery store receipt with milk and bread")

        assertNull(result.pnr)
        assertNull(result.flightNumber)
    }
}
