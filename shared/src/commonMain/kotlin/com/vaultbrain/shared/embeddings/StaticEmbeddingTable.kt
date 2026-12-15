package com.vaultbrain.shared.embeddings

import kotlin.math.sqrt

/**
 * Nemory's on-device multilingual text embedding: sentence-transformers'
 * `static-similarity-mrl-multilingual-v1` (Apache-2.0), a WordPiece lookup table truncated to
 * 100 dimensions and stored as int8 with one scale per token. A text's vector is the mean of its
 * token vectors, L2-normalized. Pure common code: Android and iOS load the same two files
 * (`multilingual_static_vocab.txt`, `multilingual_static_100.bin`) and produce the same vectors.
 */
class StaticEmbeddingTable private constructor(
    private val tokenizer: BertWordPieceTokenizer,
    private val rows: Int,
    val dimension: Int,
    private val scales: FloatArray,
    private val values: ByteArray,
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
        const val VOCAB_FILE = "multilingual_static_vocab.txt"
        const val TABLE_FILE = "multilingual_static_100.bin"

        /**
         * [vocabulary] has one token per line; [table] is "NEMB", version 1, rows, dim (int32 LE),
         * then per row a float32 scale and dim int8 values.
         */
        fun load(vocabulary: String, table: ByteArray): StaticEmbeddingTable {
            val vocab = vocabulary.split('\n').dropLastWhile { it.isEmpty() }
            require(table.size >= 16 && table.decodeToString(0, 4) == "NEMB") { "not an embedding table" }
            require(table.int32(4) == 1) { "unsupported table version" }
            val rows = table.int32(8)
            val dimension = table.int32(12)
            require(rows == vocab.size) { "table has $rows rows, vocabulary ${vocab.size}" }
            require(table.size == 16 + rows * (4 + dimension)) { "table size does not match its header" }
            val scales = FloatArray(rows)
            val values = ByteArray(rows * dimension)
            var offset = 16
            for (row in 0 until rows) {
                scales[row] = Float.fromBits(table.int32(offset))
                offset += 4
                table.copyInto(values, row * dimension, offset, offset + dimension)
                offset += dimension
            }
            return StaticEmbeddingTable(BertWordPieceTokenizer(vocab), rows, dimension, scales, values)
        }

        private fun ByteArray.int32(at: Int): Int =
            (this[at].toInt() and 0xFF) or
                ((this[at + 1].toInt() and 0xFF) shl 8) or
                ((this[at + 2].toInt() and 0xFF) shl 16) or
                ((this[at + 3].toInt() and 0xFF) shl 24)
    }
}

/** Dot product of two L2-normalized vectors, i.e. their cosine similarity. */
fun cosine(a: FloatArray, b: FloatArray): Float {
    var sum = 0f
    for (i in 0 until minOf(a.size, b.size)) sum += a[i] * b[i]
    return sum
}
