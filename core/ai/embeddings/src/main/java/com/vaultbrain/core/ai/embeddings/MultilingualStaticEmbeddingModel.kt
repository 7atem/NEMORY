package com.vaultbrain.core.ai.embeddings

import android.content.Context
import android.util.Log
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.sqrt

/**
 * On-device multilingual text embeddings (about 50 languages, including Arabic and English).
 *
 * Built from sentence-transformers' `static-similarity-mrl-multilingual-v1` (Apache-2.0): a
 * static lookup-table model trained with Matryoshka loss, truncated to the vector index's 100
 * dimensions and stored as int8 with a per-token scale (11 MB, `assets/embeddings`). A text's
 * embedding is the mean of its WordPiece token vectors, L2-normalized. It needs no runtime or
 * accelerator and encodes in well under a millisecond; nothing leaves the device.
 * The table is rebuilt reproducibly by `tools/embedding-model/convert.py`.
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
                vocabulary = context.assets.open(VOCAB_ASSET),
                table = context.assets.open(TABLE_ASSET)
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

/** The quantized table plus tokenizer. Pure JVM so tests can load the real asset files. */
class StaticEmbeddingTable private constructor(
    private val tokenizer: BertWordPieceTokenizer,
    private val rows: Int,
    val dimension: Int,
    private val scales: FloatArray,
    private val values: ByteArray
) {
    fun tokenIds(text: String): IntArray = tokenizer.tokenize(text)

    fun encode(text: String): FloatArray {
        val ids = tokenizer.tokenize(text)
        val sum = FloatArray(dimension)
        if (ids.isEmpty()) return sum
        for (id in ids) {
            if (id !in 0 until rows) continue
            val scale = scales[id]
            val offset = id * dimension
            for (d in 0 until dimension) sum[d] += values[offset + d] * scale
        }
        var norm = 0f
        for (d in 0 until dimension) {
            sum[d] /= ids.size
            norm += sum[d] * sum[d]
        }
        norm = sqrt(norm)
        if (norm > 0f) for (d in 0 until dimension) sum[d] /= norm
        return sum
    }

    companion object {
        fun load(vocabulary: InputStream, table: InputStream): StaticEmbeddingTable {
            val vocab = vocabulary.bufferedReader(Charsets.UTF_8).use { it.readText() }
                .split('\n').dropLastWhile { it.isEmpty() }
            val bytes = table.use { it.readBytes() }
            val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val magic = ByteArray(4).also { buffer.get(it) }
            require(String(magic, Charsets.US_ASCII) == "NEMB") { "not an embedding table" }
            require(buffer.int == 1) { "unsupported table version" }
            val rows = buffer.int
            val dimension = buffer.int
            require(rows == vocab.size) { "table has $rows rows, vocabulary ${vocab.size}" }
            val scales = FloatArray(rows)
            val values = ByteArray(rows * dimension)
            for (row in 0 until rows) {
                scales[row] = buffer.float
                buffer.get(values, row * dimension, dimension)
            }
            return StaticEmbeddingTable(BertWordPieceTokenizer(vocab), rows, dimension, scales, values)
        }
    }
}
