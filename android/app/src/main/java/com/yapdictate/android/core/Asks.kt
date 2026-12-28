package com.yapdictate.android.core

/** What one of you wants from you: something they asked, or something you said you'd do. */
enum class AskKind { ASKED, PROMISED }

/** [text] is what's wanted, and [from] the message it's in. [answered]: you've written to them since. */
data class Ask(val kind: AskKind, val text: String, val from: YapMessage, val answered: Boolean = false)

/** Names a message among the others in a conversation. It has nothing of what was said in it. */
val YapMessage.key: String get() = "$app|$atMillis|${text.hashCode()}"

/**
 * What people have asked you lately, and what you've promised them. The words themselves say most of
 * it, at once and in any language that has a question mark. Gemini Nano, when it's there, finds
 * what was asked without one ([understand], [together]). It isn't asked what's been answered: it
 * can't tell. Writing back is what answers.
 *
 * Yap can't see everything you send in other apps, so "no answer yet" is only as far as it knows.
 */
object Asks {
    const val WEEK_MS = 7 * 24 * 3_600_000L
    private const val LONGEST = 160

    /** In [messages], oldest first, from the last week and without what you've [settled]. */
    fun find(messages: List<YapMessage>, now: Long, settled: Set<String> = emptySet()): List<Ask> {
        val lately = messages.filter { now - it.atMillis < WEEK_MS }
        val wrote = lately.lastOrNull { it.mine }?.atMillis ?: Long.MIN_VALUE
        val found = lately.filter { it.key !in settled }.mapNotNull { m ->
            if (m.mine) promised(m.text)?.let { Ask(AskKind.PROMISED, it, m) } else asked(m.text)?.let { Ask(AskKind.ASKED, it, m, answered = wrote > m.atMillis) }
        }
        // Asked again in the same words, it's the last time that counts.
        return inOrder(found.asReversed().distinctBy { it.kind to bare(it.text) })
    }

    /** What's waiting first, the latest before the rest. */
    private fun inOrder(asks: List<Ask>) = asks.sortedWith(compareBy<Ask> { it.answered }.thenBy { it.kind }.thenByDescending { it.from.atMillis })

    /** The part of [text] that asks for something, if any of it does. */
    fun asked(text: String): String? = part(text) { s, low -> '?' in s || '؟' in s || '？' in s || REQUEST.containsMatchIn(low) }

    /** The part of [text] in which you say you'll do something. */
    fun promised(text: String): String? = part(text) { s, low -> '?' !in s && PROMISE.containsMatchIn(low) && !NOT.containsMatchIn(low) && bare(s).count { it == ' ' } > 1 }

    private fun part(text: String, wanted: (String, String) -> Boolean): String? {
        val said = text.replace(ADDRESS, " ").split(SENTENCE).map { it.trim() }.filter { s ->
            val bare = bare(s)
            bare.isNotEmpty() && !isSmallTalk(bare) && wanted(s, SearchAll.folded(s))
        }
        val all = said.joinToString(" ").replace(Regex("\\s+"), " ")
        return if (all.isEmpty()) null else if (all.length <= LONGEST) all else all.take(LONGEST).substringBeforeLast(' ') + "…"
    }

    /**
     * The same for what the two of you said to each other out loud. Talk is full of questions that are
     * answered on the spot, so of theirs only a favour counts, and only one that takes longer than that.
     * Saying something back doesn't do it: [wroteAt], when you last wrote to them, may have.
     */
    fun aloud(said: List<YapMessage>, wroteAt: Long, now: Long, settled: Set<String> = emptySet()): List<Ask> = inOrder(
        said.filter { now - it.atMillis < WEEK_MS && it.key !in settled }.mapNotNull { m ->
            if (m.mine) promised(m.text)?.let { Ask(AskKind.PROMISED, it, m) }
            else part(m.text) { _, low -> REQUEST.containsMatchIn(low) && !AT_ONCE.containsMatchIn(low) }?.let { Ask(AskKind.ASKED, it, m, answered = wroteAt > m.atMillis) }
        }.asReversed().distinctBy { it.kind to bare(it.text) }
    )

    fun both(written: List<Ask>, aloud: List<Ask>): List<Ask> = if (aloud.isEmpty()) written else inOrder(written + aloud)

    // ---------- with Gemini Nano ----------

    /**
     * Reads what a model wrote about [read]. Every line has to name the message it's from. One from
     * the wrong side, or that shares no word with what was said, or has a number in it that wasn't
     * there, is left out.
     */
    fun understand(written: String, read: List<YapMessage>): List<Ask> = written.lines().mapNotNull { raw ->
        val line = raw.trim().trimStart('-', '•', '*', ' ')
        val kind = when (line.substringBefore(':').trim().trim('*').lowercase()) {
            "asked" -> AskKind.ASKED
            "promised" -> AskKind.PROMISED
            else -> return@mapNotNull null
        }
        val said = line.substringAfter(':')
        val at = YapQuickRecapEngine.source.find(said) ?: return@mapNotNull null
        val from = at.groupValues[1].toIntOrNull()?.let { read.getOrNull(it - 1) } ?: return@mapNotNull null
        if (from.mine != (kind == AskKind.PROMISED)) return@mapNotNull null
        val text = said.substring(0, at.range.first).trim().trim('*', '"', ' ').removeSuffix(".")
        val theirs = YapQuickRecapEngine.words(from.text).toSet()
        if (YapQuickRecapEngine.words(text).none { it in theirs }) return@mapNotNull null
        if (Regex("\\d+").findAll(text).any { it.value !in from.text }) return@mapNotNull null
        // "Haha true" is no promise, and nor does "how are you" ask for anything, whatever a model says.
        if (kind == AskKind.PROMISED && bare(from.text).count { it == ' ' } < 2 || from.text.split(SENTENCE).all { isSmallTalk(bare(it)) }) return@mapNotNull null
        Ask(kind, text, from)
    }

    /** What's [found] in [messages], and what was [written] of it that the words didn't show. */
    fun together(found: List<Ask>, written: List<Ask>, messages: List<YapMessage>, settled: Set<String> = emptySet()): List<Ask> {
        val had = found.map { it.from.key }.toSet() + settled
        val here = messages.toHashSet()
        val wrote = messages.lastOrNull { it.mine }?.atMillis ?: Long.MIN_VALUE
        val said = found.map { bare(it.from.text) }.toSet()
        val more = written.filter { it.from in here && it.from.key !in had && bare(it.from.text) !in said }.asReversed().distinctBy { bare(it.from.text) }
        return inOrder(found + more.map { it.copy(answered = it.kind == AskKind.ASKED && wrote > it.from.atMillis) })
    }

    // ---------- words ----------

    private fun bare(s: String) = SearchAll.folded(s).replace("'", "").split(NOT_WORD).filter { it.isNotEmpty() }.joinToString(" ")

    private fun isSmallTalk(bare: String) = bare in SMALL_TALK || bare.replace(GREETING, "").let { it.isEmpty() || it in SMALL_TALK }

    private val GREETING = Regex("^(?:(?:he+y+|hi+|hello+|yo+|oh|haha+|lol|btw|so|and|good morning|good evening)(?: |$))+")
    private val NOT_WORD = Regex("[^\\p{L}\\p{M}\\p{N}]+")
    private val ADDRESS = Regex("(?:https?://|www\\.)\\S+", RegexOption.IGNORE_CASE)
    private val SENTENCE = Regex("(?<=[.!?…؟？。！])\\s+|\\n+")
    private val REQUEST = Regex(
        "\\b(?:can|could|would|will) (?:you|u|ya)\\b|\\b(?:please|pls|plz)\\b|\\b(?:let me know|lmk)\\b|\\bdon'?t forget\\b|\\b(?:need|want) you to\\b|\\bremember to\\b|" +
            "^(?:hey,? |also,? |and |just |so )?(?:send|call|text|bring|give|tell|show|get|buy|remind|help|ping|email|forward|pass) (?:me|us)\\b"
    )
    /** What's asked of somebody who's right there, and done or not a moment later. */
    private val AT_ONCE = Regex(
        "\\b(?:can|could|would|will) (?:you|u|ya) (?:just |please |maybe |even )*(?:hear|see|repeat|say|pass|hold|wait|move|open|close|stop|turn|look|come|go|sit|stand|imagine|believe|guess|explain|show|tell|give|do|be|not|mute|share|scroll|click|try|start|speak|talk|understand)\\b|" +
            "\\b(?:wait|hold on|come here|look|listen|stop|sit down),? (?:please|pls)\\b|\\b(?:please|pls) (?:wait|hold|come|look|listen|stop|sit|go|say|pass|open|close|mute)\\b|^(?:(?:hey|also|and|just|so),? )*(?:tell|show|give|pass|let) (?:me|us)\\b"
    )
    private val PROMISE = Regex(
        "\\bi'll\\b|\\bi will\\b|\\bi'?m (?:going to|gonna)\\b|\\blet me (?:check|ask|find|look|see|get|think)\\b|" +
            "^ill (?:send|call|check|bring|do|get|ask|let|tell|pay|book|pick|text|try|look|find|make|come|be|take|write)\\b"
    )
    private val NOT = Regex("\\b(?:i'll|i will|i'?m) (?:not|never)\\b")
    /** Questions that don't want anything. */
    private val SMALL_TALK = setOf(
        "how are you", "how are you doing", "how r u", "hru", "how is it going", "hows it going", "whats up", "wassup", "sup", "wyd", "wbu", "hbu", "what about you", "how about you", "and you",
        "you there", "u there", "are you there", "hello", "hi", "hey", "really", "right", "ok", "okay", "huh", "what", "why", "no", "yes", "seriously", "lol", "you know", "ya know", "isnt it",
        "guess what", "yes please", "no please", "please", "oh please", "who knows", "why not", "so what", "is it", "for real", "fr", "eh", "no way",
    )
}
