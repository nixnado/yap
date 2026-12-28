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
import java.util.Base64

/** Somebody's picture in one app, small, as an image file. */
class Face(val image: ByteArray)

/**
 * The pictures chat apps put on what somebody writes, one for each chat. Only of people you've
 * added, and only for as long as the chat is theirs. Sealed like the people themselves.
 */
class Faces internal constructor(dir: File, private val vault: Vault, private val scope: CoroutineScope, private val disk: CoroutineDispatcher = Dispatchers.IO) {
    @Serializable
    private data class Page(val faces: Map<String, String> = emptyMap())

    private val json = Json { ignoreUnknownKeys = true }
    private val file = File(dir, "faces.sealed")
    private val lock = Any()
    // One that can't be read is no loss: the next message brings the picture again.
    private val _all = MutableStateFlow(
        runCatching { vault.read(file)?.let { json.decodeFromString<Page>(String(it)).faces.mapValues { (_, image) -> Face(Base64.getDecoder().decode(image)) } } }.getOrNull().orEmpty()
    )

    /** By the chat they're from. */
    val all: StateFlow<Map<String, Face>> = _all.asStateFlow()

    /** [chat]'s picture is [image] now, if it's still somebody's by the time that's known. */
    fun put(chat: ChatLink, image: ByteArray, isTheirs: () -> Boolean): Unit = synchronized(lock) {
        if (image.isEmpty() || image.size > MOST_BYTES || _all.value[chat.id]?.image?.contentEquals(image) == true || !isTheirs()) return
        _all.value += chat.id to Face(image)
        save()
    }

    /** Only the chats [people] have: whoever is gone, or a chat that isn't theirs any more, takes its picture along. */
    fun keepOnly(people: List<YapPerson>): Unit = synchronized(lock) {
        val theirs = people.flatMap { p -> p.chats.map { it.id } }.toSet()
        val left = _all.value.filterKeys { it in theirs }
        if (left.size == _all.value.size) return
        _all.value = left
        save()
    }

    private fun save() {
        scope.launch(disk) {
            synchronized(lock) {
                val now = _all.value
                if (now.isEmpty()) file.delete()
                else runCatching { vault.write(file, json.encodeToString(Page(now.mapValues { (_, face) -> Base64.getEncoder().encodeToString(face.image) })).toByteArray()) }
            }
        }
    }

    private companion object { const val MOST_BYTES = 200_000 }
}

/** How this person looks in [app], or else in another they write to you in. */
fun Map<String, Face>.of(person: YapPerson, app: String?): Face? =
    person.chats.firstOrNull { it.app == app }?.let { this[it.id] } ?: person.chats.firstNotNullOfOrNull { this[it.id] }
