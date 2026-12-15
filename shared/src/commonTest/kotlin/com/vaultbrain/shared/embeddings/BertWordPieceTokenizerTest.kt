package com.vaultbrain.shared.embeddings

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals

/**
 * Token ids from Hugging Face `tokenizers` for the real vocabulary, remapped onto the subset of
 * tokens they use (greedy WordPiece picks the same pieces from any vocabulary that contains them).
 * Generated from `core/ai/embeddings/src/test/resources/reference_embeddings.tsv`. Runs on the JVM
 * and the iOS simulator, so both platforms are checked against the reference tokenizer.
 */
class BertWordPieceTokenizerTest {
    private val vocabulary = listOf(
        "[UNK]",
        "electricity",
        "bill",
        "november",
        "ae",
        "##d",
        "240",
        "ف",
        "##اتور",
        "##ة",
        "ك",
        "##هر",
        "##باء",
        "شهر",
        "نوفمبر",
        "passport",
        "rene",
        "##wal",
        "وصف",
        "ط",
        "##بية",
        "من",
        "ال",
        "##ص",
        "##يد",
        "##لية",
        "unicode",
        "cafe",
        "!",
    )
    private val tokenizer = BertWordPieceTokenizer(vocabulary)

    private val cases = listOf(
        "Electricity bill November AED 240" to intArrayOf(1, 2, 3, 4, 5, 6),
        "فاتورة كهرباء شهر نوفمبر" to intArrayOf(7, 8, 9, 10, 11, 12, 13, 14),
        "Passport renewal" to intArrayOf(15, 16, 17),
        "وصفة طبية من الصيدلية" to intArrayOf(18, 9, 19, 20, 21, 22, 23, 24, 25),
        "Ünïcödé café!" to intArrayOf(26, 27, 28),
    )

    @Test
    fun matchesReferenceTokenIds() {
        cases.forEach { (text, expected) ->
            assertContentEquals(expected, tokenizer.tokenize(text), text)
        }
    }

    @Test
    fun stripsAccentsLowercasesAndSplitsPunctuation() {
        assertEquals("unicode cafe!", tokenizer.normalize("Ünïcödé\u00A0CAFÉ!"))
        assertEquals(listOf("unicode", "cafe", "!"), tokenizer.preTokenize("unicode cafe!"))
        assertEquals(listOf("a", "،", "b", "؟"), tokenizer.preTokenize("a،b؟"))
    }

    @Test
    fun dropsControlCharactersAndUnknownWordsBecomeUnk() {
        assertEquals("ab", tokenizer.normalize("a\u200Bb"))
        assertContentEquals(intArrayOf(0), tokenizer.tokenize("zzzzqqq"))
        assertContentEquals(intArrayOf(), tokenizer.tokenize(" \t\n"))
    }
}
