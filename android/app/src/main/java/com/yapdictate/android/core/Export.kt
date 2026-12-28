package com.yapdictate.android.core

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Everything you've said and everything Ambient has heard, as one text file you can read anywhere. */
object Export {
    fun history(dictations: List<YapDictationItem>, turns: List<YapTranscriptTurn>, zone: ZoneId = ZoneId.systemDefault()): String = buildString {
        val stamp = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        fun at(millis: Long) = stamp.format(Instant.ofEpochMilli(millis).atZone(zone))
        appendLine("# alo history").appendLine()
        appendLine("## Dictations").appendLine()
        if (dictations.isEmpty()) appendLine("None.")
        for (item in dictations.sortedByDescending { it.createdAtMillis }) appendLine("- **${at(item.createdAtMillis)}** · ${item.source.displayLabel}  \n  ${indented(item.formattedText)}")
        appendLine().appendLine("## Ambient and meetings").appendLine()
        if (turns.isEmpty()) appendLine("None.")
        for (turn in turns.sortedBy { it.timestampMillis }) appendLine("- **${at(turn.timestampMillis)}** · ${turn.source.displayLabel} · ${turn.speaker}: ${indented(turn.text)}")
    }

    /** Several lines stay part of the one entry. */
    private fun indented(text: String) = text.trim().lines().joinToString("\n  ")
}
