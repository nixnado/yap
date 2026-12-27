package com.yapdictate.android.ime

/** Small repairs to what's typed. All of them only decide; the keyboard does the writing. */
internal object TypingFixes {

    /** Marks that go right up against the word before them. */
    private const val CLOSE = ".,!?;:)]}%'’\"”"

    /** Whether [mark] takes the place of a space that Yap put there, not you. */
    fun eatsSpace(mark: Char): Boolean = mark in CLOSE

    // ---------- capitals ----------

    /** Look like a slip and aren't. What [capitals] leaves alone anyway isn't listed. */
    private val meant = setOf(
        "MHz", "GHz", "THz", "KHz", "MBps", "GBps", "KBps", "DMed", "DMing", "IDed", "IDing", "OKed", "OKing",
        "OAuth", "VMware", "BSc", "MSc", "BTech", "MTech", "BCom", "MCom", "BEd", "MEd", "BPharm",
        "TShirt", "TShirts", "ECommerce", "XRay", "CCed", "CCing", "OSes", "IPhone", "IPad", "IPod", "IMac", "NYc",
    )
    /** "TVs" and "PCs" are plurals of initials. These aren't. */
    private val endInS = setOf("his", "was", "its", "has", "yes", "gas", "bus")

    /**
     * [word] with its capitals put right, or null if they're fine: "THe", where Shift was let go a
     * letter too late, and "tHE", where Caps Lock was on. The second is only sure with [locked].
     */
    fun capitals(word: String, locked: Boolean = false, known: (String) -> Boolean = { false }): String? {
        if (word.length < 2 || word in meant || known(word) || !word.all { it.isLetter() || it == '\'' }) return null
        val letters = word.filter { it.isLetter() }
        val right = word.take(1).uppercase() + word.drop(1).lowercase()
        if (locked && letters.length >= 2 && letters[0].isLowerCase() && letters.drop(1).all { it.isUpperCase() }) return right
        if (word.length < 3 || !word[0].isUpperCase() || !word[1].isUpperCase() || !word[2].isLowerCase()) return null
        if (letters.drop(2).any { it.isUpperCase() }) return null
        if (word.length == 3 && word[2] == 's' && word.lowercase() !in endInS) return null
        return right
    }

    // ---------- what's selected ----------

    private val small = setOf("a", "an", "the", "and", "or", "but", "nor", "of", "to", "in", "on", "at", "by", "for", "from", "with", "as")

    /** "hello there" → "Hello There" → "HELLO THERE" → "hello there". */
    fun nextCase(text: String): String {
        val letters = text.filter { it.isLetter() }
        return when {
            letters.isEmpty() -> text
            letters.length > 1 && letters.all { it.isUpperCase() } -> text.lowercase()
            letters.all { it.isLowerCase() } -> titled(text)
            text == titled(text.lowercase()) -> text.uppercase()
            else -> text.lowercase()
        }
    }

    /** A title's capitals: the small words stay small, except at either end. */
    fun titled(text: String): String {
        val words = Regex("\\S+").findAll(text).toList()
        val out = StringBuilder(text)
        words.forEachIndexed { i, m ->
            val at = m.range.first + m.value.indexOfFirst { it.isLetter() }.coerceAtLeast(0)
            val core = m.value.trim { !it.isLetterOrDigit() }
            val ends = i == 0 || i == words.lastIndex || words[i - 1].value.last() in ".!?:"
            // "iPhone" and "NASA" are written one way.
            val own = core.any { it.isDigit() } || core.drop(1).any { it.isUpperCase() }
            if (!own && (ends || core.lowercase() !in small)) out[at] = out[at].uppercaseChar()
        }
        return out.toString()
    }

    /** With [mark] at either end of what's said, and any space left outside. Off again if it was on. */
    fun wrapped(text: String, mark: String, close: String = mark): String {
        val core = text.trim()
        if (core.isEmpty()) return text
        val lead = text.takeWhile { it.isWhitespace() }
        val tail = text.takeLastWhile { it.isWhitespace() }
        val on = core.length > mark.length + close.length && core.startsWith(mark) && core.endsWith(close)
        return lead + (if (on) core.substring(mark.length, core.length - close.length) else mark + core + close) + tail
    }

    /** How [app] writes bold: one star in most chat apps, two wherever Markdown is meant. */
    fun boldMark(app: String): String = if (app in ONE_STAR) "*" else "**"
    private val ONE_STAR = setOf("com.whatsapp", "com.whatsapp.w4b", "com.Slack", "com.google.android.apps.dynamite", "com.google.android.apps.messaging", "com.google.android.gm")

    /** Every line a point of its own, or none of them if they all were. */
    fun bulleted(text: String): String {
        val lines = text.split('\n')
        val written = lines.filter { it.isNotBlank() }
        if (written.isEmpty()) return text
        val on = written.all { it.trimStart().startsWith("• ") }
        return lines.joinToString("\n") { if (it.isBlank()) it else if (on) it.replaceFirst("• ", "") else "• " + it.trimStart() }
    }

    // ---------- dictation as a list ----------

    private val joins = Regex("(?i)^(?:and then|and also|and|then|also|next|plus|after that)[, ]+")
    private val breaks = Regex("(?i)(?<=[.!?])\\s+|\\s*;\\s*|,\\s+(?=(?:and then|and also|then|after that)\\b)|\\s+(?=(?:and then|and also|after that)\\b)")

    /** A line for each thing said: at the ends of sentences, and where you went on to the next. */
    fun asList(text: String): String {
        val parts = text.trim().split(breaks).map { it.replace(joins, "").trim().trimEnd('.', ',') }.filter { it.isNotBlank() }
        if (parts.isEmpty()) return text
        return parts.joinToString("\n") { "• " + it.replaceFirstChar(Char::uppercaseChar) }
    }
}
