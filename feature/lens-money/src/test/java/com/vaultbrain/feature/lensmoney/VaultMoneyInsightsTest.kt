package com.vaultbrain.feature.lensmoney

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Test

class VaultMoneyInsightsTest {

    private val zone = ZoneOffset.UTC
    private val day = 24L * 60 * 60 * 1000
    private val now = LocalDate.of(2026, 12, 15).atStartOfDay(zone).toInstant().toEpochMilli()

    private fun millis(date: LocalDate) = date.atStartOfDay(zone).toInstant().toEpochMilli()

    private fun receipt(
        id: String,
        total: String,
        on: LocalDate = LocalDate.of(2026, 12, 3),
        currency: String? = "AED",
        classification: Classification = Classification.RECEIPT
    ) = VaultItem(
        id = id,
        title = "Receipt $id",
        aiClassification = classification,
        parsedMetadata = buildMap {
            put("total", total)
            currency?.let { put("currency", it) }
        },
        createdAt = millis(on)
    )

    @Test
    fun `no spending card without amounts this month`() {
        assertThat(VaultMoneyInsights.monthlySpend(emptyList(), now, zone)).isNull()
        val lastMonthOnly = listOf(receipt("a", "50", on = LocalDate.of(2026, 11, 2)))
        assertThat(VaultMoneyInsights.monthlySpend(lastMonthOnly, now, zone)).isNull()
    }

    @Test
    fun `sums this month by bucket with shares`() {
        val items = listOf(
            receipt("a", "AED 1,200.50"),
            receipt("b", "300", classification = Classification.UTILITY_BILL),
            receipt("c", "99.50")
        )
        val spend = VaultMoneyInsights.monthlySpend(items, now, zone)!!

        assertThat(spend.total).isWithin(0.001).of(1600.0)
        assertThat(spend.currencyCode).isEqualTo("AED")
        assertThat(spend.buckets.map { it.bucket }).containsExactly(SpendBucket.PURCHASES, SpendBucket.BILLS).inOrder()
        assertThat(spend.buckets.first().share).isWithin(0.001f).of(0.8125f)
        assertThat(spend.changeVsLastMonth).isNull()
    }

    @Test
    fun `never mixes currencies and reports what it left out`() {
        val items = listOf(receipt("a", "100"), receipt("b", "200"), receipt("c", "50", currency = "USD"))
        val spend = VaultMoneyInsights.monthlySpend(items, now, zone)!!

        assertThat(spend.total).isWithin(0.001).of(300.0)
        assertThat(spend.otherCurrencyCount).isEqualTo(1)
    }

    @Test
    fun `compares with last month in the same currency`() {
        val items = listOf(
            receipt("now", "150"),
            receipt("prev", "100", on = LocalDate.of(2026, 11, 20)),
            receipt("prevUsd", "999", on = LocalDate.of(2026, 11, 20), currency = "USD")
        )
        val spend = VaultMoneyInsights.monthlySpend(items, now, zone)!!
        assertThat(spend.changeVsLastMonth).isWithin(0.001).of(0.5)
    }

    @Test
    fun `uses the document date over the save date`() {
        val item = receipt("a", "40", on = LocalDate.of(2026, 12, 10))
            .let { it.copy(parsedMetadata = it.parsedMetadata + ("purchase_date" to "2026-11-28")) }
        assertThat(VaultMoneyInsights.monthlySpend(listOf(item), now, zone)).isNull()
    }

    @Test
    fun `warranties come only from the user's items, soonest first`() {
        val items = listOf(
            VaultItem(id = "w1", title = "TV warranty", aiClassification = Classification.WARRANTY_CARD,
                createdAt = now - 300 * day, expiryDate = now + 20 * day, parsedMetadata = mapOf("merchant" to "Sharaf DG")),
            VaultItem(id = "w2", title = "Laptop warranty", createdAt = now - 10 * day, expiryDate = now + 400 * day),
            VaultItem(id = "expired", title = "Old warranty", expiryDate = now - day),
            VaultItem(id = "noDate", title = "Fridge warranty"),
            VaultItem(id = "hidden", title = "Phone warranty", expiryDate = now + 50 * day, isStealth = true)
        )
        val result = VaultMoneyInsights.warranties(items, now)

        assertThat(result.map { it.itemId }).containsExactly("w1", "w2").inOrder()
        assertThat(result[0].isUrgent).isTrue()
        assertThat(result[0].issuer).isEqualTo("Sharaf DG")
        assertThat(result[0].daysRemaining).isEqualTo(20)
        assertThat(result[1].isUrgent).isFalse()
    }

    @Test
    fun `formats with the saved currency or as a plain number`() {
        assertThat(formatMoney(1234.5, "USD", java.util.Locale.US)).isEqualTo("$1,234.50")
        assertThat(formatMoney(1234.5, null, java.util.Locale.US)).isEqualTo("1,234.50")
    }
}
