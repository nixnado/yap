package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

/** Where a finger came down, in the same units as the middles of the keys. [space] when it was on the space bar. */
data class BlindTap(val x: Float, val y: Float, val space: Boolean = false)

/**
 * One word of a sentence typed without looking. [sure] is how likely it is to be right, 0 to 1, and
 * [others] what else it may be, likeliest first.
 */
data class BlindWord(val text: String, val sure: Float, val others: List<String>)

/**
 * Reads a sentence typed without looking, all of it at once. Where the finger was says more than
 * which key it hit, and a hand that nobody watches is off by about the same amount on every tap.
 *
 * It does what Yap for iPhone does (`YapBurstReader` and `YapReedDecoder`), in another way. There
 * the hand's drift is learned from the words that were read for sure, and every word is spelled out
 * tap by tap. Here the drift is the one with which the whole sentence makes the best words, and each
 * word is held against every word of its length and one letter more or less, which is quick because
 * words that begin alike are looked at together. What a mistake costs is the iPhone's.
 *
 * A hand that has slid down hits the space bar for a "b", and one that has slid up a "b" for a
 * space. So a tap near the edge between them is taken for whichever makes the better sentence.
 *
 * Every cost is a natural logarithm of how unlikely something is: a tap that far from its key, a
 * word that rare, a letter left out. They add up, and the least is the likeliest.
 *
 * [own] is how often the user has written a word (lowercase).
 */
internal class BlindTyping(lexicon: GlideLexicon, private val pairs: GlidePairs, private val own: (String) -> Int = { 0 }) {
    private val list by lazy { TappedWords(lexicon) }

    /**
     * The words of [taps], as they're written in the middle of a sentence. [centers] are the middles
     * of the 26 letter keys and [pitch] is from one key to the next. Empty when there's nothing to read.
     *
     * There may be more words or fewer than the space bar was hit for.
     */
    fun read(taps: List<BlindTap>, centers: Map<Char, Offset>, pitch: Float): List<BlindWord> {
        if (!(pitch > 0)) return emptyList()
        val keyX = DoubleArray(26)
        val keyY = DoubleArray(26)
        for (key in 0 until 26) {
            val center = centers[LETTERS[key]] ?: return emptyList()
            keyX[key] = center.x / pitch.toDouble()
            keyY[key] = center.y / pitch.toDouble()
        }
        val sentence = taps.filter { it.space || it.x.isFinite() && it.y.isFinite() }
        val runs = runs(sentence, pitch, keyX, keyY)
        if (runs.isEmpty()) return emptyList()
        val drift = settleDrift(runs)
        return settleWords(segments(sentence, drift, pitch, keyX, keyY))
    }

    // ---------- the taps ----------

    /** The taps of one word, in key widths, and what each letter would cost at each of them. */
    private class Run(val x: DoubleArray, val y: DoubleArray, val keyX: DoubleArray, val keyY: DoubleArray) {
        val size = x.size
        /** 26 to a tap. */
        val cost = DoubleArray(size * 26)
        /** The least the taps from this one on can cost. */
        val rest = DoubleArray(size + 1)

        fun moveBy(dx: Double, dy: Double) {
            for (tap in size - 1 downTo 0) {
                var least = Double.MAX_VALUE
                for (key in 0 until 26) {
                    val across = (x[tap] - dx - keyX[key]) / SPREAD_X
                    val down = (y[tap] - dy - keyY[key]) / SPREAD_Y
                    val far = min(SLIP, 0.5 * (across * across + down * down))
                    cost[tap * 26 + key] = far
                    if (far < least) least = far
                }
                rest[tap] = rest[tap + 1] + least
            }
        }

        /** The keys as they were hit. */
        fun literal(): String = String(CharArray(size) { tap ->
            LETTERS[(0 until 26).minBy { cost[tap * 26 + it] }]
        })
    }

    private fun run(taps: List<BlindTap>, pitch: Float, keyX: DoubleArray, keyY: DoubleArray) =
        Run(DoubleArray(taps.size) { taps[it].x / pitch.toDouble() }, DoubleArray(taps.size) { taps[it].y / pitch.toDouble() }, keyX, keyY)

    /** The words as the space bar was hit. */
    private fun runs(taps: List<BlindTap>, pitch: Float, keyX: DoubleArray, keyY: DoubleArray): List<Run> {
        val runs = ArrayList<Run>()
        var from = 0
        for (at in 0..taps.size) {
            if (at < taps.size && !taps[at].space) continue
            if (at > from) runs += run(taps.subList(from, at), pitch, keyX, keyY)
            from = at + 1
        }
        return runs
    }

    // ---------- the drift ----------

    /**
     * Finds how far the hand has slid. It starts from a few places and goes from each of the best
     * to where the words it makes say the taps were off by.
     */
    private fun settleDrift(runs: List<Run>): Drift {
        val starts = ArrayList<Drift>()
        for (dx in STARTS) for (dy in STARTS) starts += tryDrift(runs, dx, dy)
        starts.sortByDescending { it.fit }
        var best = starts[0]
        for (start in starts.take(2)) {
            var here = start
            for (step in 0 until DRIFT_STEPS) {
                val next = tryDrift(runs, here.towardsX, here.towardsY)
                val isSettled = next.fit - here.fit < 0.05
                if (next.fit > here.fit) here = next
                if (isSettled) break
            }
            if (here.fit > best.fit) best = here
        }
        return best
    }

    /** A drift, how well the sentence reads with it, and the one its words speak for. */
    private class Drift(val dx: Double, val dy: Double, val fit: Double, val towardsX: Double, val towardsY: Double)

    private fun tryDrift(runs: List<Run>, dx: Double, dy: Double): Drift {
        var fit = -(dx * dx + dy * dy) / (2 * DRIFT * DRIFT)
        var offX = 0.0
        var offY = 0.0
        // As if a few taps had been seen without any drift: one word says little about the hand.
        var weight = SPREAD_X * SPREAD_X / (DRIFT * DRIFT)
        for (run in runs) {
            run.moveBy(dx, dy)
            val unlisted = run.rest[0] + unlisted(run.size)
            if (run.size !in 2..GlideLexicon.MAX_KEYS) {
                fit -= run.rest[0]
                continue
            }
            val found = Shortlist(DRIFT_WORDS)
            list.scan(run, 0, false, found)
            var sum = exp(-unlisted)
            for (i in 0 until found.size) sum += exp(-found.cost[i])
            fit += ln(sum)
            for (i in 0 until found.size) {
                val share = exp(-found.cost[i]) / sum
                if (share < 0.01) continue
                val from = list.start[found.slot[i]]
                for (tap in 0 until run.size) {
                    val key = list.letters[from + tap].toInt()
                    offX += share * (run.x[tap] - run.keyX[key])
                    offY += share * (run.y[tap] - run.keyY[key])
                }
                weight += share * run.size
            }
        }
        return Drift(dx, dy, fit, offX / weight, offY / weight)
    }

    // ---------- where the words end ----------

    /** Some taps in a row that may be a word: from [from] until [to], with a space or nothing on either side. */
    private class Segment(val from: Int, val to: Int, val readings: List<Reading>) {
        /** The segments that may come right before it, and what the spaces in between cost. None where the sentence begins. */
        val before = ArrayList<Pair<Segment, Double>>()
        /** What the spaces cost that the sentence begins with, if it may begin here, and those it ends with. */
        var opening = NEVER
        var closing = NEVER
        val worthBefore = DoubleArray(readings.size)
        val worthAfter = DoubleArray(readings.size) { -NEVER }
    }

    private fun segments(taps: List<BlindTap>, drift: Drift, pitch: Float, keyX: DoubleArray, keyY: DoubleArray): List<Segment> {
        val whole = run(taps, pitch, keyX, keyY)
        whole.moveBy(drift.dx, drift.dy)
        // The bar is a row below the letters, and starts and ends about two keys in from theirs.
        val row = (keyY.max() - keyY.min()) / 2
        val bar = keyY.max() + row
        val barFrom = keyX.min() + 2.5
        val barTo = keyX.min() + 7.5
        val asSpace = DoubleArray(taps.size)
        val asLetter = DoubleArray(taps.size)
        // How far ahead what was hit is of the other: the less, the closer the call.
        val lead = DoubleArray(taps.size)
        for (tap in taps.indices) {
            val x = whole.x[tap] - drift.dx
            val down = abs(whole.y[tap] - drift.dy - bar)
            val across = if (taps[tap].space) 0.0 else max(0.0, max(barFrom - x, x - barTo))
            val letter = whole.rest[tap] - whole.rest[tap + 1]
            asSpace[tap] = SPACE + 0.5 * (across * across / (SPREAD_X * SPREAD_X) + down * down / (SPREAD_Y * SPREAD_Y))
            lead[tap] = if (taps[tap].space) letter - asSpace[tap] else asSpace[tap] - letter
            // A space made some other way, not on the bar: there's nothing to weigh.
            if (taps[tap].space && !(down < row)) {
                asSpace[tap] = 0.0
                lead[tap] = NEVER
            }
        }
        for (tap in taps.indices) {
            // Only the closest calls near each other are weighed: every one more doubles the ways to read them.
            val near = max(0, tap - NEARBY)..min(taps.lastIndex, tap + NEARBY)
            val closer = near.count { lead[it] < lead[tap] || lead[it] == lead[tap] && it < tap }
            if (lead[tap] < UNLIKELY && closer < CLOSE_CALLS) continue
            if (taps[tap].space) asLetter[tap] = NEVER else asSpace[tap] = NEVER
        }

        val found = ArrayList<Segment>()
        for (from in taps.indices) {
            if (from > 0 && asSpace[from - 1] >= NEVER) continue
            var to = from
            while (to < taps.size && asLetter[to] < NEVER) {
                to++
                if (to < taps.size && asSpace[to] >= NEVER) continue
                val run = run(taps.subList(from, to), pitch, keyX, keyY)
                run.moveBy(drift.dx, drift.dy)
                found += Segment(from, to, readings(run))
            }
        }
        // Two spaces in a row are rare, unless they were hit.
        fun space(tap: Int, next: Int): Double =
            asSpace[tap] + if (next < taps.size && !(taps[tap].space && taps[next].space)) SPACE_AGAIN else 0.0
        val byEnd = found.groupBy { it.to }
        for (segment in found) {
            var cost = 0.0
            var tap = segment.from - 1
            while (tap >= 0 && cost < NEVER) {
                cost += space(tap, if (tap == segment.from - 1) taps.size else tap + 1)
                if (cost < NEVER) byEnd[tap]?.forEach { segment.before += it to cost }
                tap--
            }
            segment.opening = cost
            segment.closing = 0.0
            tap = segment.to
            while (tap < taps.size && segment.closing < NEVER) {
                segment.closing += space(tap, tap + 1)
                tap++
            }
        }
        return found
    }

    // ---------- the words ----------

    private class Reading(val text: String, val cost: Double) {
        val key = text.lowercase()
    }

    /** What one word may be by its taps and how common each is, the likeliest first. */
    private fun readings(run: Run): List<Reading> {
        val found = ArrayList<Reading>()
        val literal = run.literal()
        if (run.size == 1) {
            // The list has no words of one letter.
            for ((text, rank) in SINGLE) found += Reading(text, run.cost[text[0].lowercaseChar() - 'a'] + GlideLexicon.priorCost(rank))
        } else if (run.size <= GlideLexicon.MAX_KEYS) {
            val words = Shortlist(WORDS)
            list.scan(run, 0, run.size >= SHORTEST_WITH_MISTAKE, words)
            if (run.size >= SHORTEST_WITH_MISTAKE) {
                list.scan(run, 1, true, words)
                list.scan(run, -1, true, words)
            }
            for (i in 0 until words.size) {
                val word = list.words[words.slot[i]]
                found += Reading(if (word == "OK") "ok" else word, words.cost[i] - ownBonus(word, list.prior[words.slot[i]]))
            }
        }
        // The keys as they were hit: a name, or a word that's in no list.
        if (found.none { it.key == literal }) {
            val rare = unlisted(run.size)
            found += Reading(literal, run.rest[0] + rare - ownBonus(literal, rare))
        }
        return found.sortedBy { it.cost }.take(READINGS)
    }

    /** What a word costs that no list has: more for each letter, or a whole sentence would pass for one. */
    private fun unlisted(letters: Int): Double = UNLISTED + UNLISTED_LETTER * letters

    /** What [word] gains for being one the user writes: it's as common as their other words, and then some. */
    private fun ownBonus(word: String, prior: Double): Double {
        val uses = own(word.lowercase())
        if (uses < OWN_USES) return 0.0
        return max(0.0, prior - OWN_PRIOR) + min(OWN_LIMIT, OWN * ln(1.0 + uses))
    }

    /** Decides where the words end and what they are, each with those round it. */
    private fun settleWords(segments: List<Segment>): List<BlindWord> {
        val context = WordContext(pairs)
        val steps = HashMap<Pair<Segment, Segment>, Array<DoubleArray>>()
        // The segment the best sentence up to each one came by.
        val cameBy = HashMap<Segment, Segment?>()
        // They're in the order they begin in, so all that may come before one has been seen.
        for (segment in segments) {
            val own = segment.readings
            var most = -NEVER
            for (to in own.indices) {
                val ways = ArrayList<Double>()
                if (segment.opening < NEVER) ways += context.bonus(own[to].key, null) - segment.opening
                if (ways.isNotEmpty() && ways[0] - own[to].cost > most) {
                    most = ways[0] - own[to].cost
                    cameBy[segment] = null
                }
                for ((other, spaces) in segment.before) {
                    val step = steps.getOrPut(other to segment) {
                        val earlier = cameBy[other]?.let { it.readings[0].key }
                        Array(own.size) { word -> DoubleArray(other.readings.size) { context.bonus(own[word].key, other.readings[it].key, earlier) } }
                    }[to]
                    val way = sumOfExp(step.size) { other.worthBefore[it] + step[it] } - spaces
                    ways += way
                    // The likeliest way to divide the taps, whichever words they make.
                    if (way - own[to].cost > most) {
                        most = way - own[to].cost
                        cameBy[segment] = other
                    }
                }
                segment.worthBefore[to] = if (ways.isEmpty()) -NEVER else sumOfExp(ways.size) { ways[it] } - own[to].cost - WORD
            }
        }
        for (segment in segments) if (segment.closing < NEVER) segment.worthAfter.fill(-segment.closing)
        for (segment in segments.asReversed()) {
            for ((other, spaces) in segment.before) {
                val step = steps.getValue(other to segment)
                for (from in other.readings.indices) {
                    val way = sumOfExp(segment.readings.size) { to -> step[to][from] - segment.readings[to].cost - WORD + segment.worthAfter[to] } - spaces
                    other.worthAfter[from] = sumOfExp(2) { if (it == 0) other.worthAfter[from] else way }
                }
            }
        }

        val ends = segments.filter { it.closing < NEVER }
        if (ends.isEmpty()) return emptyList()
        val all = sumOfExp(ends.size) { end -> sumOfExp(ends[end].readings.size) { ends[end].worthBefore[it] } - ends[end].closing }
        val words = ArrayList<BlindWord>()
        var at: Segment? = ends.maxBy { end -> sumOfExp(end.readings.size) { end.worthBefore[it] } - end.closing }
        while (at != null) {
            val segment = at
            val worth = DoubleArray(segment.readings.size) { segment.worthBefore[it] + segment.worthAfter[it] }
            val ranked = worth.indices.sortedByDescending { worth[it] }
            words += BlindWord(
                text = segment.readings[ranked[0]].text,
                sure = exp(worth[ranked[0]] - all).toFloat().coerceIn(0f, 1f),
                others = ranked.drop(1).map { segment.readings[it].text }.distinct().take(OTHERS),
            )
            at = cameBy[segment]
        }
        return words.asReversed()
    }

    /** The logarithm of a sum of exponentials, without any of them overflowing. */
    private inline fun sumOfExp(count: Int, value: (Int) -> Double): Double {
        val values = DoubleArray(count) { value(it) }
        val most = values.max()
        if (most <= -NEVER) return -NEVER
        return most + ln(values.sumOf { exp(it - most) })
    }

    // ---------- the list ----------

    /** The cheapest words so far, in no order. */
    private class Shortlist(private val limit: Int) {
        val slot = IntArray(limit)
        val cost = DoubleArray(limit)
        var size = 0
        private var least = Double.MAX_VALUE
        /** What a word has to cost less than to be worth looking at. */
        var bar = Double.MAX_VALUE
            private set

        fun offer(word: Int, price: Double) {
            if (price >= bar) return
            var place = size
            if (size < limit) size++ else place = (0 until limit).maxBy { cost[it] }
            slot[place] = word
            cost[place] = price
            least = min(least, price)
            bar = least + HOPELESS
            if (size == limit) bar = min(bar, cost.max())
        }
    }

    /**
     * The words by how many letters are tapped for them, doubles and all, and sorted within that:
     * words that begin alike sit together, so one tap too far off rules all of them out at once.
     */
    private class TappedWords(lexicon: GlideLexicon) {
        val words: Array<String>
        val prior: DoubleArray
        /** Every word's letters, 0 for `a` to 25 for `z`, one after another. */
        val letters: ByteArray
        val start: IntArray
        /** How many letters a word begins with that the one before it does too. */
        val shared: IntArray
        /** Where the words of each length begin. */
        val byLength = IntArray(GlideLexicon.MAX_KEYS + 3)

        init {
            class Entry(val word: Int, val typed: String)
            val entries = lexicon.words.indices
                .map { word -> Entry(word, lexicon.words[word].lowercase().filter { it in 'a'..'z' }) }
                .filter { it.typed.length in 2..GlideLexicon.MAX_KEYS }
                .sortedWith(compareBy<Entry> { it.typed.length }.thenBy { it.typed })
            words = Array(entries.size) { lexicon.words[entries[it].word] }
            prior = DoubleArray(entries.size) { lexicon.prior[entries[it].word].toDouble() }
            start = IntArray(entries.size + 1)
            for (slot in entries.indices) start[slot + 1] = start[slot] + entries[slot].typed.length
            letters = ByteArray(start[entries.size])
            shared = IntArray(entries.size)
            for ((slot, entry) in entries.withIndex()) {
                for ((i, letter) in entry.typed.withIndex()) letters[start[slot] + i] = (letter - 'a').toByte()
                byLength[entry.typed.length + 1]++
                val last = entries.getOrNull(slot - 1)?.typed ?: continue
                if (last.length == entry.typed.length) shared[slot] = last.commonPrefixWith(entry.typed).length
            }
            for (length in 1 until byLength.size) byLength[length] += byLength[length - 1]
        }

        /**
         * Offers [found] every word with [more] letters than there are taps: none, one that was left
         * out, or (-1) one tap too many. With [mayErr], two taps of a word may be the wrong way round.
         */
        fun scan(run: Run, more: Int, mayErr: Boolean, found: Shortlist) {
            val taps = run.size
            val length = taps + more
            if (length !in 2..GlideLexicon.MAX_KEYS) return
            val cost = run.cost
            val rest = run.rest
            // What the word costs up to each letter: without a mistake so far, and with one behind it.
            val clean = DoubleArray(length + 1)
            val bent = DoubleArray(length + 1) { NEVER }
            if (more == -1) bent[0] = EXTRA
            var slot = byLength[length]
            val end = byLength[length + 1]
            var known = 0
            while (slot < end) {
                val from = start[slot]
                var at = min(known, shared[slot])
                while (at < length) {
                    val key = letters[from + at].toInt()
                    val before = if (at > 0) letters[from + at - 1].toInt() else -1
                    val straight = if (at < taps) clean[at] + cost[at * 26 + key] else NEVER
                    var crooked = NEVER
                    when (more) {
                        1 -> {
                            crooked = clean[at] + if (key == before) DOUBLE else MISSING
                            if (at > 0) crooked = min(crooked, bent[at] + cost[(at - 1) * 26 + key])
                        }
                        -1 -> {
                            // The tap after this letter was one too many, or the same key again.
                            val again = cost[(at + 1) * 26 + key]
                            crooked = min(bent[at] + again, straight + min(EXTRA, DOUBLE + again))
                        }
                        else -> if (mayErr && at > 0) {
                            crooked = bent[at] + cost[at * 26 + key]
                            if (key != before) crooked = min(crooked, clean[at - 1] + SWAPPED + cost[(at - 1) * 26 + key] + cost[at * 26 + before])
                        }
                    }
                    clean[at + 1] = straight
                    bent[at + 1] = crooked
                    at++
                    val left = min(if (at <= taps) straight + rest[at] else NEVER, crooked + rest[max(0, min(taps, at - more))])
                    // One letter further, a swap may still put right what looks wrong here.
                    val swap = if (mayErr && more == 0 && at < length) clean[at - 1] + SWAPPED else NEVER
                    if (min(left, swap) >= found.bar) {
                        at = -at
                        break
                    }
                }
                if (at == length) {
                    found.offer(slot, (if (more == 0) min(clean[length], bent[length]) else bent[length]) + prior[slot] * RARE)
                    known = length
                    slot++
                } else {
                    // Every word that goes on with the same letter is as far off.
                    known = -at
                    slot++
                    while (slot < end && shared[slot] >= known) slot++
                }
            }
        }
    }

    private companion object {
        const val LETTERS = "abcdefghijklmnopqrstuvwxyz"
        val SINGLE = listOf("I" to 3, "a" to 5)

        /** How widely taps land round where the hand means them, in key widths. */
        const val SPREAD_X = 0.38
        const val SPREAD_Y = 0.36
        /** How far a hand slides, and the places to start looking from. */
        const val DRIFT = 0.25
        val STARTS = doubleArrayOf(-0.3, 0.0, 0.3)
        const val DRIFT_STEPS = 4

        // Yap for iPhone's, fitted to made-up taps.
        const val MISSING = 6.75
        const val EXTRA = 6.75
        /** A double letter tapped once, or a single one twice. */
        const val DOUBLE = 2.07
        const val SWAPPED = 4.95
        /** The most one tap counts for, however far off it was. */
        const val SLIP = 12.6
        const val RARE = 1.0
        const val UNLISTED = 7.0
        const val UNLISTED_LETTER = 1.0

        /** What a tap on the space bar costs beside one on a letter, which is a smaller thing to hit. */
        const val SPACE = 1.8
        /** Two spaces in a row, when it isn't what was hit. */
        const val SPACE_AGAIN = 5.0
        /** This much dearer than the other, a tap is no space, or nothing but one. */
        const val UNLIKELY = 7.0
        /** This many taps to either side, no more than so many may be either. */
        const val NEARBY = 12
        const val CLOSE_CALLS = 8
        /** What every word costs, however common: about what the commonest one's share of all words comes to. */
        const val WORD = 3.0

        const val OWN = 0.35
        const val OWN_LIMIT = 1.5
        const val OWN_USES = 2
        /** About as common as the five hundredth word. */
        val OWN_PRIOR = GlideLexicon.priorCost(500).toDouble()

        /** Shorter words have no letter to spare: with one wrong they could be anything. */
        const val SHORTEST_WITH_MISTAKE = 3
        /** This much dearer than the best word there's no way back. */
        const val HOPELESS = 12.0
        const val NEVER = 1e9
        const val DRIFT_WORDS = 6
        const val WORDS = 14
        const val READINGS = 10
        const val OTHERS = 3
    }
}
