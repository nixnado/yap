package com.yapdictate.android.ime

/** How far one step along the space bar goes: the higher over it your finger is, the further. */
enum class LensGear(val label: String) { LETTER("Letter"), WORD("Word"), SENTENCE("Sentence") }

internal object LensSteps {
    /** The gear for a finger [up] px over where it came down; it takes a little more to go up than to stay. */
    fun gear(up: Float, dp: Float, now: LensGear): LensGear {
        val word = (if (now == LensGear.LETTER) 34f else 24f) * dp
        val sentence = (if (now == LensGear.SENTENCE) 82f else 94f) * dp
        return if (up >= sentence) LensGear.SENTENCE else if (up >= word) LensGear.WORD else LensGear.LETTER
    }

    /** Where the cursor goes from [at] in [text], [steps] of [gear] further on, or back. */
    fun move(text: String, at: Int, steps: Int, gear: LensGear): Int {
        var to = at.coerceIn(0, text.length)
        repeat(kotlin.math.abs(steps)) { to = if (steps > 0) on(text, to, gear) else back(text, to, gear) }
        return to
    }

    private fun on(text: String, at: Int, gear: LensGear): Int {
        if (at >= text.length) return text.length
        var i = at
        when (gear) {
            LensGear.LETTER -> i = next(text, at)
            LensGear.WORD -> {
                while (i < text.length && !text[i].isLetterOrDigit()) i++
                while (i < text.length && (text[i].isLetterOrDigit() || text[i] == '\'')) i++
            }
            LensGear.SENTENCE -> {
                while (i < text.length && text[i] !in ENDS) i++
                while (i < text.length && (text[i] in ENDS || text[i].isWhitespace())) i++
            }
        }
        return i
    }

    private fun back(text: String, at: Int, gear: LensGear): Int {
        if (at <= 0) return 0
        var i = at
        when (gear) {
            LensGear.LETTER -> i = at - DeleteScrubber.lastCharacter(text.substring(maxOf(0, at - 32), at)).coerceAtLeast(1)
            LensGear.WORD -> {
                while (i > 0 && !text[i - 1].isLetterOrDigit()) i--
                while (i > 0 && (text[i - 1].isLetterOrDigit() || text[i - 1] == '\'')) i--
            }
            LensGear.SENTENCE -> {
                while (i > 0 && (text[i - 1] in ENDS || text[i - 1].isWhitespace())) i--
                while (i > 0 && text[i - 1] !in ENDS) i--
                while (i < at && text[i].isWhitespace()) i++
            }
        }
        return i
    }

    /** One whole character on, however many it's made of. */
    private fun next(text: String, at: Int): Int {
        val it = java.text.BreakIterator.getCharacterInstance()
        it.setText(text.substring(at, minOf(text.length, at + 32)))
        val n = it.next()
        return if (n <= 0) minOf(text.length, at + 1) else at + n
    }

    private const val ENDS = ".!?\n"
}
