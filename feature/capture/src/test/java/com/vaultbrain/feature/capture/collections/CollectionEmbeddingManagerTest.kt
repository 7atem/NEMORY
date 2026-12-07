package com.vaultbrain.feature.capture.collections

import com.vaultbrain.core.ai.embeddings.TextEmbeddingModel
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.core.vectorstore.CollectionVectorStore
import com.vaultbrain.core.vectorstore.entity.CollectionEmbedding
import com.vaultbrain.shared.model.PersonalCollection
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Test

class CollectionEmbeddingManagerTest {
    private val repository = mockk<VaultRepository>(relaxed = true)
    private val textEmbeddingModel = mockk<TextEmbeddingModel>()
    private val vectorStore = mockk<CollectionVectorStore>(relaxed = true)
    private val manager = CollectionEmbeddingManager(repository, textEmbeddingModel, vectorStore)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `decoy mode aborts immediately without deleting or writing collection embeddings`() = runTest {
        DecoySessionState.setDecoyMode(true)
        every { textEmbeddingModel.isAvailable() } returns true

        manager.ensureCollectionEmbeddingsCurrent()

        verify(exactly = 0) { vectorStore.deleteCollectionEmbedding(any()) }
        verify(exactly = 0) { vectorStore.putCollectionEmbedding(any()) }
    }

    @Test
    fun `prunes deleted collection embeddings and encodes active ones`() = runTest {
        every { textEmbeddingModel.isAvailable() } returns true
        coEvery { textEmbeddingModel.encode(any()) } returns floatArrayOf(1f, 0f)
        coEvery { repository.getActiveCollections() } returns listOf(
            PersonalCollection(id = "c-active", name = "Travel", createdAt = 1L, updatedAt = 1L)
        )
        coEvery { repository.getItemsForCollection("c-active") } returns listOf(
            VaultItem(id = "i1", title = "Flight to Rome")
        )
        every { vectorStore.getAllCollectionEmbeddings() } returns listOf(
            CollectionEmbedding(id = 1L, collectionId = "c-deleted", embedding = floatArrayOf(0f, 1f), contentHash = "old")
        )

        manager.ensureCollectionEmbeddingsCurrent()

        verify(exactly = 1) { vectorStore.deleteCollectionEmbedding("c-deleted") }
        verify(exactly = 1) { vectorStore.putCollectionEmbedding(match { it.collectionId == "c-active" }) }
    }
}
