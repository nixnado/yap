package com.yapdictate.android.ime

import com.yapdictate.android.ime.StanceReplies.Wants
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StanceRepliesTest {
    private val messages = mapOf(
        "Lunch on Friday?" to Wants.Plan, "Shall we order pizza?" to Wants.Plan, "How about Friday?" to Wants.Plan, "want to see a film?" to Wants.Plan, "Let’s meet at 5" to Wants.Plan, "Can you join the call?" to Wants.Plan, "How about dinner?" to Wants.Plan,
        "Why don't we meet at 6?" to Wants.Plan, "Dinner at 7? What do you think?" to Wants.Plan, "How are you? Are you free on Friday?" to Wants.Plan,
        "Could you send me the report?" to Wants.Request, "Please water the plants" to Wants.Request,
        "Did the parcel arrive?" to Wants.Question, "Do you know where it is?" to Wants.Question,
        "When are you coming?" to Wants.Open, "What do you think?" to Wants.Open, "What do you want to eat?" to Wants.Open, "What time is dinner?" to Wants.Open, "Hey Ana, where shall we meet?" to Wants.Open, "hey ben what's the address?" to Wants.Open,
        "How are you?" to Wants.Greeting, "What's up?" to Wants.Greeting, "Hey, how’s it going" to Wants.Greeting,
        "Thanks for the lift" to Wants.Thanks, "So sorry about that" to Wants.Apology,
        "The train is late" to Wants.Other, "Das Paket ist da" to Wants.Other, "" to Wants.Other,
    )

    @Test fun whatAMessageWants() {
        for ((message, wants) in messages) assertEquals(message, wants, StanceReplies.kind(message))
        assertEquals(Wants.entries.toSet(), messages.values.toSet())
    }

    @Test fun eachPlaceHasAReplyOfItsOwn() {
        for (message in messages.keys) {
            val all = (0..2).flatMap { across -> (0..2).map { up -> StanceReplies.reply(message, across, up) } }
            assertEquals(message, 9, all.toSet().size)
            for (across in 0..2) assertTrue(message, StanceReplies.reply(message, across, 0).length <= 20)
        }
    }

    /** No number, no day or time, and nothing you'd have to do afterwards. */
    @Test fun noneSaysWhatTheFingerDidnt() {
        val made = Regex("""\d|\b(?:today|tomorrow|tonight|later|monday|minutes?|hours?|because|get back to you|let you know|find out|let me check|i'll)\b""", RegexOption.IGNORE_CASE)
        for (message in messages.keys) for (across in 0..2) for (up in 0..2) {
            val reply = StanceReplies.reply(message, across, up)
            assertFalse(reply, made.containsMatchIn(reply))
        }
    }

    @Test fun aPlainYesAndNo() {
        assertEquals("Works for me.", StanceReplies.reply("Dinner at 7?", 2, 0))
        assertEquals("I can't make that one, sorry.", StanceReplies.reply("Dinner at 7?", 0, 1))
        assertFalse("there's no yes to it", StanceReplies.reply("What time is dinner?", 2, 1).startsWith("Yes"))
    }

    @Test fun theNinePlacesAndNothingBeyond() {
        assertEquals("Yes, Warm", StanceReplies.name(2, 2))
        assertEquals("Maybe, Plain", StanceReplies.name(1, 1))
        assertEquals("No, Brief", StanceReplies.name(-4, -1))
        assertEquals(StanceReplies.reply("Lunch?", 2, 2), StanceReplies.reply("Lunch?", 9, 9))
    }

    @Test fun aLongMessageTakesNoTime() {
        val from = System.nanoTime()
        StanceReplies.reply("a, ".repeat(50_000) + "?", 1, 1)
        StanceReplies.reply("hey ".repeat(50_000), 1, 1)
        assertTrue((System.nanoTime() - from) / 1e6 < 500)
    }
}
