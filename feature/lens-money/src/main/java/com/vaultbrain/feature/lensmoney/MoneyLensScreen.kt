package com.vaultbrain.feature.lensmoney

import com.vaultbrain.core.common.lens.monthWindow
import com.vaultbrain.core.common.lens.toLensItem
import com.vaultbrain.core.common.lens.toLensItems
import com.vaultbrain.shared.lens.MonthlySpend
import com.vaultbrain.shared.lens.SpendBucket
import com.vaultbrain.shared.lens.VaultMoneyInsights
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ReceiptLong
import androidx.compose.material.icons.automirrored.filled.TrendingDown
import androidx.compose.material.icons.automirrored.filled.TrendingUp
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.vaultbrain.core.common.ui.SharedItemCard
import com.vaultbrain.core.common.ui.VaultSpacing
import com.vaultbrain.shared.model.VaultItem
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
fun MoneyLensScreen(
    items: List<VaultItem>,
    onItemClick: (VaultItem) -> Unit,
    onExportClick: () -> Unit,
    modifier: Modifier = Modifier,
    onQuickAdd: () -> Unit = {},
    /** Items from other lenses; warranty cards are filed under Bureaucracy. */
    relatedItems: List<VaultItem> = emptyList()
) {
    val receiptCount = items.count {
        it.title.contains("receipt", ignoreCase = true) ||
            it.parsedMetadata["type"].equals("receipt", ignoreCase = true)
    }

    val subscriptions = items.filter {
        it.recurringRule != null ||
            it.parsedMetadata["type"].equals("subscription", ignoreCase = true) ||
            it.title.contains("subscription", ignoreCase = true)
    }

    val monthlyBurnRate = subscriptions.sumOf { it.parsedMetadata.parseAmount() ?: 0.0 }
    // Show a currency only when every subscription agrees on one; never guess.
    val burnRateCurrency = subscriptions.mapNotNull { it.toLensItem().currencyCode }.distinct().singleOrNull()

    val now = System.currentTimeMillis()
    val upcomingTrials = items.filter {
        val alertDate = it.secondaryAlertDate ?: return@filter false
        val daysUntil = (alertDate - now) / (1000 * 60 * 60 * 24)
        daysUntil in 0..7
    }

    val context = androidx.compose.ui.platform.LocalContext.current
    val isDemoMode = remember(context) { com.vaultbrain.core.common.OnboardingState.isDemoModeEnabled(context) }
    val categories = remember { SpendingAnalyticsProvider.getCategories() }
    val warranties = remember { SpendingAnalyticsProvider.getWarranties() }
    val showFirstRun = items.isEmpty() && !isDemoMode
    // The user's own spending and warranties, computed on-device from their saved items.
    val realSpend = remember(items, isDemoMode) {
        if (isDemoMode) null else VaultMoneyInsights.monthlySpend(items.toLensItems(), monthWindow(System.currentTimeMillis()))
    }
    val realWarranties = remember(items, relatedItems, isDemoMode) {
        if (isDemoMode) emptyList()
        else VaultMoneyInsights.warranties((items + relatedItems).distinctBy { it.id }.toLensItems(), System.currentTimeMillis())
    }
    var rates by remember { mutableStateOf<List<CurrencyRateItem>>(emptyList()) }
    var cryptoAssets by remember { mutableStateOf<List<CryptoAssetRate>>(emptyList()) }
    var cancelTarget by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(isDemoMode) {
        if (isDemoMode) {
            rates = LiveCurrencyClient.fetchRates()
            cryptoAssets = LiveAssetRatesClient.fetchAssetRates()
        }
    }

    cancelTarget?.let { subName ->
        SubscriptionCancellationDialog(
            targetName = subName,
            onDismiss = { cancelTarget = null }
        )
    }

    val recentItems = items.filter { (now - it.createdAt) <= 7 * 24 * 60 * 60 * 1000L }
    val olderItems = items.filter { (now - it.createdAt) > 7 * 24 * 60 * 60 * 1000L }

    com.vaultbrain.core.common.ui.ResponsiveContainer(modifier = modifier.fillMaxSize()) {
    LazyColumn(
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = com.vaultbrain.core.common.ui.VaultSpacing.fabClearance),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.fillMaxSize()
    ) {
        item {
            Text(
                text = stringResource(R.string.money_lens_view_subtitle),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        // A real user with nothing saved yet sees one clear first step instead of zero totals.
        if (showFirstRun) {
            item(key = "first_run") {
                com.vaultbrain.core.common.ui.LensEmptyCard(
                    icon = Icons.AutoMirrored.Filled.ReceiptLong,
                    title = stringResource(R.string.money_empty_message),
                    body = stringResource(R.string.money_empty_body),
                    actionLabel = stringResource(R.string.money_empty_action),
                    onAction = onQuickAdd
                )
            }
        }

        if (upcomingTrials.isNotEmpty()) {
            item {
                upcomingTrials.forEach { trialItem ->
                    TrialAlertCard(
                        title = trialItem.title,
                        alertDate = trialItem.secondaryAlertDate!!,
                        onClick = { onItemClick(trialItem) }
                    )
                    Spacer(modifier = Modifier.height(8.dp))
                }
            }
        }

        // Sample Spend Trends & Warranties (Demo Mode only)
        if (isDemoMode) {
            item {
                MonthlySpendingCard(categories = categories, totalLabel = "$1,420.50", changeVsLastMonth = 0.198)
            }

            item {
                WarrantiesSection(warranties = warranties)
            }
        }

        // The same cards from the user's own receipts, bills and warranties
        realSpend?.let { spend ->
            item(key = "real_spend") {
                RealMonthlySpendingCard(spend)
            }
        }
        if (realWarranties.isNotEmpty()) {
            item(key = "real_warranties") {
                val context = androidx.compose.ui.platform.LocalContext.current
                WarrantiesSection(
                    warranties = realWarranties.map { w ->
                        WarrantyCardItem(
                            id = w.itemId,
                            title = w.title,
                            issuer = w.issuer.orEmpty(),
                            category = "",
                            daysRemaining = w.daysRemaining,
                            totalDays = 0,
                            progress = w.elapsed,
                            expirationFormatted = android.text.format.DateUtils.formatDateTime(
                                context, w.expiryMillis,
                                android.text.format.DateUtils.FORMAT_SHOW_DATE or android.text.format.DateUtils.FORMAT_ABBREV_MONTH or android.text.format.DateUtils.FORMAT_SHOW_YEAR
                            ),
                            policyNumber = "",
                            isUrgent = w.isUrgent
                        )
                    },
                    onWarrantyClick = { id -> items.firstOrNull { it.id == id }?.let(onItemClick) }
                )
            }
        }

        // CSV export. The sample "tax eligible" total is Demo Mode only: summing every saved
        // amount would mix currencies and claim tax status Nemory cannot know.
        if (isDemoMode) {
            item {
                TaxDeductibleCard(
                    title = stringResource(R.string.money_tax_title),
                    detail = stringResource(R.string.money_tax_total_label, "$1,085.45"),
                    onExportClick = onExportClick
                )
            }
        } else if (items.isNotEmpty()) {
            item {
                TaxDeductibleCard(
                    title = stringResource(R.string.money_export_title),
                    detail = pluralStringResource(R.plurals.money_export_count, items.size, items.size),
                    onExportClick = onExportClick
                )
            }
        }

        if (isDemoMode && rates.isNotEmpty()) {
            item {
                LiveCurrencyRatesCard(rates = rates)
            }
        }

        if (isDemoMode && cryptoAssets.isNotEmpty()) {
            item {
                LiveAssetRatesCard(assets = cryptoAssets)
            }
        }

        if (isDemoMode) {
            item {
                SubscriptionCancellationCard(
                    onCancelClick = { cancelTarget = it }
                )
            }
        }

        if (!showFirstRun) item {
            MoneyStatCard(
                monthlyBurnRate = formatMoney(monthlyBurnRate, burnRateCurrency),
                subscriptionCount = subscriptions.size,
                receiptCount = receiptCount
            )
        }

        item {
            Text(
                text = stringResource(R.string.money_iban_validator),
                style = MaterialTheme.typography.labelLarge
            )
            Spacer(modifier = Modifier.height(8.dp))
            IbanValidatorCard()
        }

        item {
            Text(
                text = stringResource(R.string.money_quick_add_title),
                style = MaterialTheme.typography.labelLarge
            )

            Spacer(modifier = Modifier.height(8.dp))

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                MoneyQuickAddChip(label = stringResource(R.string.money_quick_add_receipt), onClick = onQuickAdd)
                MoneyQuickAddChip(label = stringResource(R.string.money_quick_add_bill), onClick = onQuickAdd)
                MoneyQuickAddChip(label = stringResource(R.string.money_quick_add_warranty), onClick = onQuickAdd)
            }
        }

        if (!showFirstRun) item {
            Text(
                text = stringResource(R.string.money_items_title),
                style = MaterialTheme.typography.titleMedium
            )
        }

        if (items.isEmpty()) {
            if (!showFirstRun) item {
                Text(
                    text = stringResource(R.string.money_empty_message),
                    modifier = Modifier.fillMaxWidth().padding(32.dp),
                    textAlign = TextAlign.Center
                )
            }
        } else {
            if (recentItems.isNotEmpty()) {
                stickyHeader {
                    Text(
                        text = stringResource(R.string.money_section_recent),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.background)
                            .padding(vertical = 8.dp)
                    )
                }
                items(recentItems, key = { it.id }) { item ->
                    MoneyItemCard(item = item, onClick = { onItemClick(item) })
                }
            }

            if (olderItems.isNotEmpty()) {
                stickyHeader {
                    Text(
                        text = stringResource(R.string.money_section_older),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.background)
                            .padding(vertical = 8.dp)
                    )
                }
                items(olderItems, key = { it.id }) { item ->
                    MoneyItemCard(item = item, onClick = { onItemClick(item) })
                }
            }
        }
    }
    }
}

private val BUCKET_COLORS = mapOf(
    SpendBucket.PURCHASES to 0xFF16A34A,
    SpendBucket.BILLS to 0xFFEA580C,
    SpendBucket.INVOICES to 0xFF2563EB,
    SpendBucket.SUBSCRIPTIONS to 0xFF9333EA,
    SpendBucket.OTHER to 0xFF64748B
)

private fun SpendBucket.labelRes(): Int = when (this) {
    SpendBucket.PURCHASES -> R.string.money_bucket_purchases
    SpendBucket.BILLS -> R.string.money_bucket_bills
    SpendBucket.INVOICES -> R.string.money_bucket_invoices
    SpendBucket.SUBSCRIPTIONS -> R.string.money_bucket_subscriptions
    SpendBucket.OTHER -> R.string.money_bucket_other
}

/** Formats an amount in the item's currency when known, else as a plain number. */
internal fun formatMoney(amount: Double, currencyCode: String?, locale: Locale = Locale.getDefault()): String {
    val currency = currencyCode?.let { runCatching { java.util.Currency.getInstance(it) }.getOrNull() }
    return if (currency != null) {
        java.text.NumberFormat.getCurrencyInstance(locale).apply { this.currency = currency }.format(amount)
    } else {
        java.text.NumberFormat.getNumberInstance(locale).apply {
            minimumFractionDigits = 2
            maximumFractionDigits = 2
        }.format(amount)
    }
}

@Composable
private fun RealMonthlySpendingCard(spend: MonthlySpend) {
    val categories = spend.buckets.map { bucket ->
        ExpenseCategoryItem(
            id = bucket.bucket.name,
            name = stringResource(bucket.bucket.labelRes()),
            totalFormatted = formatMoney(bucket.amount, spend.currencyCode),
            amount = bucket.amount,
            percentage = bucket.share,
            colorHex = BUCKET_COLORS.getValue(bucket.bucket)
        )
    }
    MonthlySpendingCard(
        categories = categories,
        totalLabel = formatMoney(spend.total, spend.currencyCode),
        changeVsLastMonth = spend.changeVsLastMonth,
        footnote = if (spend.otherCurrencyCount > 0) {
            pluralStringResource(R.plurals.money_spend_other_currency, spend.otherCurrencyCount, spend.otherCurrencyCount)
        } else {
            null
        }
    )
}

@Composable
private fun MonthlySpendingCard(
    categories: List<ExpenseCategoryItem>,
    totalLabel: String,
    changeVsLastMonth: Double?,
    footnote: String? = null
) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // The trend badge sits under the total: side by side, a long total in a wide
            // currency squeezed the badge into a one-letter column.
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Column {
                    Text(
                        text = stringResource(R.string.money_spend_trends_title),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = stringResource(R.string.money_spend_current_month, totalLabel),
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Black,
                        color = MaterialTheme.colorScheme.primary
                    )
                }

                changeVsLastMonth?.let { change ->
                    val rising = change >= 0
                    val percent = java.text.NumberFormat.getPercentInstance().apply { maximumFractionDigits = 1 }
                        .format(kotlin.math.abs(change))
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        color = MaterialTheme.colorScheme.surface
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            Icon(
                                imageVector = if (rising) Icons.AutoMirrored.Filled.TrendingUp else Icons.AutoMirrored.Filled.TrendingDown,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(16.dp)
                            )
                            Text(
                                text = stringResource(
                                    if (rising) R.string.money_spend_change_up else R.string.money_spend_change_down,
                                    percent
                                ),
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }

            Text(
                text = stringResource(R.string.money_categories_title),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            // Category Breakdown Items
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                categories.forEach { cat ->
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            // The name wraps; the amount never splits mid-number.
                            Text(
                                text = cat.name,
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.weight(1f, fill = false).padding(end = 8.dp)
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(
                                    text = "${(cat.percentage * 100).toInt()}%",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    softWrap = false
                                )
                                Text(
                                    text = cat.totalFormatted,
                                    style = MaterialTheme.typography.bodySmall,
                                    fontWeight = FontWeight.Bold,
                                    softWrap = false
                                )
                            }
                        }

                        LinearProgressIndicator(
                            progress = { cat.percentage },
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(6.dp)
                                .clip(RoundedCornerShape(3.dp)),
                            color = Color(cat.colorHex),
                            trackColor = MaterialTheme.colorScheme.surface
                        )
                    }
                }
            }

            footnote?.let {
                Text(
                    text = it,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun WarrantiesSection(
    warranties: List<WarrantyCardItem>,
    onWarrantyClick: ((String) -> Unit)? = null
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = stringResource(R.string.money_warranty_title),
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.Bold
        )

        LazyRow(
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            contentPadding = PaddingValues(horizontal = 2.dp)
        ) {
            items(warranties, key = { it.id }) { item ->
                Card(
                    onClick = { onWarrantyClick?.invoke(item.id) },
                    enabled = onWarrantyClick != null,
                    modifier = Modifier.width(220.dp),
                    shape = RoundedCornerShape(16.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
                ) {
                    Column(
                        modifier = Modifier.padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Surface(
                                shape = RoundedCornerShape(6.dp),
                                color = if (item.isUrgent) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.primaryContainer
                            ) {
                                Text(
                                    text = if (item.isUrgent) {
                                        stringResource(R.string.money_warranty_expiring_soon)
                                    } else {
                                        stringResource(R.string.money_warranty_active)
                                    },
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = if (item.isUrgent) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onPrimaryContainer,
                                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                                )
                            }
                            if (item.category.isNotBlank()) {
                                Text(
                                    text = item.category,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }

                        Text(
                            text = item.title,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )

                        if (item.issuer.isNotBlank()) {
                            Text(
                                text = item.issuer,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1
                            )
                        }

                        LinearProgressIndicator(
                            progress = { item.progress },
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(5.dp)
                                .clip(RoundedCornerShape(3.dp)),
                            color = if (item.isUrgent) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                            trackColor = MaterialTheme.colorScheme.surface
                        )

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text(
                                text = stringResource(R.string.money_warranty_days_left, item.daysRemaining),
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                color = if (item.isUrgent) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
                            )
                            Text(
                                text = item.expirationFormatted,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TaxDeductibleCard(title: String, detail: String, onExportClick: () -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Filled.ReceiptLong,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.size(18.dp)
                    )
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onPrimaryContainer
                    )
                }
                Spacer(modifier = Modifier.height(4.dp))
                Text(
                    text = detail,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.ExtraBold,
                    color = MaterialTheme.colorScheme.onPrimaryContainer
                )
            }

            Button(
                onClick = onExportClick,
                shape = RoundedCornerShape(10.dp),
                colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primary)
            ) {
                Icon(
                    imageVector = Icons.Default.FileDownload,
                    contentDescription = null,
                    modifier = Modifier.size(16.dp)
                )
                Spacer(modifier = Modifier.width(6.dp))
                Text(
                    text = stringResource(R.string.money_export_csv),
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TrialAlertCard(title: String, alertDate: Long, onClick: () -> Unit) {
    val daysUntil = ((alertDate - System.currentTimeMillis()) / (1000 * 60 * 60 * 24)).coerceAtLeast(0)
    Card(
        onClick = onClick,
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.errorContainer,
            contentColor = MaterialTheme.colorScheme.onErrorContainer
        ),
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(Icons.Default.Receipt, contentDescription = null, modifier = Modifier.size(24.dp))
            Spacer(modifier = Modifier.size(12.dp))
            Column {
                Text(stringResource(R.string.money_trial_expiring_title), style = MaterialTheme.typography.titleSmall)
                Text(pluralStringResource(R.plurals.money_trial_expiring_message, daysUntil.toInt(), title, daysUntil.toInt()), style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}

@Composable
private fun MoneyStatCard(
    monthlyBurnRate: String,
    subscriptionCount: Int,
    receiptCount: Int
) {
    Card(
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.secondaryContainer
        ),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Text(
                text = stringResource(R.string.money_burn_rate_title),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSecondaryContainer
            )
            Spacer(modifier = Modifier.height(4.dp))
            Text(
                text = stringResource(R.string.money_burn_rate_value, monthlyBurnRate),
                style = MaterialTheme.typography.headlineMedium,
                color = MaterialTheme.colorScheme.onSecondaryContainer
            )
            Spacer(modifier = Modifier.height(8.dp))
            Text(
                text = stringResource(R.string.money_burn_rate_counts, subscriptionCount, receiptCount),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSecondaryContainer.copy(alpha = 0.8f)
            )
        }
    }
}

@Composable
private fun IbanValidatorCard() {
    var iban by remember { mutableStateOf("") }
    val normalizedIban = iban.filterNot(Char::isWhitespace).uppercase()
    val isValid = isValidIban(normalizedIban)

    // Validity is conveyed by icon shape + text + error state, never by color alone.
    OutlinedTextField(
        value = iban,
        onValueChange = { iban = it.uppercase().take(34) },
        label = { Text(stringResource(R.string.money_iban_field_label)) },
        modifier = Modifier.fillMaxWidth(),
        singleLine = true,
        isError = iban.isNotEmpty() && !isValid,
        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
            capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.Characters,
            autoCorrectEnabled = false
        ),
        trailingIcon = {
            if (iban.isNotEmpty()) {
                Icon(
                    imageVector = if (isValid) Icons.Default.CheckCircle else Icons.Default.Error,
                    contentDescription = null,
                    tint = if (isValid) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error
                )
            }
        },
        supportingText = {
            if (iban.isNotEmpty()) {
                if (isValid) Text(stringResource(R.string.money_iban_valid, normalizedIban.take(2)))
                else Text(stringResource(R.string.money_iban_invalid))
            } else {
                Text(stringResource(R.string.money_iban_hint))
            }
        }
    )
}

private val IBAN_REGEX = Regex("^[A-Z]{2}[0-9]{2}[A-Z0-9]+$")
private val NON_AMOUNT_CHARS = Regex("[^0-9.]")
private val AMOUNT_KEYS = listOf("total", "amount", "value", "price", "sum")

/** ISO 13616 format and MOD-97 checksum validation. */
internal fun isValidIban(value: String): Boolean {
    val iban = value.filterNot(Char::isWhitespace).uppercase()
    if (iban.length !in 15..34 || !iban.matches(IBAN_REGEX)) return false
    val rearranged = iban.drop(4) + iban.take(4)
    var remainder = 0
    rearranged.forEach { char ->
        val digits = if (char.isDigit()) char.toString() else (char.code - 'A'.code + 10).toString()
        digits.forEach { digit -> remainder = (remainder * 10 + digit.digitToInt()) % 97 }
    }
    return remainder == 1
}

/**
 * Parses a numeric amount from receipt metadata keys commonly produced by the
 * heuristic extractor (e.g. "total", "amount", "value").
 */
internal fun Map<String, String>.parseAmount(): Double? =
    AMOUNT_KEYS.firstNotNullOfOrNull { key ->
        this[key]?.replace(NON_AMOUNT_CHARS, "")?.toDoubleOrNull()
    }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MoneyQuickAddChip(label: String, onClick: () -> Unit) {
    FilterChip(
        selected = false,
        onClick = onClick,
        label = { Text(label) },
        leadingIcon = {
            Icon(
                imageVector = Icons.Default.Add,
                contentDescription = null,
                modifier = Modifier.height(18.dp)
            )
        }
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MoneyItemCard(item: VaultItem, onClick: () -> Unit) {
    val isRecurring = item.recurringRule != null ||
        item.parsedMetadata["type"].equals("subscription", ignoreCase = true)

    SharedItemCard(
        item = item,
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        extraContent = {
            val amount = item.targetPrice ?: item.parsedMetadata.parseAmount()
            if (amount != null) {
                Text(
                    text = stringResource(R.string.money_item_price, amount),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.padding(top = 4.dp)
                )
            }
            if (isRecurring || !item.customFields["category"].isNullOrBlank() || !item.customFields["tax"].isNullOrBlank() || !item.parsedMetadata["tax"].isNullOrBlank()) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    item.customFields["category"]?.takeIf(String::isNotBlank)?.let {
                        Text(stringResource(R.string.money_item_category, it), style = MaterialTheme.typography.labelMedium)
                    }
                    (item.customFields["tax"] ?: item.parsedMetadata["tax"])?.takeIf(String::isNotBlank)?.let {
                        Text(stringResource(R.string.money_item_tax, it), style = MaterialTheme.typography.labelMedium)
                    }
                    Spacer(modifier = Modifier.weight(1f))
                    if (isRecurring) {
                        Icon(
                            imageVector = Icons.Default.Repeat,
                            contentDescription = stringResource(R.string.money_item_recurring),
                            tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.size(16.dp)
                        )
                    }
                }
            }
        }
    )
}

@Composable
private fun LiveCurrencyRatesCard(rates: List<CurrencyRateItem>) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = stringResource(R.string.money_fx_title),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold
                )
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = Color(0xFF4F46E5).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = stringResource(R.string.money_fx_badge),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Black,
                        color = Color(0xFF4F46E5),
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }

            rates.forEach { rate ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "${rate.code} (${rate.name})",
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        text = stringResource(R.string.money_fx_rate, rate.rateAgainstUsd, rate.code),
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.Bold,
                        color = Color(0xFF4F46E5)
                    )
                }
            }
        }
    }
}

@Composable
private fun LiveAssetRatesCard(assets: List<CryptoAssetRate>) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f))
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(
                        imageVector = Icons.Default.Paid,
                        contentDescription = null,
                        tint = Color(0xFFF59E0B),
                        modifier = Modifier.size(20.dp)
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        text = stringResource(R.string.money_crypto_title),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold
                    )
                }

                Surface(
                    shape = RoundedCornerShape(8.dp),
                    color = Color(0xFFF59E0B).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = stringResource(R.string.money_crypto_badge),
                        color = Color(0xFFD97706),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                    )
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            assets.forEach { asset ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 4.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column {
                        Text(
                            text = "${asset.name} (${asset.symbol})",
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text(
                            text = stringResource(R.string.money_crypto_price_aed, asset.priceAed),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.outline
                        )
                    }

                    Column(horizontalAlignment = Alignment.End) {
                        Text(
                            text = stringResource(R.string.money_crypto_price_usd, asset.priceUsd),
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.Bold,
                            color = Color(0xFFD97706)
                        )
                        Text(
                            text = "${if (asset.change24h >= 0) "+" else ""}${String.format(Locale.US, "%.2f", asset.change24h)}%",
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = if (asset.change24h >= 0) Color(0xFF10B981) else Color(0xFFEF4444)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SubscriptionCancellationCard(onCancelClick: (String) -> Unit) {
    val sampleSubs = listOf(
        Triple("Gym Nation Elite Membership", "$85.00/mo", "GN-9182049"),
        Triple("Adobe Creative Cloud All Apps", "$54.99/mo", "AD-4819024"),
        Triple("Crunchyroll Mega Fan Annual", "$9.99/mo", "CR-1029481")
    )

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = stringResource(R.string.money_cancel_title),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold
                )
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = Color(0xFFDC2626).copy(alpha = 0.15f)
                ) {
                    Text(
                        text = stringResource(R.string.money_cancel_badge),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Black,
                        color = Color(0xFFDC2626),
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }

            Text(
                text = stringResource(R.string.money_cancel_desc),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            sampleSubs.forEach { (name, price, ref) ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surface, RoundedCornerShape(10.dp))
                        .padding(10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column {
                        Text(
                            text = name,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Bold
                        )
                        Text(
                            text = "$price • Ref: $ref",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }

                    Button(
                        onClick = { onCancelClick(name) },
                        shape = RoundedCornerShape(8.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFDC2626)),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                    ) {
                        Text(
                            text = stringResource(R.string.money_cancel_action),
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SubscriptionCancellationDialog(
    targetName: String,
    onDismiss: () -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current

    var emailUnavailable by remember { mutableStateOf(false) }

    val letterText = """
Subject: Formal Notice of Subscription Cancellation - $targetName

Dear Customer Support Team,

Please accept this communication as formal notice to terminate my subscription for $targetName, effective immediately.

Please ensure that no further recurring payments are debited from my payment method on file, and send written confirmation of this termination to my email.

Sincerely,
[Your Name]
Account Reference: [Your Account Reference]
""".trimIndent()

    androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss) {
        Card(
            shape = RoundedCornerShape(20.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(
                modifier = Modifier
                    .verticalScroll(rememberScrollState())
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = stringResource(R.string.money_cancel_dialog_title),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(
                            Icons.Default.Close,
                            contentDescription = stringResource(R.string.money_cancel_dialog_close)
                        )
                    }
                }

                Text(
                    text = letterText,
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surfaceVariant, RoundedCornerShape(10.dp))
                        .padding(12.dp)
                )

                if (emailUnavailable) {
                    Text(
                        text = stringResource(R.string.money_cancel_dialog_no_email_app),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.semantics {
                            liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite
                        }
                    )
                }

                Button(
                    onClick = {
                        emailUnavailable = false
                        val intent = android.content.Intent(android.content.Intent.ACTION_SENDTO).apply {
                            data = android.net.Uri.parse("mailto:")
                            putExtra(android.content.Intent.EXTRA_SUBJECT, "Formal Notice of Subscription Cancellation - $targetName")
                            putExtra(android.content.Intent.EXTRA_TEXT, letterText)
                        }
                        try {
                            context.startActivity(intent)
                        } catch (_: Exception) {
                            emailUnavailable = true
                        }
                    },
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = VaultSpacing.minTouchTarget),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.error,
                        contentColor = MaterialTheme.colorScheme.onError
                    ),
                    shape = RoundedCornerShape(10.dp)
                ) {
                    Icon(Icons.Default.Email, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(modifier = Modifier.width(6.dp))
                    Text(
                        text = stringResource(R.string.money_cancel_dialog_send),
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.Bold
                    )
                }
            }
        }
    }
}
