package com.vaultbrain.feature.vault

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.shared.domain.LensId
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.DayOfWeek
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Pins every timestamp to a fixed local date so results never depend on the real clock. */
class CapturePatternDetectorTest {
    private val detector = CapturePatternDetector()
    private val zone = ZoneId.systemDefault()

    // Local time on a day of December 2026 (1 December is a Tuesday).
    private fun at(day: Int, hour: Int): Long =
        LocalDateTime.of(2026, 12, day, hour, 0).atZone(zone).toInstant().toEpochMilli()

    private fun epoch(year: Int, month: Int, day: Int, hour: Int): Long =
        LocalDateTime.of(year, month, day, hour, 30).atZone(zone).toInstant().toEpochMilli()

    @Test
    fun weekdayHabit_returnsStructuredDayAndCount() {
        // Five captures on recent Tuesdays; "now" is the following Tuesday evening.
        val tuesdays = listOf(
            LocalDateTime.of(2026, 11, 3, 9, 0),
            LocalDateTime.of(2026, 11, 10, 9, 0),
            LocalDateTime.of(2026, 11, 17, 9, 0),
            LocalDateTime.of(2026, 11, 24, 9, 0),
            LocalDateTime.of(2026, 12, 1, 9, 0)
        ).mapIndexed { i, time ->
            VaultItem(id = "t$i", title = "Item $i", createdAt = time.atZone(zone).toInstant().toEpochMilli())
        }
        val now = LocalDateTime.of(2026, 12, 8, 18, 0).atZone(zone).toInstant().toEpochMilli()

        val suggestion = detector.detectPattern(tuesdays, now)

        assertEquals(CaptureSuggestion.WeekdayHabit(DayOfWeek.TUESDAY, 5), suggestion)
    }

    @Test
    fun lunchReceipts_atLunchTime_returnLunchSuggestion() {
        val receipts = (1..3).map {
            VaultItem(
                id = "r$it",
                title = "Lunch $it",
                createdAt = at(it + 1, 13),
                aiClassification = Classification.RECEIPT
            )
        }

        assertEquals(CaptureSuggestion.LunchReceipt, detector.detectPattern(receipts, at(7, 12)))
    }

    @Test
    fun noPattern_returnsNull() {
        val items = listOf(VaultItem(id = "1", title = "One", createdAt = at(2, 9)))

        assertNull(detector.detectPattern(items, at(7, 18)))
    }

    @Test
    fun `detectCollectionPattern groups 3+ recent items by primaryLensId and ignores stale items`() {
        val now = epoch(2026, 9, 14, 12)
        val items = listOf(
            VaultItem(id = "1", title = "Flight", primaryLensId = LensId.TRAVEL, createdAt = epoch(2026, 9, 12, 10)),
            VaultItem(id = "2", title = "Hotel", primaryLensId = LensId.TRAVEL, createdAt = epoch(2026, 9, 13, 10)),
            VaultItem(id = "3", title = "Visa", primaryLensId = LensId.TRAVEL, createdAt = epoch(2026, 9, 14, 10)),
            // Older than 7 days: ignored
            VaultItem(id = "4", title = "Old Receipt", primaryLensId = LensId.MONEY, createdAt = epoch(2026, 8, 1, 10))
        )

        val suggestion = detector.detectCollectionPattern(items, now)

        assertThat(suggestion).isNotNull()
        assertThat(suggestion!!.lensId).isEqualTo(LensId.TRAVEL)
        assertThat(suggestion.lensLabel).isEqualTo("Travel")
        assertThat(suggestion.itemCount).isEqualTo(3)
    }
}
