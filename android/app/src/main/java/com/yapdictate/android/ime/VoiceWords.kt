package com.yapdictate.android.ime

/** What a key held while you talk does to the words said meanwhile. */
enum class VoiceKey(val label: String, val sign: String, val about: String) {
    TITLE("Title", "Aa", "the quick fox → The Quick Fox"),
    DIGITS("Digits", "12", "four one five → 415"),
    CODE("Code", "{ }", "foo dot bar → foo.bar"),
    EMOJI("Emoji", "☺", "thumbs up → 👍"),
}

internal object VoiceWords {
    private const val EDGES = ".,!?;:…\"“”'‘’()[]{}«»-–*_"
    private fun core(word: String) = word.trim { it in EDGES }
    private fun plain(word: String) = core(word).lowercase().replace("'", "").replace("’", "")
    /** The marks written against the end of [word]. */
    private fun tail(word: String) = word.takeLastWhile { it in EDGES }

    /**
     * [text] with what [held] says done to it, a range of its words for each key. The words are
     * counted, because the ones heard first and the ones settled on in the end aren't always the same.
     */
    fun apply(text: String, held: List<Pair<VoiceKey, IntRange>>, emoji: (String) -> String? = { null }): String {
        if (held.isEmpty()) return text
        val words = text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (words.isEmpty()) return text
        val keys = arrayOfNulls<VoiceKey>(words.size)
        for ((key, range) in held) for (i in range) if (i in words.indices) keys[i] = key
        val out = StringBuilder()
        var i = 0
        while (i < words.size) {
            var end = i
            while (end < words.size && keys[end] == keys[i]) end++
            val part = words.subList(i, end).joinToString(" ")
            if (out.isNotEmpty()) out.append(' ')
            out.append(keys[i]?.let { change(it, part, emoji) } ?: part)
            i = end
        }
        return out.toString()
    }

    fun change(key: VoiceKey, text: String, emoji: (String) -> String? = { null }): String = when (key) {
        VoiceKey.TITLE -> TypingFixes.titled(text)
        VoiceKey.DIGITS -> digits(text)
        VoiceKey.CODE -> symbols(text)
        VoiceKey.EMOJI -> named(text, emoji)
    }

    // ---------- digits ----------

    private val numbers = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen")
        .split(' ').withIndex().associate { it.value to it.index } +
        "twenty thirty forty fifty sixty seventy eighty ninety".split(' ').withIndex().associate { it.value to (it.index + 2) * 10 }
    private val scales = mapOf("hundred" to 100L, "thousand" to 1_000L, "million" to 1_000_000L, "billion" to 1_000_000_000L)

    /** A run of single digits side by side, as a phone number is said, and anything else as the number it is. */
    fun digits(text: String): String {
        val words = text.split(' ')
        val out = ArrayList<String>()
        var i = 0
        while (i < words.size) {
            val run = ArrayList<Pair<Long, Boolean>>()
            var end = i
            while (end < words.size) {
                // A comma or a full stop ends it: "one, two" is two numbers.
                if (end > i && tail(words[end - 1]).isNotEmpty()) break
                // Said as one word or two, "twenty-three" is the same.
                val said = core(words[end]).lowercase()
                val pieces = said.split('-')
                val word = plain(words[end])
                val scale = scales[word]
                when {
                    scale != null && run.isNotEmpty() -> run += scale to true
                    word == "oh" && run.isNotEmpty() && run.all { !it.second && it.first < 10 } -> run += 0L to false
                    pieces.size == 2 && pieces.all { it in numbers } -> pieces.forEach { run += numbers.getValue(it).toLong() to false }
                    word in numbers -> run += numbers.getValue(word).toLong() to false
                    word.isNotEmpty() && word.length < 10 && word.all { it.isDigit() } -> run += word.toLong() to false
                    word == "and" && run.lastOrNull()?.second == true && end + 1 < words.size && plain(words[end + 1]) in numbers -> Unit
                    else -> break
                }
                end++
            }
            if (run.isEmpty()) { out += words[i]; i++; continue }
            out += words[i].takeWhile { it in EDGES } + written(run) + tail(words[end - 1])
            i = end
        }
        return out.joinToString(" ")
    }

    private fun written(run: List<Pair<Long, Boolean>>): String {
        if (run.none { it.second }) {
            val out = StringBuilder()
            var i = 0
            while (i < run.size) {
                val n = run[i].first
                if (n in 20..90 && n % 10 == 0L && run.getOrNull(i + 1)?.first in 1L..9L) { out.append(n + run[i + 1].first); i += 2 } else { out.append(n); i++ }
            }
            return out.toString()
        }
        var total = 0L
        var group = 0L
        for ((n, scale) in run) when {
            !scale -> group += n
            n == 100L -> group = maxOf(group, 1) * 100
            else -> { total += maxOf(group, 1) * n; group = 0 }
        }
        return (total + group).toString()
    }

    // ---------- code ----------

    private enum class Gap { NONE, BOTH, BEFORE, AFTER }
    /** The longest first: "double equals" before "equals". */
    private val spoken: List<Triple<List<String>, String, Gap>> = listOf(
        Triple("open paren", "(", Gap.NONE), Triple("close paren", ")", Gap.AFTER), Triple("open parenthesis", "(", Gap.NONE), Triple("close parenthesis", ")", Gap.AFTER),
        Triple("open bracket", "[", Gap.NONE), Triple("close bracket", "]", Gap.AFTER), Triple("open brace", "{", Gap.BOTH), Triple("close brace", "}", Gap.BOTH),
        Triple("open angle", "<", Gap.NONE), Triple("close angle", ">", Gap.AFTER), Triple("double equals", "==", Gap.BOTH), Triple("triple equals", "===", Gap.BOTH),
        Triple("not equals", "!=", Gap.BOTH), Triple("less than", "<", Gap.BOTH), Triple("greater than", ">", Gap.BOTH), Triple("fat arrow", "=>", Gap.BOTH),
        Triple("arrow", "->", Gap.BOTH), Triple("equals", "=", Gap.BOTH), Triple("plus", "+", Gap.BOTH), Triple("minus", "-", Gap.BOTH), Triple("times", "*", Gap.BOTH),
        Triple("dot", ".", Gap.NONE), Triple("comma", ",", Gap.AFTER), Triple("double colon", "::", Gap.NONE), Triple("colon", ":", Gap.AFTER), Triple("semicolon", ";", Gap.AFTER),
        Triple("underscore", "_", Gap.NONE), Triple("dash", "-", Gap.NONE), Triple("hyphen", "-", Gap.NONE), Triple("forward slash", "/", Gap.NONE), Triple("slash", "/", Gap.NONE),
        Triple("backslash", "\\", Gap.NONE), Triple("pipe", "|", Gap.BOTH), Triple("ampersand", "&", Gap.BOTH), Triple("at sign", "@", Gap.NONE), Triple("hashtag", "#", Gap.BEFORE),
        Triple("hash", "#", Gap.BEFORE), Triple("dollar sign", "$", Gap.BEFORE), Triple("percent sign", "%", Gap.AFTER), Triple("caret", "^", Gap.NONE), Triple("tilde", "~", Gap.BEFORE),
        Triple("backtick", "`", Gap.NONE), Triple("bang", "!", Gap.BEFORE), Triple("question mark", "?", Gap.AFTER), Triple("exclamation mark", "!", Gap.AFTER),
        Triple("single quote", "'", Gap.NONE), Triple("double quote", "\"", Gap.NONE),
    ).map { (said, sign, gap) -> Triple(said.split(' '), sign, gap) }.sortedByDescending { it.first.size }

    fun symbols(text: String): String {
        val words = text.split(' ')
        val said = words.map { plain(it) }
        val out = StringBuilder()
        var joined = true
        var i = 0
        while (i < words.size) {
            val match = spoken.firstOrNull { (name) -> i + name.size <= said.size && said.subList(i, i + name.size) == name }
            if (match == null) {
                if (!joined) out.append(' ')
                out.append(words[i])
                joined = false
                i++
                continue
            }
            val (name, sign, gap) = match
            if (!joined && (gap == Gap.BOTH || gap == Gap.BEFORE)) out.append(' ')
            out.append(sign)
            joined = gap == Gap.NONE || gap == Gap.BEFORE
            i += name.size
        }
        return out.toString()
    }

    // ---------- emoji ----------

    private const val LONGEST = 5

    /** Every run of words that is the name of an emoji becomes it; [emoji] knows them. */
    fun named(text: String, emoji: (String) -> String?): String {
        val words = text.split(' ')
        val out = ArrayList<String>()
        var i = 0
        while (i < words.size) {
            val found = (minOf(LONGEST, words.size - i) downTo 1).firstNotNullOfOrNull { n ->
                val part = words.subList(i, i + n)
                if (part.dropLast(1).any { tail(it).isNotEmpty() }) null
                else emoji(part.joinToString(" ") { plain(it) })?.let { it to n }
            }
            if (found == null) { out += words[i]; i++ } else { out += found.first; i += found.second }
        }
        return out.joinToString(" ")
    }

    // ---------- picking a suggestion by saying it ----------

    private val order = mapOf(
        "first" to 0, "second" to 1, "third" to 2, "one" to 0, "two" to 1, "three" to 2, "1" to 0, "2" to 1, "3" to 2, "middle" to 1, "last" to -1,
    )
    private val asking = Regex("^(?:pick |choose |take |use )?(?:the )?(?:(first|second|third|middle|last)(?: one| word)|(?:number|option) (one|two|three|1|2|3))$")

    /**
     * Which of [offered] was asked for by saying [heard]: the word itself, "the second one" or
     * "number two". Null if you were just talking. A bare "first" is a word like any other.
     */
    fun picked(heard: String, offered: List<String>): Int? {
        val said = heard.trim().split(Regex("\\s+")).joinToString(" ") { plain(it) }.trim()
        if (said.isEmpty() || offered.size < 2) return null
        offered.indexOfFirst { o -> o.split(' ').joinToString(" ") { plain(it) } == said }.takeIf { it >= 0 }?.let { return it }
        val m = asking.matchEntire(said) ?: return null
        val at = order[m.groupValues[1].ifEmpty { m.groupValues[2] }] ?: return null
        return (if (at < 0) offered.lastIndex else at).takeIf { it in offered.indices }
    }
}
