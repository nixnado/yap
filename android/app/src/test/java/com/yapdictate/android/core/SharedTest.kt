package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SharedTest {
    @Test fun aLinkIsCalledByItsPlaceOrItsSubject() {
        assertEquals(Shared("example.com", "https://www.example.com/a?b=1"), Shared.of("https://www.example.com/a?b=1", null))
        assertEquals(Shared("How to paint", "https://example.com/a"), Shared.of("https://example.com/a", "How to paint\n"))
    }

    @Test fun aShortFirstLineIsTheTitle() {
        assertEquals(Shared("Shopping", "milk\neggs"), Shared.of(" Shopping\nmilk\neggs ", null))
        assertEquals(Shared("just this", ""), Shared.of("just this", "just this"))
    }

    @Test fun longTextKeepsAllOfItself() {
        val long = "word ".repeat(60).trim()
        val shared = Shared.of(long, null)!!
        assertEquals(long, shared.body)
        assertTrue(shared.title, shared.title.endsWith("word…"))
    }

    @Test fun nothingIsNothing() {
        assertNull(Shared.of("  ", null))
        assertNull(Shared.of(null, " "))
        assertEquals("Only a name", Shared.of("", "Only a name")!!.title)
    }

    @Test fun yourLineComesFirst() {
        val shared = Shared("Title", "the rest")
        assertEquals("Title\nread this\n\nthe rest", shared.note(" read this "))
        assertEquals("Title\nthe rest", shared.note(""))
        assertEquals("read this\nTitle\nthe rest", shared.added("read this"))
    }
}
