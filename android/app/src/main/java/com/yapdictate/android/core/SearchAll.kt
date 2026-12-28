package com.yapdictate.android.core

import java.text.Normalizer

/** Where something was found. */
enum class Found(val label: String) { SAID("Heard by Ambient"), DICTATED("Dictated"), NOTES("Notes"), PEOPLE("Messages") }

/** Something that can be searched. [title] counts for more than [text]. */
data class Searchable(
    val where: Found,
    val id: String,
    val text: String,
    val atMillis: Long,
    val title: String = "",
    /** Who said it, or which chat it's in. */
    val who: String = "",
)

/** A find: the part of the text the words are in, and where they are in it. */
data class Hit(val item: Searchable, val shown: String, val marks: List<IntRange>)

data class HitGroup(val where: Found, val hits: List<Hit>, val total: Int)

/**
 * One search over everything Yap keeps. Every word you type has to be there, as the beginning of a
 * word, with or without its accents. It's only ever done in memory: nothing is written down to
 * search in, so what you delete is gone from here as well.
 */
object SearchAll {
    private const val SHOWN = 150
    private const val WEEK_MS = 7 * 24 * 3_600_000.0

    fun words(query: String): List<String> = folded(query).split(NOT_WORD).filter { it.isNotEmpty() }.distinct().take(8)

    fun search(query: String, items: Sequence<Searchable>, now: Long, only: Found? = null, each: Int = 5): List<HitGroup> {
        val words = words(query)
        if (words.isEmpty()) return emptyList()
        val phrase = words.joinToString(" ")
        val found = HashMap<Found, ArrayList<Pair<Double, Searchable>>>()
        for (item in items) {
            if (only != null && item.where != only) continue
            val score = score(item, words, phrase, now) ?: continue
            found.getOrPut(item.where) { ArrayList() } += score to item
        }
        return Found.entries.mapNotNull { where ->
            val all = found[where] ?: return@mapNotNull null
            val best = all.sortedWith(compareByDescending<Pair<Double, Searchable>> { it.first }.thenByDescending { it.second.atMillis }).take(each)
            HitGroup(where, best.map { hit(it.second, words) }, all.size)
        }
    }

    private fun score(item: Searchable, words: List<String>, phrase: String, now: Long): Double? {
        val title = folded(item.title)
        val text = folded(item.text)
        val who = folded(item.who)
        var score = 0.0
        for (word in words) {
            score += when {
                at(title, word) >= 0 -> 3.0
                at(who, word) >= 0 -> 2.0
                at(text, word) >= 0 -> 1.0
                else -> return null
            }
        }
        if (words.size > 1 && at(text.replace(NOT_WORD, " "), phrase) >= 0) score += 2.0
        // What fits well and is old still comes before what is new and only just fits.
        return score + 1.5 / (1.0 + ((now - item.atMillis) / WEEK_MS).coerceAtLeast(0.0))
    }

    private fun hit(item: Searchable, words: List<String>): Hit {
        val text = item.text.trim().replace(BREAK, " ")
        val low = folded(text)
        val first = words.map { at(low, it) }.filter { it >= 0 }.minOrNull() ?: 0
        // A little before the word, from the beginning of one.
        var from = 0
        if (first > SHOWN / 3) from = text.indexOf(' ', first - SHOWN / 3).let { if (it in 0 until first) it + 1 else first }
        val to = if (from + SHOWN >= text.length) text.length else text.lastIndexOf(' ', from + SHOWN).let { if (it > first) it else from + SHOWN }
        val lead = if (from > 0) "…" else ""
        val shown = lead + text.substring(from, to) + if (to < text.length) "…" else ""
        val cut = folded(shown)
        val marks = words.flatMap { word ->
            generateSequence(at(cut, word)) { at(cut, word, it + 1) }.takeWhile { it >= 0 }.map { it until it + word.length }.toList()
        }.sortedBy { it.first }
        return Hit(item, shown, marks)
    }

    /** Where [word] begins a word in [text], or -1. */
    private fun at(text: String, word: String, from: Int = 0): Int {
        var i = text.indexOf(word, from)
        while (i > 0 && text[i - 1].isLetterOrDigit()) i = text.indexOf(word, i + 1)
        return i
    }

    /** Small letters without accents, each still in its own place, so a find is where it is in the text. */
    fun folded(text: String): String {
        val out = StringBuilder(text.length)
        for (c in text) {
            if (c.code < 0x80) { out.append(c.lowercaseChar()); continue }
            val plain = Normalizer.normalize(c.toString(), Normalizer.Form.NFD).firstOrNull() ?: c
            out.append(if (plain == '’') '\'' else plain.lowercaseChar())
        }
        return out.toString()
    }

    private val NOT_WORD = Regex("[^\\p{L}\\p{N}]+")
    private val BREAK = Regex("\\s*\\n\\s*")
}
