package com.vaultbrain.shared.lens

import com.vaultbrain.shared.model.Classification
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class VaultMedicationsTest {
    private val day = 24L * 60 * 60 * 1000
    private val now = 1_800_000_000_000L

    private fun rx(
        id: String,
        medication: String? = null,
        dosage: String? = null,
        frequency: String? = null,
        prescriber: String? = null,
        refillInDays: Long? = null,
        title: String = "Prescription $id"
    ) = LensItem(
        id = id,
        title = title,
        classification = Classification.PRESCRIPTION,
        medication = medication,
        dosage = dosage,
        frequency = frequency,
        prescriber = prescriber,
        secondaryAlertDate = refillInDays?.let { now + it * day }
    )

    @Test
    fun listsOnlyTheUsersPrescriptionsWithTheirOwnFields() {
        val items = listOf(
            rx("a", "Metformin", "500mg", "Twice daily", "Dr. Aziz", refillInDays = 5),
            LensItem(id = "lab", title = "Blood test", classification = Classification.LAB_RESULT),
            rx("hidden", medication = "Hidden").copy(isStealth = true),
            rx("old", medication = "Old").copy(isArchived = true)
        )
        val meds = VaultMedications.from(items, now)

        assertEquals(1, meds.size)
        with(meds.single()) {
            assertEquals("Metformin", name)
            assertEquals("500mg", dosage)
            assertEquals("Twice daily", frequency)
            assertEquals("Dr. Aziz", prescriber)
            assertEquals(5, refillInDays)
        }
    }

    @Test
    fun fallsBackToTheTitleAndNeverInventsARefill() {
        val med = VaultMedications.from(listOf(rx("b", medication = " ", refillInDays = -3, title = "Pharmacy slip")), now).single()
        assertEquals("Pharmacy slip", med.name)
        assertNull(med.dosage)
        assertNull(med.refillInDays)

        val undated = VaultMedications.from(listOf(rx("c", medication = "Zinc")), now).single()
        assertNull(undated.refillInDays)
    }

    @Test
    fun soonestRefillFirstThenByName() {
        val items = listOf(
            rx("z", medication = "Zinc"),
            rx("late", medication = "Aspirin", refillInDays = 20),
            rx("soon", medication = "Vitamin D", refillInDays = 2)
        )
        assertEquals(listOf("soon", "late", "z"), VaultMedications.from(items, now).map { it.itemId })
    }
}
