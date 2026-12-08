package com.vaultbrain.core.ai.rag

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.ai.llm.LlmClient
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.integrations.model.ExternalRecord
import com.vaultbrain.shared.model.external.ExternalRecordType
import com.vaultbrain.shared.model.external.ExternalSource
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import com.vaultbrain.shared.model.VaultReminder
import com.vaultbrain.shared.model.VaultReminderStatus
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Before
import org.junit.Test

class DailyIntelligenceDismissalTest {

    private val model = mockk<LlmClient>(relaxed = true)
    private val toolRegistry = mockk<DeterministicToolRegistry>(relaxed = true)
    private val store = mockk<DailyInsightStore>(relaxed = true)

    @Before
    fun setUp() {
        DecoySessionState.setDecoyMode(false)
        every { model.modelVersion } returns "test-v1"
        coEvery { toolRegistry.execute(any(), any()) } returns null
    }

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `filters dismissed deterministic insights when model is unavailable`() = runTest {
        val now = 1_700_000_000_000L
        every { model.isAvailable() } returns false
        coEvery { store.cached(any()) } returns null

        val dismissedItem = VaultItem(
            id = "doc-1",
            title = "Passport",
            expiryDate = now + 3L * 86_400_000L,
            updatedAt = now - 1000L
        )
        val keptItem = VaultItem(
            id = "doc-2",
            title = "Car Insurance",
            expiryDate = now + 5L * 86_400_000L,
            updatedAt = now - 500L
        )
        coEvery { store.filterDismissed(any()) } answers {
            firstArg<List<DailyInsight>>().filterNot { it.itemId == "doc-1" }
        }

        val engine = DailyIntelligence(
            model = model,
            toolRegistry = toolRegistry,
            store = store,
            clock = { now }
        )

        val selected = engine.select(listOf(dismissedItem, keptItem), emptyList(), emptyList())

        assertThat(selected.map { it.itemId }).containsExactly("doc-2")
        coVerify(exactly = 1) { store.filterDismissed(any()) }
        coVerify(exactly = 0) { store.save(any(), any()) }
    }

    @Test
    fun `returns empty list in decoy mode without touching store`() = runTest {
        DecoySessionState.setDecoyMode(true)
        val engine = DailyIntelligence(model = model, toolRegistry = toolRegistry, store = store)

        val selected = engine.select(
            listOf(VaultItem(id = "doc-1", title = "Secret", expiryDate = System.currentTimeMillis() + 86_400_000L)),
            emptyList(),
            emptyList()
        )

        assertThat(selected).isEmpty()
        coVerify(exactly = 0) { store.cached(any()) }
        coVerify(exactly = 0) { store.filterDismissed(any()) }
    }

    @Test
    fun `detects passport validity conflict before upcoming flight event`() = runTest {
        val now = 1_700_000_000_000L
        every { model.isAvailable() } returns false
        coEvery { store.cached(any()) } returns null
        coEvery { store.filterDismissed(any()) } answers { firstArg() }

        val passport = VaultItem(
            id = "passport-1",
            title = "My Passport",
            aiClassification = Classification.PASSPORT,
            expiryDate = now + 90L * 86_400_000L, // expires in 90 days (< 6 months from trip)
            updatedAt = now - 1000L
        )
        val flightEvent = ExternalRecord(
            connectorId = "android_calendar",
            accountId = "local",
            externalId = "evt-flight-1",
            source = ExternalSource.CALENDAR,
            recordType = ExternalRecordType.EVENT,
            title = "Flight to Tokyo",
            startAt = now + 10L * 86_400_000L
        )

        val engine = DailyIntelligence(model = model, toolRegistry = toolRegistry, store = store, clock = { now })
        val selected = engine.select(listOf(passport), listOf(flightEvent), emptyList())

        assertThat(selected).isNotEmpty()
        assertThat(selected.first().itemId).isEqualTo("passport-1")
        assertThat(selected.first().evidence).contains("Flight to Tokyo")
        assertThat(selected.first().evidence).contains("6 months")
    }

    @Test
    fun `detects same-day reminder and calendar schedule conflict`() = runTest {
        val now = 1_700_000_000_000L
        val targetDay = now + 2L * 86_400_000L
        every { model.isAvailable() } returns false
        coEvery { store.cached(any()) } returns null
        coEvery { store.filterDismissed(any()) } answers { firstArg() }

        val reminder = VaultReminder(
            id = "rem-1",
            title = "Submit visa paperwork",
            dueAt = targetDay,
            status = VaultReminderStatus.SCHEDULED,
            createdAt = now - 5000L,
            updatedAt = now - 1000L
        )
        val meeting = ExternalRecord(
            connectorId = "android_calendar",
            accountId = "local",
            externalId = "evt-1",
            source = ExternalSource.CALENDAR,
            recordType = ExternalRecordType.EVENT,
            title = "All-day Board Review",
            startAt = targetDay + 3_600_000L
        )

        val engine = DailyIntelligence(model = model, toolRegistry = toolRegistry, store = store, clock = { now })
        val selected = engine.select(emptyList(), listOf(meeting), listOf(reminder))

        assertThat(selected).isNotEmpty()
        assertThat(selected.first().itemId).isEqualTo("reminder:rem-1")
        assertThat(selected.first().evidence).contains("All-day Board Review")
    }
}
