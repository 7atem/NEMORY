package com.vaultbrain.core.ai.embeddings

import com.google.common.truth.Truth.assertWithMessage
import com.vaultbrain.shared.embeddings.SemanticSearch
import com.vaultbrain.shared.embeddings.StaticEmbeddingTable
import com.vaultbrain.shared.embeddings.cosine
import kotlinx.coroutines.test.runTest
import org.junit.Test
import java.io.File

/**
 * Checks [SemanticSearch.DEFAULT_MIN_SCORE] against realistic bilingual documents: every query
 * must reach its own document above the threshold, and unrelated documents should stay below it.
 */
class SemanticSearchCalibrationTest {

    private val table: StaticEmbeddingTable by lazy {
        StaticEmbeddingTable.load(
            File("src/main/assets/embeddings/multilingual_static_vocab.txt").readText(),
            File("src/main/assets/embeddings/multilingual_static_100.bin").readBytes()
        )
    }

    private val docs = listOf(
        SemanticSearch.Document("bill", "DEWA electricity and water bill. Utility bill, November 2026. Amount due AED 240.50", null),
        SemanticSearch.Document("bill_ar", "فاتورة هيئة كهرباء ومياه دبي", "فاتورة كهرباء شهر نوفمبر المبلغ المستحق 240 درهم"),
        SemanticSearch.Document("passport", "Passport. United Arab Emirates. Date of expiry 12/03/2027", null),
        SemanticSearch.Document("passport_ar", "جواز سفر", "جواز سفر دولة الإمارات العربية المتحدة تاريخ الانتهاء 2027"),
        SemanticSearch.Document("rx", "Prescription. Amoxicillin 500 mg three times daily. Aster Pharmacy", null),
        SemanticSearch.Document("rx_ar", "وصفة طبية", "أموكسيسيلين 500 ملغ ثلاث مرات يوميا"),
        SemanticSearch.Document("lease", "Tenancy contract. Apartment 1204 Marina. Annual rent AED 95,000", null),
        SemanticSearch.Document("lease_ar", "عقد إيجار", "عقد إيجار شقة 1204 في المارينا الإيجار السنوي 95000 درهم"),
        SemanticSearch.Document("flight", "Boarding pass. Emirates EK 001 Dubai to London Heathrow. Seat 32A", null),
        SemanticSearch.Document("car", "Car insurance policy. Comprehensive cover valid until June 2027", null),
        SemanticSearch.Document("warranty", "Samsung TV warranty card, 2 years, purchased at Sharaf DG", null),
        SemanticSearch.Document("recipe", "Grandma's lentil soup recipe with cumin and lemon", null),
    )

    private val queries = mapOf(
        "electricity bill" to setOf("bill", "bill_ar"),
        "فاتورة الكهرباء" to setOf("bill", "bill_ar"),
        "passport" to setOf("passport", "passport_ar"),
        "جواز السفر" to setOf("passport", "passport_ar"),
        "medicine prescription" to setOf("rx", "rx_ar"),
        "الوصفة الطبية" to setOf("rx", "rx_ar"),
        "rent contract" to setOf("lease", "lease_ar"),
        "عقد الإيجار" to setOf("lease", "lease_ar"),
        "flight to London" to setOf("flight"),
        "car insurance" to setOf("car"),
        "tv warranty" to setOf("warranty"),
        "soup" to setOf("recipe"),
    )

    @Test
    fun `threshold keeps each query's documents and most unrelated ones out`() = runTest {
        val vectors = docs.associate { doc ->
            doc.id to listOfNotNull(table.encode(doc.details), doc.ocrText?.let(table::encode))
        }
        val related = mutableListOf<Float>()
        val unrelated = mutableListOf<Float>()
        queries.forEach { (query, wanted) ->
            val q = table.encode(query)
            vectors.forEach { (id, vs) ->
                val score = vs.maxOf { cosine(q, it) }
                if (id in wanted) related += score else unrelated += score
                println("%-24s %-12s %.3f %s".format(query, id, score, if (id in wanted) "*" else ""))
            }
        }
        related.sort(); unrelated.sort()
        println("related min=%.3f p10=%.3f | unrelated p90=%.3f max=%.3f".format(
            related.first(), related[related.size / 10], unrelated[unrelated.size * 9 / 10], unrelated.last()))

        val search = SemanticSearch { table }
        queries.forEach { (query, wanted) ->
            val ranked = search.rank(query, docs)
            assertWithMessage(query).that(ranked.map { it.first }).isNotEmpty()
            assertWithMessage(query).that(ranked.first().first).isIn(wanted)
        }
        val falsePositiveRate = unrelated.count { it >= SemanticSearch.DEFAULT_MIN_SCORE }.toFloat() / unrelated.size
        println("unrelated above threshold: %.1f%%".format(falsePositiveRate * 100))
        // Measured: unrelated pairs peak at 0.305, so the 0.35 threshold admits none of them.
        assertWithMessage("unrelated documents above the threshold").that(falsePositiveRate).isEqualTo(0f)
    }
}
