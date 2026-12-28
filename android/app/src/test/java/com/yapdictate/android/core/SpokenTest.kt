package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SpokenTest {
    @Test fun `nobody wants an address read out`() = assertEquals("Look at a link before six", Spoken.of("Look at https://example.com/a?b=c&d=e before\nsix"))
    @Test fun `nothing to say, nothing said`() { assertNull(Spoken.of("...")); assertNull(Spoken.of(" ")) }
    @Test fun `a very long one ends somewhere`() { val s = Spoken.of("word ".repeat(400))!!; assertTrue(s.length < 620); assertTrue(s.endsWith("word, and more")) }
    @Test fun `it knows Hindi by its letters`() { assertTrue(Spoken.isHindi("कल मिलते हैं")); assertFalse(Spoken.isHindi("see you kal")) }
}
