package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TouchBiasTest {
    /** Three pixels to the dp, as everywhere here. The letters end at 300, the bar begins at 324. */
    private val dp = 3f
    private val gap = 8 * dp
    private val space = Rect(300f, 324f, 800f, 470f)
    private val edge = 312f

    /** Whether a finger there is on the bar, going by the nearest key. */
    private fun onBar(y: Float, word: WordSoFar, x: Float = 500f, gap: Float = this.gap): Boolean {
        val p = TouchBias.settled(Offset(x, y), space, word, dp, gap)
        assertEquals("never sideways", x, p.x, 0f)
        return space.top - p.y < p.y - (space.top - gap)
    }

    @Test fun theBarRisesAfterAWholeWord() {
        for (up in 0..7) assertTrue("$up", onBar(edge - up, WordSoFar.WHOLE))
        assertTrue(onBar(edge - 2.5f * dp, WordSoFar.WHOLE))
        assertTrue("no further", !onBar(edge - 2.6f * dp, WordSoFar.WHOLE))
        for (word in listOf(WordSoFar.NONE, WordSoFar.PART)) assertTrue(!onBar(edge - 1.5f * dp, word))
        assertTrue("only over the bar itself", !onBar(edge - 1.5f * dp, WordSoFar.WHOLE, x = 200f))
    }

    @Test fun andGivesWayInTheMiddleOfOne() {
        assertTrue(!onBar(edge + 1 * dp, WordSoFar.PART))
        assertTrue(!onBar(edge + 1.4f * dp, WordSoFar.PART))
        assertTrue("no further", onBar(edge + 1.5f * dp, WordSoFar.PART))
        for (word in listOf(WordSoFar.NONE, WordSoFar.WHOLE)) assertTrue(onBar(edge + 1 * dp, word))
        val on = Offset(500f, 400f)
        for (word in WordSoFar.entries) assertEquals("on the bar is on the bar", on, TouchBias.settled(on, space, word, dp, gap))
    }

    @Test fun keysThatAreCloseTogetherKeepWhatIsTheirs() {
        val tight = 2 * dp
        val top = space.top
        assertTrue("on a letter's own cap", !onBar(top - tight - 1f, WordSoFar.WHOLE, gap = tight))
        assertTrue("on the bar's own", onBar(top + 1f, WordSoFar.PART, gap = tight))
    }

    @Test fun howWordsBegin() {
        val starts = TouchBias.starts
        for (c in 'a'..'z') assertTrue("$c", starts.of(c) in NextLetters.FLOOR..0f)
        assertEquals(-2f, starts.of('t'), 0f)
        assertEquals(-6f, starts.of('x'), 0f)
        val keys = listOf('r' to Rect(0f, 0f, 100f, 150f), 't' to Rect(110f, 0f, 210f, 150f))
        assertEquals("between two keys, the one that begins more words", 't', TouchGuess.meant(Offset(103f, 75f), 'r', keys, starts, dp, gap = 10f))
        assertEquals("never from the middle of the other", 'r', TouchGuess.meant(Offset(70f, 75f), 'r', keys, starts, dp, gap = 10f))
    }
}
