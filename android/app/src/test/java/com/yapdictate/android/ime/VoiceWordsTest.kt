package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VoiceWordsTest {
    @Test fun digits() {
        assertEquals("415", VoiceWords.digits("four one five"))
        assertEquals("23", VoiceWords.digits("twenty three"))
        assertEquals("23", VoiceWords.digits("twenty-three"))
        assertEquals("room 205, please", VoiceWords.digits("room two hundred and five, please"))
        assertEquals("1984", VoiceWords.digits("nineteen eighty four"))
        assertEquals("3500", VoiceWords.digits("three thousand five hundred"))
        assertEquals("1, 2", VoiceWords.digits("one, two"))
        assertEquals("4075", VoiceWords.digits("four oh seven five"))
        assertEquals("already 12 there", VoiceWords.digits("already 12 there"))
        assertEquals("nothing here", VoiceWords.digits("nothing here"))
    }

    @Test fun code() {
        assertEquals("foo.bar()", VoiceWords.symbols("foo dot bar open paren close paren"))
        assertEquals("a == b", VoiceWords.symbols("a double equals b"))
        assertEquals("users/ana_b", VoiceWords.symbols("users slash ana underscore b"))
        assertEquals("x -> y;", VoiceWords.symbols("x arrow y semicolon"))
        assertEquals("tag #news", VoiceWords.symbols("tag hashtag news"))
    }

    @Test fun emojiByName() {
        val known = mapOf("thumbs up" to "👍", "pizza" to "🍕")
        assertEquals("great 👍 and 🍕", VoiceWords.named("great thumbs up and pizza", known::get))
        assertEquals("a pause between two words isn't a name", "thumbs, up", VoiceWords.named("thumbs, up", known::get))
    }

    @Test fun onlyTheWordsSaidMeanwhile() {
        assertEquals("call me on 415 tonight", VoiceWords.apply("call me on four one five tonight", listOf(VoiceKey.DIGITS to 3..5)))
        assertEquals("reading The Quick Fox today", VoiceWords.apply("reading the quick fox today", listOf(VoiceKey.TITLE to 1..3)))
        assertEquals("past the end does no harm", "one two", VoiceWords.apply("one two", listOf(VoiceKey.DIGITS to 7..9)))
        assertEquals("one two", VoiceWords.apply("one two", emptyList()))
    }

    @Test fun pickingByVoice() {
        val offered = listOf("there", "their", "they're")
        assertEquals(1, VoiceWords.picked("Their.", offered))
        assertEquals(2, VoiceWords.picked("they're", offered))
        assertEquals(1, VoiceWords.picked("the second one", offered))
        assertEquals(1, VoiceWords.picked("Number two.", offered))
        assertEquals(2, VoiceWords.picked("pick the last one", offered))
        assertNull("a word you might well want to write", VoiceWords.picked("second", offered))
        assertNull(VoiceWords.picked("there is a lot to do", offered))
        assertNull(VoiceWords.picked("", offered))
        assertNull(VoiceWords.picked("the third one", listOf("a", "b")))
    }
}
