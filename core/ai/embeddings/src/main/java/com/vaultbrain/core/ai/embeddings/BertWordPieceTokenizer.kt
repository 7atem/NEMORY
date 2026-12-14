package com.vaultbrain.core.ai.embeddings

import java.text.Normalizer

/**
 * Uncased BERT WordPiece tokenizer matching Hugging Face `tokenizers` with `BertNormalizer`
 * (clean text, spaces around CJK ideographs, strip accents, lowercase), `BertPreTokenizer`
 * (split on whitespace and punctuation) and WordPiece (`##` continuations, `[UNK]`, 100-char
 * word limit). Pure Kotlin so it is covered by JVM tests against reference token ids.
 */
class BertWordPieceTokenizer(vocabulary: List<String>) {
    private val ids: Map<String, Int> = HashMap<String, Int>(vocabulary.size * 2).apply {
        vocabulary.forEachIndexed { index, token -> putIfAbsent(token, index) }
    }
    private val unknownId: Int = ids[UNKNOWN] ?: error("vocabulary has no $UNKNOWN token")

    fun tokenize(text: String): IntArray {
        val result = ArrayList<Int>()
        for (word in preTokenize(normalize(text))) {
            wordPiece(word, result)
        }
        return result.toIntArray()
    }

    internal fun normalize(text: String): String {
        val cleaned = StringBuilder(text.length)
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            when {
                cp == 0 || cp == 0xFFFD || isControl(cp) -> Unit
                isWhitespace(cp) -> cleaned.append(' ')
                isChineseChar(cp) -> cleaned.append(' ').appendCodePoint(cp).append(' ')
                else -> cleaned.appendCodePoint(cp)
            }
        }
        val decomposed = Normalizer.normalize(cleaned, Normalizer.Form.NFD)
        val stripped = StringBuilder(decomposed.length)
        var j = 0
        while (j < decomposed.length) {
            val cp = decomposed.codePointAt(j)
            j += Character.charCount(cp)
            if (Character.getType(cp) != Character.NON_SPACING_MARK.toInt()) stripped.appendCodePoint(cp)
        }
        return stripped.toString().lowercase()
    }

    internal fun preTokenize(text: String): List<String> {
        val words = ArrayList<String>()
        val current = StringBuilder()
        fun flush() {
            if (current.isNotEmpty()) { words += current.toString(); current.clear() }
        }
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            when {
                isWhitespace(cp) -> flush()
                isPunctuation(cp) -> { flush(); words += String(Character.toChars(cp)) }
                else -> current.appendCodePoint(cp)
            }
        }
        flush()
        return words
    }

    private fun wordPiece(word: String, out: MutableList<Int>) {
        if (word.codePointCount(0, word.length) > MAX_WORD_CHARS) {
            out += unknownId
            return
        }
        val pieces = ArrayList<Int>()
        var start = 0
        while (start < word.length) {
            var end = word.length
            var found = -1
            while (start < end) {
                val candidate = (if (start > 0) "##" else "") + word.substring(start, end)
                val id = ids[candidate]
                if (id != null) { found = id; break }
                end = word.offsetByCodePoints(end, -1)
            }
            if (found < 0) {
                out += unknownId
                return
            }
            pieces += found
            start = end
        }
        out += pieces
    }

    private fun isWhitespace(cp: Int): Boolean =
        cp == ' '.code || cp == '\t'.code || cp == '\n'.code || cp == '\r'.code ||
            Character.getType(cp) == Character.SPACE_SEPARATOR.toInt()

    private fun isControl(cp: Int): Boolean {
        if (cp == '\t'.code || cp == '\n'.code || cp == '\r'.code) return false
        val type = Character.getType(cp)
        return type == Character.CONTROL.toInt() || type == Character.FORMAT.toInt() ||
            type == Character.PRIVATE_USE.toInt() || type == Character.SURROGATE.toInt()
    }

    private fun isPunctuation(cp: Int): Boolean {
        if (cp in 33..47 || cp in 58..64 || cp in 91..96 || cp in 123..126) return true
        return when (Character.getType(cp)) {
            Character.CONNECTOR_PUNCTUATION.toInt(), Character.DASH_PUNCTUATION.toInt(),
            Character.START_PUNCTUATION.toInt(), Character.END_PUNCTUATION.toInt(),
            Character.INITIAL_QUOTE_PUNCTUATION.toInt(), Character.FINAL_QUOTE_PUNCTUATION.toInt(),
            Character.OTHER_PUNCTUATION.toInt() -> true
            else -> false
        }
    }

    private fun isChineseChar(cp: Int): Boolean =
        cp in 0x4E00..0x9FFF || cp in 0x3400..0x4DBF || cp in 0x20000..0x2A6DF ||
            cp in 0x2A700..0x2B73F || cp in 0x2B740..0x2B81F || cp in 0x2B820..0x2CEAF ||
            cp in 0xF900..0xFAFF || cp in 0x2F800..0x2FA1F

    private companion object {
        const val UNKNOWN = "[UNK]"
        const val MAX_WORD_CHARS = 100
    }
}
