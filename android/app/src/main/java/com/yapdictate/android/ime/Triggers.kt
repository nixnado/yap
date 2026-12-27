package com.yapdictate.android.ime

import com.yapdictate.android.core.YapSnippet
import java.time.ZonedDateTime
import java.time.chrono.IsoChronology
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeFormatterBuilder
import java.time.format.DecimalStyle
import java.time.format.FormatStyle
import java.time.temporal.TemporalAdjusters
import java.time.temporal.WeekFields
import java.util.Locale

/**
 * Short things that stand for longer ones: `/today` for the date, and whatever you've set up in your
 * snippets. Yours go first, so a `/time` of your own is what you get.
 *
 * [hours24] is the phone's own setting, which goes before what's usual in [locale].
 */
internal class Triggers(snippets: List<YapSnippet> = emptyList(), private val locale: Locale = Locale.getDefault(), private val hours24: Boolean? = null) {
    /** What was typed, and what goes in its place. */
    data class Found(val typed: String, val text: String)

    /** A snippet of two words or more is for saying: typed, the first would be gone before the second came. */
    private val own = HashMap<String, String>().apply {
        for (snippet in snippets) {
            val trigger = snippet.trigger.trim().lowercase()
            if (snippet.isDeleted || snippet.expansion.isEmpty() || trigger.length !in 1..LONGEST || trigger.any { it.isWhitespace() }) continue
            putIfAbsent(trigger, snippet.expansion)
        }
    }

    /**
     * What [text], everything before the cursor or the last [WINDOW] of it, ends in, if that stands
     * for something. It has to be a word by itself: the end of `/usr/now` is left alone.
     */
    fun before(text: String, at: ZonedDateTime = ZonedDateTime.now()): Found? {
        val typed = text.takeLast(WINDOW).takeLastWhile { !it.isWhitespace() }
        if (typed.length > LONGEST) return null
        return of(typed, at)?.takeIf { it != typed }?.let { Found(typed, it) }
    }

    /** What [trigger] stands for, in whatever case. */
    fun of(trigger: String, at: ZonedDateTime = ZonedDateTime.now()): String? {
        val name = trigger.lowercase()
        return own[name] ?: when (name) {
            "/today" -> at.written(day)
            "/now" -> at.written(pattern(FormatStyle.MEDIUM, FormatStyle.SHORT).replace(usualClock, clock))
            "/time" -> at.written(clock)
            "/tmrw" -> at.plusDays(1).written(day)
            "/week" -> {
                val first = at.with(TemporalAdjusters.previousOrSame(WeekFields.of(locale).firstDayOfWeek))
                val last = first.plusDays(6)
                first.written(if (first.year == last.year) yearless(day) else day) + " – " + last.written(day)
            }
            else -> null
        }
    }

    /** "B" is "in the afternoon", which not every Android can write: "PM" will do. */
    private fun pattern(date: FormatStyle?, time: FormatStyle?): String =
        DateTimeFormatterBuilder.getLocalizedDateTimePattern(date, time, IsoChronology.INSTANCE, locale).replace('B', 'a')

    private val day by lazy { pattern(FormatStyle.MEDIUM, null) }
    private val usualClock by lazy { pattern(null, FormatStyle.SHORT) }
    private val clock: String get() = when {
        hours24 == null || hours24 == ('H' in usualClock) -> usualClock
        hours24 -> "HH:mm"
        else -> "h:mm a"
    }

    /** Before "PM" there may be a space that doesn't break. Nobody types one. */
    private fun ZonedDateTime.written(pattern: String): String =
        DateTimeFormatter.ofPattern(pattern, locale).withDecimalStyle(DecimalStyle.of(locale)).format(this).replace('\u202F', ' ').replace('\u00A0', ' ')

    companion object {
        /** The ones that come with Yap. */
        val DATES = listOf("/today", "/now", "/time", "/tmrw", "/week")
        private const val LONGEST = 32
        const val WINDOW = LONGEST + 1

        private val yearFirst = Regex("^[yu]+(?:[^A-Za-z']|'[^']*')*")
        private val yearLast = Regex("[ ,/-]*(?:'[^']*' ?)?[yu]+[^dMLE]*$")

        /** "MMM d, y" → "MMM d", wherever a language has its year. */
        internal fun yearless(pattern: String): String =
            pattern.replace(yearFirst, "").replace(yearLast, "").takeIf { 'd' in it && ('M' in it || 'L' in it) } ?: pattern
    }
}
