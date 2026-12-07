package com.vaultbrain.core.vectorstore

import android.content.Context
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.vectorstore.entity.CollectionEmbedding
import com.vaultbrain.core.vectorstore.entity.VaultEmbedding
import io.mockk.mockk
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VectorStoreTest {
    private val store = VectorStore(mockk<Context>(relaxed = true))

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `cosineSimilarity handles identical, orthogonal, opposite, zero, and mismatched vectors`() {
        assertEquals(1f, store.cosineSimilarity(floatArrayOf(1f, 0f, 0f), floatArrayOf(1f, 0f, 0f)), 1e-5f)
        assertEquals(0f, store.cosineSimilarity(floatArrayOf(1f, 0f), floatArrayOf(0f, 1f)), 1e-5f)
        assertEquals(-1f, store.cosineSimilarity(floatArrayOf(1f, 0f), floatArrayOf(-1f, 0f)), 1e-5f)
        assertEquals(0f, store.cosineSimilarity(floatArrayOf(0f, 0f), floatArrayOf(1f, 0f)), 1e-5f)
        assertEquals(0f, store.cosineSimilarity(floatArrayOf(1f, 2f), floatArrayOf(1f)), 1e-5f)
    }

    @Test
    fun `decoy mode suppresses all reads and mutations without opening ObjectBox`() {
        DecoySessionState.setDecoyMode(true)

        assertTrue(store.nearestNeighbors(floatArrayOf(1f, 0f), 5).isEmpty())
        assertTrue(store.getAllCollectionEmbeddings().isEmpty())
        assertTrue(store.nearestCollectionNeighbors(floatArrayOf(1f, 0f), 5).isEmpty())
        assertNull(store.getCollectionEmbedding("c1"))
        assertEquals(0L, store.count())
        assertFalse(store.hasEmbeddingsForItem("i1"))

        // Mutations are no-ops in decoy mode
        store.putEmbeddingsForItem("i1", listOf(VaultEmbedding(itemId = "i1", contentType = "summary", embedding = floatArrayOf(1f))))
        store.deleteEmbeddingsForItem("i1")
        store.putCollectionEmbedding(CollectionEmbedding(collectionId = "c1", embedding = floatArrayOf(1f)))
        store.deleteCollectionEmbedding("c1")
    }
}
