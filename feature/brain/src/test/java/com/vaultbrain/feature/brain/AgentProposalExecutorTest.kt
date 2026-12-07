package com.vaultbrain.feature.brain

import com.vaultbrain.core.ai.rag.LocalAgent
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.core.integrations.calendar.CalendarConnector
import com.vaultbrain.core.notifications.VaultReminderManager
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AgentProposalExecutorTest {
    private val vault = mockk<VaultRepository>(relaxed = true)
    private val reminders = mockk<VaultReminderManager>(relaxed = true)
    private val calendar = mockk<CalendarConnector>(relaxed = true)
    private val executor = AgentProposalExecutor(vault, reminders, calendar)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `rejects all proposals in decoy mode`() = runTest {
        DecoySessionState.setDecoyMode(true)
        val pending = PendingAgentProposal(
            messageId = "m1",
            proposal = LocalAgent.ActionProposal.CollectionMembership("i1", "c1")
        )

        assertFalse(executor.execute(pending))
        coVerify(exactly = 0) { vault.addItemToCollection(any(), any()) }
    }

    @Test
    fun `CollectionMembership rejects archived or stealth items even when pending source is null`() = runTest {
        coEvery { vault.getById("stealth-id") } returns VaultItem(id = "stealth-id", title = "Secret", isStealth = true)
        coEvery { vault.getById("archived-id") } returns VaultItem(id = "archived-id", title = "Old", isArchived = true)
        coEvery { vault.getById("active-id") } returns VaultItem(id = "active-id", title = "Active")
        coEvery { vault.addItemToCollection("active-id", "c1") } returns true

        assertFalse(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m1",
                    proposal = LocalAgent.ActionProposal.CollectionMembership("stealth-id", "c1"),
                    source = null
                )
            )
        )
        assertFalse(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m2",
                    proposal = LocalAgent.ActionProposal.CollectionMembership("archived-id", "c1"),
                    source = null
                )
            )
        )
        assertTrue(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m3",
                    proposal = LocalAgent.ActionProposal.CollectionMembership("active-id", "c1"),
                    source = null
                )
            )
        )
    }

    @Test
    fun `MetadataUpdate rejects disallowed keys and stale items`() = runTest {
        val original = VaultItem(id = "i1", title = "Receipt", updatedAt = 100L)
        coEvery { vault.getById("i1") } returns original

        // Disallowed key
        assertFalse(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m1",
                    proposal = LocalAgent.ActionProposal.MetadataUpdate("i1", "secret_key", "val"),
                    source = original
                )
            )
        )

        // Allowed key succeeds
        assertTrue(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m2",
                    proposal = LocalAgent.ActionProposal.MetadataUpdate("i1", "merchant", "Carrefour"),
                    source = original
                )
            )
        )

        // Stale updatedAt rejected
        coEvery { vault.getById("i1") } returns original.copy(updatedAt = 200L)
        assertFalse(
            executor.execute(
                PendingAgentProposal(
                    messageId = "m3",
                    proposal = LocalAgent.ActionProposal.MetadataUpdate("i1", "notes", "Updated"),
                    source = original
                )
            )
        )
    }
}
