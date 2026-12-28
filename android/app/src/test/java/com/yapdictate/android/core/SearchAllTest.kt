package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SearchAllTest {
    private val now = 1_800_000_000_000L
    private val day = 24 * 3_600_000L
    private var n = 0
    private fun item(text: String, where: Found = Found.SAID, daysAgo: Int = 0, title: String = "", who: String = "") = Searchable(where, "${n++}", text, now - daysAgo * day, title, who)
    private fun search(query: String, vararg items: Searchable, each: Int = 5) = SearchAll.search(query, items.asSequence(), now, each = each)
    private fun texts(groups: List<HitGroup>) = groups.flatMap { g -> g.hits.map { it.item.text } }

    @Test fun everyWordHasToBeThereAndBeginsAWord() {
        val a = item("the budget for the garden")
        val b = item("a budget meeting")
        assertEquals(listOf(a.text), texts(search("bud gard", a, b)))
        assertEquals(emptyList<String>(), texts(search("udget", a, b)))
        assertEquals(emptyList<String>(), texts(search("  ?! ", a, b)))
    }

    @Test fun accentsAndCapitalsDontMatter() {
        assertEquals(1, texts(search("cafe zoe", item("Meet ZOË at the Café"))).size)
        assertEquals(1, texts(search("CAFÉ", item("the cafe"))).size)
    }

    @Test fun titlesComeFirstThenPhrasesThenWhatsNew() {
        val old = item("paint the fence", daysAgo = 300)
        val apart = item("the fence needs paint", daysAgo = 299)
        val new = item("paint the wall and a fence", daysAgo = 0)
        val titled = item("two coats", title = "Paint the fence", daysAgo = 300)
        assertEquals(listOf(titled.text, old.text, new.text, apart.text), texts(search("paint the fence", apart, new, old, titled)))
    }

    @Test fun findsAreGroupedAndCountedInFull() {
        val said = (1..9).map { item("tea number $it") }
        val groups = SearchAll.search("tea", (said + item("green tea", Found.NOTES)).asSequence(), now)
        assertEquals(listOf(Found.SAID to 9, Found.NOTES to 1), groups.map { it.where to it.total })
        assertEquals(5, groups[0].hits.size)
        assertEquals(listOf(Found.NOTES), SearchAll.search("tea", (said + item("green tea", Found.NOTES)).asSequence(), now, only = Found.NOTES).map { it.where })
    }

    @Test fun aLongTextIsShownAroundTheWord() {
        val text = "one two three ".repeat(40) + "then the Lighthouse came up. " + "four five six ".repeat(40)
        val hit = search("light", item(text)).single().hits.single()
        assertTrue(hit.shown, hit.shown.startsWith("…") && hit.shown.endsWith("…") && hit.shown.length < 160)
        assertEquals("Light", hit.shown.substring(hit.marks.single()))
    }

    @Test fun marksAreWhereTheWordsAre() {
        val hit = search("e", item("Émile, eat\n\nevery egg")).single().hits.single()
        assertEquals("Émile, eat every egg", hit.shown)
        assertEquals(listOf(0, 7, 11, 17), hit.marks.map { it.first })
    }

    @Test fun whoSaidItCounts() {
        assertEquals(1, texts(search("kim garden", item("in the garden", who = "Kim"))).size)
    }
}
