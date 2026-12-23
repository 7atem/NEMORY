package com.vaultbrain.core.database.repository

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.mapper.VaultItemMapper
import com.vaultbrain.shared.database.dao.NotificationQueueDao
import com.vaultbrain.shared.database.dao.VaultItemDao
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.coVerifyOrder
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VaultRepositoryDeleteTest {
    private val vaultItemDao = mockk<VaultItemDao>(relaxed = true)
    private val notificationQueueDao = mockk<NotificationQueueDao>(relaxed = true)
    private val cleaner = mockk<DeletedItemCleaner>(relaxed = true)
    private val repository = VaultRepository(
        vaultItemDao = vaultItemDao,
        auditLogDao = mockk(relaxed = true),
        notificationQueueDao = notificationQueueDao,
        personalCollectionDao = mockk(relaxed = true),
        personalCollectionSuggestionDao = mockk(relaxed = true),
        deletedItemCleaners = setOf(cleaner)
    )
    private val item = VaultItem(
        id = "passport",
        createdAt = 1L,
        updatedAt = 1L,
        sourceType = SourceType.CAMERA,
        title = "Passport",
        capturedImageUri = "file:///vault_media/a1.jpg"
    )

    @After
    fun tearDown() = DecoySessionState.setDecoyMode(false)

    @Test
    fun `deleting an item hands over its photo after the row is gone`() = runTest {
        coEvery { vaultItemDao.getById("passport") } returns VaultItemMapper.toEntity(item)
        coEvery { vaultItemDao.countItemsUsingMedia("a1.jpg") } returns 0

        repository.delete(item)

        coVerifyOrder {
            vaultItemDao.delete(any())
            vaultItemDao.countItemsUsingMedia("a1.jpg")
            cleaner.onItemDeleted("passport", "file:///vault_media/a1.jpg")
        }
        coVerify { notificationQueueDao.deleteForTarget("passport") }
    }

    @Test
    fun `a photo another item still uses is kept`() = runTest {
        coEvery { vaultItemDao.getById("passport") } returns VaultItemMapper.toEntity(item)
        coEvery { vaultItemDao.countItemsUsingMedia("a1.jpg") } returns 1

        repository.delete(item)

        coVerify { cleaner.onItemDeleted("passport", null) }
    }

    @Test
    fun `decoy mode deletes nothing and does not report an empty vault`() = runTest {
        DecoySessionState.setDecoyMode(true)

        repository.delete(item)

        coVerify(exactly = 0) { vaultItemDao.delete(any()) }
        coVerify(exactly = 0) { cleaner.onItemDeleted(any(), any()) }
        assertNull(repository.getAllItemIds())
    }

    @Test
    fun `all item ids are reported outside decoy mode`() = runTest {
        coEvery { vaultItemDao.getAllIds() } returns listOf("a", "b")
        assertEquals(setOf("a", "b"), repository.getAllItemIds())
    }
}
