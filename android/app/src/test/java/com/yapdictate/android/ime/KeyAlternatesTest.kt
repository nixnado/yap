package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyAlternatesTest {
    private val qwerty = LetterLayout.QWERTY

    @Test fun theDigitStillComesFirst() {
        assertEquals(listOf("3", "é", "è", "ê", "ë", "ē", "ė", "ę"), qwerty.held('e'))
        assertEquals("1", qwerty.held('q').first())
        assertEquals("0", qwerty.held('p').first())
    }

    @Test fun accentsFollowShift() {
        assertEquals("À", KeyAlternates.of('a', upper = true).first())
        assertEquals("a capital sharp s would be two letters", "ß", KeyAlternates.of('s', upper = true).first())
    }

    @Test fun everyLetterHasSomethingToHoldFor() {
        for (c in 'a'..'z') assertTrue("$c", qwerty.held(c).isNotEmpty())
        for (c in 'a'..'z') assertFalse("$c offers itself", c.toString() in qwerty.held(c))
        // Any more and they'd be too narrow to slide between on a small phone.
        for (c in 'a'..'z') assertTrue("$c", qwerty.held(c).size <= 9)
        assertEquals("all of o's on a narrow screen", 320f, trayItem(9, 320f, 1f) * 9 + 24f, 0.01f)
    }

    @Test fun flicks() {
        assertEquals("1", qwerty.flick('q'))
        assertEquals("@", qwerty.flick('a'))
        assertEquals("!", qwerty.flick('z'))
        assertNull(qwerty.flick('.'))
        val row = 60f * 3
        assertTrue(KeyAlternates.isFlick(4f, 90f, 3f, row))
        assertFalse("a wobble", KeyAlternates.isFlick(0f, 40f, 3f, row))
        assertFalse("off to the side", KeyAlternates.isFlick(90f, 90f, 3f, row))
        assertFalse("on the next row already", KeyAlternates.isFlick(0f, 200f, 3f, row))
    }
}
