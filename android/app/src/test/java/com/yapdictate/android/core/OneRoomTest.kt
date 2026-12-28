package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A Mac and a phone that heard the same conversation, each in its own way. */
class OneRoomTest {
    private val noon = 1_800_014_400_000L
    private var n = 0
    /** A Mac writes a sentence down with when it began, in seconds. */
    private fun mac(at: Double, text: String) = YapTranscriptTurn("m${n++}", "Ana", text, noon + (at * 1000).toLong(), mac = true)
    /** A phone writes down a few words at a time, with when it had made them out. */
    private fun phone(at: Double, text: String) = YapTranscriptTurn("p${n++}", "Speaker 1", text, noon + (at * 1000).toLong())
    private fun shown(vararg turns: YapTranscriptTurn) = OneRoom.of(turns.sortedBy { it.timestampMillis }).shown.map { it.text }

    /** What goes on around it, so that they're plainly in one room. */
    private fun sameRoom() = arrayOf(
        mac(100.0, "The boat leaves from the northern harbour at sunrise."), phone(102.6, "the boat leaves from"), phone(104.4, "the northern harbor at sunrise"),
    )

    @Test fun aSentenceBothHeardIsShownOnce() {
        val all = shown(
            mac(0.0, "Could you water the tomatoes before we leave on Saturday?"), phone(2.6, "could you water the tomatoes"), phone(4.9, "before we leave on saturday"),
            mac(6.0, "Sure, and I'll ask the neighbours to feed the cat."), phone(8.0, "sure and i'll ask"), phone(10.4, "the neighbors to feed the cat"),
        )
        assertEquals(listOf("Could you water the tomatoes before we leave on Saturday?", "Sure, and I'll ask the neighbours to feed the cat."), all)
    }

    @Test fun shortBitsGoWithTheSentenceTheyreFrom() {
        val all = shown(*sameRoom(), mac(110.0, "Bring the blue umbrella and the maps."), phone(112.2, "bring the blue umbrella"), phone(113.3, "and the maps"))
        assertEquals(listOf("The boat leaves from the northern harbour at sunrise.", "Bring the blue umbrella and the maps."), all)
    }

    /** Two people both say it: the second one isn't a copy of the first. */
    @Test fun whatWasSaidTwiceIsThereTwice() {
        val all = shown(*sameRoom(), mac(110.0, "We need seven chairs for the garden table."), phone(113.4, "we need seven chairs for the garden table"), phone(117.6, "we need seven chairs for the garden table"))
        assertEquals(2, all.count { "seven chairs" in it })
    }

    @Test fun anOppositeIsNeverACopy() {
        for ((one, other) in listOf(
            "We should approve the second budget today." to "we should reject the second budget today",
            "We should not paint the fence this spring." to "we should paint the fence this spring",
            "The dentist can see you on Tuesday morning." to "the dentist can see you on thursday morning",
            "They want 14 boxes of the green tiles." to "they want 40 boxes of the green tiles",
        )) assertTrue(one, other in shown(*sameRoom(), mac(110.0, one), phone(113.6, other)))
    }

    @Test fun thePhoneMayHaveCaughtMoreOfIt() {
        val all = shown(*sameRoom(), mac(110.0, "Rent the van for the piano."), phone(114.6, "somebody has to rent the van for the piano before the market closes"))
        assertEquals("somebody has to rent the van for the piano before the market closes", all.last())
        assertEquals(2, all.size)
    }

    @Test fun oneSentenceAlikeDoesntMakeItOneRoom() {
        assertEquals("the same words in two places", 2, shown(mac(0.0, "Where did you park the car?"), phone(2.8, "where did you park the car")).size)
        assertEquals("nobody says all this twice", 1, shown(mac(0.0, "The gallery on the hill closes early because of the storm."), phone(4.4, "the gallery on the hill closes early because of the storm")).size)
    }

    @Test fun anotherTimeIsAnotherSentence() {
        assertEquals(2, shown(mac(0.0, "The gallery on the hill closes early because of the storm."), phone(60.0, "the gallery on the hill closes early because of the storm")).size)
    }

    @Test fun onlyOneOfThemListeningIsLeftAlone() {
        val own = listOf(phone(0.0, "one two three four"), phone(1.0, "one two three four"))
        assertEquals(own, OneRoom.of(own).shown)
        val macs = listOf(mac(0.0, "one two three four"), mac(1.0, "one two three four"))
        assertEquals(macs, OneRoom.of(macs).shown)
    }

    @Test fun wordsAreReadAlikeHoweverTheyreWritten() {
        assertEquals(OneRoom.words("Um, I can't — we've got TWO cafés!"), OneRoom.words("i cannot we've got 2 cafes"))
    }

    /** No copy may lead to another copy, or a sentence would be gone altogether. */
    @Test fun everyCopyStandsBehindSomethingShown() {
        val r = java.util.Random(7)
        val vocabulary = "river lamp garden seven market the and of we should not go home early paint fence blue maybe take train station bread friday open close".split(' ')
        repeat(200) {
            val turns = (0 until 60).map { val text = (0..r.nextInt(9)).joinToString(" ") { vocabulary[r.nextInt(vocabulary.size)] }; if (r.nextBoolean()) mac(r.nextDouble() * 90, text) else phone(r.nextDouble() * 90, text) }.sortedBy { it.timestampMillis }
            val seen = OneRoom.of(turns)
            val shown = seen.shown.map { it.id }.toSet()
            assertTrue(seen.copies.all { (copy, original) -> copy !in shown && original in shown })
            assertEquals(turns.size, shown.size + seen.copies.size)
        }
    }

    @Test fun aLongDayInOneRoomDoesntTakeLong() {
        val r = java.util.Random(3)
        val vocabulary = (0 until 900).map { i -> "w" + Integer.toString(i * 37 + 1000, 26).filter(Char::isLetter) + "x" }
        val turns = ArrayList<YapTranscriptTurn>()
        repeat(1_600) { i ->
            val words = (0 until 12).map { vocabulary[r.nextInt(vocabulary.size)] }
            turns += mac(i * 8.0, words.joinToString(" "))
            words.chunked(5).forEachIndexed { k, part -> turns += phone(i * 8.0 + (k + 1) * 2.0 + 1.2, part.joinToString(" ")) }
        }
        OneRoom.of(turns.take(400))
        val began = System.nanoTime()
        val seen = OneRoom.of(turns)
        val ms = (System.nanoTime() - began) / 1_000_000
        println("one room: ${turns.size} lines, ${seen.copies.size} copies, $ms ms")
        assertTrue("${seen.copies.size}", seen.copies.size > 4_500)
        assertTrue("$ms ms", ms < 4_000)
    }
}
