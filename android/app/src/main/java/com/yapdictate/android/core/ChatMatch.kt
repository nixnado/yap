package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.text.Normalizer
import java.util.Locale

/**
 * A private chat that has had a notification: its app, and what it goes by there. Nothing that was
 * said. [answers] is whether there was a button to answer by, or null if that isn't known.
 */
@Serializable
data class SeenChat(val link: ChatLink, val atMillis: Long, val answers: Boolean? = null)

/** Names a chat among all others. */
internal val ChatLink.id: String get() = "$app/$key"

/** What makes two chats look like they're with one person, the surest first. */
enum class Likeness(val why: String) { NUMBER("Same number"), NAME("Same name"), SIMILAR("Similar name") }

/**
 * Chats that may all be with one person: [person], or somebody you haven't added. Or [person] and
 * [other], whom you've added both. Only you can say.
 */
data class Match(val person: YapPerson?, val name: String, val chats: List<ChatLink>, val why: Likeness, val other: YapPerson? = null)

/**
 * Finds the chats that may be with one person. An answer sent to the wrong one can't be taken back,
 * so this only ever suggests: where two people fit equally well, it says nothing.
 */
object ChatMatch {
    fun find(people: List<YapPerson>, seen: List<SeenChat>, apart: Set<String>): List<Match> {
        val linked = people.flatMap { p -> p.links.map { it.id } }.toSet()
        val theirs = LinkedHashMap<YapPerson, MutableList<Pair<ChatLink, Likeness>>>()
        val nobodys = ArrayList<MutableList<Pair<ChatLink, Likeness>>>()
        // Of two voices in one place, or two alo IDs, that fit equally well, neither is offered.
        val voices = seen.map { it.link }.filter { !it.isChat && it.id !in linked }
        fun isOneOfMore(chat: ChatLink, name: String): Boolean {
            if (chat.isChat) return false
            val fits = likeName(chat.title, name)
            return voices.any { v -> v.app == chat.app && v.id != chat.id && likeName(v.title, name)?.let { fits == null || it <= fits } == true }
        }
        for (chat in seen.map { it.link }.filter { it.id !in linked }.distinctBy { it.id }) {
            val could = people.mapNotNull { p -> if (pair(p.id, chat.id) in apart) null else like(chat, p)?.let { p to it } }
            val best = could.minOfOrNull { it.second }
            if (best != null) {
                val person = could.filter { it.second == best }.singleOrNull()?.first ?: continue
                if (isOneOfMore(chat, person.name)) continue
                val found = theirs.getOrPut(person) { ArrayList() }
                if (found.none { it.first.app == chat.app }) found += chat to best
                continue
            }
            // With nobody you've added: perhaps with somebody another of these is with.
            if (isOneOfMore(chat, chat.title)) continue
            val group = nobodys.firstOrNull { g -> g.all { (other, _) -> other.app != chat.app && pair(other.id, chat.id) !in apart && like(chat, other) != null } }
            if (group == null) nobodys += mutableListOf(chat to Likeness.NUMBER) else group += chat to group.maxOf { like(chat, it.first)!! }
        }
        val twice = people.flatMapIndexed { i, a -> people.drop(i + 1).map { b -> a to b } }.mapNotNull { (a, b) ->
            val why = if (pair(a.id, b.id) in apart || a.links.any { x -> b.links.any { it.app == x.app } }) null else likeName(a.name, b.name)
            why?.let { Match(a, a.name, b.links, it, other = b) }
        }
        return twice + theirs.map { (person, found) -> Match(person, person.name, found.map { it.first }, found.maxOf { it.second }) } +
            nobodys.filter { it.size > 1 }.map { g -> Match(null, g.map { it.first.title }.maxWith(compareBy({ words(it).size }, { ' ' in it.trim() }, { it.firstOrNull()?.isUpperCase() == true }, { it.length })), g.map { it.first }, g.maxOf { it.second }) }
    }

    /** What you say when they aren't the same: kept, so it isn't asked again. */
    fun pair(a: String, b: String): String = if (a < b) "$a|$b" else "$b|$a"

    private fun like(chat: ChatLink, person: YapPerson): Likeness? {
        val alike = person.links.mapNotNull { like(chat, it) }.minOrNull()
        if (alike == Likeness.NUMBER) return alike
        // Another chat in an app they already have one in is more likely with a namesake.
        if (person.links.any { it.app == chat.app }) return null
        return listOfNotNull(alike, likeName(chat.title, person.name)).minOrNull()
    }

    fun like(a: ChatLink, b: ChatLink): Likeness? {
        val x = number(a)
        if (x != null && x == number(b)) return Likeness.NUMBER
        return likeName(a.title, b.title)
    }

    fun likeName(a: String, b: String): Likeness? {
        val x = words(a)
        val y = words(b)
        if (x.isEmpty() || y.isEmpty()) return null
        val xs = x.joinToString("")
        val ys = y.joinToString("")
        if (xs == ys) return if (xs.length >= 3) Likeness.NAME else null
        if (shortFor(x, y) || shortFor(y, x) || handleOf(x, y) || handleOf(y, x)) return Likeness.SIMILAR
        return null
    }

    /** "Ana" or "ana.b" for Ana Banerjee. */
    private fun shortFor(short: List<String>, long: List<String>) =
        short.size <= long.size && short[0].length >= 3 && short[0] == long[0] && short.indices.all { long[it].startsWith(short[it]) }

    /** "anab" or "its_ana_banerjee" for Ana Banerjee. */
    private fun handleOf(handle: List<String>, name: List<String>): Boolean {
        if (name.size < 2 || name[0].length < 3) return false
        val run = handle.joinToString("")
        val whole = name.joinToString("")
        return whole.length >= 6 && whole in run || handle.size == 1 && run.length > name[0].length && whole.startsWith(run)
    }

    /** Its letters, without accents, digits, emoji and the like. */
    private fun words(name: String): List<String> =
        Normalizer.normalize(name, Normalizer.Form.NFKD).replace(Regex("\\p{M}+"), "").lowercase(Locale.ROOT).split(Regex("[^\\p{L}]+")).filter { it.isNotEmpty() }

    /** The end of the phone number a chat goes by, however it's written. */
    private fun number(chat: ChatLink): String? = if (!chat.isChat) null else listOf(chat.title, chat.key.substringBefore('@')).firstNotNullOfOrNull { text ->
        if (!phone.matches(text.trim())) return@firstNotNullOfOrNull null
        text.filter(Char::isDigit).takeIf { it.length in 9..15 }?.takeLast(9)
    }
    private val phone = Regex("(?:tel:)?\\+?[\\d\\s().-]+")
}

/** The chats that have had a notification, and which of them you've said aren't with the same person. Sealed like the people themselves. */
class ChatBook internal constructor(dir: File, private val vault: Vault, private val scope: CoroutineScope, private val disk: CoroutineDispatcher = Dispatchers.IO) {
    @Serializable
    private data class Page(val seen: List<SeenChat> = emptyList(), val apart: Set<String> = emptySet(), val left: Set<String> = emptySet())

    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
    private val file = File(dir, "chats.sealed")
    private val lock = Any()
    private val _seen: MutableStateFlow<List<SeenChat>>
    private val _apart: MutableStateFlow<Set<String>>
    private var left: Set<String>

    init {
        val page = runCatching { vault.read(file)?.let { json.decodeFromString<Page>(String(it)) } }.getOrNull() ?: Page()
        _seen = MutableStateFlow(page.seen)
        _apart = MutableStateFlow(page.apart)
        left = page.left
    }

    /** The latest first. */
    val seen: StateFlow<List<SeenChat>> = _seen.asStateFlow()
    val apart: StateFlow<Set<String>> = _apart.asStateFlow()

    fun saw(link: ChatLink, atMillis: Long, answers: Boolean? = null): Unit = synchronized(lock) {
        val before = _seen.value.firstOrNull { it.link.id == link.id }
        // Some of what an app sends comes without the button, like a heart on something you wrote.
        val can = if (before?.answers == true) true else answers ?: before?.answers
        _seen.value = (listOf(SeenChat(link, maxOf(atMillis, before?.atMillis ?: 0), can)) + _seen.value.filterNot { it.link.id == link.id }).sortedByDescending { it.atMillis }.take(MOST)
        // That it wrote again isn't worth the disk.
        if (before?.link != link || before.answers != can) save()
    }

    /** What was only known by its name turns out to be [to]. What you've said about it still holds. */
    fun rename(from: ChatLink, to: ChatLink): Unit = synchronized(lock) {
        if (_seen.value.none { it.link.id == from.id } && _apart.value.none { from.id in it.split('|') } && from.id !in left) return
        _seen.value = _seen.value.map { if (it.link.id == from.id) it.copy(link = to) else it }.distinctBy { it.link.id }
        _apart.value = _apart.value.map { pair -> pair.split('|').let { ids -> if (ids.size == 2 && from.id in ids) ChatMatch.pair(to.id, ids.first { it != from.id }) else pair } }.toSet()
        left = left.map { if (it == from.id) to.id else it }.toSet()
        save()
    }

    /** You'd rather not say whose [chat] is, so the keyboard doesn't ask again. */
    fun leave(chat: ChatLink): Unit = synchronized(lock) { left = left + chat.id; save() }
    fun isLeft(chat: ChatLink): Boolean = synchronized(lock) { chat.id in left }

    /** None of [chats] is with [person]. That doesn't say who they're with. */
    fun notWith(person: YapPerson, chats: List<ChatLink>): Unit = synchronized(lock) {
        _apart.value += chats.map { ChatMatch.pair(person.id, it.id) }
        save()
    }

    /** [match] is wrong: none of its chats belong together, or with its person. */
    fun keepApart(match: Match): Unit = synchronized(lock) {
        val ids = match.chats.map { it.id }
        _apart.value += if (match.other != null) listOf(ChatMatch.pair(match.person!!.id, match.other.id))
        else ids.flatMapIndexed { i, a -> ids.drop(i + 1).map { b -> ChatMatch.pair(a, b) } } + ids.mapNotNull { id -> match.person?.let { ChatMatch.pair(it.id, id) } }
        save()
    }

    /** These go, until they write again. */
    fun drop(chats: List<ChatLink>): Unit = synchronized(lock) {
        val ids = chats.map { it.id }.toSet()
        _seen.value = _seen.value.filterNot { it.link.id in ids }
        save()
    }

    fun forget(): Unit = synchronized(lock) {
        _seen.value = emptyList()
        // That two people or voices aren't one says nothing of any chat.
        _apart.value = _apart.value.filterTo(HashSet()) { pair -> pair.split('|').none { id -> '/' in id && !id.startsWith("$VOICE_ON_MAC/") && !id.startsWith("$VOICE_ON_PHONE/") && !id.startsWith("$YAPPER_ID/") } }
        left = emptySet()
        save()
    }

    private fun save() {
        scope.launch(disk) {
            synchronized(lock) {
                val page = Page(_seen.value, _apart.value, left)
                if (page == Page()) file.delete() else runCatching { vault.write(file, json.encodeToString(page).toByteArray()) }
            }
        }
    }

    private companion object { const val MOST = 200 }
}
