package com.yapdictate.android.camera

/** Words read off a picture, put back together the way they were written. */
object ReadWords {
    /** Longer than this on average, but for the last, and the lines only end where the paper did. */
    private const val PROSE = 26

    /** [blocks] are what stands together, each with its lines from top to bottom. */
    fun tidy(blocks: List<List<String>>): String = blocks.mapNotNull { lines ->
        val clean = lines.map { it.trim() }.filter { it.isNotEmpty() }
        if (clean.isEmpty()) null else if (clean.size == 1 || clean.dropLast(1).sumOf { it.length } / (clean.size - 1) < PROSE) clean.joinToString("\n") else clean.reduce(::joined)
    }.joinToString("\n\n")

    /** A word cut in two at the end of a line is one again. */
    private fun joined(a: String, b: String): String =
        if (a.length > 1 && a.last() == '-' && a[a.length - 2].isLetter() && b.first().isLowerCase()) a.dropLast(1) + b
        // A capital where no sentence has ended begins something else, unless it's you.
        else if (b.first().isUpperCase() && a.last().isLetterOrDigit() && b.substringBefore(' ').substringBefore('\'') != "I") "$a\n$b"
        else "$a $b"

    fun hindi(text: String): Int = text.count { it in 'ऀ'..'ॿ' }
}
