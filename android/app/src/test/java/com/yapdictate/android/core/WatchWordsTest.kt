package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WatchWordsTest {
    @Test fun wordsAreSplitAtCommasWithoutRepeats() {
        assertEquals(listOf("Kim", "lunch break", "urgent"), WatchWords.parse(" Kim, lunch break ;urgent\nkim,, a "))
        assertEquals(20, WatchWords.parse((1..40).joinToString { "word$it" }).size)
    }

    @Test fun onlyAWordOfItsOwnCounts() {
        assertTrue(WatchWords.mentions("Kim", "that's kim's chair"))
        assertTrue(WatchWords.mentions("lunch break", "after Lunch  break, then"))
        assertTrue(WatchWords.mentions("Zoë", "ask zoë"))
        assertTrue(WatchWords.mentions("C++", "written in C++ mostly"))
        assertFalse(WatchWords.mentions("art", "let's start"))
        assertFalse(WatchWords.mentions(" ", "anything"))
    }

    @Test fun aWordSaidOverAndOverIsMentionedOnce() {
        var now = 1_000_000L
        val words = WatchWords { now }
        assertEquals("Kim", words.heard("is Kim here", listOf("Kim", "urgent")))
        now += 10_000
        assertNull(words.heard("Kim, are you there", listOf("Kim")))
        assertEquals("urgent", words.heard("Kim, it's urgent", listOf("Kim", "urgent")))
        now += WatchWords.QUIET_MS
        assertEquals("Kim", words.heard("Kim again", listOf("Kim")))
        now -= 3_600_000
        assertEquals("Kim", words.heard("Kim, with the clock put back", listOf("Kim")))
    }

    @Test fun aLongQuoteIsCutBetweenWords() {
        assertEquals("“short”", WatchWords.quote(" short "))
        val quote = WatchWords.quote("word ".repeat(60))
        assertTrue(quote, quote.length < 116 && quote.endsWith("word…”"))
    }
}
