package com.yapdictate.android.core

import com.yapdictate.android.speech.YapSpeakers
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

/**
 * A voice with a name is told apart, matched and linked like a chat: these stand where the app would.
 * Its key is the id the Mac or this phone gave it, and never the name, which may change.
 */
const val VOICE_ON_MAC = "voice.mac"
const val VOICE_ON_PHONE = "voice.phone"
val ChatLink.isVoice: Boolean get() = app == VOICE_ON_MAC || app == VOICE_ON_PHONE

/** The same for somebody's alo ID: the key is made from theirs, and says for certain who it is. */
const val YAPPER_ID = "id.yapper"
val ChatLink.isId: Boolean get() = app == YAPPER_ID
/** Something can be written there. */
val ChatLink.isChat: Boolean get() = !isVoice && !isId

/** What the paired Mac says when it's asked whose voices it knows. What they sound like comes along, and isn't read. */
@Serializable
data class MacVoiceRecord(val id: String = "", val displayName: String = "", val isDeleted: Boolean = false, val isSelfProfile: Boolean? = null)

/** Somebody your Mac knows by voice. [before] is what they were called there earlier, and [isGone] says the Mac has let them go. */
@Serializable
data class MacVoice(val id: String, val name: String, val isYou: Boolean = false, val before: Set<String> = emptySet(), val isGone: Boolean = false) {
    val link: ChatLink get() = ChatLink(VOICE_ON_MAC, id, name)
}

/** The names of the voices your Mac knows, and nothing of what they sound like. Sealed like the people themselves. */
class MacVoices internal constructor(dir: File, private val vault: Vault, private val scope: CoroutineScope, private val disk: CoroutineDispatcher = Dispatchers.IO) {
    @Serializable
    private data class Page(val voices: List<MacVoice> = emptyList(), val askedAtMillis: Long = 0)

    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
    private val file = File(dir, "voices.sealed")
    private val lock = Any()
    // One that can't be read is no loss: the Mac is asked again.
    private val _all: MutableStateFlow<List<MacVoice>>
    /** When the Mac last said who it knows. */
    var askedAtMillis: Long
        private set

    init {
        val page = runCatching { vault.read(file)?.let { json.decodeFromString<Page>(String(it)) } }.getOrNull() ?: Page()
        _all = MutableStateFlow(page.voices)
        askedAtMillis = page.askedAtMillis
    }

    val all: StateFlow<List<MacVoice>> = _all.asStateFlow()

    /** [records] is everybody the Mac knows now. Whoever isn't among them any more is kept by name: their words are still here. */
    fun learned(records: List<MacVoiceRecord>, now: Long): Unit = synchronized(lock) {
        val had = _all.value.associateBy { it.id }
        askedAtMillis = now
        val known = records.filter { it.id.isNotBlank() && !it.isDeleted }.mapNotNull { r ->
            val name = r.displayName.trim().take(80).ifEmpty { return@mapNotNull null }
            val before = had[r.id]
            MacVoice(r.id, name, r.isSelfProfile == true, if (before == null || before.name == name) before?.before.orEmpty() else before.before + before.name - name)
        }.distinctBy { it.id }
        val here = known.map { it.id }.toSet()
        set((known + _all.value.filter { it.id !in here }.map { it.copy(isGone = true) }).take(MOST))
    }

    /** The Mac isn't yours to ask any more. Only those you've [linked] keep their name. */
    fun forget(linked: Set<String> = emptySet()): Unit = synchronized(lock) { askedAtMillis = 0; set(_all.value.filter { it.id in linked }.map { it.copy(isGone = true) }) }

    private fun set(voices: List<MacVoice>) {
        _all.value = voices
        scope.launch(disk) {
            synchronized(lock) { if (_all.value.isEmpty()) file.delete() else runCatching { vault.write(file, json.encodeToString(Page(_all.value, askedAtMillis)).toByteArray()) } }
        }
    }

    /** Whether it's worth asking the Mac: it's been a while, or [turns] have a name in them that's new. */
    fun isDue(turns: List<YapTranscriptTurn>, now: Long): Boolean {
        val since = now - askedAtMillis
        if (since !in 0 until EVERY_MS) return true
        if (since < SOON_MS) return false
        val known = _all.value.flatMap { it.before + it.name }.map { it.trim().lowercase() }.toHashSet()
        return turns.any { it.mac && it.person == null && it.timestampMillis > askedAtMillis - EVERY_MS && !it.speaker.startsWith("Speaker ") && it.speaker != YapSpeakers.OWNER && it.speaker.trim().lowercase() !in known }
    }

    private companion object {
        const val MOST = 1_000
        const val EVERY_MS = 6 * 3_600_000L
        const val SOON_MS = 10 * 60_000L
    }
}

/** Whose voice it is: the one you've linked, or the name it goes by. */
val YapTranscriptTurn.voice: String get() = person ?: speaker

/**
 * Puts the people you've linked to their words in Ambient. A line carries only the name its voice had
 * when it was written down, so a name that two of a Mac's voices share says nothing.
 */
class WhoSaid(people: List<YapPerson> = emptyList(), mac: List<MacVoice> = emptyList()) {
    private class Who(val person: YapPerson? = null, val isYou: Boolean = false)

    private val byId = people.associateBy { it.id }
    private val linked: Map<String, YapPerson> = people.flatMap { p -> p.voices.map { it.id to p } }.toMap()
    private val onMac = HashMap<String, Who?>()
    private val onPhone: Map<String, Who> = people.flatMap { p -> p.voices.filter { it.app == VOICE_ON_PHONE }.map { fold(it.title) to Who(p) } }.toMap()

    init {
        // What they're called now counts before what somebody used to be called.
        for (named in listOf(
            mac.filter { !it.isGone }.map { it.name to it }, mac.filter { it.isGone }.map { it.name to it }, mac.flatMap { v -> v.before.map { it to v } }
        )) named.groupBy({ fold(it.first) }, { it.second }).forEach { (name, voices) ->
            if (name !in onMac) onMac[name] = voices.map { Who(linked[it.link.id], it.isYou) }.distinctBy { (it.person?.id) to it.isYou }.singleOrNull()
        }
        // Linked before the Mac could be asked again, or after another took its place.
        for (p in people) for (v in p.voices) if (v.app == VOICE_ON_MAC && mac.none { it.id == v.key }) if (fold(v.title) !in onMac) onMac[fold(v.title)] = Who(p)
    }

    /** Who said [turn], if you've said whose voice it is. */
    fun person(turn: YapTranscriptTurn): YapPerson? = byId[turn.person] ?: who(turn)?.person

    private fun who(turn: YapTranscriptTurn): Who? = (if (turn.mac) onMac else onPhone)[fold(turn.speaker)]

    /** The same line with the name you know them by. */
    fun named(turn: YapTranscriptTurn): YapTranscriptTurn {
        val person = person(turn)
        return when {
            person != null -> turn.copy(speaker = person.name, person = person.id)
            who(turn)?.isYou == true -> turn.copy(speaker = YapSpeakers.OWNER, person = null)
            turn.person != null -> turn.copy(person = null)
            else -> turn
        }
    }

    fun named(heard: Overheard): Overheard = if (byId.isEmpty() && onMac.isEmpty()) heard else Overheard(heard.all.map(::named), heard.copies)

    private fun fold(name: String) = name.trim().lowercase()

    companion object {
        /** All it depends on: that somebody wrote to you just now is no reason to go over every line again. */
        internal fun matters(people: List<YapPerson>) = people.map { listOf(it.id, it.name, it.voices) }
    }
}

/** A voice that isn't you, how often it was [heard], and the last thing it said. */
data class HeardVoice(val link: ChatLink, val times: Int, val atMillis: Long, val last: String)

object KnownVoices {
    /**
     * Everybody your Mac or this phone knows by name, the latest heard first. [turns] are as they were
     * written down. Two who share a name on the Mac are left out: its lines don't say which it was.
     */
    fun of(turns: List<YapTranscriptTurn>, mac: List<MacVoice>, phone: List<Pair<String, String>>): List<HeardVoice> {
        fun fold(name: String) = name.trim().lowercase()
        val said = turns.filter { it.person == null }.groupBy { it.mac to fold(it.speaker) }
        fun heard(link: ChatLink, names: Collection<String>): HeardVoice {
            val lines = names.map(::fold).distinct().flatMap { said[(link.app == VOICE_ON_MAC) to it].orEmpty() }
            val last = lines.maxByOrNull { it.timestampMillis }
            return HeardVoice(link, lines.size, last?.timestampMillis ?: 0, last?.text.orEmpty())
        }
        val here = mac.filter { !it.isGone }
        val shared = here.groupBy { fold(it.name) }.filterValues { it.size > 1 }.keys
        return (here.filter { !it.isYou && fold(it.name) !in shared }.map { v -> heard(v.link, v.before.filter { b -> here.none { it.id != v.id && fold(it.name) == fold(b) } } + v.name) } +
            phone.filter { (_, name) -> name != YapSpeakers.OWNER }.map { (id, name) -> heard(ChatLink(VOICE_ON_PHONE, id, name), listOf(name)) })
            .sortedByDescending { it.atMillis }
    }
}

/** What one person said out loud in one talk, oldest first. */
data class OutLoud(val talk: Talk, val said: List<Said>)

object Aloud {
    /** Every talk [person] said something in, the latest first. */
    fun of(person: String, talks: List<Talk>): List<OutLoud> = talks.asReversed().mapNotNull { talk ->
        val said = AmbientTalk.flow(talk.lines).filter { it.turn.person == person }
        if (said.isEmpty()) null else OutLoud(talk, said)
    }

    /**
     * What [person] and you said to each other lately, as messages. Only where nobody else was
     * talking: with others there, what's asked may be asked of any of them.
     */
    fun between(person: String, talks: List<Talk>, now: Long): List<YapMessage> = talks
        .filter { now - it.endMillis < Asks.WEEK_MS && it.voices.toSet() == setOf(person, YapSpeakers.OWNER) }
        .flatMap { talk -> AmbientTalk.flow(talk.lines).map { YapMessage(SAID, it.turn.text, it.turn.timestampMillis, mine = it.turn.person == null) } }

    /** Stands where the app would, for what was said and not written. */
    const val SAID = "said"
}
