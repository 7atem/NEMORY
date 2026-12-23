package com.vaultbrain.shared.data

import com.vaultbrain.shared.database.SharedVaultDatabase
import com.vaultbrain.shared.database.dao.PersonalCollectionRow
import com.vaultbrain.shared.database.entity.VaultItemEntity
import com.vaultbrain.shared.embeddings.SemanticSearch
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.util.currentTimeMillis
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Read/write access to the shared vault database.
 *
 * Lives in commonMain so any platform shell (SwiftUI demos today, shared
 * Compose screens tomorrow) drives the same code path.
 */
class VaultRepository(
    private val database: SharedVaultDatabase,
    /** Optional meaning-based ranking added after keyword matches (iOS search and Brain). */
    private val semanticSearch: SemanticSearch? = null,
    /** Turns a saved photo path into its present one; iOS moves the app folder when it updates. */
    private val currentMediaPath: (String) -> String = { it },
) {

    private val items get() = database.vaultItemDao()

    /** Live view of active (non-archived) vault items, newest first. */
    fun observeItems(): Flow<List<VaultItemSummary>> =
        items.observeActive().map { list ->
            list.map { it.toSummary() }
        }

    /** Live view of archived vault items, newest first. */
    fun observeArchivedItems(): Flow<List<VaultItemSummary>> =
        items.observeArchived().map { list ->
            list.map { it.toSummary() }
        }

    /**
     * Live full-text search over title, summary, OCR text and tags.
     * Falls back to the active list when the query has no searchable tokens.
     */
    fun observeSearch(query: String): Flow<List<VaultItemSummary>> {
        val sanitized = sanitizeFtsQuery(query)
        if (sanitized == null) return observeItems()
        val semantic = semanticSearch ?: return items.observeSearchFts(sanitized).map { list ->
            list.filter { !it.isArchived }.map { it.toSummary() }
        }
        // Keyword matches first, then items that match by meaning (for example an English query
        // and an Arabic document). Re-evaluated whenever the vault changes.
        return items.observeActive().map { active ->
            val keyword = items.searchFts(sanitized).filter { !it.isArchived }
            val seen = keyword.mapTo(HashSet()) { it.id }
            val byId = active.associateBy { it.id }
            val related = semantic.rank(query, active.filter { it.id !in seen }.map { it.toSemanticDocument() })
                .mapNotNull { (id, _) -> byId[id] }
            (keyword + related).map { it.toSummary() }
        }
    }

    /** Drops cached search vectors, for example when Decoy Mode starts. */
    suspend fun clearSemanticCache() {
        semanticSearch?.clear()
    }

    private fun VaultItemEntity.toSemanticDocument(): SemanticSearch.Document {
        val details = buildString {
            append(title)
            summary?.takeIf { it.isNotBlank() }?.let { append(". ").append(it) }
            userNotes?.takeIf { it.isNotBlank() }?.let { append(". ").append(it) }
            parseMetadataMap(parsedMetadata).values.filter { it.isNotBlank() }
                .joinTo(this, prefix = ". ", separator = ". ")
            val tagList = parseLensTags(tags)
            if (tagList.isNotEmpty()) tagList.joinTo(this, prefix = ". ", separator = ", ")
        }
        return SemanticSearch.Document(id = id, details = details, ocrText = rawOcrText)
    }

    private fun sanitizeFtsQuery(query: String, useOr: Boolean = false): String? {
        // Explicit Unicode ranges (Kotlin/Native on iOS does not honor \p{L}/\p{N}).
        val nonWord = Regex("[^A-Za-z0-9_\\u00C0-\\u024F\\u0600-\\u06FF\\u0750-\\u077F\\u08A0-\\u08FF]")
        val stopwords = setOf(
            "what", "are", "my", "the", "and", "for", "with", "about", "from", "this", "that",
            "list", "show", "tell", "me", "find", "summarize", "summary", "in", "of", "to", "is",
            "do", "i", "have", "any", "did", "was", "on", "at", "all", "your", "please",
            "ما", "هي", "هو", "في", "من", "على", "عن", "هل", "اعرض", "لخص", "كل"
        )
        val rawTokens = query.trim().split(Regex("\\s+"))
            .map { it.replace(nonWord, "") }
            .filter { it.isNotEmpty() }
        if (rawTokens.isEmpty()) return null
        val filtered = if (useOr) {
            rawTokens.filter { it.length >= 2 && it.lowercase() !in stopwords }.ifEmpty { rawTokens }
        } else {
            rawTokens
        }
        val joiner = if (useOr) " OR " else " AND "
        return filtered.joinToString(joiner) { "\"$it\"*" }
    }

    suspend fun archiveItem(id: String) {
        items.updateArchiveState(id, true, currentTimeMillis())
    }

    suspend fun unarchiveItem(id: String) {
        items.updateArchiveState(id, false, currentTimeMillis())
    }

    suspend fun setItemPinned(id: String, pinned: Boolean) {
        items.updatePinnedState(id, pinned, currentTimeMillis())
    }

    suspend fun updateItemNotes(id: String, notes: String?) {
        items.updateNotes(id, notes?.takeIf { it.isNotBlank() }, currentTimeMillis())
    }

    /** Inserts a realistic sample item with rich metadata, OCR text, and summary. */
    suspend fun addSampleItem(title: String? = null): String {
        val now = currentTimeMillis()
        val id = "ios-item-$now"
        val variant = ((now / 1000) % 3).toInt()

        val item = when (variant) {
            0 -> VaultItemEntity(
                id = id,
                title = title ?: "Blue Bottle Coffee Receipt",
                summary = "Coffee and pastries receipt from Blue Bottle Coffee. Total $16.75 paid via Apple Pay.",
                sourceType = SourceType.MANUAL,
                rawOcrText = "BLUE BOTTLE COFFEE\n115 W 40th St, New York, NY\nOrder #90421\nDate: 2026-10-18 09:42 AM\n1x Hayes Valley Espresso  $4.50\n1x Oat Milk Latte  $6.25\n1x Almond Croissant  $4.25\nSubtotal: $15.00\nTax (8.875%): $1.75\nTOTAL: $16.75\nPAID WITH APPLE PAY (VISA ****4291)\nThank you for visiting!",
                parsedMetadata = """{"Document Type":"Receipt","Merchant / Issuer":"Blue Bottle Coffee","Total Amount":"$16.75","Subtotal":"$15.00","Tax":"$1.75","Date":"2026-10-18","Payment Method":"Apple Pay (Visa ****4291)","Receipt Number":"REC-90421","Phone":"(212) 555-0142"}""",
                primaryLensId = "MONEY",
                lensTags = "[\"MONEY\"]",
            )
            1 -> VaultItemEntity(
                id = id,
                title = title ?: "Emirates Flight Boarding Pass",
                summary = "Emirates Flight EK 203 from Dubai to New York JFK. Seat 14A, Gate B22. Boarding at 07:45 AM.",
                sourceType = SourceType.MANUAL,
                rawOcrText = "EMIRATES AIRLINES\nBOARDING PASS\nPASSENGER: MORGAN / ALEX\nFLIGHT: EK 203\nFROM: DUBAI INTL (DXB)\nTO: NEW YORK (JFK)\nDATE: 05 NOV 2026\nBOARDING TIME: 07:45 AM\nGATE: B22   SEAT: 14A\nCLASS: BUSINESS\nETKT: 1762849102847",
                parsedMetadata = """{"Document Type":"Boarding Pass","Airline":"Emirates","Flight Number":"EK 203","Passenger Name":"Alex Morgan","Seat":"14A","Gate":"B22","Departure":"Dubai (DXB)","Destination":"New York (JFK)","Date":"2026-11-05","Boarding Time":"07:45 AM","Ticket Number":"ETKT-1762849102847"}""",
                primaryLensId = "TRAVEL",
                lensTags = "[\"TRAVEL\"]",
                expiryDate = now + 14 * 24 * 3600 * 1000L,
            )
            else -> VaultItemEntity(
                id = id,
                title = title ?: "Metropolitan Clinic Prescription",
                summary = "Prescription for Amoxicillin 500mg from Dr. Marcus Vance. Take 1 capsule 3 times daily. Valid until Nov 2026.",
                sourceType = SourceType.MANUAL,
                rawOcrText = "METROPOLITAN HEALTH CLINIC\nDr. Marcus Vance, MD - Internal Medicine\n740 Park Avenue, Suite 400\nPhone: (212) 555-0198\n\nPATIENT: Alex Morgan\nDATE: 2026-10-15\nRx #: 839201\n\nRx: Amoxicillin 500mg Oral Capsules\nSig: Take 1 capsule three times daily for 10 days\nRefills: 2\nExp Date: 15-Nov-2026\n\nSignature: Dr. M. Vance, MD",
                parsedMetadata = """{"Document Type":"Prescription","Clinic / Doctor":"Dr. Marcus Vance, MD","Patient Name":"Alex Morgan","Medication":"Amoxicillin 500mg","Dosage":"1 Capsule 3x daily with food","Refills":"2 Remaining","Date":"2026-10-15","Expiry Date":"2026-11-15","Rx Number":"RX-839201","Phone":"(212) 555-0198"}""",
                primaryLensId = "HEALTH",
                lensTags = "[\"HEALTH\"]",
                expiryDate = now + 24 * 24 * 3600 * 1000L,
            )
        }

        items.insert(item)
        return id
    }

    /** Deletes an item and returns the name of its stored photo if no other item uses it. */
    suspend fun deleteItem(id: String): String? {
        val fileName = items.getById(id)?.capturedImageUri?.substringAfterLast('/')
        items.deleteById(id)
        return fileName?.takeIf { it.isNotBlank() && items.countItemsUsingMedia(it) == 0 }
    }

    // region Collections

    /** Live view of active collections with item counts. */
    fun observeCollections(): Flow<List<CollectionSummary>> =
        database.personalCollectionDao().observeActive().map { rows ->
            rows.map { it.toSummary() }
        }

    /** Creates a user collection and returns its id. */
    suspend fun createCollection(name: String): String {
        val now = currentTimeMillis()
        val id = "ios-collection-$now"
        database.personalCollectionDao().insertCollection(
            com.vaultbrain.shared.database.entity.PersonalCollectionEntity(
                id = id,
                name = name,
                createdAt = now,
                updatedAt = now,
            )
        )
        return id
    }

    // region Membership

    /** Live view of the collections that contain [itemId]. */
    fun observeCollectionsForItem(itemId: String): Flow<List<CollectionSummary>> =
        database.personalCollectionDao().observeForItem(itemId).map { rows ->
            rows.map { it.toSummary() }
        }

    /** Live view of the items inside one collection. */
    fun observeCollectionItems(collectionId: String): Flow<List<VaultItemSummary>> =
        database.personalCollectionDao().observeItems(collectionId).map { list ->
            list.map { it.toSummary() }
        }

    /** Adds or removes [itemId] from [collectionId]. */
    suspend fun setItemInCollection(itemId: String, collectionId: String, member: Boolean) {
        val dao = database.personalCollectionDao()
        if (member) {
            dao.insertMembership(
                com.vaultbrain.shared.database.entity.PersonalCollectionMembershipEntity(
                    collectionId = collectionId,
                    itemId = itemId,
                    createdAt = currentTimeMillis(),
                )
            )
        } else {
            dao.removeMembership(collectionId = collectionId, itemId = itemId)
        }
    }

    // endregion

    // endregion

    // region Brain chat (local vault-aware responder)

    fun observeBrainMessages(): Flow<List<BrainMessage>> =
        database.brainMessageDao().observeAll().map { list ->
            list.sortedBy { it.createdAt }.map { entity ->
                BrainMessage(
                    id = entity.id,
                    role = entity.role,
                    text = entity.text,
                    isError = entity.isError,
                    createdAtMillis = entity.createdAt,
                )
            }
        }

    suspend fun addBrainMessage(role: String, text: String, isError: Boolean = false) {
        val now = currentTimeMillis()
        database.brainMessageDao().upsert(
            com.vaultbrain.shared.database.entity.BrainMessageEntity(
                id = "brain-$now-${(0..9999).random()}",
                role = role,
                text = text,
                isError = isError,
                createdAt = now,
            )
        )
    }

    suspend fun clearBrainMessages() {
        database.brainMessageDao().clear()
    }

    /**
     * Local, offline responder: answers about the vault itself using live data.
     * Supports English & Arabic intents, lens filtering, safe JSON metadata parsing,
     * and stopword-stripped OR FTS fallback.
     * Returns the reply text plus the vault item ids it referenced.
     */
    suspend fun brainReply(query: String): Pair<String, List<String>> {
        val active = items.getActive().filter { !it.isStealth }
        val archived = items.getArchived().filter { !it.isStealth }
        val q = query.trim().lowercase()

        fun formatItemLine(item: VaultItemEntity): String {
            val metaClean = parseMetadataMap(item.parsedMetadata)
                .filterKeys { !it.startsWith("ai_") && !it.startsWith("enrichment_") }
                .entries
                .take(3)
                .joinToString(" | ") { "${it.key}: ${it.value}" }
            val extra = when {
                metaClean.isNotBlank() -> "\n  $metaClean"
                !item.summary.isNullOrBlank() -> "\n  ${item.summary}"
                else -> ""
            }
            return "• ${item.title}$extra"
        }

        fun titles(list: List<VaultItemEntity>, limit: Int = 5) =
            list.take(limit).map { formatItemLine(it) }

        fun byLens(lens: String) = active.filter { entity ->
            entity.primaryLensId == lens || parseLensTags(entity.lensTags).contains(lens)
        }

        return when {
            q.isEmpty() ->
                "Ask me about your vault — try \"how many items\", \"expiring soon\", \"recent receipts\", or any keyword." to emptyList()

            q in setOf("hi", "hello", "hey", "salam", "مرحبا", "اهلا", "أهلا", "السلام عليكم") ->
                "Hello! I'm your local Nemory brain — fully offline. Ask me about what's in your vault." to emptyList()

            q.contains("how many") || q.contains("item count") || q.contains("كم عنصر") || q.contains("عدد العناصر") ->
                "You have ${active.size} active item${if (active.size == 1) "" else "s"}" +
                    " and ${archived.size} archived." to emptyList()

            q.contains("collection") || q.contains("folder") || q.contains("مجلد") || q.contains("مجموعات") -> {
                val cols = database.personalCollectionDao().getActiveRows()
                if (cols.isEmpty()) "You haven't created any collections yet." to emptyList()
                else "Your collections:\n" + cols.take(5)
                    .joinToString("\n") { "• ${it.name} (${it.itemCount})" } to emptyList()
            }

            q.contains("expir") || q.contains("deadline") || q.contains("renewal") || q.contains("ينتهي") || q.contains("انتهاء") || q.contains("تجديد") -> {
                val soon = items.getExpiringSoon(currentTimeMillis(), 5)
                if (soon.isEmpty()) "Nothing is expiring soon. Set expiry dates on items and I'll track them." to emptyList()
                else "Expiring soon:\n" + titles(soon).joinToString("\n") to soon.map { it.id }
            }

            q.contains("spend") || q.contains("receipt") || q.contains("invoice") || q.contains("bill") || q.contains("مصاريف") || q.contains("فواتير") || q.contains("إيصالات") -> {
                val money = byLens("MONEY")
                if (money.isEmpty()) "No receipts or financial items saved yet." to emptyList()
                else "Financial records (${money.size}):\n" + titles(money).joinToString("\n") to money.take(5).map { it.id }
            }

            q.contains("flight") || q.contains("trip") || q.contains("travel") || q.contains("boarding") || q.contains("hotel") || q.contains("رحلات") || q.contains("سفر") || q.contains("طيران") -> {
                val travel = byLens("TRAVEL")
                if (travel.isEmpty()) "No travel or flight documents saved yet." to emptyList()
                else "Travel & flight documents (${travel.size}):\n" + titles(travel).joinToString("\n") to travel.take(5).map { it.id }
            }

            q.contains("prescription") || q.contains("medical") || q.contains("health") || q.contains("medication") || q.contains("روشت") || q.contains("دواء") || q.contains("طبي") -> {
                val health = byLens("HEALTH")
                if (health.isEmpty()) "No health or prescription records saved yet." to emptyList()
                else "Health & medical records (${health.size}):\n" + titles(health).joinToString("\n") to health.take(5).map { it.id }
            }

            q.contains("latest") || q.contains("recent items") || q.contains("الأحدث") -> {
                val fresh = active.sortedByDescending { it.createdAt }.take(5)
                if (fresh.isEmpty()) "Your vault is empty — capture something first." to emptyList()
                else "Your latest items:\n" + titles(fresh).joinToString("\n") to fresh.map { it.id }
            }

            q.contains("archive") || q.contains("الأرشيف") ->
                "${archived.size} item${if (archived.size == 1) "" else "s"} archived right now." to emptyList()

            else -> {
                val strictQuery = sanitizeFtsQuery(q, useOr = false)
                var visible = if (strictQuery != null) items.searchFts(strictQuery).filter { !it.isArchived && !it.isStealth } else emptyList()
                if (visible.isEmpty()) {
                    val orQuery = sanitizeFtsQuery(q, useOr = true)
                    if (orQuery != null) {
                        visible = items.searchFts(orQuery).filter { !it.isArchived && !it.isStealth }
                    }
                }
                if (visible.isEmpty() && semanticSearch != null) {
                    val byId = active.associateBy { it.id }
                    visible = semanticSearch.rank(q, active.map { it.toSemanticDocument() }, limit = 5)
                        .mapNotNull { (id, _) -> byId[id] }
                }
                if (visible.isEmpty()) {
                    // Fallback substring match across title, summary, notes, and metadata for quoted/Arabic queries
                    val tokens = q.split(Regex("\\s+")).filter { it.length >= 2 }
                    visible = active.filter { item ->
                        val hay = "${item.title} ${item.summary.orEmpty()} ${item.userNotes.orEmpty()} ${item.parsedMetadata}".lowercase()
                        tokens.any { hay.contains(it) }
                    }
                }
                val top = visible.take(5)
                if (top.isNotEmpty()) {
                    "Here's what I found for \"$query\":\n" + titles(top).joinToString("\n") to top.map { it.id }
                } else {
                    "I searched your vault for \"$query\" and found nothing. " +
                        "Try searching by store name, amount, or keyword from the document." to emptyList()
                }
            }
        }
    }

    private fun parseMetadataMap(json: String): Map<String, String> = runCatching {
        val trimmed = json.trim()
        if (trimmed.isEmpty() || trimmed == "{}") return emptyMap()
        val element = Json.parseToJsonElement(trimmed)
        if (element is JsonObject) {
            element.mapNotNull { (k, v) ->
                val str = (v as? JsonPrimitive)?.content ?: v.toString()
                if (str.isNotBlank()) k to str else null
            }.toMap()
        } else emptyMap()
    }.getOrDefault(emptyMap())

    // endregion

    // region Briefing

    /** One-shot digest for the briefing screen. */
    suspend fun loadBriefing(): BriefingSnapshot {
        val now = currentTimeMillis()
        val dayAgo = now - 24L * 60 * 60 * 1000
        val active = items.getActive()
        val archived = items.getArchived()
        val recent = active.filter { it.createdAt >= dayAgo }.sortedByDescending { it.createdAt }
        val expiring = items.getExpiringSoon(now, 5)
            .filter { !it.isArchived }
        val needsReview = active.count { it.needsReview }
        val collections = database.personalCollectionDao().getActiveRows().map { it.toSummary() }
        return BriefingSnapshot(
            totalActive = active.size,
            totalArchived = archived.size,
            newSinceMillis = dayAgo,
            recentItems = recent.take(5).map { it.toSummary() },
            expiringSoon = expiring.map { it.toSummary() },
            needsReviewCount = needsReview,
            collections = collections,
        )
    }

    // endregion

    /** Loads full detail for one item, or null if it no longer exists or is stealth. */
    suspend fun getItemDetail(id: String): VaultItemDetail? =
        items.getById(id)?.takeIf { !it.isStealth }?.toDetail()

    /**
     * Batch-loads all active (non-archived, non-stealth) item details in a single SQLite query,
     * optionally filtered to a single lens tag (e.g. "MONEY", "TRAVEL", "HEALTH").
     * Eliminates N+1 bridge round-trips across iOS Life Hubs and Backup.
     */
    suspend fun getActiveItemDetails(lensTag: String? = null): List<VaultItemDetail> {
        val active = items.getActive().filter { !it.isStealth }
        val filtered = if (lensTag.isNullOrBlank()) {
            active
        } else {
            active.filter { entity ->
                entity.primaryLensId == lensTag || parseLensTags(entity.lensTags).contains(lensTag)
            }
        }
        return filtered.map { it.toDetail() }
    }

    private fun com.vaultbrain.shared.database.entity.VaultItemEntity.toDetail(): VaultItemDetail =
        VaultItemDetail(
            id = id,
            title = title,
            summary = summary,
            rawOcrText = rawOcrText,
            sourceTypeName = sourceType.name,
            lensTags = parseLensTags(lensTags),
            createdAtMillis = createdAt,
            updatedAtMillis = updatedAt,
            capturedImageUri = capturedImageUri?.let(currentMediaPath),
            userNotes = userNotes,
            isArchived = isArchived,
            isPinned = isPinned,
            expiryDateMillis = expiryDate ?: 0,
            secondaryAlertDateMillis = secondaryAlertDate ?: 0,
            locationName = locationName,
            latitude = captureLatitude ?: Double.NaN,
            longitude = captureLongitude ?: Double.NaN,
            parsedMetadataJson = parsedMetadata,
            primaryLensId = primaryLensId ?: parseLensTags(lensTags).firstOrNull(),
            aiClassificationName = aiClassification?.name,
            evidenceCoordinatesJson = customFields,
        )

    /** Sets or clears expiry/alert dates. A 0 millis means "clear". */
    suspend fun setItemDates(id: String, expiryMillis: Long, alertMillis: Long) {
        items.updateDates(
            id = id,
            expiryDate = expiryMillis.takeIf { it > 0 },
            secondaryAlertDate = alertMillis.takeIf { it > 0 },
            now = currentTimeMillis(),
        )
    }

    /** Updates title and summary. A blank summary clears it. */
    suspend fun updateItemCore(id: String, title: String, summary: String) {
        items.updateCoreFields(
            id = id,
            title = title.trim().ifEmpty { "Untitled" },
            summary = summary.trim().takeIf { it.isNotEmpty() },
            now = currentTimeMillis(),
        )
    }

    /** Attaches capture coordinates and a human-readable place name to an item. */
    suspend fun setItemLocation(id: String, latitude: Double, longitude: Double, locationName: String) {
        items.updateLocation(
            id = id,
            latitude = latitude,
            longitude = longitude,
            locationName = locationName.takeIf { it.isNotBlank() },
            now = currentTimeMillis(),
        )
    }

    suspend fun renameCollection(id: String, name: String) {
        database.personalCollectionDao().rename(id, name, currentTimeMillis())
    }

    suspend fun deleteCollection(id: String) {
        database.personalCollectionDao().deletePermanently(id)
    }

    suspend fun setCollectionPinned(id: String, pinned: Boolean) {
        database.personalCollectionDao().setPinned(id, pinned, currentTimeMillis())
    }

    /** Inserts a vault item that references an already-stored image file with optional OCR and metadata. */
    suspend fun addCapturedItem(
        title: String,
        source: SourceType,
        capturedImageUri: String,
        summary: String? = null,
        rawOcrText: String? = null,
        parsedMetadataJson: String = "{}",
        lensTags: List<String> = listOf("MONEY"),
        primaryLensId: String? = null,
        expiryDateMillis: Long? = null,
        alertDateMillis: Long? = null,
        evidenceCoordinatesJson: String? = null,
    ): CapturedItemResult {
        val cleanTitle = title.trim().ifEmpty { "Scanned Document" }
        val cleanSummary = summary?.trim()?.takeIf { it.isNotEmpty() } ?: "Document stored in Nemory Vault"
        val cleanOcr = rawOcrText?.trim()?.takeIf { it.isNotEmpty() }
        val normalizedNewOcr = cleanOcr?.let(::normalizeForDedup)

        // Prevent duplicate imports (e.g., same receipt imported via Camera Roll and Files or repeated restore).
        val active = items.getActive()
        val duplicate = active.firstOrNull { existing ->
            val existingOcr = existing.rawOcrText?.let(::normalizeForDedup)
            if (normalizedNewOcr != null && normalizedNewOcr.length >= 40 && existingOcr != null) {
                existingOcr == normalizedNewOcr
            } else {
                existing.title.equals(cleanTitle, ignoreCase = true) &&
                    existing.summary.equals(cleanSummary, ignoreCase = true) &&
                    existing.sourceType == source
            }
        }
        if (duplicate != null) {
            val usedImageUris = items.observeAll().first().map { it.capturedImageUri }
            return CapturedItemResult(duplicate.id, unusedCaptureImage(capturedImageUri, usedImageUris))
        }

        val now = currentTimeMillis()
        val id = "ios-item-$now-${active.size}"
        val effectiveLens = primaryLensId ?: lensTags.firstOrNull() ?: "MONEY"
        val tags = if (lensTags.isEmpty()) listOf(effectiveLens) else lensTags
        items.insert(
            VaultItemEntity(
                id = id,
                title = cleanTitle,
                summary = cleanSummary,
                rawOcrText = cleanOcr,
                sourceType = source,
                capturedImageUri = capturedImageUri,
                parsedMetadata = parsedMetadataJson.trim().ifEmpty { "{}" },
                lensTags = serializeLensTags(tags),
                primaryLensId = effectiveLens,
                expiryDate = expiryDateMillis?.takeIf { it > 0 },
                secondaryAlertDate = alertDateMillis?.takeIf { it > 0 },
                customFields = evidenceCoordinatesJson,
            )
        )
        return CapturedItemResult(id)
    }

    private fun normalizeForDedup(text: String): String =
        text.trim().lowercase().replace(Regex("\\s+"), " ")

    /** Updates extracted intelligence on an item (OCR text, parsed metadata JSON, evidence coordinates). */
    suspend fun updateExtractedIntelligence(
        id: String,
        parsedMetadataJson: String,
        rawOcrText: String?,
        evidenceCoordinatesJson: String?,
        primaryLensId: String?,
        summary: String? = null,
        title: String? = null,
    ) {
        val existing = items.getById(id) ?: return
        val effectiveLens = primaryLensId?.takeIf { it.isNotBlank() } ?: existing.primaryLensId
        val updatedLensTags = if (!primaryLensId.isNullOrBlank()) {
            serializeLensTags(listOf(primaryLensId))
        } else {
            existing.lensTags
        }
        val updated = existing.copy(
            parsedMetadata = parsedMetadataJson.trim().ifEmpty { "{}" },
            rawOcrText = rawOcrText ?: existing.rawOcrText,
            customFields = evidenceCoordinatesJson ?: existing.customFields,
            primaryLensId = effectiveLens,
            lensTags = updatedLensTags,
            summary = summary ?: existing.summary,
            title = title ?: existing.title,
            updatedAt = currentTimeMillis(),
        )
        items.update(updated)
    }

    /** Adds or updates a single key-value field in an item's parsed metadata. */
    suspend fun setMetadataField(id: String, key: String, value: String) {
        val existing = items.getById(id) ?: return
        val currentJson = existing.parsedMetadata.trim().ifEmpty { "{}" }
        val updatedJson = runCatching {
            val element = Json.parseToJsonElement(currentJson)
            if (element is JsonObject) {
                val map = element.toMutableMap()
                map[key] = JsonPrimitive(value)
                JsonObject(map).toString()
            } else {
                JsonObject(mapOf(key to JsonPrimitive(value))).toString()
            }
        }.getOrElse {
            JsonObject(mapOf(key to JsonPrimitive(value))).toString()
        }
        items.update(existing.copy(parsedMetadata = updatedJson, updatedAt = currentTimeMillis()))
    }

    /** Removes a single key-value field from an item's parsed metadata. */
    suspend fun removeMetadataField(id: String, key: String) {
        val existing = items.getById(id) ?: return
        val currentJson = existing.parsedMetadata.trim().ifEmpty { "{}" }
        val updatedJson = try {
            val element = Json.parseToJsonElement(currentJson)
            if (element is JsonObject) {
                val map = element.toMutableMap()
                map.remove(key)
                JsonObject(map).toString()
            } else {
                "{}"
            }
        } catch (e: Exception) {
            "{}"
        }
        items.update(existing.copy(parsedMetadata = updatedJson, updatedAt = currentTimeMillis()))
    }

    // endregion

    private fun VaultItemEntity.toSummary(): VaultItemSummary {
        return VaultItemSummary(
            id = id,
            title = title,
            summary = summary,
            createdAtMillis = createdAt,
            lensTags = parseLensTags(lensTags),
            isPinned = isPinned,
            capturedImageUri = capturedImageUri?.let(currentMediaPath),
        )
    }

    private fun PersonalCollectionRow.toSummary(): CollectionSummary {
        return CollectionSummary(
            id = id,
            name = name,
            itemCount = itemCount,
            createdAtMillis = createdAt,
            isPinned = isPinned,
        )
    }

    private fun serializeLensTags(tags: List<String>): String =
        JsonArray(tags.map { JsonPrimitive(it) }).toString()

    private fun parseLensTags(json: String): List<String> = runCatching {
        val element = Json.parseToJsonElement(json)
        if (element is JsonArray) {
            element.mapNotNull { (it as? JsonPrimitive)?.content }
        } else {
            emptyList()
        }
    }.getOrDefault(emptyList())
}
