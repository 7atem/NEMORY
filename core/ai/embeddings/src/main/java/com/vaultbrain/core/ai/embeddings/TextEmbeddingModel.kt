package com.vaultbrain.core.ai.embeddings

/**
 * Encodes text into a dense vector suitable for semantic search.
 */
interface TextEmbeddingModel {

    /**
     * True when the underlying model is loaded and ready to encode.
     */
    fun isAvailable(): Boolean

    /**
     * Identifies the model that produced stored vectors. When it changes, vectors from the old
     * model are cleared and items are re-embedded, because vectors from different models cannot
     * be compared.
     */
    val modelId: String get() = "universal-sentence-encoder-lite/d100"

    /**
     * Produces an embedding vector for the given [text].
     *
     * Implementations must normalize the returned vector if cosine similarity is used
     * downstream (as in [com.vaultbrain.core.vectorstore.VectorStore]).
     */
    suspend fun encode(text: String): FloatArray
}
