package com.yapdictate.android.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** A stretch of talk with no long silence in it, oldest line first. Never empty. */
data class Talk(val lines: List<YapTranscriptTurn>) {
    val startMillis: Long get() = lines.first().timestampMillis
    val endMillis: Long get() = lines.last().timestampMillis
    val voices: List<String> by lazy { lines.map { it.speaker }.distinct() }

    /** The end of it: the last few minutes that were talked in, or all of it. */
    fun last(reach: Reach): List<YapTranscriptTurn> =
        reach.window?.let { w -> lines.filter { it.timestampMillis >= endMillis - w.millis } } ?: lines
}

/** How far back a Catch-Up goes. */
enum class Reach(val label: String, val window: YapCatchUpWindow?) {
    FIVE("5 min", YapCatchUpWindow.FIVE),
    TEN("10 min", YapCatchUpWindow.TEN),
    FIFTEEN("15 min", YapCatchUpWindow.FIFTEEN),
    ALL("All of it", null);

    companion object {
        fun of(window: YapCatchUpWindow): Reach = entries.first { it.window == window }
    }
}

/** What one voice said without anybody else coming in: [turn] has all the words, [ids] the lines they came from. */
data class Said(val turn: YapTranscriptTurn, val ids: List<String>)

/** One thing on the Ambient page, from the oldest down. */
sealed interface AmbientRow {
    val key: String
    val timeMillis: Long

    data class Day(val date: LocalDate, override val timeMillis: Long) : AmbientRow {
        override val key get() = "day-$date"
    }

    /** Where a talk begins. */
    data class Begins(val talk: Talk) : AmbientRow {
        override val key get() = "talk-${talk.startMillis}"
        override val timeMillis get() = talk.startMillis
    }

    /** [goesOn] if the same voice was already speaking just above it, and needs no name again. */
    data class Words(val said: Said, val goesOn: Boolean = false) : AmbientRow {
        override val key get() = said.turn.id
        override val timeMillis get() = said.turn.timestampMillis
    }

    data class Marked(val mark: YapMomentBookmark) : AmbientRow {
        override val key get() = "mark-${mark.id}"
        override val timeMillis get() = mark.timestampMillis
    }
}

object AmbientTalk {
    /** This long without a word, and what comes next is another talk. */
    const val SILENCE_MS = 5 * 60_000L
    private const val MINUTE_MS = 60_000L

    fun talks(turns: List<YapTranscriptTurn>): List<Talk> {
        val talks = ArrayList<MutableList<YapTranscriptTurn>>()
        for (turn in turns.sortedBy { it.timestampMillis }) {
            if (turn.text.isBlank()) continue
            val open = talks.lastOrNull()
            if (open == null || turn.timestampMillis - open.last().timestampMillis > SILENCE_MS) talks += mutableListOf(turn) else open += turn
        }
        return talks.map { Talk(it) }
    }

    /**
     * Speech arrives a few words at a time. Here one voice's words run on until somebody else
     * speaks or the clock moves to the next minute. Where a paragraph ends depends only on the
     * lines around it, so the page keeps still when the oldest line of all is dropped.
     */
    fun flow(lines: List<YapTranscriptTurn>): List<Said> {
        val said = ArrayList<MutableList<YapTranscriptTurn>>()
        for (line in lines) {
            val last = said.lastOrNull()?.last()
            val goesOn = last != null && last.speaker == line.speaker && last.speakerKey == line.speakerKey &&
                last.timestampMillis / MINUTE_MS == line.timestampMillis / MINUTE_MS
            if (goesOn) said.last() += line else said += mutableListOf(line)
        }
        return said.map { run ->
            Said(
                run.first().copy(text = run.joinToString(" ") { it.text.trim() }, soundTags = run.flatMap { it.soundTags }.distinct()),
                run.map { it.id }
            )
        }
    }

    private fun words(said: List<Said>): List<AmbientRow> = said.mapIndexed { i, now ->
        val before = said.getOrNull(i - 1)?.turn
        AmbientRow.Words(
            now, before != null && before.speaker == now.turn.speaker && before.speakerKey == now.turn.speakerKey &&
                now.turn.timestampMillis - before.timestampMillis < MINUTE_MS
        )
    }

    fun rows(talks: List<Talk>, marks: List<YapMomentBookmark>, zone: ZoneId = ZoneId.systemDefault()): List<AmbientRow> {
        // At the same moment the talk begins first, and a mark comes after the words it's about.
        val all = talks.flatMap { talk -> listOf(AmbientRow.Begins(talk)) + words(flow(talk.lines)) }
        val inOrder = (all + marks.map { AmbientRow.Marked(it) }).sortedBy { it.timeMillis }
        val rows = ArrayList<AmbientRow>(inOrder.size + 4)
        var day: LocalDate? = null
        for (row in inOrder) {
            val date = Instant.ofEpochMilli(row.timeMillis).atZone(zone).toLocalDate()
            if (date != day) rows += AmbientRow.Day(date, row.timeMillis)
            day = date
            // After a mark or a new day it's worth saying again.
            rows += if (row is AmbientRow.Words && row.goesOn && rows.last() !is AmbientRow.Words) row.copy(goesOn = false) else row
        }
        return rows
    }
}
