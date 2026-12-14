package com.vaultbrain.core.ai.vision

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Pure pre/post-processing for the on-device Arabic OCR pass (PaddleOCR PP-OCRv5 detector and
 * Arabic recognizer). Kept free of Android types so it is covered by JVM unit tests.
 */
object ArabicOcrPostProcess {

    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float, val score: Float) {
        val width: Float get() = right - left
        val height: Float get() = bottom - top
        val centerY: Float get() = (top + bottom) / 2f
    }

    data class RecognizedLine(val box: Box, val text: String, val confidence: Float)

    private const val LIMIT_SIDE = 960
    private const val STRIDE = 32
    const val REC_HEIGHT = 48
    const val REC_MIN_WIDTH = 320
    const val REC_MAX_WIDTH = 3200

    /** Detector input size: longest side at most 960, both sides multiples of 32. */
    fun detectorInputSize(width: Int, height: Int): Pair<Int, Int> {
        val scale = if (max(width, height) > LIMIT_SIDE) LIMIT_SIDE.toFloat() / max(width, height) else 1f
        fun snap(v: Float) = max(STRIDE, (v / STRIDE).roundToInt() * STRIDE)
        return snap(width * scale) to snap(height * scale)
    }

    /**
     * Text boxes from the detector's probability map (DB post-processing): connected regions above
     * [threshold] whose mean probability reaches [boxThreshold], grown by the unclip distance and
     * mapped back to source-image coordinates. Axis-aligned, which suits photographed documents.
     */
    fun boxesFromProbabilityMap(
        probability: FloatArray,
        mapWidth: Int,
        mapHeight: Int,
        sourceWidth: Int,
        sourceHeight: Int,
        threshold: Float = 0.3f,
        boxThreshold: Float = 0.6f,
        unclipRatio: Float = 1.5f,
        minSide: Int = 3,
        maxCandidates: Int = 1000
    ): List<Box> {
        require(probability.size == mapWidth * mapHeight) { "map size mismatch" }
        val visited = BooleanArray(probability.size)
        val stack = IntArray(probability.size)
        val boxes = ArrayList<Box>()
        for (start in probability.indices) {
            if (visited[start] || probability[start] <= threshold) continue
            var top = 0
            stack[top++] = start
            visited[start] = true
            var minX = Int.MAX_VALUE; var minY = Int.MAX_VALUE; var maxX = -1; var maxY = -1
            var sum = 0.0; var count = 0
            while (top > 0) {
                val index = stack[--top]
                val x = index % mapWidth
                val y = index / mapWidth
                sum += probability[index]; count++
                if (x < minX) minX = x
                if (x > maxX) maxX = x
                if (y < minY) minY = y
                if (y > maxY) maxY = y
                fun push(n: Int) {
                    if (!visited[n] && probability[n] > threshold) {
                        visited[n] = true
                        stack[top++] = n
                    }
                }
                if (x > 0) push(index - 1)
                if (x < mapWidth - 1) push(index + 1)
                if (y > 0) push(index - mapWidth)
                if (y < mapHeight - 1) push(index + mapWidth)
            }
            val w = maxX - minX + 1
            val h = maxY - minY + 1
            val score = (sum / count).toFloat()
            if (min(w, h) < minSide || score < boxThreshold) continue
            val distance = (w * h) * unclipRatio / (2f * (w + h))
            val sx = sourceWidth.toFloat() / mapWidth
            val sy = sourceHeight.toFloat() / mapHeight
            boxes += Box(
                left = (minX - distance).coerceAtLeast(0f) * sx,
                top = (minY - distance).coerceAtLeast(0f) * sy,
                right = (maxX + 1 + distance).coerceAtMost(mapWidth.toFloat()) * sx,
                bottom = (maxY + 1 + distance).coerceAtMost(mapHeight.toFloat()) * sy,
                score = score
            )
            if (boxes.size >= maxCandidates) break
        }
        return boxes
    }

    /** Recognizer input width for a crop, keeping its aspect ratio at height 48. */
    fun recognizerWidth(cropWidth: Int, cropHeight: Int): Int =
        ceil(REC_HEIGHT.toDouble() * cropWidth / max(1, cropHeight)).toInt().coerceIn(16, REC_MAX_WIDTH)

    /**
     * Greedy CTC decoding of the recognizer output ([steps] x [classes] probabilities). Class 0 is
     * the blank, 1..dictionary.size are dictionary entries, and dictionary.size + 1 is a space.
     * Returns the text in the model's (visual) order and the mean probability of kept characters.
     */
    fun ctcDecode(output: FloatArray, steps: Int, classes: Int, dictionary: List<String>): Pair<String, Float> {
        val text = StringBuilder()
        var confidence = 0f
        var kept = 0
        var previous = -1
        for (t in 0 until steps) {
            var best = 0
            var bestValue = output[t * classes]
            for (c in 1 until classes) {
                val v = output[t * classes + c]
                if (v > bestValue) { bestValue = v; best = c }
            }
            if (best != previous && best != 0) {
                val label = when {
                    best <= dictionary.size -> dictionary[best - 1]
                    else -> " "
                }
                text.append(label)
                confidence += bestValue
                kept++
            }
            previous = best
        }
        return text.toString() to if (kept == 0) 0f else confidence / kept
    }

    private val LATIN_RUN = Regex("[a-zA-Z0-9 :*./%+-]")

    /**
     * The Arabic recognizer reads in visual (left-to-right) order. This restores reading order the
     * way PaddleOCR does: Latin letters, digits and number punctuation stay together as runs, every
     * other character is its own unit, and the sequence of units is reversed.
     */
    fun toLogicalOrder(visual: String): String {
        val units = ArrayList<String>()
        val run = StringBuilder()
        for (ch in visual) {
            if (LATIN_RUN.matches(ch.toString())) {
                run.append(ch)
            } else {
                if (run.isNotEmpty()) { units += run.toString(); run.clear() }
                units += ch.toString()
            }
        }
        if (run.isNotEmpty()) units += run.toString()
        return units.asReversed().joinToString("").trim()
    }

    private val ARABIC_RANGES = listOf(0x0600..0x06FF, 0x0750..0x077F, 0x08A0..0x08FF, 0xFB50..0xFDFF, 0xFE70..0xFEFF)

    fun arabicLetterCount(text: String): Int = text.count { ch -> ARABIC_RANGES.any { ch.code in it } }

    /**
     * Groups recognized pieces into lines top to bottom; pieces on one line are ordered right to
     * left (Arabic reading order). Keeps only lines with Arabic letters and enough confidence:
     * Latin text is left to ML Kit, which reads it better.
     */
    fun arabicLines(pieces: List<RecognizedLine>, minConfidence: Float = 0.6f, minArabicLetters: Int = 2): List<String> {
        val kept = pieces.filter { it.confidence >= minConfidence && it.text.isNotBlank() }
            .sortedBy { it.box.centerY }
        val lines = ArrayList<MutableList<RecognizedLine>>()
        for (piece in kept) {
            val line = lines.lastOrNull()
            val reference = line?.first()?.box
            if (reference != null && kotlin.math.abs(piece.box.centerY - reference.centerY) < 0.5f * min(piece.box.height, reference.height)) {
                line.add(piece)
            } else {
                lines += mutableListOf(piece)
            }
        }
        return lines.map { line -> line.sortedByDescending { it.box.right }.joinToString(" ") { it.text.trim() } }
            .filter { arabicLetterCount(it) >= minArabicLetters }
    }

    /**
     * Adds Arabic lines to the Latin OCR text without duplicating lines it already has. The Latin
     * text stays first so existing parsers see the same input for English documents.
     */
    fun merge(latinText: String, arabicLines: List<String>): String {
        if (arabicLines.isEmpty()) return latinText
        val existing = latinText.lines().map(String::trim).toSet()
        val added = arabicLines.filter { it !in existing }
        if (added.isEmpty()) return latinText
        return listOf(latinText.trim(), added.joinToString("\n")).filter(String::isNotBlank).joinToString("\n")
    }
}
