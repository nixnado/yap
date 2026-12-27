package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AsksTest {
    private val now = 1_800_000_000_000L
    private val hour = 3_600_000L
    private fun they(text: String, hoursAgo: Long = 1) = YapMessage("chat", text, now - hoursAgo * hour)
    private fun you(text: String, hoursAgo: Long = 1) = YapMessage("chat", text, now - hoursAgo * hour, mine = true)
    private fun find(vararg messages: YapMessage, settled: Set<String> = emptySet()) = Asks.find(messages.toList(), now, settled)

    @Test fun aQuestionIsFoundInAnyLanguage() {
        for (text in listOf("When does the train leave?", "kab aa rahe ho?", "¿Vienes el viernes?", "متى تصل؟", "何時に着きますか？")) assertNotNull(text, Asks.asked(text))
    }

    @Test fun aFavourNeedsNoQuestionMark() {
        for (text in listOf("Send me the address", "can you bring the charger", "please water the plants", "let me know when you're home", "hey, call me later", "don't forget the tickets")) assertNotNull(text, Asks.asked(text))
        for (text in listOf("I'll be there at six", "The train was late", "They sent me the address", "That would be nice")) assertNull(text, Asks.asked(text))
    }

    @Test fun smallTalkWantsNothing() {
        for (text in listOf("How are you?", "Heyy how are you?", "hey hey", "Haha what?", "Oh hi! What's up?", "What's up?", "hru??", "Really?!", "Hello?", "ok?", "?", "please")) assertNull(text, Asks.asked(text))
        assertEquals("but what comes with it does", "Can you bring the charger?", Asks.asked("Hey! How are you? Can you bring the charger?"))
    }

    @Test fun anAddressIsntAQuestion() {
        assertNull(Asks.asked("https://example.com/watch?v=1234"))
        assertEquals("Have you seen this?", Asks.asked("Have you seen this? https://example.com/watch?v=1234"))
    }

    @Test fun onlyThePartThatAsksIsShown() {
        assertEquals("Can you pick up the keys?", Asks.asked("The show was great. Can you pick up the keys? See you."))
        val long = Asks.asked("Can you " + "carry the boxes and ".repeat(20) + "go?")!!
        assertTrue(long.length <= 161 && long.endsWith("…"))
    }

    @Test fun whatYouSaidYoudDoIsAPromise() {
        for (text in listOf("I'll send it tonight", "I’ll send it tonight", "ill send it tonight", "let me check with the shop", "I'm going to book the table")) assertNotNull(text, Asks.promised(text))
        for (text in listOf("I'll not make it", "I'm not going to book it", "Shall I send it?", "I was ill yesterday", "I'll see")) assertNull(text, Asks.promised(text))
    }

    @Test fun writingBackAnswersWhatCameBefore() {
        val asks = find(they("Can you bring the charger?", 5), you("Yes", 4), they("And when do you land?", 3))
        assertEquals(listOf("And when do you land?" to false, "Can you bring the charger?" to true), asks.map { it.text to it.answered })
    }

    @Test fun oldAndSettledOnesAreGone() {
        val old = they("Can you bring the charger?", 24 * 8)
        val done = they("When do you land?", 2)
        assertTrue(find(old).isEmpty())
        assertEquals(1, find(done).size)
        assertTrue(find(done, settled = setOf(done.key)).isEmpty())
    }

    @Test fun askedTwiceIsOneAsk() {
        val asks = find(they("When do you land?", 5), they("when do you land??", 1))
        assertEquals(1, asks.size)
        assertEquals("the last time counts", now - hour, asks.single().from.atMillis)
    }

    @Test fun aKeyHasNothingOfWhatWasSaid() {
        val key = they("Can you bring the charger?").key
        assertFalse(key.contains("charger", ignoreCase = true))
    }

    // ---------- what Gemini Nano writes ----------

    private val read = listOf(they("The charger is still at your place", 5), you("I can drop it off on Friday", 4), they("Dinner on Sunday at 7 maybe", 3), you("Sounds good", 2))

    @Test fun everyLineLeadsToItsMessage() {
        val asks = Asks.understand("- Asked: wants the charger back [1] answered\n- Promised: drop off the charger on Friday [2] open\n* Asked: dinner on Sunday at 7 [message 3] open\nNone", read)
        assertEquals(listOf(read[0], read[1], read[2]), asks.map { it.from })
    }

    @Test fun whatItMakesUpIsLeftOut() {
        for (line in listOf(
            "- Asked: bring the charger [9] open", "- Asked: bring the charger open", "- Asked: book a flight to Rome [1] open",
            "- Promised: bring the charger [1] open", "- Asked: drop it off on Friday [2] open", "- Asked: dinner on Sunday at 8 [3] open", "Here is the list:", "",
        )) assertTrue(line, Asks.understand(line, read).isEmpty())
    }

    /** Only writing back does. A model that's asked says so of what you've just answered, and the other way round. */
    @Test fun nanoAddsButDoesntSayWhatsAnswered() {
        val asked = they("Can you bring the charger?", 6)
        val hinted = they("It would be great to have the keys back", 5)
        val written = listOf(Ask(AskKind.ASKED, "bring a charger", asked), Ask(AskKind.ASKED, "give back the keys", hinted))
        fun all(vararg more: YapMessage, settled: Set<String> = emptySet()) = (listOf(asked, hinted) + more).let { Asks.together(Asks.find(it, now, settled), written, it, settled) }
        assertEquals("your words stay", listOf("give back the keys" to false, "Can you bring the charger?" to false), all().map { it.text to it.answered })
        assertTrue(all(they("Hello there", 3)).none { it.answered })
        assertTrue("before it has read your answer", all(you("Will bring both", 2)).all { it.answered })
        val again = all(you("Will bring both", 2), they("And when do you land?", 1))
        assertEquals(listOf("And when do you land?"), again.filter { !it.answered }.map { it.text })
        assertEquals(listOf("Can you bring the charger?"), all(settled = setOf(hinted.key)).map { it.text })
    }

    @Test fun nanoCantMakeSomethingOfNothing() {
        val chat = listOf(they("Heyy how are you?", 5), you("Haha true", 4), they("Hi", 3))
        assertTrue(Asks.understand("- Asked: how are you [1]\n- Promised: haha true [2]\n- Asked: hi [3]", chat).isEmpty())
        assertEquals("a promise in other words", 1, Asks.understand("- Promised: bring the book tomorrow [1]", listOf(you("kal book le aaunga tomorrow", 1))).size)
        assertEquals("land on Monday", Asks.understand("- Asked: land on Monday. [1]", listOf(they("tell me if you land on Monday"))).single().text)
    }

    @Test fun theSameWordsAreOneAsk() {
        val twice = listOf(they("The keys would be handy", 5), they("The keys would be handy", 4))
        assertEquals(1, Asks.together(emptyList(), twice.map { Ask(AskKind.ASKED, "the keys", it) }, twice).size)
    }

    @Test fun whatsForgottenIsGoneFromWhatNanoWroteToo() {
        val hinted = they("It would be great to have the keys back", 5)
        assertTrue(Asks.together(emptyList(), listOf(Ask(AskKind.ASKED, "give back the keys", hinted)), emptyList()).isEmpty())
    }

    // ---------- out loud ----------

    private fun aloud(vararg said: YapMessage, wroteAt: Long = 0, settled: Set<String> = emptySet()) = Asks.aloud(said.toList(), wroteAt, now, settled)

    @Test fun outLoudOnlyAFavourThatTakesAWhileCounts() {
        for (text in listOf("Can you send me the address?", "Could you book the table for Friday", "Please water the plants", "Don't forget the tickets")) assertEquals(text, 1, aloud(they(text)).size)
        for (text in listOf("What time is it?", "Do you want tea?", "Can you hear me?", "Could you pass the salt", "wait please", "Tell me about it", "Can you just hold this?", "Would you say that's right?")) assertEquals(text, 0, aloud(they(text)).size)
    }

    @Test fun whatYouSaidYoudDoCountsToo() {
        assertEquals(AskKind.PROMISED, aloud(you("I'll send you the address tonight")).single().kind)
        assertEquals(0, aloud(you("I'll go")).size)
    }

    @Test fun writingToThemAfterwardsAnswersIt() {
        val asked = they("Can you send me the address?", 3)
        assertFalse(aloud(asked, you("Yes sure", 2)).single().answered)
        assertTrue(aloud(asked, wroteAt = now).single().answered)
        assertEquals(0, aloud(asked, settled = setOf(asked.key)).size)
    }
}
