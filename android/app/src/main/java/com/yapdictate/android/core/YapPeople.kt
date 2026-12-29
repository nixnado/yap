package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

/** One private chat in one app, as that app's notifications name it. */
@Serializable
data class ChatLink(val app: String, val key: String, val title: String)

/** Somebody you talk to: how the keyboard looks for them, what you often tell them, and where you talk. */
@Serializable
data class YapPerson(
    val id: String = UUID.randomUUID().toString(),
    val name: String = "",
    /** The keyboard's theme while you write to them. Null is whatever yours is. */
    val theme: YapThemeMode? = null,
    /** Which shape their badge has. */
    val shape: Int = 0,
    val replies: List<String> = emptyList(),
    val chats: List<ChatLink> = emptyList(),
    /** Their voice, as your Mac and this phone know it. */
    val voices: List<ChatLink> = emptyList(),
    /** Their alo ID, once you have their card and have said that it's them. */
    val ids: List<ChatLink> = emptyList(),
    val createdAtMillis: Long = System.currentTimeMillis(),
    val usedAtMillis: Long = createdAtMillis,
    /** How much they've written, in each app, that you haven't seen or answered. */
    val unseen: Map<String, Int> = emptyMap(),
    /** When they last wrote. */
    val wroteAtMillis: Long = 0,
    /** Messages you've dealt with, by their [key]: they're no longer waiting for anything. */
    val settled: Set<String> = emptySet(),
    /** How the phone buzzes when they write, if you've tapped them a rhythm. */
    val buzz: Buzz? = null,
) {
    val waiting: Int get() = unseen.values.sum()
    /** Where you can write to them. Their alo ID is one of those while chats nearby are [near]. */
    fun ways(near: Boolean): List<ChatLink> = if (near) chats + ids else chats
    /** Everything that's been said to be theirs. */
    internal val links: List<ChatLink> get() = chats + voices + ids
    val initial: String get() = name.trim().let { if (it.isEmpty()) "?" else it.substring(0, it.offsetByCodePoints(0, 1)).uppercase() }
}

@Serializable
data class YapMessage(
    val app: String,
    val text: String,
    val atMillis: Long,
    /** You wrote it. */
    val mine: Boolean = false,
    /**
     * What more there is to one that went from alo to alo. Those are kept where the chats are, and never here.
     * It counts when two are compared: a tick or a reaction is all that changes, and the screen has to hear of it.
     */
    @kotlinx.serialization.Transient val near: com.yapdictate.android.mesh.MeshMessage? = null,
)

/** How long messages are held on to. */
@Serializable
enum class MessageKeep(val label: String, val millis: Long) {
    DAY("A day", 24 * 60 * 60_000L),
    WEEK("A week", 7 * 24 * 60 * 60_000L),
    MONTH("A month", 30 * 24 * 60 * 60_000L),
    ALWAYS("Until I delete them", Long.MAX_VALUE),
}

/**
 * The people you've added, and one conversation with each of them across every app. All of it stays
 * on this phone, sealed by [Vault]: it's never synced with a Mac, and what somebody else wrote is
 * only kept for people you've added, from chats you've said are theirs.
 */
class YapPeople internal constructor(
    private val dir: File,
    private val vault: Vault,
    private val scope: CoroutineScope,
    private val disk: CoroutineDispatcher = Dispatchers.IO,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }
    private val peopleFile = File(dir, "people.sealed")
    private val lock = Any()

    private val _people = MutableStateFlow(read(peopleFile, ListSerializer(YapPerson.serializer())).orEmpty().sortedWith(ORDER))
    /** The one you last wrote to first. */
    val people: StateFlow<List<YapPerson>> = _people.asStateFlow()
    private val threads = HashMap<String, MutableStateFlow<List<YapMessage>>>()

    fun find(id: String?): YapPerson? = id?.let { _people.value.firstOrNull { p -> p.id == it } }

    /** Whose chat it is, if you've said so. */
    fun whose(app: String, key: String): YapPerson? = _people.value.firstOrNull { p -> p.links.any { it.app == app && it.key == key } }

    fun add(name: String, theme: YapThemeMode? = null, chat: ChatLink? = null): YapPerson = synchronized(lock) {
        val person = YapPerson(name = name.trim(), theme = theme, shape = _people.value.size, createdAtMillis = now())
        set(_people.value + person)
        if (chat != null) link(person.id, chat)
        find(person.id)!!
    }

    fun update(id: String, change: (YapPerson) -> YapPerson): Unit = synchronized(lock) {
        // Who they are never changes, whatever else does.
        set(_people.value.map { if (it.id == id) change(it).copy(id = id) else it })
    }

    /** They, and every word of theirs, are gone. */
    fun remove(id: String): Unit = synchronized(lock) {
        set(_people.value.filterNot { it.id == id })
        threads.remove(id)?.value = emptyList()
        scope.launch(disk) { synchronized(lock) { if (find(id) == null) threadFile(id).delete() } }
    }

    /** You had added one person twice: [other] becomes part of [id], with all that was said and all their chats. */
    fun merge(id: String, other: String): Unit = synchronized(lock) {
        val gone = find(other) ?: return
        if (id == other || find(id) == null) return
        val thread = thread(id)
        val said = (thread.value + thread(other).value).distinct().sortedBy { it.atMillis }.takeLast(MOST)
        threads.remove(other)
        set(_people.value.filterNot { it.id == other }.map { p ->
            if (p.id != id) p else p.copy(
                chats = (p.chats + gone.chats).distinctBy { it.id }, voices = (p.voices + gone.voices).distinctBy { it.id }, ids = (p.ids + gone.ids).distinctBy { it.id }, replies = (p.replies + gone.replies).distinct(), usedAtMillis = maxOf(p.usedAtMillis, gone.usedAtMillis),
                settled = p.settled + gone.settled, unseen = (p.unseen.keys + gone.unseen.keys).associateWith { (p.unseen[it] ?: 0) + (gone.unseen[it] ?: 0) }, wroteAtMillis = maxOf(p.wroteAtMillis, gone.wroteAtMillis),
                buzz = p.buzz ?: gone.buzz
            )
        })
        thread.value = said
        // Theirs are only deleted once they're safe in the other's.
        scope.launch(disk) {
            synchronized(lock) {
                if (thread.value.isNotEmpty()) vault.write(threadFile(id), json.encodeToString(ListSerializer(YapMessage.serializer()), thread.value).toByteArray())
                threadFile(other).delete()
            }
        }
    }

    /** [chat], or a voice or an alo ID, is theirs and nobody else's. */
    fun link(id: String, chat: ChatLink): Unit = synchronized(lock) {
        set(_people.value.map { p ->
            if (p.id != id) p.without(chat) else if (chat.isVoice) p.copy(voices = p.without(chat).voices + chat) else if (chat.isId) p.copy(ids = listOf(chat)) else p.copy(chats = p.without(chat).chats + chat)
        })
    }

    fun unlink(id: String, chat: ChatLink) = update(id) { it.without(chat) }

    /** It wasn't theirs after all: what came in with [chat] goes, and what there was [before] stays. */
    fun takeBack(id: String, chat: ChatLink, before: List<YapMessage>): Unit = synchronized(lock) {
        unlink(id, chat)
        if (find(id) != null) keep(id, thread(id), before + thread(id).value.filter { it.app != chat.app && it !in before })
    }

    /** A chat that was only known by its name turns out to be [to]. It stays with whoever it was with. */
    fun rename(from: ChatLink, to: ChatLink): Unit = synchronized(lock) {
        if (from.id == to.id || whose(to.app, to.key) != null) return
        val person = whose(from.app, from.key) ?: return
        update(person.id) { p -> p.copy(chats = p.chats.map { if (it.id == from.id) to else it }) }
    }

    /** Somebody's ID goes by another name or has moved to a new one, or [now] says that they're no contact any more. */
    fun followIds(now: (String) -> ChatLink?): Unit = synchronized(lock) {
        val next = _people.value.map { p -> if (p.ids.isEmpty()) p else p.ids.mapNotNull { now(it.key) }.distinctBy { it.id }.let { if (it == p.ids) p else p.copy(ids = it) } }
        if (next != _people.value) set(next)
    }

    private fun YapPerson.without(chat: ChatLink): YapPerson {
        if (chat.isVoice) return if (voices.none { it.id == chat.id }) this else copy(voices = voices.filterNot { it.id == chat.id })
        if (chat.isId) return if (ids.none { it.id == chat.id }) this else copy(ids = ids.filterNot { it.id == chat.id }, unseen = unseen - YAPPER_ID)
        val left = chats.filterNot { it.app == chat.app && it.key == chat.key }
        // Nothing waits in an app you've no chat with them in.
        return if (left.size == chats.size) this else copy(chats = left, unseen = unseen.filterKeys { app -> app == YAPPER_ID || left.any { it.app == app } })
    }

    /** You're writing to them now. */
    fun used(id: String) = update(id) { it.copy(usedAtMillis = maxOf(now(), it.usedAtMillis + 1)) }

    // ---------- messages ----------

    /** Everything said with them, oldest first. */
    fun messages(id: String): StateFlow<List<YapMessage>> = thread(id).asStateFlow()

    private fun thread(id: String): MutableStateFlow<List<YapMessage>> = synchronized(lock) {
        threads.getOrPut(id) { MutableStateFlow(if (find(id) == null) emptyList() else read(threadFile(id), ListSerializer(YapMessage.serializer())).orEmpty()) }
    }

    /**
     * What a notification says was said in one of their chats. It repeats the last few messages every
     * time, and yours come back in it after you've answered, so only what's new is added. Returns what of
     * theirs that was.
     */
    fun heard(id: String, said: List<YapMessage>, keep: MessageKeep): List<YapMessage> = take(id, said, keep, repeats = true)

    private fun take(id: String, said: List<YapMessage>, keep: MessageKeep, repeats: Boolean): List<YapMessage> = synchronized(lock) {
        if (find(id) == null) return emptyList()
        val thread = thread(id)
        val had = thread.value
        val new = ArrayList<YapMessage>()
        for (m in said) {
            if (m.text.isBlank() || isOver(m, keep)) continue
            val known = had + new
            if (repeats && known.any { it.app == m.app && it.text == m.text && it.mine == m.mine && (it.atMillis == m.atMillis || m.mine && kotlin.math.abs(it.atMillis - m.atMillis) < ECHO_MS) }) continue
            new += m
        }
        if (new.isEmpty()) return emptyList()
        keep(id, thread, (had + new).filterNot { isOver(it, keep) })
        val theirs = new.filterNot { it.mine }
        val unseen = unseenAfter(find(id)!!.unseen, new)
        if (theirs.isNotEmpty() || unseen != find(id)!!.unseen) update(id) { p -> p.copy(unseen = unseen, wroteAtMillis = maxOf(p.wroteAtMillis, theirs.maxOfOrNull { it.atMillis } ?: 0)) }
        return theirs
    }

    /** What you've written yourself in an app says you've seen all that came before it there. */
    private fun unseenAfter(before: Map<String, Int>, new: List<YapMessage>): Map<String, Int> {
        val now = HashMap(before)
        for ((app, said) in new.sortedBy { it.atMillis }.groupBy { it.app }) {
            val last = said.takeLastWhile { !it.mine }.size
            now[app] = last + if (last == said.size) now[app] ?: 0 else 0
        }
        return now.filterValues { it > 0 }
    }

    /** You've looked at what they wrote: all of it, or what was in [app]. */
    fun seen(id: String, app: String? = null): Unit = synchronized(lock) {
        val left = if (app == null) emptyMap() else (find(id) ?: return).unseen - app
        if (find(id)?.unseen.orEmpty() != left) update(id) { it.copy(unseen = left) }
    }

    /** What's unread from alo to alo, and when they last wrote there. */
    fun near(id: String, unread: Int, wroteAtMillis: Long): Unit = synchronized(lock) {
        val p = find(id) ?: return
        val next = p.copy(unseen = if (unread > 0) p.unseen + (YAPPER_ID to unread) else p.unseen - YAPPER_ID, wroteAtMillis = maxOf(p.wroteAtMillis, wroteAtMillis))
        if (next != p) update(id) { next }
    }

    /** You wrote [text] to them in [app], even if it's what you wrote a moment ago. */
    fun said(id: String, app: String, text: String, keep: MessageKeep) { take(id, listOf(YapMessage(app, text.trim(), now(), mine = true)), keep, repeats = false) }

    /** You've dealt with what [message] wanted, or haven't after all. */
    fun settle(id: String, message: YapMessage, done: Boolean = true): Unit = synchronized(lock) {
        // Only for messages that are still here.
        val here = thread(id).value.map { it.key }.toSet()
        update(id) { p -> p.copy(settled = (if (done) p.settled + message.key else p.settled - message.key).filterTo(HashSet()) { it in here || isSaidLately(it) }) }
    }

    /** What was said out loud isn't in the thread, so it's kept for as long as it could still be asked about. */
    private fun isSaidLately(key: String) = key.startsWith("${Aloud.SAID}|") && now() - (key.split('|')[1].toLongOrNull() ?: 0) < Asks.WEEK_MS

    fun forgetMessages(id: String): Unit = synchronized(lock) {
        if (find(id) == null) return
        keep(id, thread(id), emptyList())
        if (find(id)?.settled.orEmpty().isNotEmpty()) update(id) { it.copy(settled = emptySet()) }
        seen(id)
    }

    /** Drops what has been kept for long enough. */
    fun purge(keep: MessageKeep): Unit = synchronized(lock) {
        for (p in _people.value) {
            val thread = thread(p.id)
            val left = thread.value.filterNot { isOver(it, keep) }
            if (left.size != thread.value.size) keep(p.id, thread, left)
            if (left.none { !it.mine }) seen(p.id)
        }
    }

    private fun isOver(m: YapMessage, keep: MessageKeep) = keep != MessageKeep.ALWAYS && now() - m.atMillis >= keep.millis

    private fun keep(id: String, thread: MutableStateFlow<List<YapMessage>>, messages: List<YapMessage>) {
        thread.value = messages.sortedBy { it.atMillis }.takeLast(MOST)
        // Whatever it is by then: a later change that's written first isn't undone by this one.
        scope.launch(disk) {
            synchronized(lock) {
                if (find(id) == null) return@launch
                if (thread.value.isEmpty()) threadFile(id).delete() else write(threadFile(id), ListSerializer(YapMessage.serializer()), thread.value)
            }
        }
    }

    // ---------- the files ----------

    private fun threadFile(id: String) = File(dir, "$id.sealed")

    private fun set(people: List<YapPerson>) {
        _people.value = people.sortedWith(ORDER)
        scope.launch(disk) { synchronized(lock) { write(peopleFile, ListSerializer(YapPerson.serializer()), _people.value) } }
    }

    private fun <T> read(file: File, type: kotlinx.serialization.KSerializer<T>): T? = try {
        vault.read(file)?.let { json.decodeFromString(type, String(it)) }
    } catch (e: Exception) {
        // Never written over: it's set aside, and there may yet be a way to read it.
        file.renameTo(File(file.parentFile, "${file.name}.unreadable-${now()}"))
        null
    }

    private fun <T> write(file: File, type: kotlinx.serialization.KSerializer<T>, value: T) {
        runCatching { vault.write(file, json.encodeToString(type, value).toByteArray()) }
    }

    companion object {
        private val ORDER = compareByDescending<YapPerson> { it.usedAtMillis }.thenBy { it.name }
        /** Per person. */
        const val MOST = 2_000
        /** Your own message, coming back in the app's next notification with the app's own idea of when it was sent. */
        private const val ECHO_MS = 2 * 60_000L
    }
}
