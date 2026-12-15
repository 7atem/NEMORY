package com.vaultbrain.shared.embeddings

/**
 * Canonical decomposition (Unicode NFD). The only platform-specific step of tokenization:
 * `java.text.Normalizer` on Android, `NSString.decomposedStringWithCanonicalMapping` on iOS.
 */
internal expect fun canonicalDecomposition(text: String): String

/**
 * Uncased BERT WordPiece tokenizer matching Hugging Face `tokenizers` with `BertNormalizer`
 * (clean text, spaces around CJK ideographs, strip accents, lowercase), `BertPreTokenizer`
 * (split on whitespace and punctuation) and WordPiece (`##` continuations, `[UNK]`, 100-character
 * word limit). Common code so Android and iOS embed text identically; tests compare it with
 * token ids from the reference tokenizer.
 */
class BertWordPieceTokenizer(vocabulary: List<String>) {
    private val ids: Map<String, Int> = HashMap<String, Int>(vocabulary.size * 2).apply {
        vocabulary.forEachIndexed { index, token -> if (token !in this) put(token, index) }
    }
    private val unknownId: Int = ids[UNKNOWN] ?: error("vocabulary has no $UNKNOWN token")

    fun tokenize(text: String): IntArray {
        val result = ArrayList<Int>()
        for (word in preTokenize(normalize(text))) wordPiece(word, result)
        return result.toIntArray()
    }

    internal fun normalize(text: String): String {
        val cleaned = StringBuilder(text.length)
        for (symbol in symbols(text)) {
            when {
                symbol == "\u0000" || symbol == "�" || isControl(symbol) -> Unit
                isWhitespace(symbol) -> cleaned.append(' ')
                isChineseChar(symbol) -> cleaned.append(' ').append(symbol).append(' ')
                else -> cleaned.append(symbol)
            }
        }
        val stripped = StringBuilder(cleaned.length)
        for (ch in canonicalDecomposition(cleaned.toString())) {
            if (ch.category != CharCategory.NON_SPACING_MARK) stripped.append(ch)
        }
        return stripped.toString().lowercase()
    }

    internal fun preTokenize(text: String): List<String> {
        val words = ArrayList<String>()
        val current = StringBuilder()
        fun flush() {
            if (current.isNotEmpty()) {
                words += current.toString()
                current.clear()
            }
        }
        for (symbol in symbols(text)) {
            when {
                isWhitespace(symbol) -> flush()
                isPunctuation(symbol) -> { flush(); words += symbol }
                else -> current.append(symbol)
            }
        }
        flush()
        return words
    }

    private fun wordPiece(word: String, out: MutableList<Int>) {
        val chars = symbols(word)
        if (chars.size > MAX_WORD_CHARS) {
            out += unknownId
            return
        }
        val pieces = ArrayList<Int>()
        var start = 0
        while (start < chars.size) {
            var end = chars.size
            var found = -1
            while (start < end) {
                val piece = chars.subList(start, end).joinToString("")
                val id = ids[if (start > 0) "##$piece" else piece]
                if (id != null) {
                    found = id
                    break
                }
                end--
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

    private companion object {
        const val UNKNOWN = "[UNK]"
        const val MAX_WORD_CHARS = 100

        /** Splits text into code points (surrogate pairs kept together). */
        fun symbols(text: String): List<String> {
            val result = ArrayList<String>(text.length)
            var i = 0
            while (i < text.length) {
                val ch = text[i]
                if (ch.isHighSurrogate() && i + 1 < text.length && text[i + 1].isLowSurrogate()) {
                    result += text.substring(i, i + 2)
                    i += 2
                } else {
                    result += ch.toString()
                    i++
                }
            }
            return result
        }

        fun isWhitespace(symbol: String): Boolean {
            if (symbol.length != 1) return false
            val ch = symbol[0]
            return ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' ||
                ch.category == CharCategory.SPACE_SEPARATOR
        }

        fun isControl(symbol: String): Boolean {
            if (symbol.length != 1) return false
            val ch = symbol[0]
            if (ch == '\t' || ch == '\n' || ch == '\r') return false
            return when (ch.category) {
                CharCategory.CONTROL, CharCategory.FORMAT, CharCategory.PRIVATE_USE,
                CharCategory.SURROGATE, CharCategory.UNASSIGNED -> true
                else -> false
            }
        }

        fun isPunctuation(symbol: String): Boolean {
            if (symbol.length != 1) return false
            val code = symbol[0].code
            if (code in 33..47 || code in 58..64 || code in 91..96 || code in 123..126) return true
            return when (symbol[0].category) {
                CharCategory.CONNECTOR_PUNCTUATION, CharCategory.DASH_PUNCTUATION,
                CharCategory.START_PUNCTUATION, CharCategory.END_PUNCTUATION,
                CharCategory.INITIAL_QUOTE_PUNCTUATION, CharCategory.FINAL_QUOTE_PUNCTUATION,
                CharCategory.OTHER_PUNCTUATION -> true
                else -> false
            }
        }

        fun isChineseChar(symbol: String): Boolean {
            if (symbol.length != 1) return false
            val code = symbol[0].code
            return code in 0x4E00..0x9FFF || code in 0x3400..0x4DBF || code in 0xF900..0xFAFF
        }
    }
}
