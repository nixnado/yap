package com.yapdictate.android.core

import kotlin.math.abs

/**
 * What there is to show of everything that was heard. [copies] are lines left out because another
 * says the same: the copy's id, and the id of the line that stands for it.
 */
class Overheard(val all: List<YapTranscriptTurn>, val copies: Map<String, String> = emptyMap()) {
    val shown: List<YapTranscriptTurn> = if (copies.isEmpty()) all else all.filter { it.id !in copies }

    companion object {
        /** Not worked out yet, which isn't the same as nothing heard. */
        val NOT_YET = Overheard(emptyList())
    }
}

/**
 * A Mac and a phone in one room both write down what's said there. Here each sentence is shown once,
 * by rules much like those of Raj's `YapOneRoomDeduplicator`. Nothing is deleted. What can't be shown
 * to be a copy is shown twice, which is the lesser mistake: a decision that's hidden is gone.
 *
 * A phone cuts speech into pieces of a few words and a Mac into sentences, so a line isn't compared
 * with a line but with everything the other wrote down around then.
 */
object OneRoom {
    /** How much of a line's words must be there, in order. */
    private const val SAME = 0.62
    /** So few words are only ever a copy beside something longer that is. Two people both say "yeah". */
    private const val SHORT = 3
    private const val WORD_MS = 400L
    /** A phone writes the time when it has made out the words, and a Mac when they began. */
    private const val LATE_MS = 7_000L
    private const val EARLY_MS = 4_000L
    private const val BESIDE_MS = 10_000L
    /** So many words alike are no chance. */
    private const val LONG = 8
    private const val AGAIN_MS = 5 * 60_000L
    /** More than this to compare, and it's shown twice instead of holding everything up. */
    private const val MOST_CELLS = 400_000

    fun of(turns: List<YapTranscriptTurn>): Overheard {
        if (turns.none { it.mac } || turns.all { it.mac }) return Overheard(turns)
        val macs = turns.filter { it.mac }
        // Only what was said while the other listened too.
        val phones = turns.filter { !it.mac }
        val macStream = Stream(near(macs, phones))
        val phoneLines = near(phones, macs).map(::Line)
        if (macStream.words.isEmpty() || phoneLines.isEmpty()) return Overheard(turns)

        val found = ArrayList<Copy>()
        for (line in phoneLines) if (line.words.size > SHORT) macStream.standsFor(line, exactly = false)?.let { found += Copy(line, it) }
        // The other way round: the phone caught more of it.
        val hidden = found.map { it.line.turn.id }.toHashSet()
        val standing = found.map { it.original }.toHashSet()
        val phoneStream = Stream(phoneLines.map { it.turn }.filter { it.id !in hidden })
        for (line in macStream.lines) if (line.turn.id !in standing && line.words.size > SHORT) phoneStream.standsFor(line, exactly = false)?.let { found += Copy(line, it) }

        // One sentence alike says little: people say the same things in two places. In one room there's soon another.
        val times = found.map { it.line.turn.timestampMillis }.toLongArray().apply { sort() }
        val sure = found.filter { c -> c.line.words.size >= LONG || times.count { abs(it - c.line.turn.timestampMillis) <= AGAIN_MS } > 1 }
        val copies = HashMap<String, String>()
        sure.associateTo(copies) { it.line.turn.id to it.original }
        val places = sure.map { it.line.turn.timestampMillis }.toLongArray().apply { sort() }
        for (line in phoneLines) if (line.words.size in 1..SHORT && beside(places, line.turn.timestampMillis)) {
            macStream.standsFor(line, exactly = true)?.takeIf { it !in copies }?.let { copies[line.turn.id] = it }
        }
        return Overheard(turns, copies)
    }

    /** [line] says what [original] does. */
    private class Copy(val line: Line, val original: String)

    /** Those of [turns] that were said about when one of [others] was. Both are in order. */
    private fun near(turns: List<YapTranscriptTurn>, others: List<YapTranscriptTurn>): List<YapTranscriptTurn> {
        val times = others.map { it.timestampMillis }.toLongArray().apply { sort() }
        // As long as a line may go on, and a little more.
        return turns.filter { t -> beside(times, t.timestampMillis, 90_000L) }
    }

    private fun beside(times: LongArray, at: Long, within: Long = BESIDE_MS): Boolean {
        val i = times.binarySearch(at).let { if (it < 0) -it - 1 else it }
        return i < times.size && times[i] - at <= within || i > 0 && at - times[i - 1] <= within
    }

    private class Line(val turn: YapTranscriptTurn) {
        val words = words(turn.text)
        /** When its word [i] was said, about. */
        fun at(i: Int): Long = if (turn.mac) turn.timestampMillis + i * WORD_MS else turn.timestampMillis - (words.size - i) * WORD_MS
        val from get() = at(0)
        val to get() = at(words.size)
    }

    /** Every word one of the two wrote down, in the order they were said. */
    private class Stream(turns: List<YapTranscriptTurn>) {
        class Word(val text: String, val at: Long, val line: Line) { var isTaken = false }

        val lines = turns.map(::Line)
        val words: List<Word> = lines.flatMap { l -> l.words.mapIndexed { i, w -> Word(w, l.at(i), l) } }.sortedBy { it.at }

        /** The line that says what [line] does, whose words are then taken: what's said twice is heard twice. */
        fun standsFor(line: Line, exactly: Boolean): String? {
            // The one that's late is the phone, whichever way round it's asked.
            val (before, after) = if (line.turn.mac) EARLY_MS to LATE_MS else LATE_MS to EARLY_MS
            val first = words.partition { it.at >= line.from - before }
            val end = words.partition { it.at > line.to + after }
            val here = (first until end).map { words[it] }.filter { !it.isTaken }
            if (here.isEmpty() || line.words.size.toLong() * here.size > MOST_CELLS) return null
            val pairs = align(line.words, here.map { it.text })
            if (pairs.isEmpty()) return null
            val said = pairs.map { it.first }.toSet()
            val heard = pairs.map { it.second }.toSet()
            if (exactly) {
                if (said.size < line.words.size || heard.max() - heard.min() >= line.words.size) return null
            } else {
                if (said.size < SAME * line.words.size || said.size < SHORT) return null
                // Most of the words that matter, and not just the "I think we should" around them.
                val telling = line.words.indices.filter { line.words[it] !in COMMON }
                if (telling.count { it in said } * 2 <= telling.size && (telling.isNotEmpty() || said.size < line.words.size)) return null
                // One heard a "not", a day or a number that the other didn't: only you can tell who's right.
                if (line.words.indices.any { it !in said && isWeighty(line.words[it]) }) return null
                if ((heard.min()..heard.max()).any { it !in heard && isWeighty(here[it].text) }) return null
            }
            heard.forEach { here[it].isTaken = true }
            return heard.groupingBy { here[it].line.turn.id }.eachCount().maxBy { it.value }.key
        }

        private fun List<Word>.partition(holds: (Word) -> Boolean): Int {
            var low = 0
            var high = size
            while (low < high) { val middle = (low + high) / 2; if (holds(this[middle])) high = middle else low = middle + 1 }
            return low
        }
    }

    /** Where [a] is in [b], as pairs of places: the best stretch, in which few words are missing or too many. */
    private fun align(a: List<String>, b: List<String>): List<Pair<Int, Int>> {
        val wide = b.size + 1
        val score = IntArray((a.size + 1) * wide)
        var best = 0
        for (i in 1..a.size) for (j in 1..b.size) {
            val on = score[(i - 1) * wide + j - 1] + if (same(a[i - 1], b[j - 1])) 2 else -1
            val s = maxOf(0, on, maxOf(score[(i - 1) * wide + j], score[i * wide + j - 1]) - 1)
            score[i * wide + j] = s
            if (s > score[best]) best = i * wide + j
        }
        val pairs = ArrayList<Pair<Int, Int>>()
        var i = best / wide
        var j = best % wide
        while (i > 0 && j > 0 && score[i * wide + j] > 0) {
            val s = score[i * wide + j]
            val isSame = same(a[i - 1], b[j - 1])
            when {
                s == score[(i - 1) * wide + j - 1] + if (isSame) 2 else -1 -> { if (isSame) pairs += i - 1 to j - 1; i--; j-- }
                s == score[(i - 1) * wide + j] - 1 -> i--
                else -> j--
            }
        }
        return pairs.asReversed()
    }

    /** "book" and "books", but not a day for another. */
    private fun same(a: String, b: String): Boolean {
        if (a == b) return true
        val (short, long) = if (a.length < b.length) a to b else b to a
        return short.length >= 4 && long.length - short.length <= 2 && long.startsWith(short) && !isWeighty(short) && !isWeighty(long)
    }

    private fun isWeighty(word: String) = word in NEGATIONS || word in DATES || word in DECISIONS || word.any(Char::isDigit)

    /** Small letters, without marks, accents, "um"s and stutters, with "can't" as "can not" and "two" as "2". */
    internal fun words(text: String): List<String> {
        val words = ArrayList<String>()
        for (piece in SearchAll.folded(text).replace(APOSTROPHE, "").split(NOT_WORD)) if (piece.isNotEmpty() && piece !in FILLERS && piece != words.lastOrNull()) words += piece
        return words.flatMap { WRITTEN_OUT[it] ?: listOf(it) }
    }

    private fun set(words: String) = words.split(' ').toHashSet()
    private val APOSTROPHE = Regex("['’‘ʼ`´]")
    private val NOT_WORD = Regex("[^\\p{L}\\p{M}\\p{N}]+")
    private val FILLERS = set("um umm uh uhh uhm er erm ah hm hmm mm mmm")
    private val COMMON = set(
        "a an the and or but so if then of to in on at for from with by as it its is are was were be been am do does did have has had i im ive ill you youre we well he she they them me us " +
            "my your our this that thats these those there here will would can could should just like really think know going gonna yeah yes okay ok"
    )
    private val NEGATIONS = set("not no nope nah never none nothing nobody nowhere neither nor without")
    private val DATES = set("monday tuesday wednesday thursday friday saturday sunday yesterday today tomorrow tonight january february march april may june july august september october november december")
    private val DECISIONS = set(
        "approve approved accept accepted reject rejected deny denied decline declined confirm confirmed cancel canceled cancelled allow allowed block blocked enable enabled disable disabled " +
            "agree agreed disagree disagreed buy bought sell sold pay paid refund refunded include included exclude excluded add added remove removed delete deleted keep kept drop dropped " +
            "start started stop stopped open opened close closed lock locked unlock unlocked increase increased decrease decreased raise raised lower lowered reduce reduced pass passed fail failed " +
            "hire hired fire fired ship shipped hold delay delayed on off up down more less before after true false right wrong left"
    ) - set("on up down right left more before after hold")
    private val WRITTEN_OUT: Map<String, List<String>> = HashMap<String, List<String>>().apply {
        put("cannot", listOf("can", "not")); put("cant", listOf("can", "not")); put("wont", listOf("will", "not")); put("aint", listOf("is", "not"))
        put("gonna", listOf("going", "to")); put("wanna", listOf("want", "to")); put("gotta", listOf("got", "to"))
        for (verb in listOf("do", "does", "did", "would", "could", "should", "must", "might", "need", "is", "are", "was", "were", "have", "has", "had")) put(verb + "nt", listOf(verb, "not"))
        listOf("two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve").forEachIndexed { i, n -> put(n, listOf("${i + 2}")) }
    }
}
