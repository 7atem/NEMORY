package com.vaultbrain.core.common.metadata

import com.google.common.truth.Truth.assertThat
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import org.junit.Test

class VaultDatesTest {
    private val newYork = ZoneId.of("America/New_York")
    private val cairo = ZoneId.of("Africa/Cairo")

    @Test
    fun `document date keeps its day west and east of UTC`() {
        val stored = MetadataValueNormalizer.parseDateToEpochMillis("2026-12-28")!!
        assertThat(VaultDates.toLocalDate(stored, newYork)).isEqualTo(LocalDate.of(2026, 12, 28))
        assertThat(VaultDates.toLocalDate(stored, cairo)).isEqualTo(LocalDate.of(2026, 12, 28))
    }

    @Test
    fun `date typed on the edit screen keeps its day`() {
        for (zone in listOf(newYork, cairo)) {
            val stored = LocalDate.of(2026, 12, 28).atStartOfDay(zone).toInstant().toEpochMilli()
            assertThat(VaultDates.toLocalDate(stored, zone)).isEqualTo(LocalDate.of(2026, 12, 28))
        }
    }

    @Test
    fun `only strict ISO dates are reformatted`() {
        assertThat(VaultDates.displayValue("2026-12-28", Locale.US)).isEqualTo("Dec 28, 2026")
        for (value in listOf("EK 203", "2026-13-45", "28/12/2026", "2026-12-28 10:00", "")) {
            assertThat(VaultDates.displayValue(value, Locale.US)).isEqualTo(value)
        }
    }
}
