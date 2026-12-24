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
    val createdAtMillis: Long = System.currentTimeMillis(),
    val usedAtMillis: Long = createdAtMillis,
) {
    val initial: String get() = name.trim().let { if (it.isEmpty()) "?" else it.substring(0, it.offsetByCodePoints(0, 1)).uppercase() }
}

@Serializable
data class YapMessage(
    val app: String,
    val text: String,
    val atMillis: Long,
    /** You wrote it. */
    val mine: Boolean = false,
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
    fun whose(app: String, key: String): YapPerson? = _people.value.firstOrNull { p -> p.chats.any { it.app == app && it.key == key } }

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

    /** [chat] is with them, and with nobody else. */
    fun link(id: String, chat: ChatLink): Unit = synchronized(lock) {
        set(_people.value.map { p ->
            val others = p.chats.filterNot { it.app == chat.app && it.key == chat.key }
            p.copy(chats = if (p.id == id) others + chat else others)
        })
    }

    fun unlink(id: String, chat: ChatLink) = update(id) { p -> p.copy(chats = p.chats.filterNot { it.app == chat.app && it.key == chat.key }) }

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
     * time, and yours come back in it after you've answered, so only what's new is added.
     */
    fun heard(id: String, said: List<YapMessage>, keep: MessageKeep): Unit = synchronized(lock) {
        if (find(id) == null) return
        val thread = thread(id)
        val had = thread.value
        val new = ArrayList<YapMessage>()
        for (m in said) {
            if (m.text.isBlank() || isOver(m, keep)) continue
            val known = had + new
            if (known.any { it.app == m.app && it.text == m.text && it.mine == m.mine && (it.atMillis == m.atMillis || m.mine && kotlin.math.abs(it.atMillis - m.atMillis) < ECHO_MS) }) continue
            new += m
        }
        if (new.isNotEmpty()) keep(id, thread, (had + new).filterNot { isOver(it, keep) })
    }

    /** You wrote [text] to them in [app]. */
    fun said(id: String, app: String, text: String, keep: MessageKeep) = heard(id, listOf(YapMessage(app, text.trim(), now(), mine = true)), keep)

    fun forgetMessages(id: String): Unit = synchronized(lock) {
        if (find(id) != null) keep(id, thread(id), emptyList())
    }

    /** Drops what has been kept for long enough. */
    fun purge(keep: MessageKeep): Unit = synchronized(lock) {
        for (p in _people.value) {
            val thread = thread(p.id)
            val left = thread.value.filterNot { isOver(it, keep) }
            if (left.size != thread.value.size) keep(p.id, thread, left)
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
