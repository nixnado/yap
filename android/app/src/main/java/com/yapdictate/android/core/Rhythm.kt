package com.yapdictate.android.core

import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** How much you said on one day: numbers, and none of the words. */
@Serializable
data class DayCount(val day: Long, val words: Int = 0, val dictations: Int = 0)

/** How your days add up. History only goes back so far; the counts go on. */
object Rhythm {
    const val DAYS_KEPT = 400

    fun dayOf(millis: Long, zone: ZoneId = ZoneId.systemDefault()): Long = Instant.ofEpochMilli(millis).atZone(zone).toLocalDate().toEpochDay()

    fun add(days: List<DayCount>, day: Long, words: Int): List<DayCount> {
        val now = days.firstOrNull { it.day == day } ?: DayCount(day)
        return (days.filterNot { it.day == day } + now.copy(words = now.words + words, dictations = now.dictations + 1)).sortedBy { it.day }.takeLast(DAYS_KEPT)
    }

    /** What history can still tell, for a Yap that hasn't counted before. */
    fun of(history: List<YapDictationItem>, zone: ZoneId = ZoneId.systemDefault()): List<DayCount> =
        history.groupBy { dayOf(it.createdAtMillis, zone) }.map { (day, said) -> DayCount(day, said.sumOf { it.wordCount }, said.size) }.sortedBy { it.day }

    /** The last [count] days up to [today], the quiet ones too. */
    fun last(days: List<DayCount>, today: Long, count: Int): List<DayCount> {
        val by = days.associateBy { it.day }
        return (today - count + 1..today).map { by[it] ?: DayCount(it) }
    }

    /** Days in a row, up to now. One that's only just begun doesn't break it. */
    fun streak(days: List<DayCount>, today: Long): Int {
        val spoken = days.filter { it.words > 0 }.mapTo(HashSet()) { it.day }
        var day = if (today in spoken) today else today - 1
        var n = 0
        while (day in spoken) { n++; day-- }
        return n
    }

    fun initial(day: Long): String = LocalDate.ofEpochDay(day).dayOfWeek.getDisplayName(java.time.format.TextStyle.NARROW, java.util.Locale.getDefault())
}
