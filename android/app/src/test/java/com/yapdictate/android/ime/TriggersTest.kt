package com.yapdictate.android.ime

import com.yapdictate.android.core.YapSnippet
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale

class TriggersTest {
    /** A Thursday, at half past four in the afternoon. */
    private val lastDay = ZonedDateTime.of(2026, 12, 31, 16, 30, 0, 0, ZoneId.of("America/New_York"))
    private fun dates(tag: String = "en-US", hours24: Boolean? = null) = Triggers(locale = Locale.forLanguageTag(tag), hours24 = hours24)

    @Test fun datesAreWrittenOut() {
        val dates = dates()
        assertEquals("Dec 31, 2026", dates.of("/today", lastDay))
        assertEquals("Jan 1, 2027", dates.of("/TMRW", lastDay))
        assertEquals("4:30 PM", dates.of("/time", lastDay))
        assertEquals("Dec 27, 2026 – Jan 2, 2027", dates.of("/week", lastDay))
        assertEquals("Dec 20 – Dec 26, 2026", dates.of("/week", lastDay.minusDays(9)))
        assertEquals("Dec 31, 2026, 4:30 PM", dates.of("/now", lastDay))
        assertNull(dates.of("/tomorrowish", lastDay))
        for (name in Triggers.DATES) assertTrue(name, dates.of(name, lastDay)!!.isNotEmpty())
    }

    @Test fun inThePhonesOwnWay() {
        assertEquals("31.12.2026", dates("de-DE").of("/today", lastDay))
        assertEquals("16:30", dates("de-DE").of("/time", lastDay))
        assertEquals("weeks begin on Monday there", "21.12. – 27.12.2026", dates("de-DE").of("/week", lastDay.minusDays(9)))
        assertEquals("the phone's setting goes before the language", "16:30", dates(hours24 = true).of("/time", lastDay))
        assertEquals("Dec 31, 2026, 16:30", dates(hours24 = true).of("/now", lastDay))
        assertEquals("4:30 PM", dates("de-DE", hours24 = false).of("/time", lastDay).let { it!!.uppercase() })
    }

    @Test fun aDayWithoutItsYear() {
        for ((whole, short) in mapOf(
            "MMM d, y" to "MMM d", "d MMM y" to "d MMM", "dd.MM.y" to "dd.MM.", "y/MM/dd" to "MM/dd", "y年M月d日" to "M月d日", "y. M. d." to "M. d.",
            "d 'de' MMM 'de' y" to "d 'de' MMM", "d MMM y 'г'." to "d MMM", "y. 'gada' d. MMM" to "d. MMM", "dd-MMM-y" to "dd-MMM", "MMM y d" to "MMM y d",
        )) assertEquals(whole, short, Triggers.yearless(whole))
        for (locale in Locale.getAvailableLocales()) for (name in Triggers.DATES) assertTrue("$locale $name", Triggers(locale = locale).of(name, lastDay)!!.length > 3)
    }

    private fun yours(vararg own: Pair<String, String>) = Triggers(own.map { (t, e) -> YapSnippet(trigger = t, expansion = e) }, Locale.US)

    @Test fun yourOwn() {
        val yours = yours(";addr" to "1 Main St\nSpringfield", ";Sig" to "– R", "bad one" to "x", "" to "y", "/time" to "teatime", "omw" to "On my way!", ";sig" to "second", "gone" to "")
        assertEquals(Triggers.Found(";addr", "1 Main St\nSpringfield"), yours.before("ship to ;addr"))
        assertEquals("the first of two, as when you say them", Triggers.Found(";SIG", "– R"), yours.before(";SIG"))
        assertEquals("yours go first", "teatime", yours.of("/time"))
        assertEquals("On my way!", yours.of("omw"))
        for (text in listOf("and/today", "/usr/now", "x;addr", "/today ", "", "bad one", "one", "gone", "a".repeat(40) + "omw")) assertNull(text, yours.before(text))
        assertNull(Triggers(listOf(YapSnippet(trigger = "omw", expansion = "On my way!", isDeleted = true))).of("omw"))
        assertNull("it would only be itself again", yours("omw" to "omw").before("omw"))
    }
}
