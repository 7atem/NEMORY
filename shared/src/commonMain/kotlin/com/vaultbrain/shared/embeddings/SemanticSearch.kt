package com.vaultbrain.shared.embeddings

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Ranks vault items by meaning rather than exact words, so "electricity bill" finds
 * "فاتورة كهرباء" and the other way round. Everything runs on the device.
 *
 * Each item gets two vectors, like Android's vector index: one for its title, summary, notes and
 * details, one for its OCR text; an item's score is the better of the two. Vectors are cached in
 * memory per item and recomputed when the item's text changes. The table loads lazily (about a
 * second) on the first query, off the main thread; if it cannot load, [rank] returns nothing and
 * callers keep their keyword results.
 */
class SemanticSearch(private val loadTable: () -> StaticEmbeddingTable?) {

    /** The text of one item, split into the two parts that are embedded separately. */
    data class Document(val id: String, val details: String, val ocrText: String?)

    private val mutex = Mutex()
    private var table: StaticEmbeddingTable? = null
    private var loadAttempted = false
    private val cache = HashMap<String, CachedVectors>()

    private class CachedVectors(val fingerprint: Int, val details: FloatArray, val ocr: FloatArray?)

    /**
     * Returns up to [limit] item ids whose similarity to [query] is at least [minScore], best first.
     */
    suspend fun rank(
        query: String,
        documents: List<Document>,
        limit: Int = DEFAULT_LIMIT,
        minScore: Float = DEFAULT_MIN_SCORE,
    ): List<Pair<String, Float>> = withContext(Dispatchers.Default) {
        if (query.isBlank() || documents.isEmpty()) return@withContext emptyList()
        mutex.withLock {
            val loaded = tableLocked() ?: return@withLock emptyList()
            val queryVector = loaded.encode(query.take(MAX_QUERY_CHARS))
            if (queryVector.all { it == 0f }) return@withLock emptyList()
            val live = HashSet<String>(documents.size)
            val scored = documents.mapNotNull { doc ->
                live += doc.id
                val vectors = vectorsLocked(loaded, doc)
                val score = maxOf(
                    cosine(queryVector, vectors.details),
                    vectors.ocr?.let { cosine(queryVector, it) } ?: -1f,
                )
                if (score >= minScore) doc.id to score else null
            }
            cache.keys.retainAll(live)
            scored.sortedByDescending { it.second }.take(limit)
        }
    }

    /** Drops every cached vector (for example when Decoy Mode starts). */
    suspend fun clear() = mutex.withLock { cache.clear() }

    private suspend fun tableLocked(): StaticEmbeddingTable? {
        if (!loadAttempted) {
            loadAttempted = true
            table = withContext(Dispatchers.IO) { runCatching(loadTable).getOrNull() }
        }
        return table
    }

    private fun vectorsLocked(table: StaticEmbeddingTable, doc: Document): CachedVectors {
        val fingerprint = 31 * doc.details.hashCode() + (doc.ocrText?.hashCode() ?: 0)
        cache[doc.id]?.takeIf { it.fingerprint == fingerprint }?.let { return it }
        val ocr = doc.ocrText?.takeIf { it.isNotBlank() }?.take(MAX_OCR_CHARS)
        return CachedVectors(
            fingerprint,
            table.encode(doc.details.take(MAX_DETAILS_CHARS)),
            ocr?.let(table::encode),
        ).also { cache[doc.id] = it }
    }

    companion object {
        const val DEFAULT_LIMIT = 20
        /** Calibrated on bilingual test documents; see `SemanticSearchCalibrationTest`. */
        const val DEFAULT_MIN_SCORE = 0.35f
        private const val MAX_QUERY_CHARS = 600
        private const val MAX_DETAILS_CHARS = 2_000
        private const val MAX_OCR_CHARS = 4_000
    }
}
