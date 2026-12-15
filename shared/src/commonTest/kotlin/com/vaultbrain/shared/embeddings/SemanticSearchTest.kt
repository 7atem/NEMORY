package com.vaultbrain.shared.embeddings

import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class SemanticSearchTest {

    /** Three-dimensional toy table: "bill"/"فاتورة" share a direction, "soup" another. */
    private fun table(): StaticEmbeddingTable {
        val rows = listOf(
            "[UNK]" to floatArrayOf(0f, 0f, 0f),
            "bill" to floatArrayOf(1f, 0f, 0f),
            "فاتورة" to floatArrayOf(0.9f, 0.1f, 0f),
            "soup" to floatArrayOf(0f, 0f, 1f),
            "paid" to floatArrayOf(0.5f, 0.5f, 0f),
        )
        val bytes = ArrayList<Byte>()
        fun int(v: Int) = (0 until 4).forEach { bytes += (v shr (8 * it)).toByte() }
        "NEMB".encodeToByteArray().forEach { bytes += it }
        int(1); int(rows.size); int(3)
        rows.forEach { (_, vector) ->
            val scale = (vector.maxOf { kotlin.math.abs(it) } / 127f).takeIf { it > 0f } ?: 1f
            int(scale.toRawBits())
            vector.forEach { bytes += kotlin.math.round(it / scale).toInt().toByte() }
        }
        return StaticEmbeddingTable.load(rows.joinToString("\n", postfix = "\n") { it.first }, bytes.toByteArray())
    }

    private val docs = listOf(
        SemanticSearch.Document("soup", "soup", null),
        SemanticSearch.Document("ar", "فاتورة", null),
        SemanticSearch.Document("ocr", "soup", "bill paid"),
    )

    @Test
    fun ranksByMeaningAcrossLanguagesAndUsesTheBetterOfDetailsAndOcr() = runTest {
        val ranked = SemanticSearch { table() }.rank("bill", docs, minScore = 0.5f)
        assertEquals(listOf("ar", "ocr"), ranked.map { it.first })
        assertTrue(ranked.first().second > 0.99f)
    }

    @Test
    fun respectsLimitAndThreshold() = runTest {
        val search = SemanticSearch { table() }
        assertEquals(listOf("ar"), search.rank("bill", docs, limit = 1, minScore = 0.5f).map { it.first })
        assertEquals(emptyList(), search.rank("bill", listOf(docs[0]), minScore = 0.5f))
    }

    @Test
    fun picksUpChangedTextInsteadOfACachedVector() = runTest {
        val search = SemanticSearch { table() }
        assertEquals(listOf("x"), search.rank("soup", listOf(SemanticSearch.Document("x", "soup", null))).map { it.first })
        assertEquals(emptyList(), search.rank("soup", listOf(SemanticSearch.Document("x", "bill", null))))
    }

    @Test
    fun missingTableMeansNoResultsNotACrash() = runTest {
        assertEquals(emptyList(), SemanticSearch { null }.rank("bill", docs))
        assertEquals(emptyList(), SemanticSearch { error("missing") }.rank("bill", docs))
    }

    @Test
    fun rejectsATableWhoseSizeDoesNotMatchItsHeader() {
        assertFailsWith<IllegalArgumentException> {
            // Header says version 1, one row of three dimensions, but the row data is missing.
            val header = byteArrayOf(1, 0, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0)
            StaticEmbeddingTable.load("[UNK]\n", "NEMB".encodeToByteArray() + header)
        }
    }
}
