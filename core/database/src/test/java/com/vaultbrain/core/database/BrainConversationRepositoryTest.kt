package com.vaultbrain.core.database

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.BrainConversationRepository
import com.vaultbrain.core.database.repository.StoredBrainMessage
import com.vaultbrain.shared.database.dao.BrainMessageDao
import com.vaultbrain.shared.database.dao.VaultItemDao
import com.vaultbrain.shared.database.entity.BrainMessageEntity
import com.vaultbrain.shared.database.entity.VaultItemEntity
import com.vaultbrain.shared.model.SourceType
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BrainConversationRepositoryTest {
    private val brainMessageDao = mockk<BrainMessageDao>(relaxed = true)
    private val vaultItemDao = mockk<VaultItemDao>(relaxed = true)
    private val repository = BrainConversationRepository(brainMessageDao, vaultItemDao)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `observeAll hydrates active sources and excludes stealth and archived items`() = runTest {
        every { brainMessageDao.observeAll() } returns flowOf(
            listOf(
                BrainMessageEntity(
                    id = "m1",
                    role = BrainConversationRepository.ROLE_ASSISTANT,
                    text = "Answer",
                    sourceItemIds = listOf("ok", "stealth", "archived"),
                    createdAt = 100L
                )
            )
        )
        coEvery { vaultItemDao.getByIds(listOf("ok", "stealth", "archived")) } returns listOf(
            VaultItemEntity(id = "ok", title = "Active Doc", sourceType = SourceType.MANUAL, parsedMetadata = "{}", lensTags = "[]"),
            VaultItemEntity(id = "stealth", title = "Secret Doc", sourceType = SourceType.MANUAL, parsedMetadata = "{}", lensTags = "[]", isStealth = true),
            VaultItemEntity(id = "archived", title = "Old Doc", sourceType = SourceType.MANUAL, parsedMetadata = "{}", lensTags = "[]", isArchived = true)
        )

        val messages = repository.observeAll().first()

        assertEquals(1, messages.size)
        assertEquals(listOf("ok"), messages.first().sources.map { it.id })
    }

    @Test
    fun `decoy mode suppresses reads and mutations`() = runTest {
        every { brainMessageDao.observeAll() } returns flowOf(
            listOf(BrainMessageEntity(id = "m1", role = BrainConversationRepository.ROLE_USER, text = "Hi", createdAt = 1L))
        )
        DecoySessionState.setDecoyMode(true)

        assertTrue(repository.observeAll().first().isEmpty())

        repository.upsert(StoredBrainMessage(id = "m2", role = BrainConversationRepository.ROLE_USER, text = "Blocked"))
        repository.clear()
        repository.deleteByIds(listOf("m1"))

        coVerify(exactly = 0) { brainMessageDao.upsert(any()) }
        coVerify(exactly = 0) { brainMessageDao.clear() }
        coVerify(exactly = 0) { brainMessageDao.deleteByIds(any()) }
    }
}
