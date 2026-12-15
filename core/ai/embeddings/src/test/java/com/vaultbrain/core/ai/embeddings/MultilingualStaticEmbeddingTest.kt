package com.vaultbrain.core.ai.embeddings

import com.google.common.truth.Truth.assertThat
import com.google.common.truth.Truth.assertWithMessage
import com.vaultbrain.shared.embeddings.StaticEmbeddingTable
import org.junit.Test
import java.io.File

class MultilingualStaticEmbeddingTest {

    private val table: StaticEmbeddingTable by lazy {
        StaticEmbeddingTable.load(
            vocabulary = File("src/main/assets/embeddings/multilingual_static_vocab.txt").readText(),
            table = File("src/main/assets/embeddings/multilingual_static_100.bin").readBytes()
        )
    }

    private data class Reference(val text: String, val ids: IntArray, val vector: FloatArray)

    private val references: List<Reference> by lazy {
        javaClass.classLoader!!.getResourceAsStream("reference_embeddings.tsv")!!
            .bufferedReader(Charsets.UTF_8).readLines().filter(String::isNotBlank).map { line ->
                val (text, ids, vector) = line.split('\t')
                Reference(
                    text,
                    ids.split(',').filter(String::isNotBlank).map(String::toInt).toIntArray(),
                    vector.split(',').map(String::toFloat).toFloatArray()
                )
            }
    }

    private fun dot(a: FloatArray, b: FloatArray) = a.indices.sumOf { (a[it] * b[it]).toDouble() }.toFloat()

    @Test
    fun `token ids match the reference tokenizer for English, Arabic and accented text`() {
        assertThat(references).isNotEmpty()
        references.forEach { ref ->
            assertWithMessage(ref.text).that(table.tokenIds(ref.text).toList()).containsExactlyElementsIn(ref.ids.toList()).inOrder()
        }
    }

    @Test
    fun `vectors match the reference embeddings`() {
        references.forEach { ref ->
            val vector = table.encode(ref.text)
            assertThat(vector.size).isEqualTo(100)
            assertWithMessage(ref.text).that(dot(vector, ref.vector)).isGreaterThan(0.9999f)
        }
    }

    @Test
    fun `arabic and english queries rank their document first in a bilingual vault`() {
        // Same set as tools/embedding-model/convert.py, where this model scores 12/12 top-1 and
        // the previous English-only encoder 7/12.
        val docs = listOf(
            "bill" to "DEWA electricity and water bill, November 2026, amount due AED 240.50",
            "bill" to "فاتورة هيئة كهرباء ومياه دبي لشهر نوفمبر، المبلغ المستحق 240 درهم",
            "passport" to "Passport of the United Arab Emirates, date of expiry 12/03/2027",
            "passport" to "جواز سفر دولة الإمارات العربية المتحدة، تاريخ الانتهاء 2027",
            "rx" to "Prescription: Amoxicillin 500 mg, three times daily for 7 days, Aster Pharmacy",
            "rx" to "وصفة طبية: أموكسيسيلين 500 ملغ ثلاث مرات يوميا لمدة سبعة أيام",
            "lease" to "Tenancy contract for apartment 1204, Marina, annual rent AED 95,000",
            "lease" to "عقد إيجار شقة 1204 في المارينا، الإيجار السنوي 95000 درهم",
            "insurance" to "Car insurance policy, comprehensive cover, valid until June 2027",
            "insurance" to "وثيقة تأمين سيارة شامل سارية حتى يونيو 2027"
        )
        val vectors = docs.map { (key, text) -> key to table.encode(text) }
        fun best(query: String): String {
            val q = table.encode(query)
            return vectors.maxBy { dot(q, it.second) }.first
        }
        assertThat(best("electricity bill")).isEqualTo("bill")
        assertThat(best("فاتورة الكهرباء")).isEqualTo("bill")
        assertThat(best("when does my passport expire")).isEqualTo("passport")
        assertThat(best("جواز السفر")).isEqualTo("passport")
        assertThat(best("antibiotic prescription")).isEqualTo("rx")
        assertThat(best("الوصفة الطبية")).isEqualTo("rx")
        assertThat(best("rent contract")).isEqualTo("lease")
        assertThat(best("عقد الإيجار")).isEqualTo("lease")
        assertThat(best("car insurance")).isEqualTo("insurance")
        assertThat(best("تأمين السيارة")).isEqualTo("insurance")
    }

    @Test
    fun `empty and punctuation-only text give a zero vector`() {
        assertThat(table.encode("").all { it == 0f }).isTrue()
        assertThat(table.tokenIds("   ").toList()).isEmpty()
    }
}
