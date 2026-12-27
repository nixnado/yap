package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class KaomojiTest {
    @Test fun theList() {
        val all = Kaomojis.all
        assertEquals(126, all.size)
        assertEquals("each only once", all.size, all.map { it.text }.toSet().size)
        for (group in KaomojiGroup.entries) assertTrue(group.title, Kaomojis.of(group).isNotEmpty())
        val signs = all.filter { !it.group.isFace }.map { it.text }
        for (sign in listOf("→", "←", "—", "⌘", "⌥", "✓", "✗", "·", "°", "±")) assertTrue(sign, sign in signs)
        assertTrue(all.all { it.name.isNotBlank() && it.text == it.text.trim() })
        assertEquals("\\(^o^)/", all.first { it.name == "Arms up" }.text)
        assertEquals("( ˘ ³˘)♥", all.first { it.name == "Blowing a kiss" }.text)
    }

    @Test fun finding() {
        fun first(query: String) = Kaomojis.search(query).firstOrNull()?.text
        assertEquals("¯\\_(ツ)_/¯", first("shrug"))
        assertEquals("⌘", first("cmd"))
        assertEquals("a face finds itself", listOf("ʕ•ᴥ•ʔ"), Kaomojis.search(" ʕ•ᴥ•ʔ ").map { it.text })
        assertEquals("↗", first("Up-Right"))
        assertEquals("words apart", "↩", first("arrow return"))
        assertEquals("by its group", Kaomojis.of(KaomojiGroup.CURRENCY).map { it.text }, Kaomojis.search("currency").map { it.text })
        assertEquals("one letter only begins a word", emptyList<String>(), Kaomojis.search("x").filter { " x" !in it.phrases.joinToString("") }.map { it.text })
        for (nothing in listOf("", "  ", "?!", "qqq", "shrug qqq")) assertEquals(nothing, 0, Kaomojis.search(nothing).size)
        assertEquals(2, Kaomojis.search("arrow", limit = 2).size)
    }
}
