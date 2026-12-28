package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** What a message was about, where a few plain rules can tell for certain. */
@Serializable
internal enum class MessageKind {
    OnMyWay, RunningLate, Arrived, Thanks,
    /** Something is asked of them: "Can you send me the file?" */
    Request,
    /** "Want to get lunch?" */
    Invitation,
    Question,
    /** "See you at 7" */
    Plan,
    Apology, GoodNight, Birthday, Congratulations,
}

/** One message you sent right after another, and how often. Of the first there's only a number and what it was about, and of who got it only a number. */
@Serializable
internal data class FollowingMessage(
    val after: Long,
    val chat: Long? = null,
    val kind: MessageKind? = null,
    val text: String,
    /** By part of the day: night, morning, afternoon and evening. */
    val uses: List<Int> = List(DAY_PARTS) { 0 },
    val undone: Int = 0,
    val usedAtMillis: Long = 0,
) {
    @Transient val number = Wording.number(Phrase(text).keys)
    val net: Int get() = uses.sum() - 2 * undone

    fun usedIn(part: Int) = uses.getOrElse(part) { 0 }

    companion object {
        const val DAY_PARTS = 4
    }
}

/**
 * What to say next, right after a message went: what you've sent after it before, to them and then to
 * anybody, then what you sent after one about the same thing, then what you often send them at this
 * time of day, then Yap's own. With none of those, nothing. What they answer isn't known here, so it's soon out of date.
 */
internal class FollowUps(
    file: File,
    vault: Vault,
    locked: () -> Boolean,
    scope: CoroutineScope,
    disk: CoroutineDispatcher = Dispatchers.IO,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val pairs = SealedList(file, vault, FollowingMessage.serializer(), locked, scope, disk, now)

    /** What went last to somebody. Only ever in memory. */
    private class Last(val message: SentMessage?, val atMillis: Long, val recent: List<Long>)
    private val last = HashMap<String?, Last>()

    init { refresh() }

    /** Privacy Lock went on or off, or the keyboard came up: lets go of what's known, or reads it again. */
    fun refresh() { isOpen() }

    private fun isOpen(): Boolean = pairs.isOpen().also { if (!it) synchronized(last) { last.clear() } }

    /** [text] went to [chat], or to nobody knows whom: then it follows the last one that did. */
    fun sent(text: String, chat: String?) {
        if (!isOpen()) return
        val message = SentMessage.of(text)
        val time = now()
        val before = synchronized(last) {
            // Two messages further apart than this have nothing to do with each other.
            last.values.removeAll { time - it.atMillis !in 0..PAIR_MS }
            val before = last[chat]
            last[chat] = Last(message, time, (before?.recent.orEmpty() + listOfNotNull(message?.number)).takeLast(RECENT))
            before?.message
        }
        // The same again is one that didn't go through.
        if (message == null || before == null || !message.isShort || message.number == before.number) return
        val part = dayPart(time)
        note(message, before, chat) { p -> p.copy(uses = List(FollowingMessage.DAY_PARTS) { p.usedIn(it) + if (it == part) 1 else 0 }, usedAtMillis = time) }
    }

    /** You picked [text], offered after [after], and took it straight back out. */
    fun undone(text: String, after: String, chat: String?) {
        val message = SentMessage.of(text)?.takeIf { it.isShort } ?: return
        val time = now()
        note(message, SentMessage.of(after) ?: return, chat) { it.copy(undone = it.undone + 1, usedAtMillis = time) }
    }

    private fun note(next: SentMessage, first: SentMessage, chat: String?, count: (FollowingMessage) -> FollowingMessage) {
        val time = now()
        val here = chat?.let(::numberOf)
        pairs.change { known ->
            val at = known.indexOfFirst { it.after == first.number && it.chat == here && it.number == next.number }
            // As it was written last.
            val pair = count(if (at < 0) FollowingMessage(first.number, here, first.kind, next.text) else known[at].copy(kind = first.kind, text = next.text))
            val all = if (at < 0) known + pair else known.toMutableList().also { it[at] = pair }
            if (all.size <= MOST) all
            else all.sortedWith(compareByDescending<FollowingMessage> { (it.uses.sum() + it.undone) * Wording.fading(time - it.usedAtMillis) }.thenByDescending { it.usedAtMillis }).take(MOST - MOST / 20)
        }
    }

    /**
     * Up to three messages that may follow [after], likeliest first. None under Privacy Lock, Yap's
     * own neither: they give away what the last message was about.
     */
    fun offer(after: String, chat: String?): List<String> {
        if (!isOpen()) return emptyList()
        val message = SentMessage.of(after) ?: return emptyList()
        val time = now()
        val recent = synchronized(last) { last[chat]?.takeIf { time - it.atMillis in 0..PAIR_MS }?.recent.orEmpty() }
        return likely(message, chat?.let(::numberOf), pairs.items.value, recent, dayPart(time), time)
    }

    fun forgetAll() {
        synchronized(last) { last.clear() }
        pairs.forget()
    }

    private fun numberOf(chat: String) = Wording.number(listOf(chat))

    private fun dayPart(time: Long) = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).hour / 6

    // ---------- what's likely ----------

    private class Tally(var text: String, var usedAtMillis: Long) {
        var net = 0
        var weight = 0.0
        /** After how many different messages. */
        var firsts = 0

        fun add(count: Int, pair: FollowingMessage, time: Long) {
            net += count
            weight += count * Wording.fading(time - pair.usedAtMillis)
            firsts++
            if (pair.usedAtMillis > usedAtMillis) { text = pair.text; usedAtMillis = pair.usedAtMillis }
        }
    }

    private fun likely(message: SentMessage, here: Long?, known: List<FollowingMessage>, recent: List<Long>, part: Int, time: Long): List<String> {
        val sameHere = HashMap<Long, Tally>()
        val same = HashMap<Long, Tally>()
        val alike = HashMap<Long, Tally>()
        val usual = HashMap<Long, Tally>()
        val unwanted = HashMap<Long, Int>()
        fun HashMap<Long, Tally>.add(count: Int, pair: FollowingMessage) = getOrPut(pair.number) { Tally(pair.text, pair.usedAtMillis) }.add(count, pair, time)
        for (pair in known) {
            if (pair.undone > 0) unwanted.merge(pair.number, pair.net, Int::plus)
            if (pair.after == message.number) {
                same.add(pair.net, pair)
                if (pair.chat == here) sameHere.add(pair.net, pair)
            }
            if (message.kind != null && pair.kind == message.kind) alike.add(pair.net, pair)
            // What you tell one person every night is nothing to offer for another.
            if (pair.chat == here && pair.usedIn(part) > 0) usual.add(minOf(pair.usedIn(part), pair.net), pair)
        }

        class Offer(val text: String, val score: Double)
        val found = HashMap<Long, Offer>()
        fun offer(tallies: Map<Long, Tally>, base: Int, isLikely: (Tally) -> Boolean) {
            val all = tallies.values.sumOf { maxOf(it.net, 0) }.coerceAtLeast(1)
            for ((number, tally) in tallies) {
                if (number in found || !isLikely(tally) || tally.net < FEWEST_OF_ALL * all) continue
                // Under nothing where an old habit was taken back out lately: that weighs more by now.
                val weight = tally.weight.coerceAtLeast(0.0)
                // Never as much as the step to the next, more certain list.
                found[number] = Offer(tally.text, base + 0.9 * weight / (weight + 4))
            }
        }
        offer(sameHere, 4) { it.net >= PAIR_USES }
        offer(same, 3) { it.net >= PAIR_USES }
        offer(alike, 2) { it.net >= PAIR_USES }
        offer(usual, 1) { it.net >= HABIT_USES && it.firsts > 1 }
        BuiltIn.after[message.kind]?.forEachIndexed { place, own ->
            // "Sorry!" says nothing new after "Running late, sorry".
            if (own.number !in found && !message.keys.containsAll(own.keys) && (unwanted[own.number] ?: 1) > 0) found[own.number] = Offer(own.text, 0.9 - 0.1 * place)
        }
        return found.filterKeys { it != message.number && it !in recent }.values
            .sortedWith(compareByDescending<Offer> { it.score }.thenBy { it.text }).take(LIMIT).map { it.text }
    }

    private object BuiltIn {
        val after: Map<MessageKind, List<SentMessage>> = MessageKind.entries.associateWith { kind -> MessageKinds.next(kind).mapNotNull(SentMessage::of) }
    }

    private companion object {
        const val LIMIT = 3
        /** Once may have been chance, or an app's own "clear" button. */
        const val PAIR_USES = 2
        /** What has nothing to do with the last message has to be a real habit. */
        const val HABIT_USES = 4
        /** How much of all that followed a message this has to be. */
        const val FEWEST_OF_ALL = 0.25
        const val PAIR_MS = 5 * 60_000L
        const val RECENT = 6
        const val MOST = 400
    }
}

/** A message as follow-ups see it. */
internal class SentMessage private constructor(val text: String, val keys: List<String>, val isShort: Boolean) {
    val number = Wording.number(keys)
    val kind: MessageKind? = MessageKinds.of(text, keys)

    companion object {
        /** Null for one with nothing in it, and for one that may hold a secret: that's neither learned nor answered to. */
        fun of(raw: String): SentMessage? {
            val phrase = Phrase(raw.trim())
            if (phrase.words.isEmpty() || !Wording.isHarmless(raw)) return null
            val text = phrase.words.joinToString(" ")
            // Only what can be offered whole is kept.
            return SentMessage(text, phrase.keys, isShort = phrase.words.size <= Wording.MOST_WORDS && text.length <= 120 && '\n' !in phrase.text)
        }
    }
}

/** How it tells what a message was about, in English, and Yap's own that go after it. None promises anything, or says where you are. */
internal object MessageKinds {
    /** The likeliest first. */
    fun next(kind: MessageKind): List<String> = when (kind) {
        MessageKind.OnMyWay -> listOf("See you soon!", "Need anything?", "Text me if anything changes")
        MessageKind.RunningLate -> listOf("Sorry!", "Start without me", "Thanks for waiting")
        MessageKind.Arrived -> listOf("Where are you?", "No rush", "Take your time")
        MessageKind.Thanks -> listOf("Really appreciate it", "You're the best", "Talk soon", "Have a great day!")
        MessageKind.Request -> listOf("No rush", "Thanks!", "Whenever you get a chance", "Let me know")
        MessageKind.Invitation -> listOf("No worries if not", "Let me know", "Totally up to you")
        MessageKind.Question -> listOf("Just checking", "Let me know", "No rush", "Thanks!")
        MessageKind.Plan -> listOf("Looking forward to it!", "Can't wait!", "Let me know if anything changes")
        MessageKind.Apology -> listOf("Hope that's okay", "Thanks for understanding", "Let me know how I can help")
        MessageKind.GoodNight -> listOf("Sleep well!", "Talk tomorrow", "Sweet dreams")
        MessageKind.Birthday -> listOf("Hope you have a great day!", "Any plans today?", "Let's celebrate soon")
        MessageKind.Congratulations -> listOf("So happy for you!", "Well deserved!", "Let's celebrate!")
    }

    /** A longer one is about more than one thing. */
    private const val MOST_WORDS = 16

    /** Null where it isn't plain. */
    fun of(text: String, keys: List<String>): MessageKind? {
        val words = keys.filter { key -> key.any { it.isLetterOrDigit() } }
        if (words.size !in 1..MOST_WORDS) return null
        val line = words.joinToString(" ", " ", " ")
        fun says(phrases: List<String>) = phrases.any { " $it " in line }
        fun says(vararg phrases: String) = says(phrases.asList())
        fun opens(phrases: List<String>) = phrases.any { line.startsWith(" $it ") }
        fun opens(vararg phrases: String) = opens(phrases.asList())

        if (opens(requests)) return MessageKind.Request.takeUnless { says("believe", "imagine", "hear", "see") }
        if (text.endsWith('?') || opens("wanna", "want to", "are you free", "you free")) {
            if (says(invitations)) return MessageKind.Invitation
            // Something to be found out, and no "How are you?"
            return MessageKind.Question.takeIf { words.size > 2 && opens(questions) && !says("ok", "okay", "alright", "serious", "kidding") }
        }
        if (says("happy birthday", "happy bday")) return MessageKind.Birthday
        // To somebody, and not talk of it.
        if (opens("congrats", "congratulations", "huge congrats", "big congrats")) return MessageKind.Congratulations
        if (words.size <= 6 && (says("good night", "goodnight") || opens("gn", "night night", "sleep well"))) return MessageKind.GoodNight
        // Whatever is said not to be so.
        if (words.any { it in negations || it.endsWith("n't") }) return null
        val isAboutOthers = words.any { it in others }
        if (says(late)) return MessageKind.RunningLate.takeUnless { isAboutOthers }
        if (!isAboutOthers && says("on my way", "omw", "on our way", "heading over", "heading there", "leaving now", "just left", "be there soon")) return MessageKind.OnMyWay
        if (words.size <= 5 && says("i'm here", "im here", "we're here", "just got here", "just arrived", "i'm outside", "im outside", "i've arrived") &&
            !says("for you", "here for", "if you", "to help")
        ) return MessageKind.Arrived
        if (opens("sorry about that", "so sorry about that", "my bad", "sorry i missed", "sorry i forgot", "sorry for the delay")) return MessageKind.Apology
        if (words.size <= 8 && opens("thanks", "thank you", "thx", "tysm", "many thanks") && !opens("thanks to", "thank you to")) return MessageKind.Thanks
        if (words.size in 3..8 && opens("see you", "see ya", "let's meet", "let's do") && !says("soon", "later", "around")) return MessageKind.Plan
        return null
    }

    private val requests = listOf(
        "can you", "could you", "would you mind", "do you mind", "can u", "will you please", "would you please", "please send",
        "please call", "please let", "please bring", "please check", "hey can you", "hey could you", "hi can you", "hi could you",
    )
    private val invitations = listOf(
        "want to", "wanna", "are you free", "you free", "should we", "shall we", "how about", "are you down", "you down",
        "what time works", "when works", "care to", "do you want", "would you like", "join us", "join me",
    )
    private val late = listOf(
        "running late", "running a bit late", "running a little late", "running behind", "running a few minutes late",
        "going to be late", "gonna be late", "i'll be late", "stuck in traffic", "minutes late", "mins late", "min late",
    )
    private val questions = listOf(
        "did", "do", "does", "is", "are", "was", "were", "has", "have", "any", "when", "where", "what time", "which", "who",
    )
    private val others = setOf("he", "she", "they", "you", "he's", "she's", "they're", "you're", "who's")
    private val negations = setOf("not", "never", "no", "without", "cannot")
}
