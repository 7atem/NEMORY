package com.vaultbrain.feature.lenshealth

import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem

/** A medication from one of the user's own saved prescriptions. Missing fields stay null. */
data class VaultMedication(
    val itemId: String,
    val name: String,
    val dosage: String?,
    val frequency: String?,
    val prescriber: String?,
    /** Days until the refill reminder, or null when none is scheduled in the future. */
    val refillInDays: Int?
)

/** Pure, deterministic: builds the medication list from saved prescriptions. */
object VaultMedications {
    private const val DAY = 24L * 60 * 60 * 1000

    fun from(items: List<VaultItem>, now: Long): List<VaultMedication> =
        items
            .filterNot { it.isArchived || it.isStealth }
            .filter { it.effectiveClassification == Classification.PRESCRIPTION }
            .map { item ->
                val meta = item.parsedMetadata
                VaultMedication(
                    itemId = item.id,
                    name = meta["medication"]?.takeIf { it.isNotBlank() } ?: item.title,
                    dosage = meta["dosage"]?.takeIf { it.isNotBlank() },
                    frequency = meta["frequency"]?.takeIf { it.isNotBlank() },
                    prescriber = (meta["doctor"] ?: meta["pharmacy"])?.takeIf { it.isNotBlank() },
                    refillInDays = item.secondaryAlertDate?.takeIf { it >= now }?.let { ((it - now) / DAY).toInt() }
                )
            }
            .sortedWith(compareBy<VaultMedication, Int?>(nullsLast()) { it.refillInDays }.thenBy { it.name.lowercase() })
}
