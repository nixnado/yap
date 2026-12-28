package com.yapdictate.android.service

import com.yapdictate.android.core.ChatLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatWaysTest {
    private data class Button(val label: String, val leadsTo: String)
    private val ways = ChatWays<Button, String> { it.leadsTo }
    private val ana = ChatLink("app", "a", "Ana")
    private val ben = ChatLink("app", "b", "Ben")

    @Test fun aChatIsAnsweredByItsOwnButton() {
        ways.learn("app", ana, listOf(Button("Reply", "to-a")), "open-a")
        ways.learn("app", ben, listOf(Button("Reply", "to-b")), "open-b")
        assertEquals("to-a", ways.reply(ana)!!.leadsTo)
        assertEquals("to-b", ways.reply(ben)!!.leadsTo)
        assertEquals("open-a", ways.open(ana))
    }

    @Test fun aNotificationWithoutAButtonLeavesTheLastOne() {
        ways.learn("app", ana, listOf(Button("Reply", "to-a")), "open-a")
        ways.learn("app", ana, emptyList(), null)
        assertEquals("to-a", ways.reply(ana)!!.leadsTo)
        assertEquals("open-a", ways.open(ana))
        assertFalse(ways.neverReplies(ana))
    }

    /** What you write to Ana must never reach Ben. */
    @Test fun aButtonThatNowLeadsToSomebodyElseIsLetGoOf() {
        ways.learn("app", ana, listOf(Button("Reply", "same")), "open")
        ways.learn("app", ben, listOf(Button("Reply", "same")), "open")
        assertNull(ways.reply(ana))
        assertNull(ways.open(ana))
        assertEquals("same", ways.reply(ben)!!.leadsTo)
        assertFalse("she may write again", ways.neverReplies(ana))
        // And not for a watch's button, or in a group, which isn't a chat of anybody's.
        ways.learn("app", null, listOf(Button("Other", "x"), Button("Reply", "same")), null)
        assertNull(ways.reply(ben))
    }

    @Test fun anotherAppsButtonsAreItsOwn() {
        ways.learn("app", ana, listOf(Button("Reply", "same")), "open")
        ways.learn("other", ChatLink("other", "a", "Ana"), listOf(Button("Reply", "same")), "open")
        assertEquals("same", ways.reply(ana)!!.leadsTo)
    }

    @Test fun someNeverHaveOne() {
        assertFalse("nothing is known of it yet", ways.neverReplies(ana))
        ways.learn("app", ana, emptyList(), "open-a")
        assertTrue(ways.neverReplies(ana))
        ways.learn("app", ana, listOf(Button("Reply", "to-a")), "open-a")
        ways.withdrawn(ana)
        assertNull(ways.reply(ana))
        assertEquals("open-a", ways.open(ana))
        assertFalse(ways.neverReplies(ana))
    }

    /** You answered one you had cleared, and it's back with only your words in it. */
    @Test fun onlyYourWordsAreStillInTheirChat() {
        val toAna = listOf(Button("Reply", "to-a"))
        ways.learn("app", ana, toAna, "open-a")
        ways.put("place-1", ana)
        assertEquals(ana, ways.yours("place-1", "app", null, toAna))
        assertEquals("its id says so wherever it is", ana, ways.yours("place-9", "app", "a", toAna))
        assertNull("another place, and no id", ways.yours("place-9", "app", null, toAna))
        assertNull("another id", ways.yours("place-1", "app", "b", toAna))
        assertNull("another button", ways.yours("place-1", "app", null, listOf(Button("Reply", "to-b"))))
        assertNull("another app", ways.yours("place-1", "other", null, toAna))
    }

    /** An app with one place and one button for every chat: it's whoever was there last. */
    @Test fun whoeverWasThereLastIsWhoItsWith() {
        val same = listOf(Button("Reply", "same"))
        ways.learn("app", ana, same, "open"); ways.put("place", ana)
        ways.learn("app", ben, same, "open"); ways.put("place", ben)
        assertEquals(ben, ways.yours("place", "app", null, same))
        // Then a group.
        ways.learn("app", null, same, "open"); ways.put("place", null)
        assertNull(ways.yours("place", "app", null, same))
    }

    @Test fun onlySoManyAreHeld() {
        ways.learn("app", ana, listOf(Button("Reply", "to-a")), null)
        for (i in 0 until 200) ways.learn("app", ChatLink("app", "$i", "$i"), listOf(Button("Reply", "to-$i")), null)
        assertNull(ways.reply(ana))
        assertEquals("to-199", ways.reply(ChatLink("app", "199", ""))!!.leadsTo)
    }

    /** Some apps leave the chat's id off now and then. */
    @Test fun theSamePlaceAndNameIsTheSameChat() {
        val nameless = ChatLink("app", "Ana", "Ana")
        assertEquals(nameless, ways.before("place", nameless))
        ways.put("place", ana)
        assertEquals(ana, ways.before("place", nameless))
        assertEquals("another place", nameless, ways.before("elsewhere", nameless))
        assertEquals("somebody else, in her place", ChatLink("app", "Ben", "Ben"), ways.before("place", ChatLink("app", "Ben", "Ben")))
    }
}
