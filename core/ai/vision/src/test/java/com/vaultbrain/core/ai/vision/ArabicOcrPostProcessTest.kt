package com.vaultbrain.core.ai.vision

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.ai.vision.ArabicOcrPostProcess.Box
import com.vaultbrain.core.ai.vision.ArabicOcrPostProcess.RecognizedLine
import org.junit.Test

class ArabicOcrPostProcessTest {

    @Test
    fun `detector input keeps aspect ratio within 960 and multiples of 32`() {
        assertThat(ArabicOcrPostProcess.detectorInputSize(1000, 330)).isEqualTo(960 to 320)
        assertThat(ArabicOcrPostProcess.detectorInputSize(400, 300)).isEqualTo(416 to 288)
        assertThat(ArabicOcrPostProcess.detectorInputSize(10, 10)).isEqualTo(32 to 32)
    }

    @Test
    fun `probability map yields one box per confident region mapped to source pixels`() {
        val w = 20
        val h = 10
        val map = FloatArray(w * h)
        fun fill(x0: Int, y0: Int, x1: Int, y1: Int, v: Float) {
            for (y in y0 until y1) for (x in x0 until x1) map[y * w + x] = v
        }
        fill(2, 2, 12, 6, 0.95f) // confident text region
        fill(15, 1, 19, 9, 0.4f) // above threshold but below box threshold
        val boxes = ArabicOcrPostProcess.boxesFromProbabilityMap(map, w, h, sourceWidth = 200, sourceHeight = 100)

        assertThat(boxes).hasSize(1)
        val box = boxes.single()
        assertThat(box.score).isWithin(1e-4f).of(0.95f)
        // 10x4 region, unclip distance 10*4*1.5/(2*14) ≈ 2.14 map pixels, scaled x10.
        assertThat(box.left).isWithin(0.1f).of(0f)
        assertThat(box.top).isWithin(0.1f).of(0f)
        assertThat(box.right).isWithin(0.2f).of(141.4f)
        assertThat(box.bottom).isWithin(0.2f).of(81.4f)
    }

    @Test
    fun `tiny specks are ignored`() {
        val map = FloatArray(100).also { it[55] = 0.99f }
        assertThat(ArabicOcrPostProcess.boxesFromProbabilityMap(map, 10, 10, 10, 10)).isEmpty()
    }

    @Test
    fun `ctc decoding collapses repeats and drops blanks, last class is a space`() {
        val dictionary = listOf("a", "b")
        val classes = 4 // blank, a, b, space
        fun step(best: Int) = FloatArray(classes) { if (it == best) 0.9f else 0.03f }
        val steps = listOf(1, 1, 0, 1, 3, 2, 2, 0)
        val output = steps.map(::step).reduce { acc, f -> acc + f }

        val (text, confidence) = ArabicOcrPostProcess.ctcDecode(output, steps.size, classes, dictionary)

        assertThat(text).isEqualTo("aa b")
        assertThat(confidence).isWithin(1e-4f).of(0.9f)
    }

    @Test
    fun `visual order from the recognizer becomes reading order`() {
        // Exact recognizer outputs for rendered test lines.
        assertThat(ArabicOcrPostProcess.toLogicalOrder("ءابرهك ةروتاف")).isEqualTo("فاتورة كهرباء")
        assertThat(ArabicOcrPostProcess.toLogicalOrder("ةيبط ةفصو")).isEqualTo("وصفة طبية")
        val mixed = ArabicOcrPostProcess.toLogicalOrder("AED 240 غلبملا")
        assertThat(mixed).contains("المبلغ")
        assertThat(mixed).contains("AED 240")
    }

    @Test
    fun `lines group by row, read right to left, and keep only confident Arabic`() {
        fun piece(left: Float, top: Float, text: String, confidence: Float = 0.95f) =
            RecognizedLine(Box(left, top, left + 100f, top + 40f, 0.9f), text, confidence)

        val lines = ArabicOcrPostProcess.arabicLines(
            listOf(
                piece(500f, 100f, "طبية"),
                piece(620f, 104f, "وصفة"), // same row, further right: read first
                piece(600f, 20f, "فاتورة كهرباء"),
                piece(100f, 200f, "AED 240"), // Latin only: left to ML Kit
                piece(600f, 300f, "غير واضح", confidence = 0.3f) // too uncertain
            )
        )

        assertThat(lines).containsExactly("فاتورة كهرباء", "وصفة طبية").inOrder()
    }

    @Test
    fun `merge appends new Arabic lines after the Latin text without duplicates`() {
        val merged = ArabicOcrPostProcess.merge("DEWA\nAED 240", listOf("فاتورة كهرباء", "AED 240"))
        assertThat(merged).isEqualTo("DEWA\nAED 240\nفاتورة كهرباء")
        assertThat(ArabicOcrPostProcess.merge("", listOf("وصفة طبية"))).isEqualTo("وصفة طبية")
        assertThat(ArabicOcrPostProcess.merge("DEWA", emptyList())).isEqualTo("DEWA")
    }
}
