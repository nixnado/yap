package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TouchGuessTest {
    /** 100 wide, 10 apart: r is 0..100, t is 110..210. */
    private val keys = listOf('r' to Rect(0f, 0f, 100f, 150f), 't' to Rect(110f, 0f, 210f, 150f))
    private fun next(vararg likely: Pair<Char, Float>) = NextLetters.from(FloatArray(26).also { for ((c, w) in likely) it[c - 'a'] = w })!!
    private fun hit(x: Float, base: Char, next: NextLetters) = TouchGuess.meant(Offset(x, 75f), base, keys, next, dp = 3f, gap = 10f)

    @Test fun theMiddleOfAKeyIsAlwaysThatKey() {
        for (x in listOf(30f, 50f, 74f)) assertEquals('r', hit(x, 'r', next('t' to 1f)))
    }

    @Test fun theEdgeGoesToWhatMakesAWord() {
        assertEquals('t', hit(98f, 'r', next('t' to 1f)))
        assertEquals('r', hit(98f, 'r', next('r' to 1f, 't' to 1f)))
        assertEquals('r', hit(112f, 't', next('r' to 1f)))
    }

    @Test fun outOfReachIsOutOfReach() {
        assertEquals("further in than it may go", 'r', hit(80f, 'r', next('t' to 1f)))
    }

    @Test fun nothingLikelierThanAnythingElse() = assertNull(NextLetters.from(FloatArray(26)))
}
