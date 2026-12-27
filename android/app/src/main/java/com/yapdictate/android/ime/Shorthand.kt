package com.yapdictate.android.ime

import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.min

/** What a short sentence was written out as, and which words of it to look at again. */
data class Expansion(val text: String, val doubts: List<Doubt>)

/**
 * A word in [Expansion.text], from [start] until [end], that may be wrong or would change the
 * meaning if it were. [others] is what else it may be, likeliest first; [typed] is what was there.
 */
data class Doubt(val start: Int, val end: Int, val typed: String, val others: List<String>)

/**
 * Reads a sentence that was typed short: `cn u snd th rprt` is "Can you send the report". A port of
 * the decoder in Yap for iPhone (`YapShorthandDecoder`).
 *
 * Every word has readings, each with a cost: the short forms everybody knows, and the words it may
 * be without its vowels. What one word says about the next ([WordContext]) decides between them,
 * for the whole sentence at once.
 *
 * A word that is a word stays as it is, and so does anything that may be deliberate: capitals, a
 * name, a number, an address.
 *
 * [own] is how often the user has written a word (lowercase). It only speaks for what a short form
 * may stand for: somebody who often writes `cn` still means "can".
 */
internal class Shorthand(lexicon: GlideLexicon, private val pairs: GlidePairs, private val own: (String) -> Int = { 0 }) {
    private val index by lazy { ConsonantIndex(lexicon) }

    /** Null when nothing in [text] is short for anything. */
    fun expand(text: String): Expansion? {
        val all = pieces(text)
        // Only the end of an endless text is read; the rest stays as it is.
        val pieces = all.takeLast(MAX_WORDS)
        val goesOn = pieces.size < all.size
        val found = pieces.indices.map { i ->
            readings(pieces[i], pieces.getOrNull(i - 1), pieces[i].startsSentence && !(goesOn && i == 0))
        }
        val short = found.count { !it[0].isTyped }
        if (short == 0 && found.all { it.size == 1 }) return null
        // Among words written in full, one odd one is more likely meant as it is: "the nearest atm".
        val readings = if (short * ALONE_AMONG >= pieces.size) found else found.map { own ->
            own.map { if (it.isTyped && it.cost == AS_TYPED) Reading(it.text, AS_TYPED_ALONE, isTyped = true) else it }
        }

        val through = costs(pieces, readings, goesOn)
        val out = StringBuilder()
        val doubts = ArrayList<Doubt>()
        var copied = 0
        var warnings = 0
        var isExpanded = false
        for ((i, piece) in pieces.withIndex()) {
            val ranked = readings[i].indices.sortedBy { through[i][it] }
            val best = readings[i][ranked[0]]
            // One word alone may belong in the middle of something.
            val isCapital = piece.isTitle || piece.startsSentence && !(goesOn && i == 0) && pieces.size > 1
            fun shown(reading: Reading) = if (isCapital && !reading.isTyped) reading.text.replaceFirstChar(Char::uppercase) else reading.text

            out.append(text, copied, piece.from)
            copied = piece.to
            val start = out.length
            if (best.isTyped) {
                val isMe = piece.word == "i" || piece.word.startsWith("i'") || piece.word.startsWith("i’")
                out.append(if (isMe) piece.word.replaceFirstChar(Char::uppercase) else piece.word)
            } else {
                isExpanded = true
                out.append(shown(best))
            }

            val lead = if (ranked.size > 1) through[i][ranked[1]] - through[i][ranked[0]] else Double.POSITIVE_INFINITY
            val isUnsure = 1 - exp(-lead) < SURE
            val runnersUp = ranked.drop(1).map { readings[i][it] }
            // More than a few warnings would hide the sentence.
            val isWarning = !best.isTyped && !best.isSettled && warnings < MAX_WARNINGS && WordWeight.changesMeaning(best.text)
            if (isWarning) warnings++
            if (isUnsure || isWarning) {
                val others = runnersUp.filter { !it.isTyped }.map(::shown).distinct().take(MAX_OTHERS)
                doubts += Doubt(start, out.length, piece.word, others)
            }
        }
        // An "i" that is to be a capital is no reason to change anything.
        if (!isExpanded) return null
        out.append(text, copied, text.length)
        return Expansion(out.toString(), doubts)
    }

    // ---------- the sentence, taken apart ----------

    /** A word of the text, without the marks round it: `"cn?` is a quotation mark, the word and a question mark. */
    private class Piece(val word: String, val from: Int, val to: Int, val startsSentence: Boolean) {
        val lower = word.lowercase()
        val isPlain = word.isNotEmpty() && word.all { it in 'a'..'z' || it in 'A'..'Z' }
        val isNumber = word.isNotEmpty() && word.last().isDigit() && word.all { it.isDigit() || it in ".,:/-$€£" }
        val hasCapital = word.any(Char::isUpperCase)
        /** A capital and then none: the only kind that says nothing where a sentence begins. */
        val isTitle = hasCapital && word.count(Char::isUpperCase) == 1 && word.first(Char::isLetter).isUpperCase()
    }

    private fun pieces(text: String): List<Piece> {
        val found = ArrayList<Piece>()
        var at = 0
        var startsSentence = true
        while (at < text.length) {
            if (text[at].isWhitespace()) {
                if (text[at] == '\n') startsSentence = true
                at++
                continue
            }
            var from = at
            while (at < text.length && !text[at].isWhitespace()) at++
            var to = at
            while (from < to && text[from] in OPENING) from++
            while (to > from && text[to - 1] in CLOSING) to--
            val word = text.substring(from, to)
            found += Piece(word, from, to, startsSentence)
            val end = text.substring(to, at)
            startsSentence = end.any { it in "!?…" } || '.' in end && word.lowercase() !in ABBREVIATIONS
        }
        return found
    }

    // ---------- what a word may be ----------

    /** [isTyped] when it's only what was typed, and [isSettled] when there's nothing to doubt about it. */
    private class Reading(val text: String, val cost: Double, val isTyped: Boolean = false, val isSettled: Boolean = false) {
        /** What the word before is asked about, and the word after. */
        val first = text.substringBefore(' ').lowercase()
        val last = text.substringAfterLast(' ').lowercase()
    }

    /** What [piece] may be short for, or only itself. */
    private fun readings(piece: Piece, previous: Piece?, isFirst: Boolean): List<Reading> {
        val short = piece.lower
        val asTyped = listOf(Reading(piece.word, 0.0, isTyped = true))
        if (short.isEmpty() || short.length > GlideLexicon.MAX_KEYS) return asTyped
        // Capitals are meant, but for the one a sentence begins with.
        if (piece.hasCapital && !(piece.isTitle && isFirst)) return asTyped
        if (previous?.isNumber == true && short in ShortForms.UNITS) return asTyped
        if (short.length == 1 && previous != null && previous.lower in ShortForms.LABELS) return asTyped
        if (short in ShortForms.KEPT || short == "a" || short == "i") return asTyped

        val found = LinkedHashMap<String, Reading>()
        fun add(text: String, cost: Double) {
            if (text !in found) found[text] = Reading(text, cost)
        }
        ShortForms.expansions(short).forEachIndexed { place, text -> add(text, KNOWN + NEXT_KNOWN * place) }
        if (piece.isPlain) {
            // "Ill be there": the one word that's nearly always the other when something is done after it.
            if (short == "ill") return asTyped + Reading("I'll", ILL)
            // A word that happens to be a short form has been handled by now. Any other is what it is.
            if (found.isEmpty() && index.contains(short)) return asTyped
            ShortForms.CONTRACTIONS[short]?.let { return listOf(Reading(it, 0.0, isSettled = true)) }
            if (short.length > 1) for ((text, cost) in withoutVowels(short)) add(text, cost)
        }
        if (found.isEmpty()) return asTyped
        return found.values.sortedBy { it.cost }.take(MAX_READINGS) + Reading(piece.word, AS_TYPED, isTyped = true)
    }

    private fun withoutVowels(short: String): List<Pair<String, Double>> {
        // Most of what has a vowel after its first letter, and is no word we know, is a name or
        // another language. Not so with a last "e" or "o", or when hardly anything is missing.
        val vowels = short.drop(1).count(ConsonantIndex::isVowel)
        val isNearlyWhole = vowels > 0 && !(vowels == 1 && short.last() in "eo")
        if (isNearlyWhole && (short.length < 5 || own(short) >= OWN_USES)) return emptyList()
        val found = ArrayList<Pair<String, Double>>()
        for (match in index.matches(short)) {
            if (match.dropped == 0 || WordWeight.isCoarse(match.word)) continue
            if (isNearlyWhole && (match.dropped > 2 || match.prior > NEARLY_WHOLE_PRIOR)) continue
            val uses = own(match.word.lowercase())
            // A word of the user's is as common as their other words, whatever it is in the language.
            val prior = if (uses >= OWN_USES) min(match.prior, OWN_PRIOR) else match.prior
            var cost = LEFT_OUT + RARE * prior + DROPPED * match.dropped + KEPT_VOWEL * vowels
            if (WordWeight.isName(match.word)) cost += NAME
            if (uses >= OWN_USES) cost -= min(OWN_LIMIT, OWN * ln(1.0 + uses))
            found += match.word to cost
        }
        return found.sortedBy { it.second }.take(MAX_READINGS)
    }

    // ---------- the whole sentence ----------

    /**
     * What the cheapest sentence costs with each of the readings in it: up to that word from the
     * front, and from there on from the back.
     */
    private fun costs(pieces: List<Piece>, readings: List<List<Reading>>, goesOn: Boolean): List<DoubleArray> {
        val context = WordContext(pairs)
        val through = readings.map { own -> DoubleArray(own.size) { own[it].cost } }
        // What each reading takes off the next word's: by the next word's reading, then this one's.
        val steps = ArrayList<Array<DoubleArray>>(readings.size)
        for (i in readings.indices) {
            // The words before these weren't read, so there's nothing to go by.
            val isCut = goesOn && i == 0
            val before = if (pieces[i].startsSentence || isCut) null else readings[i - 1]
            val earlier = if (i > 1 && before != null && !pieces[i - 1].startsSentence) readings[i - 2][0].last else null
            steps += Array(readings[i].size) { to ->
                val word = readings[i][to].first
                if (before != null) DoubleArray(before.size) { context.bonus(word, before[it].last, earlier) }
                else DoubleArray(readings.getOrNull(i - 1)?.size ?: 1) { if (isCut) 0.0 else context.bonus(word, null) }
            }
            for (to in through[i].indices) {
                through[i][to] += steps[i][to].indices.minOf { from -> (if (i > 0) through[i - 1][from] else 0.0) - steps[i][to][from] }
            }
        }
        var after = DoubleArray(readings.lastOrNull()?.size ?: 0)
        for (i in readings.indices.reversed()) {
            val next = after
            if (i > 0) after = DoubleArray(readings[i - 1].size) { from ->
                readings[i].indices.minOf { to -> readings[i][to].cost - steps[i][to][from] + next[to] }
            }
            for (to in next.indices) through[i][to] += next[to]
        }
        return through
    }

    private companion object {
        /** Longer than any sentence. */
        const val MAX_WORDS = 80
        const val MAX_READINGS = 10
        const val MAX_OTHERS = 3
        const val MAX_WARNINGS = 3
        /** Under this a word is one to look at again. */
        const val SURE = 0.6

        // What a reading costs, in the units of [GlideLexicon.prior]: a natural logarithm of how unlikely it is.
        const val KNOWN = 0.3
        const val NEXT_KNOWN = 0.9
        const val LEFT_OUT = 0.6
        const val RARE = 0.85
        const val DROPPED = 0.1
        const val NAME = 1.5
        /** Vowels that were typed are there because the word is written with them. */
        const val KEPT_VOWEL = 1.2
        const val AS_TYPED = 6.0
        const val AS_TYPED_ALONE = 4.2
        /** One short word among this many or more is an odd one out. */
        const val ALONE_AMONG = 5
        const val ILL = 1.0

        /** What a word gains for being one the user writes, for each doubling or so, and at most. */
        const val OWN = 0.35
        const val OWN_LIMIT = 1.0
        /** Written this often, an unknown word is one of theirs. */
        const val OWN_USES = 2
        /** About as common as the five hundredth word. */
        val OWN_PRIOR = GlideLexicon.priorCost(500).toDouble()
        /** Among the first 6,000 words or so. */
        val NEARLY_WHOLE_PRIOR = GlideLexicon.priorCost(6_000).toDouble()

        const val OPENING = "([{“‘«\"'”’"
        const val CLOSING = ".!?…)]}”’\"'»,;:"
        val ABBREVIATIONS = setOf("dr", "mr", "mrs", "ms", "st", "vs", "etc", "e.g", "i.e", "a.m", "p.m", "no")
    }
}
