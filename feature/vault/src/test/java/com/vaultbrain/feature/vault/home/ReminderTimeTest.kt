package com.vaultbrain.feature.vault.home

import com.google.common.truth.Truth.assertThat
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Test

class ReminderTimeTest {
    @Test
    fun `picked day and time are kept in zones on both sides of UTC`() {
        val day = startOfTodayUtc(LocalDate.of(2026, 12, 28))
        for (id in listOf("America/New_York", "Africa/Cairo", "Pacific/Auckland")) {
            val zone = ZoneId.of(id)
            val expected = LocalDateTime.of(2026, 12, 28, 9, 30).atZone(zone).toInstant().toEpochMilli()
            assertThat(reminderDueAt(day, 9, 30, zone)).isEqualTo(expected)
        }
    }
}
