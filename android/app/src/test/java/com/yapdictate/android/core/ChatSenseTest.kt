package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChatSenseTest {
    private var now = 1_800_000_000_000L
    private val sense = ChatSense { now }
    private val ana = YapPerson(id = "a", name = "Ana", chats = listOf(ChatLink("chat", "1", "ana.b")))
    private val ben = YapPerson(id = "b", name = "Ben", chats = listOf(ChatLink("chat", "2", "Ben"), ChatLink("mail", "3", "Ben")))
    private val people = listOf(ana, ben)
    private fun guess(app: String = "chat", hint: String? = "Message") = sense.guess(app, hint, people)

    @Test fun nothingToGoByIsNobody() = assertEquals(Guess.Nobody, guess())

    @Test fun theNotificationYouTappedIsSureOnce() {
        sense.opened("chat", "a", byYou = true)
        // The app clears another as it opens.
        sense.opened("chat", "b", byYou = false)
        now += 2_000
        assertEquals(Guess.Sure(ana), guess())
        assertEquals("the next field may be another chat", Guess.Nobody, guess())
    }

    @Test fun aTapThatLedNowhereIsForgotten() {
        sense.opened("chat", "a", byYou = true)
        now += ChatSense.TAP_MS
        assertEquals(Guess.Nobody, guess())
    }

    @Test fun onlyInTheAppItLedTo() {
        sense.opened("chat", "b", byYou = true)
        assertEquals(Guess.Nobody, guess(app = "mail"))
        assertEquals(Guess.Sure(ben), guess())
    }

    @Test fun oneTheAppClearedIsOnlyAskedAbout() {
        sense.opened("chat", "b", byYou = false)
        assertEquals(Guess.Maybe(ben), guess())
        sense.opened("chat", "b", byYou = false)
        now += ChatSense.CLEARED_MS
        assertEquals(Guess.Nobody, guess())
    }

    /** Some apps clear everything they have as they open. */
    @Test fun severalClearedAtOnceSayNothing() {
        sense.opened("chat", "a", byYou = false)
        sense.opened("chat", "b", byYou = false)
        sense.opened("chat", "a", byYou = false)
        assertEquals(Guess.Nobody, guess())
        sense.opened("chat", "a", byYou = false)
        now += 5_000
        sense.opened("chat", "b", byYou = false)
        assertEquals("one after the other, it's the last", Guess.Maybe(ben), guess())
    }

    @Test fun whomYouPickedIsAskedAboutForAWhile() {
        sense.picked("chat", "a")
        assertEquals(Guess.Maybe(ana), guess())
        assertEquals("and again", Guess.Maybe(ana), guess())
        assertEquals(Guess.Nobody, guess(app = "mail"))
        now += ChatSense.PICK_MS + 1
        assertEquals(Guess.Nobody, guess())
        sense.picked("chat", "a")
        sense.picked("chat", null)
        assertEquals(Guess.Nobody, guess())
    }

    @Test fun aFieldWithTheirNameInItIsSure() {
        assertEquals(Guess.Sure(ana), guess(hint = "Message @ana.b"))
        assertEquals(Guess.Sure(ben), guess(hint = "message ben"))
        assertEquals("not a chat of theirs", Guess.Nobody, guess(app = "other", hint = "Message Ben"))
        assertEquals(Guess.Nobody, guess(hint = "Message Benjamin"))
        val twins = listOf(ana, ben.copy(chats = ana.chats))
        assertEquals("two of them", Guess.Nobody, sense.guess("chat", "Message ana.b", twins))
    }

    @Test fun someoneYouRemovedIsNobody() {
        sense.opened("chat", "gone", byYou = true)
        assertEquals(Guess.Nobody, guess())
        sense.picked("chat", "gone")
        assertEquals(Guess.Nobody, guess())
    }

    // ---------- what was sent ----------

    @Test fun aFullFieldThatIsSuddenlyEmptyWasSent() {
        val watch = SentWatch()
        assertNull(watch.saw("on my"))
        assertNull(watch.saw("on my way "))
        assertEquals("on my way", watch.saw(""))
        assertNull("only once", watch.saw(""))
    }

    @Test fun whatYouDeletedWasnt() {
        val watch = SentWatch()
        watch.saw("on")
        watch.deleted()
        assertNull(watch.saw("o"))
        watch.deleted()
        assertNull(watch.saw(""))
        watch.saw("wait")
        watch.deleted()
        watch.saw("wai")
        watch.saw("wait here")
        assertEquals("deleted from, and then sent", "wait here", watch.saw(""))
    }

    @Test fun anotherFieldStartsAfresh() {
        val watch = SentWatch()
        watch.saw("half a thought")
        watch.reset()
        assertNull(watch.saw(""))
    }
}
