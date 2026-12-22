package com.vaultbrain.feature.vault

import androidx.annotation.StringRes
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.vaultbrain.core.ai.rag.QueryIntent
import com.vaultbrain.core.ai.rag.QueryIntentParser
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.PersonalCollection
import com.vaultbrain.shared.model.VaultItem
import com.vaultbrain.core.database.repository.VaultRepository
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

data class VaultBrowserUiState(
    val items: List<VaultItem> = emptyList(),
    val searchQuery: String = "",
    val activeFilter: BrowserFilter = BrowserFilter.ALL,
    val activeCollectionId: String? = null,
    val collections: List<PersonalCollection> = emptyList(),
    val sortOrder: BrowserSort = BrowserSort.DATE_DESC,
    val isSelectionMode: Boolean = false,
    val selectedItemIds: Set<String> = emptySet(),
    val filterCounts: Map<BrowserFilter, Int> = emptyMap(),
    /** True until the first database result arrives, so the empty state never flashes. */
    val isLoading: Boolean = false,
    val demoMode: Boolean = false,
    val demoItemIds: Set<String> = emptySet()
)

/**
 * Generic item-state filters. Fixed system lenses are intentionally NOT exposed here:
 * primary user organization comes from personal collections ([VaultBrowserUiState.collections]).
 */
enum class BrowserFilter(@StringRes val labelRes: Int) {
    ALL(R.string.filter_all),
    PINNED(R.string.filter_pinned),
    EXPIRING(R.string.filter_expiring),
    NEEDS_REVIEW(R.string.filter_needs_review),
    ARCHIVED(R.string.filter_archived)
}

enum class BrowserSort(@StringRes val labelRes: Int) {
    DATE_DESC(R.string.sort_newest),
    DATE_ASC(R.string.sort_oldest),
    TITLE_ASC(R.string.sort_alphabetical),
    PRICE_DESC(R.string.sort_price_desc)
}

@OptIn(ExperimentalCoroutinesApi::class, FlowPreview::class)
@HiltViewModel
class VaultBrowserViewModel @Inject constructor(
    private val repository: VaultRepository,
    private val intentParser: QueryIntentParser,
    @dagger.hilt.android.qualifiers.ApplicationContext private val context: android.content.Context
) : ViewModel() {

    private val searchQuery = MutableStateFlow("")
    private val activeFilter = MutableStateFlow(BrowserFilter.ALL)
    private val activeCollectionId = MutableStateFlow<String?>(null)
    private val sortOrder = MutableStateFlow(BrowserSort.DATE_DESC)
    private val selectedItemIds = MutableStateFlow<Set<String>>(emptySet())

    private val demoItems = com.vaultbrain.feature.vault.components.PreviewData.sampleItems
    private val demoItemIds = demoItems.map { it.id }.toSet()
    private val demoModeEnabled = MutableStateFlow(com.vaultbrain.core.common.OnboardingState.isDemoModeEnabled(context))

    private var initialStateApplied = false

    val uiState: StateFlow<VaultBrowserUiState> =
        combine(
            searchQuery.debounce { query -> if (query.isBlank()) 0L else 300L },
            activeCollectionId
        ) { query, collectionId -> query to collectionId }
            .flatMapLatest { (query, collectionId) ->
        val intent = query.takeIf(String::isNotBlank)?.let(intentParser::parse)
        val itemsFlow = when {
            collectionId != null -> repository.observeItemsForCollection(collectionId)
            intent != null || query.isBlank() -> repository.observeActive()
            else -> kotlinx.coroutines.flow.combine(
                repository.observeSearch(query),
                repository.observeItemsInCollectionsNamed(query)
            ) { searchItems, collectionItems ->
                (searchItems + collectionItems).distinctBy { it.id }
            }
        }

        combine(
            combine(itemsFlow, demoModeEnabled, repository.observeArchived()) { items, demo, archived ->
                Triple(items, demo, archived)
            },
            activeFilter,
            sortOrder,
            selectedItemIds,
            repository.observeActiveCollections()
        ) { (allItems, isDemoEnabled, allArchived), filter, sort, selected, collections ->
            val now = System.currentTimeMillis()
            val expiryThreshold = now + 7L * 24 * 60 * 60 * 1000 // 7 days
            val showDemo = isDemoEnabled &&
                !com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value &&
                allItems.isEmpty() &&
                allArchived.isEmpty() &&
                searchQuery.value.isBlank() &&
                activeCollectionId.value == null
            val effectiveItems = if (showDemo) demoItems else allItems

            // Natural-language filters share Brain's validated intent parser. Unknown
            // wording still uses encrypted FTS search above.
            val baseFiltered = applyIntentFilter(effectiveItems, intent, now)

            // Full-text search covers active items only, so match archived ones here.
            val archived = allArchived.filter { it.matchesText(query) }

            fun isExpiringSoon(item: VaultItem): Boolean =
                (item.expiryDate != null && item.expiryDate!! in now..expiryThreshold) ||
                    (item.secondaryAlertDate != null && item.secondaryAlertDate!! in now..expiryThreshold)

            var pinnedCount = 0
            var expiringCount = 0
            var needsReviewCount = 0
            for (item in baseFiltered) {
                if (item.isPinned) pinnedCount++
                if (isExpiringSoon(item)) expiringCount++
                if (item.needsReview) needsReviewCount++
            }
            val counts = mapOf(
                BrowserFilter.ALL to baseFiltered.size,
                BrowserFilter.PINNED to pinnedCount,
                BrowserFilter.EXPIRING to expiringCount,
                BrowserFilter.NEEDS_REVIEW to needsReviewCount,
                BrowserFilter.ARCHIVED to archived.size
            )

            // 1. Filter
            var filtered = when (filter) {
                BrowserFilter.PINNED -> baseFiltered.filter { it.isPinned }
                BrowserFilter.EXPIRING -> baseFiltered.filter(::isExpiringSoon)
                BrowserFilter.NEEDS_REVIEW -> baseFiltered.filter { it.needsReview }
                BrowserFilter.ARCHIVED -> archived
                else -> baseFiltered
            }

            // 2. Sort
            filtered = when (sort) {
                BrowserSort.DATE_DESC -> filtered.sortedByDescending { it.createdAt }
                BrowserSort.DATE_ASC -> filtered.sortedBy { it.createdAt }
                BrowserSort.TITLE_ASC -> filtered.sortedBy { it.title.lowercase() }
                BrowserSort.PRICE_DESC -> filtered.sortedByDescending {
                    it.targetPrice ?: it.parsedMetadata["total"]?.toDoubleOrNull() ?: it.parsedMetadata["amount"]?.toDoubleOrNull() ?: 0.0
                }
            }

            VaultBrowserUiState(
                items = filtered,
                searchQuery = query,
                activeFilter = filter,
                activeCollectionId = collectionId,
                collections = collections,
                sortOrder = sort,
                isSelectionMode = selected.isNotEmpty(),
                selectedItemIds = selected,
                filterCounts = counts,
                demoMode = showDemo,
                demoItemIds = if (showDemo) demoItemIds else emptySet()
            )
        }
    }.combine(searchQuery) { state, currentQuery ->
        // Keep the editor synchronous; debounce only the database search above.
        state.copy(searchQuery = currentQuery)
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5000),
        initialValue = VaultBrowserUiState(isLoading = true)
    )

    fun onQueryChange(newQuery: String) {
        searchQuery.value = newQuery
    }

    /**
     * Applies the filter carried by a deep link or app shortcut (e.g.
     * "search?filter=expiring") exactly once; later user selections win.
     */
    fun setInitialState(filterName: String?, query: String?) {
        if (initialStateApplied) return
        initialStateApplied = true
        searchQuery.value = query.orEmpty()
        activeFilter.value = when (filterName) {
            "expiring" -> BrowserFilter.EXPIRING
            "pinned" -> BrowserFilter.PINNED
            "needs_review" -> BrowserFilter.NEEDS_REVIEW
            "archived" -> BrowserFilter.ARCHIVED
            else -> BrowserFilter.ALL
        }
    }

    fun onFilterSelected(filter: BrowserFilter) {
        activeFilter.value = filter
        activeCollectionId.value = null
        clearSelection()
    }

    fun onCollectionSelected(collectionId: String?) {
        activeCollectionId.value = collectionId
        activeFilter.value = BrowserFilter.ALL
        clearSelection()
    }

    fun onSortSelected(sort: BrowserSort) {
        sortOrder.value = sort
    }

    fun toggleSelection(itemId: String) {
        selectedItemIds.update { current ->
            if (current.contains(itemId)) current - itemId else current + itemId
        }
    }

    fun clearSelection() {
        selectedItemIds.value = emptySet()
    }

    fun selectAll(itemIds: List<String>) {
        selectedItemIds.value = itemIds.toSet()
    }

    fun deleteSelected() {
        viewModelScope.launch {
            val ids = selectedItemIds.value
            if (ids.isEmpty()) return@launch

            val all = uiState.value.items.filter { it.id in ids && it.id !in demoItemIds }
            all.forEach { item -> repository.delete(item) }
            clearSelection()
        }
    }

    fun pinSelected() {
        viewModelScope.launch {
            val ids = selectedItemIds.value.filter { it !in demoItemIds }
            if (ids.isNotEmpty()) repository.setPinnedForIds(ids, true)
            clearSelection()
        }
    }

    /**
     * Archives or restores items. Unlike delete, this is fully reversible: collection
     * memberships, reminders and links stay attached. Returns the ids that were changed.
     */
    fun setArchived(ids: Collection<String>, archived: Boolean): List<String> {
        val real = ids.filter { it !in demoItemIds }
        if (real.isNotEmpty()) {
            viewModelScope.launch { real.forEach { repository.setArchived(it, archived) } }
        }
        return real
    }

    fun dismissDemoMode() {
        com.vaultbrain.core.common.OnboardingState.setDemoModeEnabled(context, false)
        demoModeEnabled.value = false
    }

    private fun applyIntentFilter(items: List<VaultItem>, intent: QueryIntent?, now: Long): List<VaultItem> =
        when (intent) {
            is QueryIntent.SumAmounts -> items.filter { item ->
                item.isMoneyDocument() &&
                    (intent.merchant?.let { merchant -> item.matchesMerchant(merchant) } ?: true) &&
                    (intent.range?.let { item.createdAt in it.from..it.to } ?: true)
            }
            is QueryIntent.FilterByMerchant -> items.filter { item ->
                item.matchesMerchant(intent.merchant) &&
                    (intent.range?.let { item.createdAt in it.from..it.to } ?: true)
            }
            is QueryIntent.FilterByDateRange -> items.filter { it.createdAt in intent.range.from..intent.range.to }
            is QueryIntent.ExpiringSoon -> {
                val until = now + intent.days * MILLIS_PER_DAY
                items.filter { item -> item.expiryDate?.let { it in now..until } == true }
            }
            is QueryIntent.UpcomingTravel -> {
                val until = now + intent.days * MILLIS_PER_DAY
                items.filter { item ->
                    item.effectiveClassification in TRAVEL_CATEGORIES &&
                        (item.secondaryAlertDate ?: item.expiryDate)?.let { it in now..until } == true
                }
            }
            is QueryIntent.TripBriefing -> {
                val until = now + intent.days * MILLIS_PER_DAY
                items.filter { item ->
                    item.effectiveClassification in TRAVEL_CATEGORIES &&
                        (item.secondaryAlertDate ?: item.expiryDate)?.let { it in now..until } == true
                }
            }
            QueryIntent.RecurringSpendIncreases -> items.filter { item ->
                !item.recurringRule.isNullOrBlank() ||
                    item.metadataValue("recurring", "subscription", "billing_period", "frequency")
                        ?.normalizedSearch() in RECURRING_MARKERS
            }
            QueryIntent.MediaBacklog -> items.filter { item ->
                item.effectiveClassification in MEDIA_CATEGORIES &&
                    item.metadataValue("media_status", "status")
                        ?.normalizedSearch() !in COMPLETED_MEDIA_STATUSES
            }
            is QueryIntent.MoneyDocuments -> items.filter { item ->
                item.isMoneyDocument() &&
                    (intent.range?.let { item.createdAt in it.from..it.to } ?: true)
            }
            is QueryIntent.MissingDocuments -> items
            is QueryIntent.DocumentReplacementChains -> items
            null -> items
        }

    private fun VaultItem.isMoneyDocument(): Boolean =
        effectiveClassification in MONEY_CATEGORIES ||
            parsedMetadata["total"]?.toBigDecimalOrNull() != null ||
            parsedMetadata["amount"]?.toBigDecimalOrNull() != null

    private fun VaultItem.matchesMerchant(merchant: String): Boolean {
        val needle = merchant.normalizedSearch()
        return listOfNotNull(
            parsedMetadata["merchant"],
            parsedMetadata["supplier"],
            parsedMetadata["store"],
            title
        ).any { needle in it.normalizedSearch() }
    }

    private fun VaultItem.matchesText(query: String): Boolean {
        val needle = query.normalizedSearch()
        return needle.isEmpty() ||
            listOfNotNull(title, summary, userNotes, rawOcrText).any { needle in it.normalizedSearch() }
    }

    private fun VaultItem.metadataValue(vararg keys: String): String? = keys.firstNotNullOfOrNull { key ->
        customFields[key]?.trim()?.takeIf(String::isNotBlank)
            ?: parsedMetadata[key]?.trim()?.takeIf(String::isNotBlank)
    }

    private fun String.normalizedSearch(): String = lowercase().replace(WHITESPACE_REGEX, " ").trim()

    private companion object {
        const val MILLIS_PER_DAY = 24L * 60 * 60 * 1000
        val WHITESPACE_REGEX = Regex("\\s+")
        val MONEY_CATEGORIES = setOf(Classification.RECEIPT, Classification.INVOICE)
        val TRAVEL_CATEGORIES = setOf(Classification.TICKET, Classification.FLIGHT_BOARDING_PASS, Classification.HOTEL)
        val MEDIA_CATEGORIES = setOf(Classification.MOVIE, Classification.TV_SERIES, Classification.BOOK)
        val COMPLETED_MEDIA_STATUSES = setOf(
            "watched", "read", "finished", "completed", "done",
            "تمت مشاهدته", "تمت قراءته", "مكتمل"
        )
        val RECURRING_MARKERS = setOf(
            "true", "yes", "monthly", "weekly", "yearly", "annual", "subscription",
            "نعم", "شهري", "أسبوعي", "سنوي", "اشتراك"
        )
    }
}
