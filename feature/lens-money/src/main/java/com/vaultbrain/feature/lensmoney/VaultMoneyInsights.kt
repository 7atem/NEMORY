package com.vaultbrain.feature.lensmoney

import com.vaultbrain.core.common.metadata.MetadataValueNormalizer
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

/** Spending buckets for the user's own items. Labels are resolved in the UI. */
enum class SpendBucket { PURCHASES, BILLS, INVOICES, SUBSCRIPTIONS, OTHER }

data class SpendBucketTotal(val bucket: SpendBucket, val amount: Double, val share: Float)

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
    val otherCurrencyCount: Int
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

/** Pure, deterministic money insights from vault items. The caller supplies clock and zone. */
object VaultMoneyInsights {
    private const val DAY = 24L * 60 * 60 * 1000
    private const val URGENT_DAYS = 30
    private val AMOUNT_KEYS = listOf("total", "amount_due", "amount", "value", "price", "sum")
    private val NON_AMOUNT = Regex("[^0-9.]")
    private val DATE_KEYS = listOf("purchase_date", "date", "invoice_date", "due_date")

    internal fun amountOf(item: VaultItem): Double? =
        AMOUNT_KEYS.firstNotNullOfOrNull { key ->
            item.parsedMetadata[key]?.replace(",", "")?.replace(NON_AMOUNT, "")?.toDoubleOrNull()
        }?.takeIf { it > 0 }

    internal fun currencyOf(item: VaultItem): String? =
        item.parsedMetadata["currency"]?.trim()?.uppercase()?.takeIf { it.length == 3 && it.all(Char::isLetter) }

    /** When the money was spent: the document's own date, else when it was saved. */
    internal fun spendDate(item: VaultItem): Long =
        DATE_KEYS.firstNotNullOfOrNull { key -> item.parsedMetadata[key] }
            ?.let(MetadataValueNormalizer::parseDateToEpochMillis)
            ?: item.createdAt

    internal fun bucketOf(item: VaultItem): SpendBucket = when {
        item.recurringRule != null || item.title.contains("subscription", ignoreCase = true) -> SpendBucket.SUBSCRIPTIONS
        item.effectiveClassification == Classification.RECEIPT -> SpendBucket.PURCHASES
        item.effectiveClassification == Classification.UTILITY_BILL -> SpendBucket.BILLS
        item.effectiveClassification == Classification.INVOICE -> SpendBucket.INVOICES
        else -> SpendBucket.OTHER
    }

    fun monthlySpend(items: List<VaultItem>, now: Long, zone: ZoneId = ZoneId.systemDefault()): MonthlySpend? {
        val thisMonth = YearMonth.from(Instant.ofEpochMilli(now).atZone(zone))
        val lastMonth = thisMonth.minusMonths(1)
        fun monthOf(item: VaultItem) = YearMonth.from(Instant.ofEpochMilli(spendDate(item)).atZone(zone))

        val priced = items
            .filterNot { it.isArchived || it.isStealth }
            .mapNotNull { item -> amountOf(item)?.let { item to it } }
        val current = priced.filter { monthOf(it.first) == thisMonth }
        if (current.isEmpty()) return null

        val currency = current.mapNotNull { currencyOf(it.first) }
            .groupingBy { it }.eachCount().maxByOrNull { it.value }?.key
        fun sameCurrency(item: VaultItem) = currency == null || currencyOf(item).let { it == null || it == currency }

        val counted = current.filter { sameCurrency(it.first) }
        val total = counted.sumOf { it.second }
        val buckets = counted
            .groupBy { bucketOf(it.first) }
            .map { (bucket, entries) ->
                val amount = entries.sumOf { it.second }
                SpendBucketTotal(bucket, amount, if (total > 0) (amount / total).toFloat() else 0f)
            }
            .sortedByDescending { it.amount }

        val previous = priced.filter { monthOf(it.first) == lastMonth && sameCurrency(it.first) }.sumOf { it.second }
        return MonthlySpend(
            total = total,
            currencyCode = currency,
            buckets = buckets,
            changeVsLastMonth = if (previous > 0) (total - previous) / previous else null,
            otherCurrencyCount = current.size - counted.size
        )
    }

    fun warranties(items: List<VaultItem>, now: Long): List<VaultWarranty> =
        items
            .filterNot { it.isArchived || it.isStealth }
            .filter { item ->
                item.effectiveClassification == Classification.WARRANTY_CARD ||
                    item.title.contains("warranty", ignoreCase = true) || item.title.contains("ضمان")
            }
            .mapNotNull { item ->
                val expiry = item.expiryDate?.takeIf { it >= now } ?: return@mapNotNull null
                val span = (expiry - item.createdAt).coerceAtLeast(DAY)
                val days = ((expiry - now) / DAY).toInt()
                VaultWarranty(
                    itemId = item.id,
                    title = item.title,
                    issuer = item.parsedMetadata["merchant"] ?: item.parsedMetadata["supplier"],
                    expiryMillis = expiry,
                    daysRemaining = days,
                    elapsed = ((now - item.createdAt).toFloat() / span).coerceIn(0f, 1f),
                    isUrgent = days <= URGENT_DAYS
                )
            }
            .sortedBy { it.expiryMillis }
}
