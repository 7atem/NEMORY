package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification

/** Spending buckets for the user's own items. Labels are resolved in the UI. */
enum class SpendBucket { PURCHASES, BILLS, INVOICES, SUBSCRIPTIONS, OTHER }

data class SpendBucketTotal(val bucket: SpendBucket, val amount: Double, val share: Float)

/**
 * Calendar month boundaries in the user's time zone, computed by the platform
 * (Android `YearMonth` + `ZoneId`, iOS `Calendar.current`). Starts are inclusive.
 */
data class MonthWindow(
    val lastMonthStart: Long,
    val thisMonthStart: Long,
    val nextMonthStart: Long
) {
    fun isThisMonth(millis: Long): Boolean = millis >= thisMonthStart && millis < nextMonthStart
    fun isLastMonth(millis: Long): Boolean = millis >= lastMonthStart && millis < thisMonthStart
}

/**
 * This month's spending, summed only in the most common currency so totals never mix
 * currencies. [currencyCode] is null when the saved items carry no currency.
 */
data class MonthlySpend(
    val total: Double,
    val currencyCode: String?,
    val buckets: List<SpendBucketTotal>,
    /** Change against last month, or null when last month has nothing to compare with. */
    val changeVsLastMonth: Double?,
    /** Items with an amount in another currency, left out of [total]. */
    val otherCurrencyCount: Int,
    /** Items counted in [total]. */
    val countedItems: Int,
    /** Last month's total in the same currency (0 when nothing was saved). */
    val previousMonthTotal: Double
)

data class VaultWarranty(
    val itemId: String,
    val title: String,
    val issuer: String?,
    val expiryMillis: Long,
    val daysRemaining: Int,
    val elapsed: Float,
    val isUrgent: Boolean
)

/** Pure, deterministic money insights from vault items. The caller supplies the clock and month window. */
object VaultMoneyInsights {
    private const val DAY = 24L * 60 * 60 * 1000
    private const val URGENT_DAYS = 30

    /** When the money was spent: the document's own date, else when it was saved. */
    fun spendDate(item: LensItem): Long = item.documentDate ?: item.createdAt

    fun bucketOf(item: LensItem): SpendBucket = when {
        item.recurringRule != null || item.title.contains("subscription", ignoreCase = true) -> SpendBucket.SUBSCRIPTIONS
        item.classification == Classification.RECEIPT -> SpendBucket.PURCHASES
        item.classification == Classification.UTILITY_BILL -> SpendBucket.BILLS
        item.classification == Classification.INVOICE -> SpendBucket.INVOICES
        else -> SpendBucket.OTHER
    }

    fun monthlySpend(items: List<LensItem>, window: MonthWindow): MonthlySpend? {
        val priced = items
            .filterNot { it.isArchived || it.isStealth }
            .mapNotNull { item -> item.amount?.takeIf { it > 0 }?.let { item to it } }
        val current = priced.filter { window.isThisMonth(spendDate(it.first)) }
        if (current.isEmpty()) return null

        val currency = current.mapNotNull { it.first.currencyCode }
            .groupingBy { it }.eachCount().maxByOrNull { it.value }?.key
        fun sameCurrency(item: LensItem) = currency == null || item.currencyCode.let { it == null || it == currency }

        val counted = current.filter { sameCurrency(it.first) }
        val total = counted.sumOf { it.second }
        val buckets = counted
            .groupBy { bucketOf(it.first) }
            .map { (bucket, entries) ->
                val amount = entries.sumOf { it.second }
                SpendBucketTotal(bucket, amount, if (total > 0) (amount / total).toFloat() else 0f)
            }
            .sortedByDescending { it.amount }

        val previous = priced
            .filter { window.isLastMonth(spendDate(it.first)) && sameCurrency(it.first) }
            .sumOf { it.second }
        return MonthlySpend(
            total = total,
            currencyCode = currency,
            buckets = buckets,
            changeVsLastMonth = if (previous > 0) (total - previous) / previous else null,
            otherCurrencyCount = current.size - counted.size,
            countedItems = counted.size,
            previousMonthTotal = previous
        )
    }

    fun isWarranty(item: LensItem): Boolean =
        item.classification == Classification.WARRANTY_CARD ||
            item.title.contains("warranty", ignoreCase = true) || item.title.contains("ضمان")

    fun warranties(items: List<LensItem>, now: Long): List<VaultWarranty> =
        items
            .filterNot { it.isArchived || it.isStealth }
            .filter(::isWarranty)
            .mapNotNull { item ->
                val expiry = item.expiryDate?.takeIf { it >= now } ?: return@mapNotNull null
                val span = (expiry - item.createdAt).coerceAtLeast(DAY)
                val days = ((expiry - now) / DAY).toInt()
                VaultWarranty(
                    itemId = item.id,
                    title = item.title,
                    issuer = item.merchant,
                    expiryMillis = expiry,
                    daysRemaining = days,
                    elapsed = ((now - item.createdAt).toFloat() / span).coerceIn(0f, 1f),
                    isUrgent = days <= URGENT_DAYS
                )
            }
            .sortedBy { it.expiryMillis }
}
