package com.yapdictate.android.core

/** What somebody wrote, the way it's read to you. */
object Spoken {
    private val link = Regex("(?i)\\b(?:https?://|www\\.)\\S+")
    private const val MOST = 600

    /** Null if there's nothing in it to be said. */
    fun of(text: String): String? {
        val said = text.replace(link, " a link ").replace(Regex("\\s+"), " ").trim()
        if (said.none { it.isLetterOrDigit() || it.isSurrogate() }) return null
        if (said.length <= MOST) return said
        return said.take(MOST).substringBeforeLast(' ') + ", and more"
    }

    /** Written in its own letters. In ours, a voice for them couldn't read it. */
    fun isHindi(text: String): Boolean = text.count { it in 'ऀ'..'ॿ' } * 2 > text.count { it.isLetter() }
}
