package com.vaultbrain.feature.vault

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.shared.domain.LensId
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Test

class CapturePatternDetectorTest {
    private val detector = CapturePatternDetector()
    private val zone = ZoneId.systemDefault()

    private fun epoch(year: Int, month: Int, day: Int, hour: Int): Long =
        LocalDateTime.of(year, month, day, hour, 30).atZone(zone).toInstant().toEpochMilli()

    @Test
    fun `detectPattern suggests lunch receipt during 12-14 window when 3+ lunch receipts exist`() {
        val now = epoch(2026, 9, 14, 13)
        val items = listOf(
            VaultItem(id = "1", title = "Cafe A", aiClassification = Classification.RECEIPT, createdAt = epoch(2026, 9, 11, 12)),
            VaultItem(id = "2", title = "Cafe B", aiClassification = Classification.RECEIPT, createdAt = epoch(2026, 9, 12, 13)),
            VaultItem(id = "3", title = "Cafe C", aiClassification = Classification.RECEIPT, createdAt = epoch(2026, 9, 13, 14))
        )

        val suggestion = detector.detectPattern(items, now)

        assertThat(suggestion?.title).isEqualTo("Lunch time!")
    }

    @Test
    fun `detectPattern suggests day-of-week pattern when 5+ items share the same weekday`() {
        // 2026-09-14 is a Monday
        val now = epoch(2026, 9, 14, 9)
        val mondays = listOf(
            epoch(2026, 8, 10, 9),
            epoch(2026, 8, 17, 9),
            epoch(2026, 8, 24, 9),
            epoch(2026, 8, 31, 9),
            epoch(2026, 9, 7, 9)
        ).mapIndexed { idx, ts ->
            VaultItem(id = "m$idx", title = "Invoice $idx", subtype = "utility bill", createdAt = ts)
        }

        val suggestion = detector.detectPattern(mondays, now)

        assertThat(suggestion?.title).isEqualTo("Typical Monday?")
        assertThat(suggestion?.subtitle).contains("utility bill")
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
