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
    val isUrgent: Boolean,
    /**
     * Metadata key behind [keyFact] when it came from metadata (null for AI highlights).
     * UIs render it with the bilingual [MetadataFields.label] via [keyFactText] and can
     * skip that key in their own field lists so it isn't shown twice.
     */
    val keyFactKey: String? = null,
    val keyFactValue: String? = null
)

/** [VaultCardPresentation.keyFact] with a localized label when it comes from metadata. */
@androidx.compose.runtime.Composable
fun VaultCardPresentation.keyFactText(): String? =
    if (keyFactKey != null && keyFactValue != null) {
        "${MetadataFields.label(keyFactKey)}: ${com.vaultbrain.core.common.metadata.VaultDates.displayValue(keyFactValue)}"
    } else keyFact

/** Deterministic, category-aware content for compact vault cards. */
object VaultItemPresenter {
    private const val URGENCY_DAYS = 30L
    private const val MILLIS_PER_DAY = 24L * 60 * 60 * 1000
    private val URGENT_DATE_KINDS = setOf(VaultCardDateKind.EXPIRES, VaultCardDateKind.DUE, VaultCardDateKind.EVENT)

    fun present(item: VaultItem, now: Long = System.currentTimeMillis()): VaultCardPresentation {
        val metadata = item.parsedMetadata
        val aiHighlight = topAiHighlight(item)?.takeIf(String::isNotBlank)
        // Most relevant field for this classification, not whichever key was stored first.
        val metadataFact = if (aiHighlight == null) topMetadataEntry(item) else null
        val keyFact = aiHighlight
            ?: metadataFact?.let { (key, value) -> "${MetadataFields.prettifyKey(key)}: $value" }

        val summary = item.summary?.takeIf(String::isNotBlank)

        val dueDate = metadata["due_date"]?.trim()?.takeIf(String::isNotBlank)
        val eventDate = com.vaultbrain.core.common.metadata.VaultDates.eventMillis(item)
        val dateKind = when {
            dueDate != null && item.expiryDate != null -> VaultCardDateKind.DUE
            item.expiryDate != null -> VaultCardDateKind.EXPIRES
            eventDate != null -> VaultCardDateKind.EVENT
            else -> VaultCardDateKind.SAVED
        }
        val dateMillis = item.expiryDate ?: eventDate ?: item.createdAt
        val category = buildCategoryLabel(item)
        val lensId = item.primaryLensId ?: item.lensTags.firstOrNull()
        val isUrgent = dateKind in URGENT_DATE_KINDS &&
            dateMillis in now..(now + URGENCY_DAYS * MILLIS_PER_DAY)
        return VaultCardPresentation(
            keyFact, summary, dateMillis, dateKind, category, lensId, isUrgent,
            keyFactKey = metadataFact?.first,
            keyFactValue = metadataFact?.second
        )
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

    private fun topMetadataEntry(item: VaultItem): Pair<String, String>? =
        MetadataFields.orderedFields(item.effectiveClassification, item.parsedMetadata)
            .firstOrNull { (key, _) -> key != "barcodes" }

}
