package com.yapdictate.android.ime

import com.yapdictate.android.core.ClipSecrets
import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.log2
import kotlin.math.pow

/** A sentence of yours, and what became of it. */
@Serializable
internal data class OwnSentence(val text: String, val uses: Int = 0, val undone: Int = 0, val usedAtMillis: Long = 0) {
    @Transient val phrase = Phrase(text)
    /** At zero or under it isn't offered. */
    val net: Int get() = uses - 2 * undone

    fun weight(now: Long): Double = net * Wording.fading(now - usedAtMillis)
}

/**
 * Finishes sentences: with what you've written before, and a few hundred everyday ones for before
 * there is any of that. A sentence of three to twelve words is kept, and counts for more each time
 * you write it and for half as much every 30 days. One that may hold a password, a code, an address
 * or a link never is.
 */
internal class SentenceBook(
    file: File,
    vault: Vault,
    locked: () -> Boolean,
    scope: CoroutineScope,
    disk: CoroutineDispatcher = Dispatchers.IO,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val own = SealedList(file, vault, OwnSentence.serializer(), locked, scope, disk, now)

    init {
        scope.launch(disk) { SentenceStarters.phrases }
        refresh()
    }

    /** Privacy Lock went on or off, or the keyboard came up: lets go of what's known, or reads it again. */
    fun refresh() { own.isOpen() }

    /** [net] is what the sentence it comes from counts for: nothing for one of Yap's own. */
    private class Offer(val text: String, val score: Double, val net: Int = 0)

    /**
     * What may come after [before], likeliest first, without a space in front. The last word counts
     * as finished, with a space after it or not. Where a sentence begins, whole ones.
     */
    fun finish(before: String, limit: Int = 3): List<String> {
        val known = if (own.isOpen()) own.items.value else emptyList()
        if (limit <= 0) return emptyList()
        val open = Wording.open(before) ?: return emptyList()
        val tail = open.takeLast(Phrase.LONGEST_MATCH).map { it.key }
        val time = now()
        val found = ArrayList<Offer>()
        for (sentence in known) mine(sentence, open, tail, time)?.let { found += it }
        addStarters(found, open, tail)
        found.sortWith(compareByDescending<Offer> { it.score }.thenBy { it.text })

        val unwanted = known.filter { it.net <= 0 }
        val seen = HashSet<String>()
        val best = ArrayList<String>()
        for (offer in found) {
            if (best.size == limit) break
            val keys = Phrase(offer.text).keys
            if (!seen.add(keys.joinToString(" "))) continue
            // You took it back out here, and haven't written it often enough since.
            if (unwanted.any { it.net + offer.net <= 0 && if (open.isEmpty()) it.phrase.keys == keys else endAlike(it.phrase.keys, tail + keys, keys.size + 1) }) continue
            best += if (open.isEmpty()) Wording.capital(offer.text) else offer.text
        }
        return best
    }

    /** You finished [sentence]. A long one is kept in the parts its commas make of it. */
    fun learn(sentence: String) {
        if (!Wording.isHarmless(sentence)) return
        val phrases = Wording.clauses(sentence).ifEmpty { return }
        val time = now()
        own.change { known -> roomFor(phrases.fold(known) { all, phrase -> note(all, phrase) { it.copy(uses = it.uses + 1, usedAtMillis = time) } }, time) }
    }

    /**
     * You took the end of [sentence] straight back out. It isn't offered there again until you've
     * written it often enough to make up for it, and nor is it if it was one of Yap's own.
     */
    fun unlearn(sentence: String) {
        if (!Wording.isHarmless(sentence)) return
        val phrase = Wording.lastClause(sentence) ?: return
        val time = now()
        own.change { known ->
            val counted = known.map { if (it.phrase.id != phrase.id && endAlike(it.phrase.keys, phrase.keys, SHORTEST)) it.copy(undone = it.undone + 1) else it }
            roomFor(note(counted, phrase) { it.copy(undone = it.undone + 1, usedAtMillis = time) }, time)
        }
    }

    fun forgetAll() = own.forget()

    private fun note(known: List<OwnSentence>, phrase: Phrase, count: (OwnSentence) -> OwnSentence): List<OwnSentence> {
        val at = known.indexOfFirst { it.phrase.id == phrase.id }
        if (at < 0) return known + count(OwnSentence(phrase.text))
        // As it was written last.
        return known.toMutableList().also { it[at] = count(it[at].copy(text = phrase.text)) }
    }

    /** What counts least goes, a few at a time, so that it isn't sorted for every sentence. */
    private fun roomFor(known: List<OwnSentence>, time: Long): List<OwnSentence> =
        if (known.size <= MOST) known
        else known.sortedWith(compareByDescending<OwnSentence> { it.weight(time) }.thenByDescending { it.usedAtMillis }).take(MOST - MOST / 20)

    // ---------- what's likely ----------

    private fun mine(sentence: OwnSentence, open: List<TypedWord>, tail: List<String>, time: Long): Offer? {
        if (sentence.net <= 0) return null
        val phrase = sentence.phrase
        val score = 1 + 0.5 * log2(1 + sentence.weight(time))
        // With nothing typed there's only habit to go by, and once isn't one.
        if (open.isEmpty()) return if (sentence.uses > 1) Offer(phrase.text, score, sentence.net) else null
        val match = phrase.match(tail) ?: return null
        // One word alone says enough if it isn't an everyday one, or if a sentence begins with it here and there.
        if (match.length == 1 && (phrase.words.size - match.next < 2 || !begins(match, open) && open.last().key in SentenceStarters.everyday)) return null
        return Offer(phrase.from(match.next), score + 0.35 * (match.length - 1), sentence.net)
    }

    private fun addStarters(found: MutableList<Offer>, open: List<TypedWord>, tail: List<String>) {
        val all = SentenceStarters.phrases
        // The order they're in settles what nothing else does.
        fun order(place: Int) = 0.1 * place / all.size
        if (open.isEmpty()) {
            for (place in 0 until SentenceStarters.OPENERS) found += Offer(all[place].text, 0.5 - order(place))
            return
        }
        for ((place, phrase) in all.withIndex()) {
            val match = phrase.match(tail) ?: continue
            if (match.length == 1 && (phrase.words.size - match.next < 2 || !begins(match, open))) continue
            found += Offer(phrase.from(match.next), 0.4 + 0.1 * match.length - order(place))
        }
    }

    /** Whether the phrase begins where the sentence does, or where it begins again: "ok, let me know". */
    private fun begins(match: Phrase.Match, open: List<TypedWord>): Boolean {
        if (match.next != match.length) return false
        val before = open.getOrNull(open.size - match.length - 1) ?: return true
        return before.key in SentenceStarters.connectors || before.text.endsWith(',')
    }

    private companion object {
        const val MOST = 600
        const val SHORTEST = Wording.FEWEST_WORDS

        /** One of them is the end of the other, and at least [least] words long. */
        fun endAlike(a: List<String>, b: List<String>, least: Int): Boolean {
            val shared = minOf(a.size, b.size)
            return shared >= least && (1..shared).all { a[a.size - it] == b[b.size - it] }
        }
    }
}

// ---------- words ----------

/** A word as it was typed, and what it's matched by: small letters, without the marks around it. */
internal class TypedWord(val text: String) {
    val key: String = Wording.key(text)
}

/** A sentence or part of one: single spaces, and no mark at the end. */
internal class Phrase(val text: String) {
    val words: List<String> = Wording.words(text)
    val keys: List<String> = words.map(Wording::key)
    /** The same for the same words, whatever their capitals and marks. */
    val id: String = keys.joinToString(" ")

    /** [next] is the first word after what was matched, [length] how many words that was. */
    class Match(val next: Int, val length: Int)

    /** The longest run at the end of [tail] that has something after it in here. The earliest of equals. */
    fun match(tail: List<String>): Match? {
        val last = tail.lastOrNull() ?: return null
        var best: Match? = null
        for (place in 0 until keys.size - 1) {
            if (keys[place] != last) continue
            var length = 1
            while (length < LONGEST_MATCH && length < tail.size && length <= place && keys[place - length] == tail[tail.size - 1 - length]) length++
            if (length > (best?.length ?: 0)) best = Match(place + 1, length)
        }
        return best
    }

    fun from(next: Int): String = words.drop(next).joinToString(" ")

    companion object {
        const val LONGEST_MATCH = 3
    }
}

/** The plain rules about text that everything that learns sentences goes by. */
internal object Wording {
    const val FEWEST_WORDS = 3
    const val MOST_WORDS = 12
    private const val MOST_LETTERS = 160
    private const val LONGEST_WORD = 32
    /** Longer than this is no message, and looking at it would take a while. */
    private const val LONGEST_TEXT = 1_000
    /** How much before the cursor is looked at. */
    private const val WINDOW = 200
    private const val HALF_LIFE_MS = 30 * 24 * 60 * 60_000.0

    private const val ENDS = ".!?…"
    private const val OPENING = "([{“‘«\"'"
    private const val CLOSING = ")]}”’\"'»"
    private const val QUOTING = "()[]{}“”«»\""
    private const val CLAUSE_MARKS = ",;:—–"
    private val abbreviations = setOf("mr.", "mrs.", "ms.", "dr.", "prof.", "jr.", "sr.", "vs.", "etc.", "www.")
    private val secretWords = setOf("password", "passwords", "passcode", "passphrase", "pin", "otp", "cvv", "cvc", "ssn", "2fa")
    /** Four digits in a row may be a PIN, one at a time as well, and five in groups part of a longer number. The rest are addresses and links. */
    private val telling = Regex("""\p{Nd}{4}|(?:\p{Nd}[ -]){3}\p{Nd}|\p{Nd}(?:[ -]?\p{Nd}){4}|[@\\]|://|\p{L}\.\p{L}{2}""")

    fun fading(ageMillis: Long): Double = 2.0.pow(-ageMillis.coerceAtLeast(0) / HALF_LIFE_MS)

    fun words(text: String): List<String> {
        val found = ArrayList<String>()
        var from = -1
        for (i in 0..text.length) {
            if (i < text.length && !text[i].isWhitespace()) { if (from < 0) from = i } else if (from >= 0) { found += text.substring(from, i); from = -1 }
        }
        return found
    }

    /** A piece that's only marks, or an emoji, is a word of its own. */
    fun key(word: String): String = word.trim { it.isMark() }.ifEmpty { word }.lowercase().replace('’', '\'')

    private fun Char.isMark() = !isLetterOrDigit() && !isSpelling(this)

    /** A letter, or a sign that belongs to one, as in Hindi. */
    fun isSpelling(c: Char): Boolean =
        c.isLetter() || c != '\uFE0F' && (c.category == CharCategory.NON_SPACING_MARK || c.category == CharCategory.COMBINING_SPACING_MARK)

    /** The same for the same words. Nobody can read them back out of it, though a short message can be guessed. */
    fun number(keys: List<String>): Long {
        var value = -0x340d631b7bdddcdbL
        for (key in keys) {
            for (c in key) value = (value xor c.code.toLong()) * 0x100000001b3L
            value = (value xor 0x20L) * 0x100000001b3L
        }
        return value
    }

    /**
     * Whether [text] may be kept: nothing in it can be a password, a code, a number of yours, an
     * address or a link. It would rather leave out something harmless.
     */
    fun isHarmless(text: String): Boolean {
        if (text.length > LONGEST_TEXT || telling.containsMatchIn(text)) return false
        return words(text).none { word ->
            key(word) in secretWords || word.any { !it.isLetter() && it !in "'’.,!?" } && ClipSecrets.isSecret(word)
        } && !ClipSecrets.isSecret(text)
    }

    /** The words of the sentence the cursor is in: none where one begins, null right behind the end of one. */
    fun open(before: String): List<TypedWord>? {
        val text = before.takeLast(WINDOW)
        var start = 0
        for (i in text.indices) if (text[i] == '\n' || endsSentence(text, i)) start = i + 1
        val rest = text.substring(start).trimStart { it in CLOSING && start > 0 }
        if (rest.all { it.isWhitespace() || it in OPENING }) return if (rest.isEmpty() && start > 0 && text[start - 1] != '\n') null else emptyList()
        return words(rest).map(::TypedWord)
    }

    /** The mark at [i] isn't inside a number, nor part of "Dr." */
    private fun endsSentence(text: String, i: Int): Boolean {
        if (text[i] !in ENDS) return false
        val next = text.getOrNull(i + 1)
        if (next != null && !next.isWhitespace() && next !in ENDS && next !in CLOSING) return false
        return text[i] != '.' || !isAbbreviation(text.substring(0, i + 1).takeLastWhile { !it.isWhitespace() })
    }

    /** Its full stop is its own: "Dr.", "J.", "a.m." */
    fun isAbbreviation(word: String): Boolean {
        val bare = word.trimStart { it in OPENING }
        if (bare.lowercase() in abbreviations) return true
        if (bare.length < 2 || bare.length % 2 != 0 || !bare.indices.all { if (it % 2 == 0) bare[it].isLetter() else bare[it] == '.' }) return false
        // "I" is no initial.
        return bare.length > 2 || bare[0].isUpperCase() && bare[0] != 'I'
    }

    private fun sentences(text: String): List<String> {
        val found = ArrayList<String>()
        for (line in text.split('\n')) {
            var from = 0
            for (i in line.indices) if (endsSentence(line, i)) { found += line.sentence(from, i + 1); from = i + 1 }
            found += line.sentence(from, line.length)
        }
        return found
    }

    /** Without the quotation mark that ends the one before it. */
    private fun String.sentence(from: Int, to: Int) = substring(from, to).let { s -> if (from == 0) s else s.trimStart { it in CLOSING } }

    private fun phrase(text: String): Phrase? = Phrase(words(text).joinToString(" ").trimEnd { it.isWhitespace() || it in ENDS || it in CLAUSE_MARKS || it == '-' })
        .takeIf { p -> p.words.isNotEmpty() && p.words.all { it.length <= LONGEST_WORD } }

    /** The sentences in [text] that are worth keeping. */
    fun clauses(text: String): List<Phrase> = sentences(text).flatMap { sentence ->
        val whole = phrase(sentence)
        if (whole == null || whole.words.size <= MOST_WORDS) listOfNotNull(whole)
        else sentence.split(*CLAUSE_MARKS.toCharArray()).mapNotNull(::phrase)
    }.filter { it.words.size in FEWEST_WORDS..MOST_WORDS && isWorthKeeping(it.text) }

    /** The end of [text], as much of it as would be kept. */
    fun lastClause(text: String): Phrase? {
        val last = sentences(text).mapNotNull(::phrase).lastOrNull() ?: return null
        val end = if (last.words.size <= MOST_WORDS) last else Phrase(last.from(last.words.size - MOST_WORDS))
        return end.takeIf { it.words.size >= FEWEST_WORDS && isWorthKeeping(it.text) }
    }

    /** Not only emoji, not half of a quotation, and not shouted: that isn't how it's written. */
    private fun isWorthKeeping(text: String) =
        text.length <= MOST_LETTERS && text.none { it in QUOTING } && text.any { it.isLetter() && !it.isUpperCase() }

    /** With a capital, as a sentence begins. "iPhone" stays as it is. */
    fun capital(text: String): String =
        if (text.takeWhile { !it.isWhitespace() }.any { it.isUpperCase() }) text else text.replaceFirstChar { it.titlecase() }
}

// ---------- the file ----------

/**
 * A list in one sealed file. What's in memory is what counts, so nobody waits for the disk: that's
 * read and written in [scope]. Under Privacy Lock nothing is read, and memory lets go of it too.
 */
internal class SealedList<E>(
    private val file: File,
    private val vault: Vault,
    item: KSerializer<E>,
    private val locked: () -> Boolean,
    private val scope: CoroutineScope,
    private val disk: CoroutineDispatcher,
    private val now: () -> Long,
    /** Takes out what is over when it's read. */
    private val tidy: (List<E>) -> List<E> = { it },
) {
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
    private val type = ListSerializer(item)
    /** Held for a moment only, and never while the disk is busy. */
    private val lock = Any()
    /** One at a time. Taken before [lock]. */
    private val diskLock = Any()

    private val _items = MutableStateFlow<List<E>>(emptyList())
    /** Empty until it's read, and while Yap is locked. */
    val items: StateFlow<List<E>> = _items.asStateFlow()
    private var loaded = false
    private var loading = false
    /** What changed before the file had been read. */
    private val waiting = ArrayList<(List<E>) -> List<E>>()
    private var unsaved: List<E>? = null
    private var forgotten = false
    /** There's a file that can neither be read nor set aside. */
    private var stuck = false

    /** Whether it may be used. Asked first by whoever does, which is how it finds out about Privacy Lock. */
    fun isOpen(): Boolean {
        if (locked()) {
            synchronized(lock) { loaded = false; waiting.clear(); _items.value = emptyList() }
            return false
        }
        synchronized(lock) {
            if (loaded || loading) return true
            loading = true
        }
        scope.launch(disk) { load() }
        return true
    }

    fun change(edit: (List<E>) -> List<E>): Boolean {
        if (!isOpen()) return false
        synchronized(lock) { if (loaded) set(edit(_items.value)) else waiting += edit }
        scope.launch(disk) { synchronized(diskLock) { settle() } }
        return true
    }

    /** All of it is gone, locked or not, and so are files that couldn't be read. */
    fun forget() {
        synchronized(lock) {
            waiting.clear()
            unsaved = null
            forgotten = true
            _items.value = emptyList()
        }
        scope.launch(disk) { synchronized(diskLock) { settle() } }
    }

    private fun set(items: List<E>) {
        _items.value = items
        unsaved = items
    }

    private fun load(): Unit = synchronized(diskLock) {
        settle()
        val saved = if (locked()) null else read()
        synchronized(lock) {
            loading = false
            if (saved == null || locked()) return
            loaded = true
            // It may have been forgotten while it was being read.
            val before = if (forgotten) emptyList() else saved
            val after = waiting.fold(tidy(before)) { items, edit -> edit(items) }
            waiting.clear()
            if (after == before) _items.value = after else set(after)
        }
        settle()
    }

    /** Whatever it is by now, so it doesn't matter in what order the disk gets to it. */
    private fun settle() {
        val (forget, items) = synchronized(lock) { (forgotten to unsaved).also { forgotten = false; unsaved = null } }
        if (forget) {
            file.parentFile?.listFiles { f -> f.name == file.name || f.name == "${file.name}.tmp" || f.name.startsWith("${file.name}.unreadable-") }?.forEach { it.delete() }
            stuck = false
        }
        if (items != null && !stuck) runCatching { vault.write(file, json.encodeToString(type, items).toByteArray()) }
    }

    private fun read(): List<E> = try {
        vault.read(file)?.let { json.decodeFromString(type, String(it)) }.orEmpty()
    } catch (e: Exception) {
        // Never written over: it's set aside, and there may yet be a way to read it.
        stuck = !file.renameTo(File(file.parentFile, "${file.name}.unreadable-${now()}"))
        emptyList()
    }
}

// ---------- before it knows you ----------

/** The sentences it knows before it knows you, and the words that tell a match from chance. */
internal object SentenceStarters {
    /** How many of the first are offered where nothing has been typed yet. */
    const val OPENERS = 12

    val phrases: List<Phrase> by lazy { SENTENCES.trim().split('\n').filter { it.isNotBlank() }.map { Phrase(it.trim()) } }

    /** Alone, they say nothing about what comes next. */
    val everyday = set(
        """
        a an the and or but so if then than that this these those it its it's is are was were be been am i i'm you he
        she we they me him her us them my your his our their of to in on at by for from with as up out not no do does
        did have has had will would can could should may might just very too also there here what who when where how why
        all some any one get got go going about into over
        """
    )

    /** A sentence begins again after one of these: "and let me know". */
    val connectors = set("and but so then or because also ok okay yes yeah no well plus")

    private fun set(words: String) = Wording.words(words).toSet()

    private const val SENTENCES = """
        On my way in a few minutes
        Sounds good, see you then
        Thanks for letting me know
        Let me know what you think
        I'll get back to you soon
        Just checking in on this
        Are you free to talk later
        Can we push this to tomorrow
        Hope you're having a good day
        Running a few minutes late
        That works for me
        Let me check and get back to you

        On my way home now
        On my way over now
        I'm on my way, be there soon
        I'm running a few minutes late
        I'm almost there, just parking
        I'm heading out now
        I'm about to leave the house
        I'm stuck in traffic, sorry
        I'm just finishing up here
        I'm in a meeting, can I call you later
        I'm free after five today
        I'm not sure yet, I'll let you know
        I'm looking forward to it
        I'm so sorry about that
        I'm really excited about this
        I'm down for whatever works
        I'm good with either one
        I'm happy to help with that
        I'm going to grab some food
        I'm going to be a little late
        I'm working from home today
        I'm not feeling great today
        I'll be there in ten minutes
        I'll be there in a few minutes
        I'll be home around six
        I'll be out of the office tomorrow
        I'll let you know when I'm there
        I'll let you know as soon as I can
        I'll let you know how it goes
        I'll take a look at it today
        I'll take care of it
        I'll send it over in a bit
        I'll send you the details shortly
        I'll send you the link in a minute
        I'll call you when I get home
        I'll call you back in a few minutes
        I'll text you when I'm outside
        I'll pick it up on my way home
        I'll have it ready by the end of the day
        I'll try to make it work
        I'll see you tomorrow morning
        I'll follow up with them tomorrow
        I'll double check and confirm
        I will let you know by tomorrow
        I just got home from work
        I just got your message
        I just wanted to check in
        I just wanted to say thank you
        I just sent it over to you
        I just saw this, sorry for the delay
        I think that makes sense
        I think we should go with that
        I think that would be great
        I think I left it at home
        I think it looks really good
        I don't think that's going to work
        I don't know what happened
        I don't mind either way
        I can do it this afternoon
        I can be there by six
        I can pick you up on the way
        I can't make it tonight, sorry
        I can't wait to see you
        I can't find it anywhere
        I need to check my calendar first
        I need to finish this first
        I need a few more minutes
        I need your help with something
        I want to make sure we're on the same page
        I was thinking the same thing
        I was just about to text you
        I have a quick question for you
        I have a meeting in a few minutes
        I haven't had a chance to look yet
        I hope you feel better soon
        I hope it goes well today
        I hope to see you soon
        I appreciate your help with this
        I really appreciate it
        I completely forgot about that
        I agree with you on that
        I love that idea
        I love you so much
        I miss you too
        I got it, thank you
        I would love to join
        I'd love to see it
        I'd love to catch up soon
        I'd be happy to help
        I've been meaning to ask you
        I've been thinking about it
        I've attached the latest version
        I've got a few things to finish first
        Let me know if that works for you
        Let me know if you need anything
        Let me know if you have any questions
        Let me know when you're free
        Let me know when you get home
        Let me know when you're on your way
        Let me know how it goes
        Let me think about it
        Let me take a look at it
        Let me see what I can do
        Let me try it and see how it looks
        Let me look into it
        Let me finish this and I'll call you
        Let me double check the numbers
        Let's catch up later this week
        Let's meet at the usual place
        Let's talk about it tomorrow
        Let's do it this weekend
        Let's do dinner this week
        Let's go with the first option
        Let's go somewhere nearby
        Let's try it and see how it looks
        Let's grab coffee this week
        Let's plan on that for now
        Let's keep it simple for now
        Let's wait and see what happens
        Let's sync up in the morning
        Test it and see how it looks
        Try it and let me know what you think
        See you in a few minutes
        See you tomorrow morning
        See you there at seven
        See you soon, drive safe
        See you next week
        Talk to you later today
        Talk to you soon
        Thank you so much for your help
        Thank you for the quick reply
        Thank you for your time today
        Thank you for being so patient
        Thank you for sharing this
        Thanks so much for doing this
        Thanks for the heads up
        Thanks for the update
        Thanks for the invite
        Thanks for getting back to me
        Thanks for your help today
        Thanks in advance for your help
        Thanks again for everything
        Sorry for the late reply
        Sorry for the delay on this
        Sorry I missed your call
        Sorry to hear that, hope you feel better
        Sorry about the confusion
        Sounds like a great plan
        Sounds good to me
        That sounds like a great idea
        That sounds good to me
        That makes a lot of sense
        That would be really helpful
        That would be great, thank you
        That was so much fun
        That's a really good point
        That's exactly what I was thinking
        That's great to hear
        That's so nice of you
        That's fine with me
        No worries, take your time
        No worries at all
        No problem at all, happy to help
        Not a problem, see you then
        Happy birthday, hope you have a great day
        Happy to help anytime
        Hope you have a great weekend
        Hope your day is going well
        Hope everything is going well
        Have a great rest of your day
        Have a safe trip home
        Have a good night, talk tomorrow
        Good morning, how did you sleep
        Good luck today, you've got this
        Good to hear from you
        Great to see you today
        Great job on this one
        Looking forward to seeing you
        Looking forward to hearing from you
        Looking forward to working with you
        Just wanted to follow up on this
        Just let me know what works for you
        Just a quick reminder about tomorrow
        Just got out of a meeting
        Just give me a few minutes
        Can you send me the link
        Can you send me the address
        Can you send it over when you get a chance
        Can you take a look at this
        Can you call me when you get a chance
        Can you pick up some milk on the way home
        Can you help me with something
        Can you make it a little earlier
        Can we talk about it later
        Can we reschedule for next week
        Can we meet a little later
        Could you please send me the file
        Could you take a look when you have time
        Could you let me know by tomorrow
        Would you be able to join
        Would you like to grab lunch
        Would you mind taking a look
        Do you want to come over later
        Do you want to grab dinner tonight
        Do you want me to pick anything up
        Do you need anything from the store
        Do you have time for a quick call
        Do you have any plans this weekend
        Do you know what time it starts
        Do you know if they're open today
        Did you get my message
        Did you get a chance to look at it
        Did you get home okay
        Are you free this weekend
        Are you free for a quick call
        Are you still coming tonight
        Are you still up for dinner tonight
        Are we still on for tomorrow
        How was your day today
        How are you feeling today
        How are you doing today
        How did it go today
        How does tomorrow afternoon work
        How about we meet at noon
        What time works best for you
        What time are you getting there
        What time should I be there
        What are you up to tonight
        What are you doing this weekend
        What do you think about this
        What do you want for dinner
        Where do you want to meet
        Where are you right now
        When are you getting home
        When is a good time to talk
        We should catch up soon
        We should do this again soon
        We should be there around seven
        We need to talk about the schedule
        We need to figure out a time
        We're going to be a little late
        We're all set for tomorrow
        We can talk about it tomorrow
        We can figure it out later
        You can call me anytime
        You can leave it by the door
        You're welcome, anytime
        You're right about that
        It was great meeting you
        It was so good to see you
        It looks like it's going to rain
        It should be ready by tomorrow
        It might be easier to call
        It's been a long day
        It's been a while, how are you
        It's okay, don't worry about it
        It's up to you, I'm fine with either
        It doesn't matter to me
        Please let me know if anything changes
        Please let me know what works best
        Please find the attached file
        Please keep me posted on this
        Please take your time with it
        Don't worry about it
        Don't forget to bring your charger
        Give me a call when you can
        Give me a few minutes
        Got it, thanks for letting me know
        Keep me posted on how it goes
        Take care and talk soon
        Drive safe and text me when you're home
    """
}
