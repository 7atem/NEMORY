package com.vaultbrain.core.database

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.database.dao.AuditLogDao
import com.vaultbrain.shared.database.dao.NotificationQueueDao
import com.vaultbrain.shared.database.dao.PersonalCollectionDao
import com.vaultbrain.shared.database.dao.PersonalCollectionSuggestionDao
import com.vaultbrain.shared.database.dao.VaultItemDao
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class VaultRepositoryDecoyTest {
    private val vaultItemDao = mockk<VaultItemDao>(relaxed = true)
    private val auditLogDao = mockk<AuditLogDao>(relaxed = true)
    private val notificationQueueDao = mockk<NotificationQueueDao>(relaxed = true)
    private val personalCollectionDao = mockk<PersonalCollectionDao>(relaxed = true)
    private val personalCollectionSuggestionDao = mockk<PersonalCollectionSuggestionDao>(relaxed = true)
    private val repository = VaultRepository(
        vaultItemDao = vaultItemDao,
        auditLogDao = auditLogDao,
        notificationQueueDao = notificationQueueDao,
        personalCollectionDao = personalCollectionDao,
        personalCollectionSuggestionDao = personalCollectionSuggestionDao
    )

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `filterIds and getExpiringSoon return empty in decoy mode without querying DAO`() = runTest {
        DecoySessionState.setDecoyMode(true)

        val filtered = repository.filterIds(listOf("id-1", "id-2"), lensTag = "money")
        val expiring = repository.getExpiringSoon(now = 1_000L, limit = 10)

        assertTrue(filtered.isEmpty())
        assertTrue(expiring.isEmpty())
        coVerify(exactly = 0) { vaultItemDao.filterByMetadata(any()) }
        coVerify(exactly = 0) { vaultItemDao.getExpiringSoon(any(), any()) }
    }

    @Test
    fun `getByIds chunks large lists at SQLite bind parameter limit`() = runTest {
        coEvery { vaultItemDao.getByIds(any()) } returns emptyList()
        val ids = (1..1950).map { "item-$it" }

        val result = repository.getByIds(ids)

        assertEquals(0, result.size)
        // 1950 / 900 => 3 chunks (900, 900, 150)
        coVerify(exactly = 3) { vaultItemDao.getByIds(any()) }
    }
}
