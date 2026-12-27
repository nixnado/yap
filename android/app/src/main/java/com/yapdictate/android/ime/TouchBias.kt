package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect

/** How the word before the cursor stands: [PART] of one, a [WHOLE] one, or nothing that's known. */
internal enum class WordSoFar { NONE, PART, WHOLE }

/** What the text says about a touch besides the next letter of a word, which is [TouchGuess]'s. */
internal object TouchBias {
    /**
     * How likely each letter is to begin a word, for [TouchGuess] while there's none yet. Counted from
     * English on the iPhone: "A" would be a certainty, and each letter on from it is a quarter less, as
     * a natural logarithm.
     */
    val starts = "JNMOQOQNJVUPNOMNYPLIPTLYMY".let { all -> NextLetters(FloatArray(26) { ('A' - all[it]) / 4f }) }

    /** How far the space bar reaches up after a whole word, and gives way in the middle of one, in dp. */
    private const val RISE = 2.5f
    private const val DROP = 1.5f

    /**
     * Where to look for the key of a finger at [p]: on the [space] bar if it came down just over its
     * edge after a whole word, on the letters if just under it in the middle of one, and otherwise
     * where it is. [gap] is the space between the two rows; the keys themselves are never given away.
     */
    fun settled(p: Offset, space: Rect, word: WordSoFar, dp: Float, gap: Float): Offset {
        if (p.x < space.left || p.x > space.right) return p
        // Below nought the finger is on the letters' side.
        val over = p.y - (space.top - gap / 2)
        return when {
            word == WordSoFar.WHOLE && over <= 0 && over >= -minOf(RISE * dp, gap / 2) -> Offset(p.x, space.top)
            word == WordSoFar.PART && over >= 0 && over < minOf(DROP * dp, gap / 2) -> Offset(p.x, space.top - gap)
            else -> p
        }
    }
}
