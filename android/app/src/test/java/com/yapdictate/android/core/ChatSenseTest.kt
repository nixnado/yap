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

    // ---------- answering ----------

    private val green = ChatLink("green.app", "g1", "Ana")
    private val blue = ChatLink("blue.app", "b1", "Ana")
    private fun wrote(app: String, at: Long) = YapMessage(app, "hi", at)

    @Test fun anAnswerGoesWhereTheyLastWrote() {
        val both = listOf(green, blue)
        val said = listOf(wrote("green.app", 1), wrote("blue.app", 2), wrote("since.unlinked", 3))
        assertEquals(blue, answerThrough(both, said, null) { true })
        assertEquals("only the other can be answered from here", green, answerThrough(both, said, null) { it == green })
        assertEquals("neither can: open the one they used", blue, answerThrough(both, said, null) { false })
        assertEquals("nothing said yet", green, answerThrough(both, emptyList(), null) { true })
        assertEquals(null, answerThrough(emptyList(), said, null) { true })
        // What's sent in alo may wait for days: it's never the way by itself, only where they wrote last or you've said so.
        val alo = ChatLink(YAPPER_ID, "id", "Ana")
        assertEquals("their app, though only alo could take it now", blue, answerThrough(both + alo, said, null) { it == alo })
        assertEquals(alo, answerThrough(both + alo, said, alo) { true })
        assertEquals(alo, answerThrough(both + alo, said + YapMessage(YAPPER_ID, "here", 9), null) { true })
    }

    @Test fun theAppYouPickedWinsWhileItsStillTheirs() {
        val said = listOf(wrote("blue.app", 2))
        assertEquals(green, answerThrough(listOf(green, blue), said, green) { it == blue })
        assertEquals(blue, answerThrough(listOf(blue), said, green) { true })
    }

    /** "Select all" and "Cut", in the app's own menu: Yap only sees that the field is empty. */
    @Test fun cuttingIsntSending() {
        val watch = SentWatch()
        watch.saw("See you at 7"); watch.selected(true); watch.saw("See you at 7"); watch.selected(false)
        assertNull(watch.saw(""))
        // Another word typed after that, and it's a message like any other.
        watch.saw("See you at 8"); watch.selected(true); watch.selected(false); watch.saw("See you at 8")
        assertEquals("See you at 8", watch.saw(""))
        watch.saw("Bye"); watch.selected(true); watch.restarted()
        assertNull(watch.saw(""))
    }
}
