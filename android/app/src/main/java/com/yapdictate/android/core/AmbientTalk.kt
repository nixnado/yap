package com.yapdictate.android.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Who was listening: this phone, your Mac, or both in one room. */
enum class Ears { PHONE, MAC, BOTH }

/** A stretch of talk with no long silence in it, oldest line first. Never empty. [copies] say the same as some of [lines], and aren't shown. */
data class Talk(val lines: List<YapTranscriptTurn>, val copies: List<YapTranscriptTurn> = emptyList()) {
    val startMillis: Long get() = lines.first().timestampMillis
    val endMillis: Long get() = lines.last().timestampMillis
    val voices: List<String> by lazy { lines.map { it.voice }.distinct() }
    val ears: Ears by lazy { (lines + copies).let { all -> if (all.none { it.mac }) Ears.PHONE else if (all.all { it.mac }) Ears.MAC else Ears.BOTH } }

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
        override val key get() = "talk-${if (talk.ears == Ears.MAC) "mac-" else ""}${talk.startMillis}"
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

    fun talks(turns: List<YapTranscriptTurn>): List<Talk> = talks(Overheard(turns))

    /**
     * The one that ended last comes last. Your Mac may hear one thing at home while this phone hears
     * another with you, so what each of them heard is a talk of its own, unless they've written down
     * the same words: then they were in one room, and it's one talk. What this phone has been hearing
     * [since] you had it listen is the last of all: that's where the next words go.
     */
    fun talks(heard: Overheard, since: Long? = null): List<Talk> {
        val (mac, own) = heard.all.sortedBy { it.timestampMillis }.filter { it.text.isNotBlank() }.partition { it.mac }
        val parts = split(own) + split(mac)
        val partOf = HashMap<String, Int>()
        parts.forEachIndexed { i, lines -> lines.forEach { partOf[it.id] = i } }
        val root = IntArray(parts.size) { it }
        fun find(i: Int): Int { var at = i; while (root[at] != at) { root[at] = root[root[at]]; at = root[at] }; return at }
        for ((copy, original) in heard.copies) {
            val a = partOf[copy] ?: continue
            val b = partOf[original] ?: continue
            root[find(a)] = find(b)
        }
        return parts.indices.groupBy(::find).values.mapNotNull { group ->
            val (copies, lines) = group.flatMap { parts[it] }.sortedBy { it.timestampMillis }.partition { it.id in heard.copies }
            if (lines.isEmpty()) null else Talk(lines, copies)
        }.sortedWith(compareBy({ since != null && it.ears != Ears.MAC && it.endMillis >= since }, { it.endMillis }, { it.startMillis }))
    }

    private fun split(turns: List<YapTranscriptTurn>): List<List<YapTranscriptTurn>> {
        val talks = ArrayList<MutableList<YapTranscriptTurn>>()
        for (turn in turns) {
            val open = talks.lastOrNull()
            if (open == null || turn.timestampMillis - open.last().timestampMillis > SILENCE_MS) talks += mutableListOf(turn) else open += turn
        }
        return talks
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
            val goesOn = last != null && last.voice == line.voice && last.speakerKey == line.speakerKey && last.mac == line.mac &&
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
            now, before != null && before.voice == now.turn.voice && before.speakerKey == now.turn.speakerKey && before.mac == now.turn.mac &&
                now.turn.timestampMillis - before.timestampMillis < MINUTE_MS
        )
    }

    fun rows(talks: List<Talk>, marks: List<YapMomentBookmark>, zone: ZoneId = ZoneId.systemDefault()): List<AmbientRow> {
        // Each talk by itself, though another may have been going on elsewhere. A mark is in the one you were in.
        val inTalk = marks.groupBy { mark ->
            fun List<Talk>.around() = firstOrNull { mark.timestampMillis in it.startMillis..it.endMillis }
            talks.filter { it.ears != Ears.MAC }.around() ?: talks.around()
        }
        // At the same moment the talk begins first, and a mark comes after the words it's about.
        val live = talks.lastOrNull()
        val blocks = talks.map { talk ->
            (if (talk === live) maxOf(talk.endMillis, talks.maxOf { it.endMillis }) else talk.endMillis) to (listOf(AmbientRow.Begins(talk)) + words(flow(talk.lines)) + inTalk[talk].orEmpty().map { AmbientRow.Marked(it) }).sortedBy { it.timeMillis }
        } + inTalk[null].orEmpty().map { it.timestampMillis to listOf(AmbientRow.Marked(it)) }
        val inOrder = blocks.sortedBy { it.first }.flatMap { it.second }
        val rows = ArrayList<AmbientRow>(inOrder.size + 4)
        var day: LocalDate? = null
        for (row in inOrder) {
            val date = Instant.ofEpochMilli(row.timeMillis).atZone(zone).toLocalDate()
            // Of two talks at once, the second may begin on the day before.
            if (day == null || date.isAfter(day)) { rows += AmbientRow.Day(date, row.timeMillis); day = date }
            // After a mark or a new day it's worth saying again.
            rows += if (row is AmbientRow.Words && row.goesOn && rows.last() !is AmbientRow.Words) row.copy(goesOn = false) else row
        }
        return rows
    }
}
