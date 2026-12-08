package com.vaultbrain.core.ai.rag

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.ai.llm.LlmClient
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.shared.model.VaultItem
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
}
