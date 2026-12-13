package com.vaultbrain.feature.lenshealth

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import org.junit.Test

class VaultMedicationsTest {
    private val day = 24L * 60 * 60 * 1000
    private val now = 1_800_000_000_000L

    private fun rx(id: String, meta: Map<String, String> = emptyMap(), refillInDays: Long? = null, title: String = "Prescription $id") =
        VaultItem(
            id = id,
            title = title,
            aiClassification = Classification.PRESCRIPTION,
            parsedMetadata = meta,
            secondaryAlertDate = refillInDays?.let { now + it * day }
        )

    @Test
    fun `lists only the user's prescriptions with their own fields`() {
        val items = listOf(
            rx("a", mapOf("medication" to "Metformin", "dosage" to "500mg", "frequency" to "Twice daily", "doctor" to "Dr. Aziz"), refillInDays = 5),
            VaultItem(id = "lab", title = "Blood test", aiClassification = Classification.LAB_RESULT),
            rx("hidden", isStealthDummy()).copy(isStealth = true)
        )
        val meds = VaultMedications.from(items, now)

        assertThat(meds).hasSize(1)
        with(meds.single()) {
            assertThat(name).isEqualTo("Metformin")
            assertThat(dosage).isEqualTo("500mg")
            assertThat(frequency).isEqualTo("Twice daily")
            assertThat(prescriber).isEqualTo("Dr. Aziz")
            assertThat(refillInDays).isEqualTo(5)
        }
    }

    @Test
    fun `falls back to the title and never invents a refill`() {
        val med = VaultMedications.from(listOf(rx("b", refillInDays = -3, title = "Pharmacy slip")), now).single()
        assertThat(med.name).isEqualTo("Pharmacy slip")
        assertThat(med.dosage).isNull()
        assertThat(med.refillInDays).isNull()
    }

    @Test
    fun `soonest refill first, then by name`() {
        val items = listOf(
            rx("z", mapOf("medication" to "Zinc")),
            rx("late", mapOf("medication" to "Aspirin"), refillInDays = 20),
            rx("soon", mapOf("medication" to "Vitamin D"), refillInDays = 2)
        )
        assertThat(VaultMedications.from(items, now).map { it.itemId }).containsExactly("soon", "late", "z").inOrder()
    }

    private fun isStealthDummy() = mapOf("medication" to "Hidden")
}
