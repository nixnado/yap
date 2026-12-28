package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Test

class LensStepsTest {
    private val text = "Hi Ana. It's late 👍 now"

    @Test fun byLetter() {
        assertEquals(1, LensSteps.move(text, 0, 1, LensGear.LETTER))
        assertEquals(0, LensSteps.move(text, 1, -1, LensGear.LETTER))
        val thumb = text.indexOf("👍")
        assertEquals("an emoji is one step", thumb + 2, LensSteps.move(text, thumb, 1, LensGear.LETTER))
        assertEquals(thumb, LensSteps.move(text, thumb + 2, -1, LensGear.LETTER))
    }

    @Test fun byWord() {
        assertEquals(2, LensSteps.move(text, 0, 1, LensGear.WORD))
        assertEquals(6, LensSteps.move(text, 0, 2, LensGear.WORD))
        assertEquals("It's is one word", 8, LensSteps.move(text, 12, -1, LensGear.WORD))
    }

    @Test fun bySentence() {
        assertEquals(8, LensSteps.move(text, 0, 1, LensGear.SENTENCE))
        assertEquals(8, LensSteps.move(text, 14, -1, LensGear.SENTENCE))
        assertEquals(0, LensSteps.move(text, 8, -1, LensGear.SENTENCE))
    }

    @Test fun neverOffTheEnds() {
        for (gear in LensGear.entries) {
            assertEquals(text.length, LensSteps.move(text, 3, 99, gear))
            assertEquals(0, LensSteps.move(text, 3, -99, gear))
        }
    }

    @Test fun higherIsFurther() {
        assertEquals(LensGear.LETTER, LensSteps.gear(20f, 1f, LensGear.LETTER))
        assertEquals(LensGear.WORD, LensSteps.gear(40f, 1f, LensGear.LETTER))
        assertEquals("it doesn't flip back at the first tremble", LensGear.WORD, LensSteps.gear(28f, 1f, LensGear.WORD))
        assertEquals(LensGear.SENTENCE, LensSteps.gear(100f, 1f, LensGear.WORD))
    }
}
