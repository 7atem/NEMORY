package com.vaultbrain.shared.ui.home

import com.vaultbrain.shared.data.BrainMessage
import com.vaultbrain.shared.data.BriefingSnapshot
import com.vaultbrain.shared.data.CollectionSummary
import com.vaultbrain.shared.data.VaultItemDetail
import com.vaultbrain.shared.data.VaultItemSummary
import com.vaultbrain.shared.data.VaultRepository
import com.vaultbrain.shared.database.getSharedVaultDatabase
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import platform.Foundation.*
import platform.posix.memcpy

/**
 * Vault bridge for the SwiftUI shell: live item list plus add/delete,
 * backed by the shared Room database. All callbacks arrive on the main thread.
 */
object IosVaultBridge {
    private val database by lazy { getSharedVaultDatabase() }
    private val repository by lazy {
        VaultRepository(
            database,
            com.vaultbrain.shared.embeddings.SemanticSearch(com.vaultbrain.shared.embeddings.IosEmbeddingAssets::load),
            currentMediaPath = { mediaStorage.currentPath(it) },
        )
    }
    private val exceptionHandler = CoroutineExceptionHandler { _, throwable ->
        NSLog("Nemory IosVaultBridge coroutine error: %@", throwable.message ?: "unknown")
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate + exceptionHandler)

    private inline fun launchGuardedWrite(
        crossinline onDone: () -> Unit,
        crossinline block: suspend () -> Unit,
    ) {
        scope.launch {
            if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                onDone()
                return@launch
            }
            try {
                block()
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                NSLog("Nemory IosVaultBridge write error: %@", e.message ?: "unknown")
            } finally {
                onDone()
            }
        }
    }

    /**
     * Immediately wipes all cached vault snapshots, cancels per-key observers, and broadcasts
     * empty lists to every active SwiftUI listener when entering Decoy Mode.
     */
    fun clearForDecoyMode() {
        scope.launch {
            latestItems = emptyList()
            latestArchived = emptyList()
            latestCollections = emptyList()
            latestBrainMessages = emptyList()
            searchObservers.values.forEach { it.cancel() }
            searchObservers.clear()
            itemCollectionObservers.values.forEach { it.cancel() }
            itemCollectionObservers.clear()
            collectionItemObservers.values.forEach { it.cancel() }
            collectionItemObservers.clear()
            itemListeners.toList().forEach { it(emptyList()) }
            archivedListeners.toList().forEach { it(emptyList()) }
            collectionListeners.toList().forEach { it(emptyList()) }
            brainListeners.toList().forEach { it(emptyList()) }
            repository.clearSemanticCache()
        }
    }

    /**
     * One-shot batch loader for active item details (optionally filtered by [lensTag]).
     * Eliminates listener leaks and N+1 loadItemDetail loops across Life Hubs, Backup, and App Intents.
     */
    fun loadItemsWithDetails(lensTag: String?, onResult: (List<VaultItemDetail>) -> Unit) {
        scope.launch {
            if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                onResult(emptyList())
                return@launch
            }
            try {
                val list = repository.getActiveItemDetails(lensTag)
                onResult(if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else list)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                NSLog("Nemory IosVaultBridge loadItemsWithDetails error: %@", e.message ?: "unknown")
                onResult(emptyList())
            }
        }
    }

    private var observing = false
    private var latestItems: List<VaultItemSummary>? = null
    private val itemListeners = mutableListOf<(List<VaultItemSummary>) -> Unit>()

    /** Starts pushing item-list updates to [onChange], replaying the latest snapshot immediately. */
    fun startObservingItems(onChange: (List<VaultItemSummary>) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        itemListeners.add(onChange)
        latestItems?.let(onChange)
        if (observing) return
        observing = true
        scope.launch {
            try {
                repository.observeItems().collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    latestItems = safe
                    itemListeners.toList().forEach { it(safe) }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                NSLog("Nemory observeItems error: %@", e.message ?: "unknown")
            } finally {
                observing = false
            }
        }
    }

    fun addSampleItem(onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.addSampleItem()
    }

    fun deleteItem(id: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        // The photo goes with the document; the row alone would leave the image on the phone.
        repository.deleteItem(id)?.let { fileName ->
            withContext(Dispatchers.Default) { mediaStorage.deleteMedia(fileName) }
        }
    }

    // region Search, archive, notes

    private val searchObservers = mutableMapOf<String, Job>()
    private var archivedObserver: Job? = null
    private var latestArchived: List<VaultItemSummary>? = null
    private val archivedListeners = mutableListOf<(List<VaultItemSummary>) -> Unit>()

    /** Starts pushing search results for [query] to [onChange]. Blank query = active list.
     * Only one search observer runs at a time; previous ones are cancelled. */
    fun startObservingSearch(query: String, onChange: (List<VaultItemSummary>) -> Unit) {
        searchObservers.values.forEach { it.cancel() }
        searchObservers.clear()
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        searchObservers[query] = scope.launch {
            try {
                repository.observeSearch(query).collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    onChange(safe)
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                NSLog("Nemory observeSearch error: %@", e.message ?: "unknown")
            }
        }
    }

    fun startObservingArchived(onChange: (List<VaultItemSummary>) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        archivedListeners.add(onChange)
        latestArchived?.let(onChange)
        if (archivedObserver != null) return
        archivedObserver = scope.launch {
            try {
                repository.observeArchivedItems().collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    latestArchived = safe
                    archivedListeners.toList().forEach { it(safe) }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory observeArchivedItems error: %@", e.message ?: "unknown")
            } finally {
                archivedObserver = null
            }
        }
    }

    fun archiveItem(id: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.archiveItem(id)
    }

    fun unarchiveItem(id: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.unarchiveItem(id)
    }

    fun setItemPinned(id: String, pinned: Boolean, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setItemPinned(id, pinned)
    }

    fun updateItemNotes(id: String, notes: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.updateItemNotes(id, notes)
    }

    fun saveUserNotes(id: String, notes: String, onDone: () -> Unit) {
        updateItemNotes(id, notes, onDone)
    }

    /** Sets or clears dates; pass 0 millis to clear a date. */
    fun setItemDates(id: String, expiryMillis: Long, alertMillis: Long, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setItemDates(id, expiryMillis, alertMillis)
    }

    /** Updates title and summary; a blank summary clears it. */
    fun updateItemCore(id: String, title: String, summary: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.updateItemCore(id, title, summary)
    }

    /** Updates extracted intelligence on an existing item. */
    fun updateExtractedIntelligence(
        id: String,
        parsedMetadataJson: String,
        rawOcrText: String?,
        evidenceCoordinatesJson: String?,
        primaryLensId: String?,
        summary: String?,
        title: String?,
        onDone: () -> Unit
    ) = launchGuardedWrite(onDone) {
        repository.updateExtractedIntelligence(
            id = id,
            parsedMetadataJson = parsedMetadataJson,
            rawOcrText = rawOcrText,
            evidenceCoordinatesJson = evidenceCoordinatesJson,
            primaryLensId = primaryLensId,
            summary = summary,
            title = title
        )
    }

    /** Sets a single metadata key-value pair on an item. */
    fun setMetadataField(id: String, key: String, value: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setMetadataField(id, key, value)
    }

    /** Removes a single metadata key from an item. */
    fun removeMetadataField(id: String, key: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.removeMetadataField(id, key)
    }

    /** Attaches capture coordinates to an item. */
    fun setItemLocation(id: String, latitude: Double, longitude: Double, locationName: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setItemLocation(id, latitude, longitude, locationName)
    }

    // endregion

    // region Collections

    private var observingCollections = false
    private var latestCollections: List<CollectionSummary>? = null
    private val collectionListeners = mutableListOf<(List<CollectionSummary>) -> Unit>()

    /** Starts pushing collection-list updates to [onChange], replaying the latest snapshot immediately. */
    fun startObservingCollections(onChange: (List<CollectionSummary>) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        collectionListeners.add(onChange)
        latestCollections?.let(onChange)
        if (observingCollections) return
        observingCollections = true
        scope.launch {
            try {
                repository.observeCollections().collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    latestCollections = safe
                    collectionListeners.toList().forEach { it(safe) }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory observeCollections error: %@", e.message ?: "unknown")
            } finally {
                observingCollections = false
            }
        }
    }

    fun createCollection(name: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.createCollection(name)
    }

    fun renameCollection(id: String, name: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.renameCollection(id, name)
    }

    fun deleteCollection(id: String, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.deleteCollection(id)
    }

    fun setCollectionPinned(id: String, pinned: Boolean, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setCollectionPinned(id, pinned)
    }

    // endregion

    // region Membership

    private val itemCollectionObservers = mutableMapOf<String, Job>()
    private val collectionItemObservers = mutableMapOf<String, Job>()

    /** Starts pushing the collections containing [itemId] to [onChange], replacing any prior observer. */
    fun startObservingCollectionsForItem(itemId: String, onChange: (List<CollectionSummary>) -> Unit) {
        itemCollectionObservers.remove(itemId)?.cancel()
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        itemCollectionObservers[itemId] = scope.launch {
            try {
                repository.observeCollectionsForItem(itemId).collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    onChange(safe)
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory observeCollectionsForItem error: %@", e.message ?: "unknown")
            }
        }
    }

    /** Starts pushing the items inside [collectionId] to [onChange], replacing any prior observer. */
    fun startObservingCollectionItems(collectionId: String, onChange: (List<VaultItemSummary>) -> Unit) {
        collectionItemObservers.remove(collectionId)?.cancel()
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        collectionItemObservers[collectionId] = scope.launch {
            try {
                repository.observeCollectionItems(collectionId).collect { summaries ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else summaries
                    onChange(safe)
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory observeCollectionItems error: %@", e.message ?: "unknown")
            }
        }
    }

    /** Adds or removes [itemId] from [collectionId]. */
    fun setItemInCollection(itemId: String, collectionId: String, member: Boolean, onDone: () -> Unit) = launchGuardedWrite(onDone) {
        repository.setItemInCollection(itemId = itemId, collectionId = collectionId, member = member)
    }

    // endregion

    // region Item detail

    /** Loads detail for one item; [onResult] receives null if it was deleted or in decoy mode. */
    fun loadItemDetail(id: String, onResult: (VaultItemDetail?) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onResult(null)
            return
        }
        scope.launch {
            try {
                val detail = repository.getItemDetail(id)
                onResult(if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) null else detail)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                NSLog("Nemory IosVaultBridge loadItemDetail error: %@", e.message ?: "unknown")
                onResult(null)
            }
        }
    }

    // endregion

    // region Brain + Briefing

    private var observingBrain = false
    private var latestBrainMessages: List<BrainMessage>? = null
    private val brainListeners = mutableListOf<(List<BrainMessage>) -> Unit>()
    private val foundationModelsClient by lazy { com.vaultbrain.shared.intelligence.AppleFoundationModelsClient() }

    /** Starts pushing persisted brain turns to [onChange], replaying the latest snapshot immediately. */
    fun startObservingBrainMessages(onChange: (List<BrainMessage>) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onChange(emptyList())
            return
        }
        brainListeners.add(onChange)
        latestBrainMessages?.let(onChange)
        if (observingBrain) return
        observingBrain = true
        scope.launch {
            try {
                repository.observeBrainMessages().collect { messages ->
                    val safe = if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) emptyList() else messages
                    latestBrainMessages = safe
                    brainListeners.toList().forEach { it(safe) }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory observeBrainMessages error: %@", e.message ?: "unknown")
            } finally {
                observingBrain = false
            }
        }
    }

    /** Asks the local brain: stores the user turn, computes the reply off the main thread.
     * Uses grounded vault retrieval first, enhanced by Apple Foundation Models when available. */
    fun askBrain(query: String, onResult: (String?) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onResult(null)
            return
        }
        scope.launch {
            try {
                if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                    onResult(null)
                    return@launch
                }
                repository.addBrainMessage(role = "user", text = query)
                val (groundedSummary, _) = withContext(Dispatchers.Default) {
                    repository.brainReply(query)
                }

                val finalAnswer = withContext(Dispatchers.Default) {
                    if (foundationModelsClient.isAvailable() && !com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                        val prompt = "You are Nemory Brain, an on-device private assistant. Answer using ONLY these vault facts:\n$groundedSummary\n\nQuestion: $query"
                        val aiResult = foundationModelsClient.generateText(prompt, maxTokens = 256)
                        if (aiResult.isSuccess && !aiResult.getOrNull().isNullOrBlank()) {
                            aiResult.getOrNull()!!
                        } else {
                            groundedSummary
                        }
                    } else {
                        groundedSummary
                    }
                }

                if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                    onResult(null)
                    return@launch
                }
                repository.addBrainMessage(role = "assistant", text = finalAnswer)
                onResult(finalAnswer)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                onResult(null)
            }
        }
    }

    fun clearBrain(onDone: () -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onDone()
            return
        }
        scope.launch {
            try {
                repository.clearBrainMessages()
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Throwable) {
                NSLog("Nemory clearBrainMessages error: %@", e.message ?: "unknown")
            } finally {
                onDone()
            }
        }
    }

    /** One-shot briefing digest for the briefing screen. */
    fun loadBriefing(onResult: (BriefingSnapshot?) -> Unit) {
        if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
            onResult(null)
            return
        }
        scope.launch {
            try {
                val snapshot = withContext(Dispatchers.Default) {
                    repository.loadBriefing()
                }
                onResult(if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) null else snapshot)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                onResult(null)
            }
        }
    }

    // endregion

    private val mediaStorage by lazy { com.vaultbrain.shared.storage.IosMediaVaultStorage() }

    /**
     * Imports an analyzed document with OCR text, rich parsed metadata, lens tags, and evidence coordinates.
     */
    @OptIn(ExperimentalForeignApi::class)
    fun importCapturedDocument(
        tempPath: String,
        sourceName: String,
        title: String,
        summary: String?,
        rawOcrText: String?,
        parsedMetadataJson: String,
        lensTags: List<String>,
        primaryLensId: String?,
        expiryDateMillis: Long,
        evidenceCoordinatesJson: String?,
        onResult: (String?) -> Unit
    ) {
        scope.launch {
            if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                onResult(null)
                return@launch
            }
            try {
                val storedPath = withContext(Dispatchers.Default) {
                    val nsData = NSData.dataWithContentsOfFile(tempPath)
                    val rawPtr = nsData?.bytes
                    val byteLen = nsData?.length ?: 0u
                    if (rawPtr == null || byteLen == 0uL || byteLen > Int.MAX_VALUE.toULong()) return@withContext null
                    val bytes = ByteArray(byteLen.toInt())
                    bytes.usePinned { pinned ->
                        memcpy(pinned.addressOf(0), rawPtr, byteLen)
                    }
                    val now = com.vaultbrain.shared.util.currentTimeMillis()
                    val suffix = NSUUID().UUIDString.take(8)
                    val fileName = "capture-$now-$suffix.jpg"
                    mediaStorage.saveMedia(fileName, bytes)
                } ?: run {
                    onResult(null)
                    return@launch
                }
                val source = com.vaultbrain.shared.model.SourceType.entries
                    .firstOrNull { it.name == sourceName }
                    ?: com.vaultbrain.shared.model.SourceType.CAMERA
                val result = repository.addCapturedItem(
                    title = title,
                    source = source,
                    capturedImageUri = storedPath,
                    summary = summary,
                    rawOcrText = rawOcrText,
                    parsedMetadataJson = parsedMetadataJson,
                    lensTags = lensTags,
                    primaryLensId = primaryLensId,
                    expiryDateMillis = expiryDateMillis.takeIf { it > 0 },
                    evidenceCoordinatesJson = evidenceCoordinatesJson,
                )
                withContext(Dispatchers.Default) {
                    // Already in the vault: drop the copy stored above, which no item refers to.
                    result.unusedImageUri?.let { mediaStorage.deleteMedia(it.substringAfterLast('/')) }
                    NSFileManager.defaultManager.removeItemAtPath(tempPath, error = null)
                }
                onResult(result.itemId)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                onResult(null)
            }
        }
    }

    /**
     * Imports an image the shell wrote to a temp file: moves it into protected
     * vault storage, inserts a vault item referencing it, then removes the temp
     * file. [onResult] receives the new item id, or null on failure.
     */
    @OptIn(ExperimentalForeignApi::class)
    fun importCapturedImage(tempPath: String, sourceName: String, onResult: (String?) -> Unit) {
        scope.launch {
            if (com.vaultbrain.shared.security.DecoySessionState.isDecoy) {
                onResult(null)
                return@launch
            }
            try {
                val now = com.vaultbrain.shared.util.currentTimeMillis()
                val storedPath = withContext(Dispatchers.Default) {
                    val nsData = NSData.dataWithContentsOfFile(tempPath)
                    val rawPtr = nsData?.bytes
                    val byteLen = nsData?.length ?: 0u
                    if (rawPtr == null || byteLen == 0uL || byteLen > Int.MAX_VALUE.toULong()) return@withContext null
                    val bytes = ByteArray(byteLen.toInt())
                    bytes.usePinned { pinned ->
                        memcpy(pinned.addressOf(0), rawPtr, byteLen)
                    }
                    val suffix = NSUUID().UUIDString.take(8)
                    val fileName = "capture-$now-$suffix.jpg"
                    mediaStorage.saveMedia(fileName, bytes)
                } ?: run {
                    onResult(null)
                    return@launch
                }
                val source = com.vaultbrain.shared.model.SourceType.entries
                    .firstOrNull { it.name == sourceName }
                    ?: com.vaultbrain.shared.model.SourceType.MANUAL
                val result = repository.addCapturedItem(
                    title = "Capture ${now % 100_000}",
                    source = source,
                    capturedImageUri = storedPath,
                )
                withContext(Dispatchers.Default) {
                    // Already in the vault: drop the copy stored above, which no item refers to.
                    result.unusedImageUri?.let { mediaStorage.deleteMedia(it.substringAfterLast('/')) }
                    NSFileManager.defaultManager.removeItemAtPath(tempPath, error = null)
                }
                onResult(result.itemId)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                onResult(null)
            }
        }
    }

    // endregion
}
