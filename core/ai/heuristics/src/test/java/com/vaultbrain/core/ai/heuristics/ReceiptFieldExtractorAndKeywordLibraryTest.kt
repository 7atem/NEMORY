package com.vaultbrain.core.ai.heuristics

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.ai.heuristics.experience.ExperienceKeywordLibrary
import org.junit.Test

class ReceiptFieldExtractorAndKeywordLibraryTest {

    @Test
    fun `extracts column-aligned priced items without currency symbols`() {
        val ocr = """
            FRESH MARKET GROCERY
            123 Main Street
            Organic Milk          4.50
            Sourdough Bread       6.25
            Subtotal              10.75
            Tax                   0.86
            Total                 11.61
            Date: 2026-09-14
            Trans #TXN998877
        """.trimIndent()

        val result = ReceiptFieldExtractor.extract(ocr)

        assertThat(result.merchant).isEqualTo("FRESH MARKET GROCERY")
        assertThat(result.metadata["items"]).contains("Organic Milk: 4.5")
        assertThat(result.metadata["items"]).contains("Sourdough Bread: 6.25")
        assertThat(result.metadata["subtotal"]).isEqualTo("10.75")
        assertThat(result.metadata["tax"]).isEqualTo("0.86")
        assertThat(result.metadata["total"]).isEqualTo("11.61")
        assertThat(result.metadata["transaction_number"]).isEqualTo("TXN998877")
    }

    @Test
    fun `extracts currency-prefixed items and ignores admin lines`() {
        val ocr = """
            CITY PHARMACY
            Vitamin D3 $14.99
            Approval 123456 $0.00
            Total $14.99
        """.trimIndent()

        val result = ReceiptFieldExtractor.extract(ocr)

        assertThat(result.metadata["items"]).isEqualTo("Vitamin D3: 14.99")
        assertThat(result.metadata["total"]).isEqualTo("14.99")
    }

    @Test
    fun `quickScore never returns zero-keyword experiences even with top frequency bonus`() {
        val scores = ExperienceKeywordLibrary.quickScore(
            ocrText = "completely unrelated gibberish xyzzy plugh",
            frequencyBonus = mapOf(
                "groceries" to 500,
                "dining" to 400,
                "pharmacy" to 300
            ),
            topN = 5
        )

        assertThat(scores).isEmpty()
    }

    @Test
    fun `quickScore applies frequency bonus only when keywords actually match`() {
        val scores = ExperienceKeywordLibrary.quickScore(
            ocrText = "CVS pharmacy prescription refill medication",
            frequencyBonus = mapOf(
                "groceries" to 999,
                "pharmacy" to 10
            ),
            topN = 5
        )

        assertThat(scores).isNotEmpty()
        assertThat(scores.none { it.experienceId == "groceries" }).isTrue()
        assertThat(scores.all { it.matchedKeywords.isNotEmpty() }).isTrue()
    }
}
