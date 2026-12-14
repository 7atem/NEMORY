package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Epoch millis of midnight UTC on [y]-[m]-[d] (proleptic Gregorian, days-from-civil). */
internal fun utcMillis(y: Int, m: Int, d: Int): Long {
    val yy = if (m <= 2) y - 1 else y
    val era = (if (yy >= 0) yy else yy - 399) / 400
    val yoe = yy - era * 400
    val mp = (m + 9) % 12
    val doy = (153 * mp + 2) / 5 + d - 1
    val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    val days = era * 146097L + doe - 719468
    return days * 24L * 60 * 60 * 1000
}

internal fun assertClose(expected: Double, actual: Double?, tolerance: Double = 0.001) {
    assertTrue(actual != null && abs(expected - actual) <= tolerance, "expected $expected but was $actual")
}

class VaultMoneyInsightsTest {

    private val day = 24L * 60 * 60 * 1000
    private val now = utcMillis(2026, 12, 15)
    private val window = MonthWindow(
        lastMonthStart = utcMillis(2026, 11, 1),
        thisMonthStart = utcMillis(2026, 12, 1),
        nextMonthStart = utcMillis(2027, 1, 1)
    )

    private fun receipt(
        id: String,
        total: String,
        on: Long = utcMillis(2026, 12, 3),
        currency: String? = "AED",
        classification: Classification = Classification.RECEIPT
    ) = LensItem(
        id = id,
        title = "Receipt $id",
        classification = classification,
        amount = LensAmounts.firstAmount(listOf(total)),
        currencyCode = LensAmounts.currencyCode(currency),
        createdAt = on
    )

    @Test
    fun noSpendingCardWithoutAmountsThisMonth() {
        assertNull(VaultMoneyInsights.monthlySpend(emptyList(), window))
        val lastMonthOnly = listOf(receipt("a", "50", on = utcMillis(2026, 11, 2)))
        assertNull(VaultMoneyInsights.monthlySpend(lastMonthOnly, window))
    }

    @Test
    fun sumsThisMonthByBucketWithShares() {
        val items = listOf(
            receipt("a", "AED 1,200.50"),
            receipt("b", "300", classification = Classification.UTILITY_BILL),
            receipt("c", "99.50")
        )
        val spend = VaultMoneyInsights.monthlySpend(items, window)!!

        assertClose(1600.0, spend.total)
        assertEquals("AED", spend.currencyCode)
        assertEquals(listOf(SpendBucket.PURCHASES, SpendBucket.BILLS), spend.buckets.map { it.bucket })
        assertClose(0.8125, spend.buckets.first().share.toDouble())
        assertNull(spend.changeVsLastMonth)
        assertEquals(3, spend.countedItems)
    }

    @Test
    fun neverMixesCurrenciesAndReportsWhatItLeftOut() {
        val items = listOf(receipt("a", "100"), receipt("b", "200"), receipt("c", "50", currency = "USD"))
        val spend = VaultMoneyInsights.monthlySpend(items, window)!!

        assertClose(300.0, spend.total)
        assertEquals(1, spend.otherCurrencyCount)
        assertEquals(2, spend.countedItems)
    }

    @Test
    fun unknownCurrencyStaysAPlainNumber() {
        val items = listOf(receipt("a", "100", currency = null), receipt("b", "20", currency = null))
        val spend = VaultMoneyInsights.monthlySpend(items, window)!!
        assertNull(spend.currencyCode)
        assertClose(120.0, spend.total)
    }

    @Test
    fun comparesWithLastMonthInTheSameCurrency() {
        val items = listOf(
            receipt("now", "150"),
            receipt("prev", "100", on = utcMillis(2026, 11, 20)),
            receipt("prevUsd", "999", on = utcMillis(2026, 11, 20), currency = "USD")
        )
        val spend = VaultMoneyInsights.monthlySpend(items, window)!!
        assertClose(0.5, spend.changeVsLastMonth)
        assertClose(100.0, spend.previousMonthTotal)
    }

    @Test
    fun usesTheDocumentDateOverTheSaveDate() {
        val item = receipt("a", "40", on = utcMillis(2026, 12, 10)).copy(documentDate = utcMillis(2026, 11, 28))
        assertNull(VaultMoneyInsights.monthlySpend(listOf(item), window))
    }

    @Test
    fun archivedAndStealthItemsAreNeverCounted() {
        val items = listOf(receipt("a", "10").copy(isArchived = true), receipt("b", "20").copy(isStealth = true))
        assertNull(VaultMoneyInsights.monthlySpend(items, window))
    }

    @Test
    fun subscriptionsAndRecurringItemsGetTheirOwnBucket() {
        val items = listOf(
            receipt("a", "10").copy(recurringRule = "MONTHLY"),
            receipt("b", "5").copy(title = "Music subscription"),
            receipt("c", "7", classification = Classification.INVOICE)
        )
        val buckets = VaultMoneyInsights.monthlySpend(items, window)!!.buckets.map { it.bucket }
        assertEquals(listOf(SpendBucket.SUBSCRIPTIONS, SpendBucket.INVOICES), buckets)
    }

    @Test
    fun warrantiesComeOnlyFromTheUsersItemsSoonestFirst() {
        val items = listOf(
            LensItem(id = "w1", title = "TV warranty", classification = Classification.WARRANTY_CARD,
                createdAt = now - 300 * day, expiryDate = now + 20 * day, merchant = "Sharaf DG"),
            LensItem(id = "w2", title = "Laptop warranty", createdAt = now - 10 * day, expiryDate = now + 400 * day),
            LensItem(id = "expired", title = "Old warranty", expiryDate = now - day),
            LensItem(id = "noDate", title = "Fridge warranty"),
            LensItem(id = "hidden", title = "Phone warranty", expiryDate = now + 50 * day, isStealth = true),
            LensItem(id = "notWarranty", title = "Gym card", expiryDate = now + 50 * day)
        )
        val result = VaultMoneyInsights.warranties(items, now)

        assertEquals(listOf("w1", "w2"), result.map { it.itemId })
        assertTrue(result[0].isUrgent)
        assertEquals("Sharaf DG", result[0].issuer)
        assertEquals(20, result[0].daysRemaining)
        assertFalse(result[1].isUrgent)
        assertNull(result[1].issuer)
    }

    @Test
    fun parsesAmountsAndCurrencyCodes() {
        assertClose(1200.5, LensAmounts.parse("AED 1,200.50"))
        assertNull(LensAmounts.parse("n/a"))
        // The first value that parses wins, and it must be positive.
        assertNull(LensAmounts.firstAmount(listOf(null, "0", "50")))
        assertClose(50.0, LensAmounts.firstAmount(listOf(null, "abc", "50")))
        assertEquals("EGP", LensAmounts.currencyCode(" egp "))
        assertNull(LensAmounts.currencyCode("$"))
        assertNull(LensAmounts.currencyCode("EURO"))
    }
}
