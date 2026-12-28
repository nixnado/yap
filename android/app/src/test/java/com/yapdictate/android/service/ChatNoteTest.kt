package com.yapdictate.android.service

import com.yapdictate.android.core.ChatLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChatNoteTest {
    private fun line(from: String?, text: String = "hi", at: Long = 1) = ChatLine(from, text, at)
    private fun note(title: String? = null, group: Boolean = false, id: String? = "id-1", vararg lines: ChatLine) = ChatNote.of("chat", id, title, group, lines.toList())

    @Test fun aPrivateChatIsNamedAfterWhoWroteIt() {
        val note = note(lines = arrayOf(line("Ana", "one", 1), line(null, "two", 2), line("Ana", " ", 3)))!!
        assertEquals(ChatLink("chat", "id-1", "Ana"), note.link)
        assertEquals(listOf("one" to false, "two" to true), note.messages.map { it.text to it.mine })
    }

    /** A first name on the message, and the whole one on the chat, which isn't a group. */
    @Test fun theChatsOwnNameIsUsedIfItsTheirs() {
        assertEquals("Ana Banerjee", note("Ana Banerjee", lines = arrayOf(line("Ana")))!!.link.title)
        assertEquals("Ana", note("Ana Banerjee", lines = arrayOf(line("Ana")))!!.sender)
        assertEquals("another name isn't theirs", "Ana", note("my.account", lines = arrayOf(line("Ana")))!!.link.title)
        val nameless = note("Ana Banerjee", id = null, lines = arrayOf(line("Ana")))!!
        assertEquals("known by the name alone, it has to stay one name", ChatLink("chat", "Ana", "Ana"), nameless.link)
    }

    @Test fun withoutAnIdItGoesByTheName() = assertEquals("Ana", note(id = null, lines = arrayOf(line("Ana")))!!.link.key)

    @Test fun aGroupIsWithNobody() {
        assertNull(note("Trip", group = true, lines = arrayOf(line("Ana"), line("Ben"))))
        assertNull("even if only one has written", note("Trip", group = true, lines = arrayOf(line("Ana"))))
        assertNull(note(null, group = true, lines = arrayOf(line("Ana"), line("Ben"))))
    }

    /** Some apps call every chat a group. */
    @Test fun aGroupOfOneNamedAfterThemIsPrivate() {
        assertEquals("Ana", note("Ana", group = true, lines = arrayOf(line("Ana")))!!.link.title)
        assertEquals("Ana", note(null, group = true, lines = arrayOf(line("Ana")))!!.link.title)
    }

    @Test fun onlyYoursIsOnlyThatInAPrivateChat() {
        assertEquals(true, Said(null, false, listOf(line(null))).isOnlyYours)
        assertEquals(false, Said("Trip", true, listOf(line(null))).isOnlyYours)
        assertEquals(false, Said(null, false, listOf(line("Ana"), line(null))).isOnlyYours)
        assertEquals(false, Said(null, false, emptyList()).isOnlyYours)
    }

    @Test fun onlyYoursSaysNothingAboutWhoItIs() {
        assertNull(note(lines = arrayOf(line(null))))
        assertNull(note(lines = arrayOf(line("  "))))
        assertNull(note())
    }
}
