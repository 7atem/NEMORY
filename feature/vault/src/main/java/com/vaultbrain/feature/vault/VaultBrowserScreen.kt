package com.vaultbrain.feature.vault

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import com.vaultbrain.core.common.ui.getMaxContentWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.ViewAgenda
import androidx.compose.material.icons.automirrored.filled.ViewList
import androidx.compose.material.icons.filled.SelectAll
import androidx.compose.material.icons.filled.Unarchive
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxState
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.stringResource
import androidx.hilt.navigation.compose.hiltViewModel
import com.vaultbrain.shared.model.VaultItem
import com.vaultbrain.feature.vault.components.EmptyState
import com.vaultbrain.feature.vault.components.VaultItemCard
import kotlinx.coroutines.launch

@Composable
fun VaultBrowserScreen(
    onBack: () -> Unit,
    onItemClick: (String) -> Unit,
    initialFilter: String? = null,
    initialQuery: String? = null,
    windowWidthSizeClass: WindowWidthSizeClass = WindowWidthSizeClass.Compact,
    onCaptureClick: (() -> Unit)? = null,
    viewModel: VaultBrowserViewModel = hiltViewModel()
) {
    LaunchedEffect(initialFilter, initialQuery) {
        viewModel.setInitialState(initialFilter, initialQuery)
    }
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val snackbarHostState = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val resources = androidx.compose.ui.platform.LocalResources.current
    val undoLabel = stringResource(R.string.home_undo)

    VaultBrowserContent(
        state = state,
        windowWidthSizeClass = windowWidthSizeClass,
        onQueryChange = viewModel::onQueryChange,
        onFilterSelected = viewModel::onFilterSelected,
        onCollectionSelected = viewModel::onCollectionSelected,
        onSortSelected = viewModel::onSortSelected,
        onToggleSelection = viewModel::toggleSelection,
        onClearSelection = viewModel::clearSelection,
        onSelectAll = { viewModel.selectAll(state.items.map { it.id }) },
        onDeleteSelected = viewModel::deleteSelected,
        onPinSelected = viewModel::pinSelected,
        onSetArchived = { ids, archived ->
            val changed = viewModel.setArchived(ids, archived)
            viewModel.clearSelection()
            if (changed.isNotEmpty()) {
                scope.launch {
                    // A newer action replaces the older message instead of queueing behind it.
                    snackbarHostState.currentSnackbarData?.dismiss()
                    val result = snackbarHostState.showSnackbar(
                        message = resources.getQuantityString(
                            if (archived) R.plurals.browser_items_archived else R.plurals.browser_items_restored,
                            changed.size,
                            changed.size
                        ),
                        actionLabel = undoLabel,
                        duration = SnackbarDuration.Long
                    )
                    if (result == SnackbarResult.ActionPerformed) viewModel.setArchived(changed, !archived)
                }
            }
        },
        onItemClick = onItemClick,
        onBack = onBack,
        onCaptureClick = onCaptureClick,
        onDismissDemoMode = viewModel::dismissDemoMode,
        snackbarHostState = snackbarHostState
    )
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun VaultBrowserContent(
    state: VaultBrowserUiState,
    windowWidthSizeClass: WindowWidthSizeClass = WindowWidthSizeClass.Compact,
    onQueryChange: (String) -> Unit,
    onFilterSelected: (BrowserFilter) -> Unit,
    onCollectionSelected: (String?) -> Unit,
    onSortSelected: (BrowserSort) -> Unit,
    onToggleSelection: (String) -> Unit,
    onClearSelection: () -> Unit,
    onSelectAll: () -> Unit,
    onDeleteSelected: () -> Unit,
    onPinSelected: () -> Unit,
    onSetArchived: (ids: Collection<String>, archived: Boolean) -> Unit,
    onItemClick: (String) -> Unit,
    onBack: () -> Unit,
    onCaptureClick: (() -> Unit)? = null,
    onDismissDemoMode: () -> Unit = {},
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() }
) {
    val isArchiveView = state.activeFilter == BrowserFilter.ARCHIVED
    var showSortMenu by remember { mutableStateOf(false) }
    var showDeleteConfirmation by remember { mutableStateOf(false) }
    var isTimelineView by rememberSaveable { mutableStateOf(false) }
    val haptic = androidx.compose.ui.platform.LocalHapticFeedback.current

    androidx.activity.compose.BackHandler(enabled = state.isSelectionMode, onBack = onClearSelection)
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    val reducedMotion = com.vaultbrain.core.common.ui.LocalReducedMotion.current

    val groupedItems = remember(state.items, androidx.compose.ui.platform.LocalConfiguration.current.locales.toLanguageTags()) {
        state.items.groupBy { item ->
            val date = java.time.Instant.ofEpochMilli(item.createdAt)
                .atZone(java.time.ZoneId.systemDefault())
                .toLocalDate()
            date.format(java.time.format.DateTimeFormatter.ofPattern("LLLL yyyy", java.util.Locale.getDefault()))
        }
    }

    Scaffold(
        topBar = {
            if (state.isSelectionMode) {
                TopAppBar(
                    title = { Text(stringResource(R.string.browser_selected_count, state.selectedItemIds.size)) },
                    navigationIcon = {
                        IconButton(onClick = onClearSelection) {
                            Icon(Icons.Default.Close, contentDescription = stringResource(R.string.browser_clear_selection))
                        }
                    },
                    actions = {
                        IconButton(onClick = onSelectAll) {
                            Icon(Icons.Default.SelectAll, contentDescription = stringResource(R.string.browser_select_all))
                        }
                        IconButton(onClick = onPinSelected) {
                            Icon(Icons.Default.PushPin, contentDescription = stringResource(R.string.browser_pin_selection))
                        }
                        IconButton(onClick = { onSetArchived(state.selectedItemIds, !isArchiveView) }) {
                            Icon(
                                if (isArchiveView) Icons.Default.Unarchive else Icons.Default.Archive,
                                contentDescription = stringResource(
                                    if (isArchiveView) R.string.browser_restore_selection
                                    else R.string.browser_archive_selection
                                )
                            )
                        }
                        IconButton(onClick = { showDeleteConfirmation = true }) {
                            Icon(
                                Icons.Default.Delete,
                                contentDescription = stringResource(R.string.browser_delete),
                                tint = MaterialTheme.colorScheme.error
                            )
                        }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(
                        containerColor = MaterialTheme.colorScheme.secondaryContainer,
                        titleContentColor = MaterialTheme.colorScheme.onSecondaryContainer
                    )
                )
            } else {
                // Vault is a top-level destination (bottom bar / rail), so it has no Up arrow;
                // system back still returns to the previous destination.
                TopAppBar(
                    title = { Text(stringResource(R.string.browser_title)) }
                )
            }
        },
        snackbarHost = {
            // The add button floats over this corner and used to cover the Undo action.
            SnackbarHost(
                snackbarHostState,
                modifier = Modifier.padding(bottom = com.vaultbrain.core.common.ui.VaultSpacing.fabClearance)
            )
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .wrapContentWidth(Alignment.CenterHorizontally)
                .widthIn(max = getMaxContentWidth(windowWidthSizeClass))
        ) {
            if (state.demoMode) {
                DemoModeBrowserBanner(
                    onDismiss = onDismissDemoMode,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
            }

            // Search Bar
            OutlinedTextField(
                value = state.searchQuery,
                onValueChange = onQueryChange,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                placeholder = { Text(stringResource(R.string.browser_search)) },
                leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                trailingIcon = {
                    if (state.searchQuery.isNotEmpty()) {
                        IconButton(onClick = { onQueryChange("") }) {
                            Icon(Icons.Default.Close, contentDescription = stringResource(R.string.browser_clear_search))
                        }
                    }
                },
                shape = MaterialTheme.shapes.extraLarge,
                singleLine = true,
                keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                    imeAction = androidx.compose.ui.text.input.ImeAction.Search
                ),
                keyboardActions = androidx.compose.foundation.text.KeyboardActions(
                    onSearch = { focusManager.clearFocus() }
                )
            )

            // Filter Chips: generic item-state filters, then the user's personal collections.
            LazyRow(
                contentPadding = PaddingValues(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                items(BrowserFilter.entries) { filter ->
                    val count = state.filterCounts[filter] ?: 0
                    if (count > 0 || (state.activeFilter == filter && state.activeCollectionId == null)) {
                        val selected = state.activeFilter == filter && state.activeCollectionId == null
                        FilterChip(
                            selected = selected,
                            onClick = { onFilterSelected(filter) },
                            label = {
                                // No "(0)" for a full vault that has not loaded yet.
                                val name = stringResource(filter.labelRes)
                                Text(if (state.isLoading) name else "$name ($count)")
                            },
                            leadingIcon = if (selected) {
                                { Icon(Icons.Default.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                            } else null
                        )
                    }
                }
                items(state.collections, key = { it.id }) { collection ->
                    val selected = state.activeCollectionId == collection.id
                    FilterChip(
                        selected = selected,
                        leadingIcon = if (selected) {
                            { Icon(Icons.Default.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                        } else null,
                        onClick = {
                            onCollectionSelected(
                                if (state.activeCollectionId == collection.id) null else collection.id
                            )
                        },
                        label = { Text("${collection.name} (${collection.itemCount})") }
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    if (state.isLoading) "" else androidx.compose.ui.res.pluralStringResource(
                        R.plurals.browser_item_count,
                        state.items.size,
                        state.items.size
                    ),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { isTimelineView = !isTimelineView }) {
                        Icon(
                            if (isTimelineView) Icons.AutoMirrored.Filled.ViewList else Icons.Default.ViewAgenda,
                            contentDescription = stringResource(R.string.browser_toggle_view)
                        )
                    }
                    Box {
                        AssistChip(
                            onClick = { showSortMenu = true },
                            label = { Text(stringResource(R.string.browser_sort, stringResource(state.sortOrder.labelRes))) },
                            leadingIcon = {
                                Icon(
                                    Icons.AutoMirrored.Filled.Sort,
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        )
                        DropdownMenu(
                        expanded = showSortMenu,
                        onDismissRequest = { showSortMenu = false }
                    ) {
                        BrowserSort.entries.forEach { sort ->
                            DropdownMenuItem(
                                text = { Text(stringResource(sort.labelRes)) },
                                onClick = {
                                    onSortSelected(sort)
                                    showSortMenu = false
                                }
                            )
                        }
                    }
                }
                }
            }

            // Item List
            if (state.isLoading) {
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    androidx.compose.material3.CircularProgressIndicator()
                }
            } else if (state.items.isEmpty()) {
                val hasActiveNarrowing = state.searchQuery.isNotBlank() ||
                    state.activeFilter != BrowserFilter.ALL || state.activeCollectionId != null
                EmptyState(
                    text = if (hasActiveNarrowing) {
                        stringResource(R.string.browser_no_results)
                    } else {
                        stringResource(R.string.browser_empty)
                    },
                    illustration = if (state.searchQuery.isNotBlank()) {
                        com.vaultbrain.core.common.R.drawable.il_empty_search
                    } else {
                        com.vaultbrain.core.common.R.drawable.il_empty_vault
                    },
                    modifier = Modifier.weight(1f).fillMaxWidth().padding(16.dp),
                    actionLabel = when {
                        hasActiveNarrowing -> stringResource(R.string.browser_clear_filters)
                        onCaptureClick != null -> stringResource(R.string.home_scan_first_document)
                        else -> null
                    },
                    onAction = {
                        if (hasActiveNarrowing) {
                            onQueryChange("")
                            onCollectionSelected(null)
                            onFilterSelected(BrowserFilter.ALL)
                        } else {
                            onCaptureClick?.invoke()
                        }
                    }
                )
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = com.vaultbrain.core.common.ui.VaultSpacing.fabClearance
                    ),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    if (isTimelineView) {
                        groupedItems.forEach { (monthYear, itemsForMonth) ->
                            item(key = monthYear) {
                                Text(
                                    text = monthYear,
                                    style = MaterialTheme.typography.titleMedium,
                                    color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier
                                        .padding(top = 16.dp, bottom = 4.dp)
                                        .semantics { heading() }
                                )
                            }
                            items(itemsForMonth, key = { it.id }) { item ->
                                val isSelected = state.selectedItemIds.contains(item.id)

                                SwipeableSelectableVaultItem(
                                    item = item,
                                    isSelected = isSelected,
                                    isSelectionMode = state.isSelectionMode,
                                    onClick = {
                                        if (state.isSelectionMode) {
                                            onToggleSelection(item.id)
                                        } else {
                                            onItemClick(item.id)
                                        }
                                    },
                                    onLongClick = {
                                        haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                        onToggleSelection(item.id)
                                    },
                                    onArchiveToggle = {
                                        haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                        onSetArchived(listOf(item.id), !isArchiveView)
                                    },
                                    isArchived = isArchiveView,
                                    modifier = if (reducedMotion) Modifier else Modifier.animateItem()
                                )
                            }
                        }
                    } else {
                        items(state.items, key = { it.id }) { item ->
                            val isSelected = state.selectedItemIds.contains(item.id)

                            SwipeableSelectableVaultItem(
                                item = item,
                                isSelected = isSelected,
                                isSelectionMode = state.isSelectionMode,
                                onClick = {
                                    if (state.isSelectionMode) {
                                        onToggleSelection(item.id)
                                    } else {
                                        onItemClick(item.id)
                                    }
                                },
                                onLongClick = {
                                    haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                    onToggleSelection(item.id)
                                },
                                onArchiveToggle = {
                                    haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                    onSetArchived(listOf(item.id), !isArchiveView)
                                },
                                isArchived = isArchiveView,
                                modifier = if (reducedMotion) Modifier else Modifier.animateItem()
                            )
                        }
                    }
                }
            }
        }
    }

    if (showDeleteConfirmation) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirmation = false },
            title = { Text(stringResource(R.string.browser_delete_title)) },
            text = {
                Text(
                    androidx.compose.ui.res.pluralStringResource(
                        R.plurals.browser_delete_body,
                        state.selectedItemIds.size,
                        state.selectedItemIds.size
                    )
                )
            },
            icon = { Icon(Icons.Default.Delete, contentDescription = null) },
            confirmButton = {
                Button(
                    onClick = {
                        haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                        showDeleteConfirmation = false
                        onDeleteSelected()
                    },
                    colors = androidx.compose.material3.ButtonDefaults.buttonColors(
                        containerColor = MaterialTheme.colorScheme.error,
                        contentColor = MaterialTheme.colorScheme.onError
                    )
                ) { Text(stringResource(R.string.browser_delete)) }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirmation = false }) {
                    Text(stringResource(R.string.home_cancel))
                }
            }
        )
    }
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun SwipeableSelectableVaultItem(
    item: VaultItem,
    isSelected: Boolean,
    isSelectionMode: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    onArchiveToggle: () -> Unit,
    isArchived: Boolean,
    modifier: Modifier = Modifier
) {
    val dismissState = rememberSwipeToDismissBoxState()
    val swipeScope = rememberCoroutineScope()

    SwipeToDismissBox(
        state = dismissState,
        onDismiss = { direction ->
            if (direction == SwipeToDismissBoxValue.EndToStart) onArchiveToggle()
            // Never stay in the dismissed position, or an item brought back by Undo would
            // reappear swiped away.
            swipeScope.launch { dismissState.reset() }
        },
        enableDismissFromStartToEnd = false,
        enableDismissFromEndToStart = !isSelectionMode,
        backgroundContent = {
            val color = when (dismissState.targetValue) {
                SwipeToDismissBoxValue.EndToStart -> MaterialTheme.colorScheme.secondaryContainer
                else -> Color.Transparent
            }
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .clip(MaterialTheme.shapes.medium)
                    .background(color)
                    .padding(end = 16.dp),
                contentAlignment = Alignment.CenterEnd
            ) {
                if (dismissState.targetValue == SwipeToDismissBoxValue.EndToStart) {
                    Icon(
                        imageVector = if (isArchived) Icons.Default.Unarchive else Icons.Default.Archive,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSecondaryContainer
                    )
                }
            }
        }
    ) {
        val archiveLabel = stringResource(if (isArchived) R.string.detail_unarchive else R.string.detail_archive)
        val selectLabel = stringResource(
            if (isSelected) R.string.card_action_deselect else R.string.card_action_select
        )
        val actions = remember(isSelectionMode, isSelected, archiveLabel, selectLabel, onArchiveToggle, onLongClick) {
            buildList {
                add(androidx.compose.ui.semantics.CustomAccessibilityAction(selectLabel) { onLongClick(); true })
                if (!isSelectionMode) {
                    add(androidx.compose.ui.semantics.CustomAccessibilityAction(archiveLabel) { onArchiveToggle(); true })
                }
            }
        }
        Box(
            modifier = modifier
                .fillMaxWidth()
                .clip(MaterialTheme.shapes.medium)
                .semantics { selected = isSelected }
        ) {
            VaultItemCard(
                item = item,
                onClick = onClick,
                onLongClick = onLongClick,
                accessibilityActions = actions
            )

            if (isSelectionMode) {
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .background(
                            if (isSelected) MaterialTheme.colorScheme.primary.copy(alpha = 0.2f)
                            else Color.Transparent
                        )
                        .padding(8.dp),
                    contentAlignment = Alignment.TopEnd
                ) {
                    // Show an empty ring on unselected cards so it is obvious they are selectable.
                    Icon(
                        imageVector = if (isSelected) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                        contentDescription = null,
                        tint = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(24.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun DemoModeBrowserBanner(onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    Card(
        modifier = modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer)
    ) {
        Row(
            modifier = Modifier.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Icon(
                imageVector = Icons.Default.AutoAwesome,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onTertiaryContainer,
                modifier = Modifier.size(20.dp)
            )
            Text(
                text = stringResource(R.string.browser_demo_mode_body),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onTertiaryContainer,
                modifier = Modifier.weight(1f)
            )
            IconButton(onClick = onDismiss) {
                Icon(
                    Icons.Default.Close,
                    contentDescription = stringResource(R.string.browser_demo_mode_dismiss),
                    tint = MaterialTheme.colorScheme.onTertiaryContainer,
                    modifier = Modifier.size(18.dp)
                )
            }
        }
    }
}
