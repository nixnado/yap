package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Test

class LinkCleanerTest {
    @Test fun trackersGoAndAllElseStays() {
        val links = mapOf(
            "https://x.com/a?utm_source=n&utm_medium=e" to "https://x.com/a",
            "https://x.com/a?id=5&utm_source=n&b=c%20d" to "https://x.com/a?id=5&b=c%20d",
            "https://x.com/a?utm_source=n&id=5#part-2" to "https://x.com/a?id=5#part-2",
            "https://x.com/a?fbclid=1#top" to "https://x.com/a#top",
            "https://youtu.be/abc?si=XyZ&t=42" to "https://youtu.be/abc?t=42",
            "https://www.instagram.com/p/x/?igsh=abc==" to "https://www.instagram.com/p/x/",
            "https://x.com/?gclid=1&mc_cid=2&mc_eid=3&ref_src=4&q=a+b" to "https://x.com/?q=a+b",
            "HTTPS://X.com/?UTM_Source=a&Q=1" to "HTTPS://X.com/?Q=1",
            "https://x.com/?utm%5Fsource=a&q=1" to "https://x.com/?q=1",
        )
        for ((dirty, clean) in links) {
            assertEquals(clean, LinkCleaner.cleanLink(dirty))
            assertEquals(clean, LinkCleaner.clean(dirty))
        }
    }

    @Test fun nothingToTakeOut() {
        for (link in listOf(
            "https://x.com/a", "https://x.com/a?", "https://x.com/?q=utm_source", "https://x.com/?site=1&mysi=2&utm=3",
            "https://x.com/#/route?utm_source=a", "https://x.com/?a=1&&b=2", "https://x.com/?r=https%3A%2F%2Fy.com%3Futm_source%3D1",
            "mailto:a@b.com?utm_source=1", "x.com?utm_source=1", "", "https://x.com/?100%=1&%zz=2",
        )) {
            assertEquals(link, LinkCleaner.cleanLink(link))
            assertEquals(link, LinkCleaner.clean(link))
        }
    }

    @Test fun linksInsideText() {
        assertEquals("See https://x.com/a. And (https://y.com/b), ok?", LinkCleaner.clean("See https://x.com/a?utm_source=n. And (https://y.com/b?fbclid=1), ok?"))
        assertEquals("[a](https://x.com/A_(b))\nhttp://z.com?q=1", LinkCleaner.clean("[a](https://x.com/A_(b)?si=1)\nhttp://z.com?q=1&si=2"))
        assertEquals("“https://x.com/a” costs $5\\", LinkCleaner.clean("“https://x.com/a?si=1” costs $5\\"))
        assertEquals("utm_source=1 http is a word", LinkCleaner.clean("utm_source=1 http is a word"))
    }
}
