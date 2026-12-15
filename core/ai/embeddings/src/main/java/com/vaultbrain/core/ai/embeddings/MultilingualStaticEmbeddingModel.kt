package com.vaultbrain.core.ai.embeddings

import android.content.Context
import android.util.Log
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import javax.inject.Inject
import javax.inject.Singleton
import com.vaultbrain.shared.embeddings.StaticEmbeddingTable

/**
 * On-device multilingual text embeddings (about 50 languages, including Arabic and English).
 *
 * Built from sentence-transformers' `static-similarity-mrl-multilingual-v1` (Apache-2.0): a
 * static lookup-table model trained with Matryoshka loss, truncated to the vector index's 100
 * dimensions and stored as int8 with a per-token scale (11 MB, `assets/embeddings`). A text's
 * embedding is the mean of its WordPiece token vectors, L2-normalized. It needs no runtime or
 * accelerator and encodes in well under a millisecond; nothing leaves the device.
 * The table is rebuilt reproducibly by `tools/embedding-model/convert.py`. The tokenizer and
 * table code live in the KMP `shared` module so iOS search embeds text identically.
 */
@Singleton
class MultilingualStaticEmbeddingModel @Inject constructor(
    @ApplicationContext private val context: Context
) : TextEmbeddingModel {

    override val modelId: String = MODEL_ID

    @Volatile private var loadFailed = false

    // Loading reads 11 MB (about a second on a mid-range device), so it happens on first encode,
    // off the main thread, never in isAvailable().
    private val table: StaticEmbeddingTable? by lazy {
        runCatching {
            StaticEmbeddingTable.load(
                vocabulary = context.assets.open(VOCAB_ASSET).use { it.readBytes().decodeToString() },
                table = context.assets.open(TABLE_ASSET).use { it.readBytes() }
            )
        }.onFailure {
            loadFailed = true
            Log.w(TAG, "Multilingual embeddings unavailable", it)
        }.getOrNull()
    }

    override fun isAvailable(): Boolean = !loadFailed

    /** Throws when the table cannot be loaded, so callers never store or search a zero vector. */
    override suspend fun encode(text: String): FloatArray = withContext(Dispatchers.Default) {
        val loaded = table ?: throw IllegalStateException("Multilingual embedding table unavailable")
        loaded.encode(text)
    }

    companion object {
        const val DIMENSION = 100
        const val MODEL_ID = "static-similarity-mrl-multilingual-v1/d100-int8"
        private const val TAG = "MultilingualEmbeddings"
        private const val VOCAB_ASSET = "embeddings/multilingual_static_vocab.txt"
        private const val TABLE_ASSET = "embeddings/multilingual_static_100.bin"
    }
}
