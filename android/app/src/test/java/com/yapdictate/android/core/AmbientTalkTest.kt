package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneOffset

class AmbientTalkTest {
    /** On the minute. */
    private val noon = 1_800_014_400_000L
    private fun line(id: String, seconds: Int, who: String, text: String, vararg tags: YapSoundTag, key: String? = null) =
        YapTranscriptTurn(id, who, text, noon + seconds * 1_000L, soundTags = tags.toList(), speakerKey = key)

    // ---------- talks ----------

    @Test fun aLongSilenceEndsATalk() {
        val talks = AmbientTalk.talks(listOf(line("a", 0, "Ana", "one"), line("b", 300, "Ben", "two"), line("c", 601, "Ana", "three")))
        assertEquals(listOf(listOf("a", "b"), listOf("c")), talks.map { t -> t.lines.map { it.id } })
        assertEquals(listOf("Ana", "Ben"), talks[0].voices)
    }

    @Test fun talksAreInOrderWhateverOrderTheLinesCameIn() {
        val talks = AmbientTalk.talks(listOf(line("late", 40, "Ana", "two"), line("blank", 20, "Ana", "  "), line("early", 0, "Ana", "one")))
        assertEquals(listOf("early", "late"), talks.single().lines.map { it.id })
        assertEquals(emptyList<Talk>(), AmbientTalk.talks(emptyList()))
    }

    /** Hours later there's still something to catch up on. */
    @Test fun goingBackCountsFromTheLastWord() {
        val talk = Talk((0..20).map { line("$it", it * 60, "Ana", "minute $it") })
        assertEquals((15..20).map { "$it" }, talk.last(Reach.FIVE).map { it.id })
        assertEquals((10..20).map { "$it" }, talk.last(Reach.TEN).map { it.id })
        assertEquals(21, talk.last(Reach.ALL).size)
    }

    // ---------- the page ----------

    @Test fun oneVoiceRunsOnUntilAnotherOrTheNextMinute() {
        val said = AmbientTalk.flow(
            listOf(
                line("a", 0, "Ana", "So the", YapSoundTag.DECISION), line("b", 4, "Ana", " train is at six. ", YapSoundTag.DECISION, YapSoundTag.ACTION_ITEM),
                line("c", 9, "Ben", "Fine."), line("d", 12, "Ana", "Good."), line("e", 61, "Ana", "And bring a coat."),
            )
        )
        assertEquals(listOf("So the train is at six.", "Fine.", "Good.", "And bring a coat."), said.map { it.turn.text })
        assertEquals(listOf("a", "b"), said[0].ids)
        assertEquals(listOf(YapSoundTag.DECISION, YapSoundTag.ACTION_ITEM), said[0].turn.soundTags)
    }

    @Test fun twoVoicesWithOneNameStayApart() {
        assertEquals(2, AmbientTalk.flow(listOf(line("a", 0, "Speaker 1", "hi", key = "x"), line("b", 1, "Speaker 1", "hello", key = "y"))).size)
    }

    /** Once it's full, every new line drops the oldest: nothing else on the page may move. */
    @Test fun droppingTheOldestLineLeavesTheRestAlone() {
        val lines = (0 until 200).map { line("$it", it * 7, if (it % 5 < 3) "Ana" else "Ben", "word $it") }
        assertEquals(AmbientTalk.flow(lines).drop(1), AmbientTalk.flow(lines.drop(1)).takeLast(AmbientTalk.flow(lines).size - 1))
    }

    @Test fun marksAndDaysAreWhereTheyBelong() {
        val nextDay = 13 * 3_600
        val rows = AmbientTalk.rows(
            AmbientTalk.talks(listOf(line("a", 0, "Ana", "one"), line("b", 70, "Ana", "two"), line("c", nextDay, "Ben", "three"))),
            listOf(YapMomentBookmark("m", noon + 70_000)), ZoneOffset.UTC
        )
        val day = LocalDate.of(2027, 1, 15)
        assertEquals(listOf("day-$day", "talk-$noon", "a", "b", "mark-m", "day-${day.plusDays(1)}", "talk-${noon + nextDay * 1_000L}", "c"), rows.map { it.key })
        assertEquals(rows.size, rows.map { it.key }.toSet().size)
    }

    @Test fun aNameIsSaidOnceWhileOnePersonTalks() {
        val talk = AmbientTalk.talks(listOf(line("a", 50, "Ana", "one"), line("b", 62, "Ana", "two"), line("c", 70, "Ben", "three"), line("d", 130, "Ben", "four"), line("e", 185, "Ben", "five")))
        fun goesOn(marks: List<YapMomentBookmark>) = AmbientTalk.rows(talk, marks, ZoneOffset.UTC).filterIsInstance<AmbientRow.Words>().map { it.goesOn }
        assertEquals(listOf(false, true, false, false, true), goesOn(emptyList()))
        assertEquals(listOf(false, false, false, false, true), goesOn(listOf(YapMomentBookmark("m", noon + 55_000))))
    }

    // ---------- what a model wrote ----------

    private val read = listOf(
        line("a", 0, "Ana", "Shall we take the early train on Thursday?", YapSoundTag.QUESTION),
        line("b", 5, "Ben", "Yes, the six forty. I'll book the seats tonight."),
        line("c", 9, "Ana", "Does anyone know if the museum opens on Fridays?", YapSoundTag.QUESTION),
    )

    @Test fun everyLineLeadsToWhereItWasSaid() {
        val (title, lines) = YapQuickRecapEngine.understand(
            """
            **Headline:** Thursday's early train.
            - Decision: Take the six forty train [2]
            * Action: Ben will book the seats (all 4) tonight [line 2]
            - **Question**: Whether the museum opens on Fridays [3].
            """.trimIndent(), read
        )
        assertEquals("Thursday's early train", title)
        assertEquals(listOf(CatchUpKind.DECISION, CatchUpKind.ACTION, CatchUpKind.QUESTION), lines.map { it.kind })
        assertEquals(listOf("b", "b", "c"), lines.map { it.from.id })
        assertEquals(listOf("Take the six forty train", "Ben will book the seats (all 4) tonight", "Whether the museum opens on Fridays."), lines.map { it.text })
    }

    @Test fun aWrongNumberIsPutRight() {
        val (_, lines) = YapQuickRecapEngine.understand("- Question: Is the museum open on Fridays? [1]\n- Decision: Early train on Thursday [9]", read)
        assertEquals(listOf("c", "a"), lines.map { it.from.id })
    }

    @Test fun whatNobodySaidIsLeftOut() {
        val (title, lines) = YapQuickRecapEngine.understand("Headline: \n- Decision: Budget approved by finance [2]\nSure! Here you go\n- Context:", read)
        assertNull(title)
        assertEquals(emptyList<CatchUpLine>(), lines)
    }

    @Test fun aFewWordsArentWorthAModel() {
        assertTrue(YapQuickRecapEngine.isThin(listOf(line("a", 0, "Ana", "Okay so what do you think about that then"))))
        assertFalse(YapQuickRecapEngine.isThin(read))
    }

    @Test fun quotesAreWordForWord() {
        val quotes = YapQuickRecapEngine.quotes(YapQuickRecapEngine.toRead(read))
        assertTrue(quotes.isNotEmpty())
        for (q in quotes) assertEquals(q.from.text, q.text)
        assertEquals(CatchUpKind.QUESTION, quotes.first { it.from.id == "c" }.kind)
        assertSame(read[0], AmbientTalk.talks(read).single().lines[0])
    }
}
