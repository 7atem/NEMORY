package com.vaultbrain.feature.capture.collections

import com.vaultbrain.core.ai.embeddings.TextEmbeddingModel
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.core.vectorstore.CollectionVectorStore
import com.vaultbrain.core.vectorstore.entity.CollectionEmbedding
import com.vaultbrain.shared.model.CollectionSuggestionStatus
import com.vaultbrain.shared.model.EnrichmentState
import com.vaultbrain.shared.model.PersonalCollection
import com.vaultbrain.shared.model.PersonalCollectionSuggestion
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Test

class CollectionSuggestionMatcherTest {
    private val embeddingManager = mockk<CollectionEmbeddingManager>(relaxed = true)
    private val textEmbeddingModel = mockk<TextEmbeddingModel>()
    private val vectorStore = mockk<CollectionVectorStore>()
    private val repository = mockk<VaultRepository>(relaxed = true)
    private val matcher = CollectionSuggestionMatcher(embeddingManager, textEmbeddingModel, vectorStore, repository)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `match skips decoy, stealth, archived, and SKIPPED_PRIVACY items`() = runTest {
        every { textEmbeddingModel.isAvailable() } returns true
        val base = VaultItem(id = "i1", title = "Rome Flight")

        DecoySessionState.setDecoyMode(true)
        matcher.match(base)
        DecoySessionState.setDecoyMode(false)

        matcher.match(base.copy(isStealth = true))
        matcher.match(base.copy(isArchived = true))
        matcher.match(base.copy(enrichmentState = EnrichmentState.SKIPPED_PRIVACY))

        coVerify(exactly = 0) { embeddingManager.ensureCollectionEmbeddingsCurrent() }
        coVerify(exactly = 0) { repository.upsertSuggestion(any(), any(), any()) }
    }

    @Test
    fun `match upserts high-similarity suggestion and suppresses existing memberships, rejected, and low-score matches`() = runTest {
        every { textEmbeddingModel.isAvailable() } returns true
        coEvery { textEmbeddingModel.encode(any()) } returns floatArrayOf(1f, 0f)
        every { vectorStore.nearestCollectionNeighbors(any(), any()) } returns listOf(
            CollectionEmbedding(collectionId = "c-already-member", embedding = floatArrayOf(1f, 0f)),
            CollectionEmbedding(collectionId = "c-rejected", embedding = floatArrayOf(1f, 0f)),
            CollectionEmbedding(collectionId = "c-low", embedding = floatArrayOf(0.5f, 0.5f)),
            CollectionEmbedding(collectionId = "c-good", embedding = floatArrayOf(0.95f, 0.05f))
        )
        every { vectorStore.cosineSimilarity(any(), match { it.contentEquals(floatArrayOf(0.5f, 0.5f)) }) } returns 0.60f
        every { vectorStore.cosineSimilarity(any(), match { it.contentEquals(floatArrayOf(0.95f, 0.05f)) }) } returns 0.88f

        coEvery { repository.observeCollectionsForItem("i1") } returns flowOf(
            listOf(PersonalCollection(id = "c-already-member", name = "Existing", createdAt = 1L, updatedAt = 1L))
        )
        coEvery { repository.getAllSuggestionsForItem("i1") } returns listOf(
            PersonalCollectionSuggestion(
                itemId = "i1",
                collectionId = "c-rejected",
                collectionName = "Rejected",
                itemTitle = "Rome Flight",
                confidence = 0.9f,
                status = CollectionSuggestionStatus.REJECTED,
                createdAt = 1L,
                updatedAt = 1L
            )
        )

        matcher.match(VaultItem(id = "i1", title = "Rome Flight"))

        coVerify(exactly = 1) { repository.upsertSuggestion("i1", "c-good", 0.88f) }
        coVerify(exactly = 0) { repository.upsertSuggestion("i1", "c-already-member", any()) }
        coVerify(exactly = 0) { repository.upsertSuggestion("i1", "c-rejected", any()) }
        coVerify(exactly = 0) { repository.upsertSuggestion("i1", "c-low", any()) }
    }
}
