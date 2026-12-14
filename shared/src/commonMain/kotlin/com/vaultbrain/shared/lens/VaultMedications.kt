package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification

/** A medication from one of the user's own saved prescriptions. Missing fields stay null. */
data class VaultMedication(
    val itemId: String,
    val name: String,
    val dosage: String?,
    val frequency: String?,
    val prescriber: String?,
    /** Days until the refill reminder, or null when none is scheduled in the future. Never invented. */
    val refillInDays: Int?
)

/** Pure, deterministic: builds the medication list from saved prescriptions. */
object VaultMedications {
    private const val DAY = 24L * 60 * 60 * 1000

    fun from(items: List<LensItem>, now: Long): List<VaultMedication> =
        items
            .filterNot { it.isArchived || it.isStealth }
            .filter { it.classification == Classification.PRESCRIPTION }
            .map { item ->
                VaultMedication(
                    itemId = item.id,
                    name = item.medication?.takeIf { it.isNotBlank() } ?: item.title,
                    dosage = item.dosage?.takeIf { it.isNotBlank() },
                    frequency = item.frequency?.takeIf { it.isNotBlank() },
                    prescriber = item.prescriber?.takeIf { it.isNotBlank() },
                    refillInDays = item.secondaryAlertDate?.takeIf { it >= now }?.let { ((it - now) / DAY).toInt() }
                )
            }
            .sortedWith(compareBy<VaultMedication, Int?>(nullsLast()) { it.refillInDays }.thenBy { it.name.lowercase() })
}
