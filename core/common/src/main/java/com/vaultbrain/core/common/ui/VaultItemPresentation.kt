package com.vaultbrain.core.common.ui

import com.vaultbrain.shared.model.VaultItem

enum class VaultCardDateKind { SAVED, EXPIRES, DUE, EVENT }

data class VaultCardPresentation(
    val keyFact: String?,
    val summary: String?,
    val dateMillis: Long,
    val dateKind: VaultCardDateKind,
    /** Item-specific category, or null when the item has none (the card then omits it). */
    val category: String?,
    val lensId: String?,
    val isUrgent: Boolean
)

/** Deterministic, category-aware content for compact vault cards. */
object VaultItemPresenter {
    private const val URGENCY_DAYS = 30L
    private const val MILLIS_PER_DAY = 24L * 60 * 60 * 1000
    private val URGENT_DATE_KINDS = setOf(VaultCardDateKind.EXPIRES, VaultCardDateKind.DUE, VaultCardDateKind.EVENT)

    fun present(item: VaultItem, now: Long = System.currentTimeMillis()): VaultCardPresentation {
        val metadata = item.parsedMetadata
        val keyFact = (topAiHighlight(item) ?: topMetadataEntry(metadata))?.takeIf(String::isNotBlank)

        val summary = item.summary?.takeIf(String::isNotBlank)

        val dueDate = metadata["due_date"]?.trim()?.takeIf(String::isNotBlank)
        val dateKind = when {
            dueDate != null && item.expiryDate != null -> VaultCardDateKind.DUE
            item.expiryDate != null -> VaultCardDateKind.EXPIRES
            item.secondaryAlertDate != null -> VaultCardDateKind.EVENT
            else -> VaultCardDateKind.SAVED
        }
        val dateMillis = item.expiryDate ?: item.secondaryAlertDate ?: item.createdAt
        val category = buildCategoryLabel(item)
        val lensId = item.primaryLensId ?: item.lensTags.firstOrNull()
        val isUrgent = dateKind in URGENT_DATE_KINDS &&
            dateMillis in now..(now + URGENCY_DAYS * MILLIS_PER_DAY)
        return VaultCardPresentation(keyFact, summary, dateMillis, dateKind, category, lensId, isUrgent)
    }

    // No hard-coded fallback: a generic "Saved item" was untranslated and only repeated
    // the status label shown beside it.
    private fun buildCategoryLabel(item: VaultItem): String? =
        item.subtype?.takeIf(String::isNotBlank)
            ?: item.topics.firstOrNull(String::isNotBlank)
            ?: item.entities.firstOrNull(String::isNotBlank)
            ?: item.tags.firstOrNull(String::isNotBlank)

    private fun topAiHighlight(item: VaultItem): String? =
        item.customFields["ai_highlights"]
            ?.lineSequence()
            ?.firstOrNull(String::isNotBlank)
            ?.removePrefix("• ")
            ?.trim()

    private fun topMetadataEntry(metadata: Map<String, String>): String? =
        metadata.entries
            .firstOrNull { !MetadataFields.isInternalKey(it.key) && it.key != "barcodes" && it.value.isNotBlank() }
            ?.let { (key, value) -> "${MetadataFields.prettifyKey(key)}: $value" }

}
