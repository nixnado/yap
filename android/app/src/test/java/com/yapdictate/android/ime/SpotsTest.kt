package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Rect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SpotsTest {
    @Test fun theyAreInTheMiddleHoweverManyThereAre() {
        for (count in 1..9) {
            val spots = Spots(left = 10f, width = 900f, count = count, widest = 140f)
            assertEquals("$count", 460f, (spots.at(0) + spots.at(count - 1)) / 2, 0.01f)
            assertTrue("$count fit", spots.at(0) - spots.each / 2 >= 9.99f && spots.at(count - 1) + spots.each / 2 <= 910.01f)
        }
    }

    @Test fun theOneUnderTheFinger() {
        val spots = Spots(0f, 900f, 3, 100f)
        for (i in 0 until 3) for (by in listOf(-49f, 0f, 49f)) assertEquals(i, spots.under(spots.at(i) + by))
        assertEquals("off the left end", -1, spots.under(spots.at(0) - 51f))
        assertEquals("off the right end", -1, spots.under(spots.at(2) + 51f))
    }

    @Test fun nobodyIsNowhere() = assertEquals(-1, Spots(0f, 900f, 0, 100f).under(450f))

    // ---------- keys beside the camera ----------

    private val key = Rect(10f, 100f, 210f, 180f)

    @Test fun aKeyClearOfTheCameraIsLeftAlone() {
        assertEquals(0f to 0f, clearOf(key, emptyList()))
        assertEquals("the row above", 0f to 0f, clearOf(key, listOf(Rect(36f, 20f, 117f, 100f))))
        assertEquals("the next key", 0f to 0f, clearOf(key, listOf(Rect(210f, 100f, 290f, 180f))))
    }

    @Test fun theLetterGoesWhereTheMostIsLeft() {
        assertEquals("camera on the left", 107f to 0f, clearOf(key, listOf(Rect(36f, 110f, 117f, 190f))))
        assertEquals("and on the right", 0f to 107f, clearOf(key, listOf(Rect(103f, 110f, 184f, 190f))))
        val (left, right) = clearOf(key, listOf(Rect(0f, 0f, 400f, 400f)))
        assertTrue("never pushed off the key", left + right <= 160f)
    }
}
