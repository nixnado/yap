package com.yapdictate.android.core

/** Hears the words you're waiting for go by, and mentions each no more than once a while. */
class WatchWords(private val now: () -> Long = System::currentTimeMillis) {
    private val last = HashMap<String, Long>()

    /** The first of [words] that's in [text] and wasn't mentioned just now. */
    fun heard(text: String, words: List<String>): String? = words.firstOrNull { word ->
        if (!mentions(word, text)) return@firstOrNull false
        val since = last[word.lowercase()]?.let { now() - it }
        // A clock put back mustn't keep a word quiet for hours.
        (since == null || since !in 0 until QUIET_MS).also { if (it) last[word.lowercase()] = now() }
    }

    companion object {
        const val QUIET_MS = 45_000L
        private const val MOST = 20
        private const val QUOTE = 110

        /** What was typed, as words: split at commas, without blanks, single letters or repeats. */
        fun parse(typed: String): List<String> =
            typed.split(',', ';', '\n').map { it.trim() }.filter { it.length >= 2 }.distinctBy { it.lowercase() }.take(MOST)

        /** As a word of its own: "art" isn't in "start", and "Kim" is in "Kim's". */
        fun mentions(word: String, text: String): Boolean {
            val parts = word.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
            if (parts.isEmpty()) return false
            val pattern = parts.joinToString("\\s+") { Regex.escape(it) }
            return Regex("(?<![\\p{L}\\p{N}])$pattern(?![\\p{L}\\p{N}])", RegexOption.IGNORE_CASE).containsMatchIn(text)
        }

        /** In quotation marks, and cut between words if it's long. */
        fun quote(text: String): String {
            val all = text.trim()
            if (all.length <= QUOTE) return "“$all”"
            val cut = all.take(QUOTE)
            return "“${cut.lastIndexOf(' ').let { if (it > QUOTE / 2) cut.take(it) else cut }}…”"
        }
    }
}
