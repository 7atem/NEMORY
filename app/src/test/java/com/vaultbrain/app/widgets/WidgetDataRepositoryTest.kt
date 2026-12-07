package com.vaultbrain.app.widgets

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Before
import org.junit.Test

class WidgetDataRepositoryTest {

    private val vaultRepository = mockk<VaultRepository>()
    private lateinit var repository: WidgetDataRepository

    @Before
    fun setUp() {
        DecoySessionState.setDecoyMode(false)
        repository = WidgetDataRepository(vaultRepository)
    }

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `returns empty list without querying repository in decoy mode`() = runTest {
        DecoySessionState.setDecoyMode(true)

        val result = repository.getTopAttentionItems(now = 1_000_000L)

        assertThat(result).isEmpty()
        coVerify(exactly = 0) { vaultRepository.getActive() }
    }

    @Test
    fun `filters archived stealth expired and distant items and sorts top two`() = runTest {
        val now = 10_000_000L
        val dayMs = 24L * 60 * 60 * 1000
        coEvery { vaultRepository.getActive() } returns listOf(
            item(id = "archived", title = "Archived", expiryDate = now + dayMs, isArchived = true),
            item(id = "stealth", title = "Stealth", expiryDate = now + dayMs, isStealth = true),
            item(id = "expired", title = "Expired", expiryDate = now - 1000L),
            item(id = "distant", title = "Far Future", expiryDate = now + 30 * dayMs),
            item(id = "soon_2", title = "Insurance", expiryDate = now + 5 * dayMs, updatedAt = 200L),
            item(id = "soon_1", title = "   ", expiryDate = now + 2 * dayMs, updatedAt = 100L),
            item(id = "review", title = "Needs Review", expiryDate = null, needsReview = true, updatedAt = 500L)
        )

        val result = repository.getTopAttentionItems(now = now)

        assertThat(result).hasSize(2)
        assertThat(result[0].id).isEqualTo("soon_1")
        assertThat(result[0].title).isEqualTo("Untitled")
        assertThat(result[1].id).isEqualTo("soon_2")
        assertThat(result[1].title).isEqualTo("Insurance")
    }

    @Test
    fun `includes needsReview items ordered by updatedAt when no expiry exists`() = runTest {
        val now = 10_000_000L
        coEvery { vaultRepository.getActive() } returns listOf(
            item(id = "r1", title = "Older Review", needsReview = true, updatedAt = 100L),
            item(id = "r2", title = "Newer Review", needsReview = true, updatedAt = 300L),
            item(id = "normal", title = "Normal", needsReview = false, updatedAt = 999L)
        )

        val result = repository.getTopAttentionItems(now = now)

        assertThat(result.map { it.id }).containsExactly("r2", "r1").inOrder()
    }

    private fun item(
        id: String,
        title: String,
        expiryDate: Long? = null,
        needsReview: Boolean = false,
        isArchived: Boolean = false,
        isStealth: Boolean = false,
        updatedAt: Long = 1L
    ) = VaultItem(
        id = id,
        title = title,
        expiryDate = expiryDate,
        needsReview = needsReview,
        isArchived = isArchived,
        isStealth = isStealth,
        updatedAt = updatedAt
    )
}
