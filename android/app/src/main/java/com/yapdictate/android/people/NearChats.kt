package com.yapdictate.android.people

import kotlinx.coroutines.flow.flatMapLatest
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.core.CapturePass
import com.yapdictate.android.core.Vault
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPeople
import com.yapdictate.android.core.YapSettings
import com.yapdictate.android.mesh.Mesh
import com.yapdictate.android.mesh.MeshArrival
import com.yapdictate.android.mesh.MeshBody
import com.yapdictate.android.mesh.MeshChat
import com.yapdictate.android.mesh.MeshDb
import com.yapdictate.android.mesh.MeshEngine
import com.yapdictate.android.mesh.MeshEvent
import com.yapdictate.android.mesh.MeshFailure
import com.yapdictate.android.mesh.MeshLive
import com.yapdictate.android.mesh.MeshMedia
import com.yapdictate.android.mesh.MeshMediaKind
import com.yapdictate.android.mesh.MeshMessage
import com.yapdictate.android.mesh.MeshPeople
import com.yapdictate.android.mesh.MeshRemoval
import com.yapdictate.android.mesh.MeshState
import com.yapdictate.android.mesh.MeshStatus
import com.yapdictate.android.mesh.MeshStore
import com.yapdictate.android.mesh.MeshTransport
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperContact
import com.yapdictate.android.yapper.YapperFailure
import com.yapdictate.android.yapper.YapperId
import com.yapdictate.android.yapper.YapperVault
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.transform
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Chats from alo to alo, for the people whose card you have. No account and no server: they go straight from one
 * phone to the other, sealed, when both are on the same Wi-Fi, and wait until then. An iPhone and a Mac do the same.
 *
 * Off until you turn it on, and that's also when this phone becomes one of your devices to everybody else. Main
 * thread, but for what says otherwise.
 */
class NearChats internal constructor(
    private val dir: File, private val vault: Vault, private val ids: YapperVault, private val people: YapPeople, private val settings: StateFlow<YapSettings>,
    private val isLocked: () -> Boolean, transport: MeshTransport, private val db: (File, ByteArray) -> MeshDb,
    private val scope: CoroutineScope, private val disk: CoroutineDispatcher = Dispatchers.IO,
    /** How often Privacy Lock has come on, and the right to show something until it does again: `YapRepository` has both. */
    timesLocked: () -> Long = { 0 }, private val pass: () -> CapturePass? = { null }, private val say: (String) -> Unit,
) {
    /** Ghost Mode is off, the phone is in use, and Android lets alo use the network. */
    @Volatile internal var mayBeNoticed = false
        set(value) { if (field != value) { field = value; engine.refresh() } }
    private val isOn get() = settings.value.nearChats

    internal val engine = MeshEngine(
        transport,
        people = { if (!isOn) null else try { MeshPeople(ids.meshKeys(), ids.me.value?.book?.contacts.orEmpty().map { it.card }) } catch (e: YapperFailure) { null } },
        open = ::store, isLocked = { isLocked() || !isOn }, mayBeNoticed = { mayBeNoticed }, timesLocked = timesLocked,
    )
    val status: StateFlow<MeshStatus> get() = engine.status

    private val _chats = MutableStateFlow<Map<String, MeshChat>>(emptyMap())
    /** By the alo ID of whoever they're with. */
    val chats: StateFlow<Map<String, MeshChat>> = _chats.asStateFlow()
    /** Something new, that isn't in front of you already. It may be shown for as long as the pass is open. */
    internal var onArrival: (MeshArrival, CapturePass) -> Unit = { _, _ -> }
    /** Goes up whenever who can be written to may have changed. */
    internal var onChange: () -> Unit = {}

    /** One file for each ID this phone has ever been: what was said as somebody else is theirs, and comes back with them. */
    private fun store(owner: Bytes): MeshStore {
        dir.mkdirs()
        val name = YapperId.id(owner); val key = File(dir, "$name.key"); val file = File(dir, "$name.db")
        val secret = try { vault.read(key) } catch (e: Vault.Unreadable) { null }
        // Without its key the file says nothing, and it isn't for alo to decide that it can go.
        if (secret == null && (file.exists() || key.exists())) throw MeshFailure(MeshFailure.Why.UNREADABLE)
        return MeshStore(db(file, secret ?: Mesh.random(32).also { vault.write(key, it) }), owner, System.currentTimeMillis())
    }

    internal fun start() {
        // The pass is from the moment it came: a lock in between ends it, also one that's off again by then.
        engine.onArrival = { all -> pass()?.let { pass -> scope.launch { if (isOn) for (new in all) if (pass.isOpen) onArrival(new, pass) } } }
        scope.launch {
            combine(settings.map { it.nearChats to it.privacyLockEnabled }.distinctUntilChanged(), ids.me.map { me -> me?.card?.id to me?.book?.contacts.orEmpty().map { it.card } }.distinctUntilChanged()) { a, b -> a to b }.collect { (how, _) ->
                val (on, locked) = how
                if (!on || locked) { withContext(disk) { engine.lock() }; clear() } else engine.refresh()
            }
        }
        scope.launch {
            engine.revision.collect {
                val now = if (!engine.status.value.isOpen) emptyMap() else try { engine.chats().associateBy { it.peer } } catch (e: MeshFailure) { emptyMap() }
                if (isLocked() || !isOn) return@collect clear()
                _chats.value = now
                place(now.values)
                onChange()
                // Once for everything that comes in a moment, as when a whole chat is catching up.
                delay(PACE_MS)
            }
        }
        scope.launch { engine.status.map { it.near to it.isOpen }.distinctUntilChanged().collect { onChange() } }
    }

    private fun clear() {
        _chats.value = emptyMap()
        // Only hidden under lock: how much waits is worked out again once it's off.
        if (!isOn) people.people.value.filter { YAPPER_ID in it.unseen }.forEach { people.near(it.id, 0, 0) }
        onChange()
    }

    private fun contact(id: String): YapperContact? = ids.me.value?.book?.contact(id)
    /** The ID they go by now, for one they've had. */
    fun idOf(id: String): String? = contact(id)?.card?.id
    private fun key(id: String): Bytes? = contact(id)?.card?.identityKey

    /** What waits is on the page of whoever it's with, once you've said who that is. */
    private fun place(chats: Collection<MeshChat>) {
        for (chat in chats) {
            val person = people.whose(YAPPER_ID, (contact(chat.peer) ?: continue).id) ?: continue
            people.near(person.id, if (chat.isMuted) 0 else chat.unread, chat.last?.takeIf { !it.isMine }?.atMillis ?: 0)
        }
    }

    /** Whether something written to them now is taken. It may still have to wait for them to be near. */
    fun mayWrite(id: String): Boolean = isOn && !isLocked() && status.value.isOpen && contact(id) != null
    fun isNear(id: String): Boolean = contact(id)?.card?.id in status.value.near

    /** What's been said with them, in the way every other message is shown. Off the main thread. */
    fun messages(id: String?): Flow<List<YapMessage>> = combine(engine.revision, ids.me, settings.map { it.nearChats && !it.privacyLockEnabled }.distinctUntilChanged()) { _, _, on -> on }.conflate().transform { emit(it); delay(PACE_MS) }.map { on ->
        val key = if (on && id != null) key(id) else null
        if (key == null || isLocked()) emptyList() else try { engine.messages(key, MOST).map(::shown) } catch (e: MeshFailure) { emptyList() }
    }.distinctUntilChanged().flowOn(disk)

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    internal fun messagesOf(id: Flow<String?>): Flow<List<YapMessage>> = id.flatMapLatest(::messages)

    private fun shown(m: MeshMessage) = YapMessage(YAPPER_ID, words(m.body, m.isMine), m.atMillis, m.isMine, m)

    private fun doing(id: String, what: suspend (Bytes) -> Unit): Boolean {
        val key = key(id) ?: return false
        scope.launch { try { what(key) } catch (e: MeshFailure) { words(e)?.let(say) } }
        return true
    }

    /** False if it can't be taken at all. It's kept before it goes anywhere. */
    fun send(id: String, text: String, answering: Bytes? = null): Boolean = mayWrite(id) && doing(id) { engine.send(text.trim(), it, answering) }
    fun edit(id: String, message: Bytes, text: String) = doing(id) { engine.edit(message, text.trim()) }
    fun react(id: String, message: Bytes, emoji: String?) = doing(id) { engine.react(message, emoji) }
    fun delete(id: String, message: Bytes, forEverybody: Boolean) = doing(id) { if (forEverybody) engine.delete(message) else engine.hide(message) }
    fun allowScreenshots(id: String, on: Boolean) = doing(id) { engine.allowScreenshots(it, on) }
    /** Everything said so far, on all of your devices. They keep theirs, and it starts again with the next message. */
    fun forget(id: String) { if (_chats.value[idOf(id)] != null) doing(id) { engine.clear(it) } }
    fun mute(id: String, on: Boolean) = doing(id) { engine.setMuted(it, on) }
    /** It's in front of you: whoever wrote it is told, once for all that's new. Whether there's anything is for the store to say: [chats] may be a moment behind. */
    fun read(id: String?) { if (id != null && mayWrite(id)) doing(id) { engine.markRead(it) } }
    fun typing(id: String?, isIt: Boolean) { key(id ?: return)?.let { engine.tell(if (isIt) MeshLive.TYPING else MeshLive.NOTHING, it) } }

    /** Everything of every chat on this phone, and the keys to it, are gone. Not on the main thread. */
    internal fun erase() { engine.lock(); dir.deleteRecursively() }

    companion object {
        private const val PACE_MS = 120L
        /** Of one conversation at a time. */
        private const val MOST = 500

        /** What a message says in a line. The words of `YapMeshWords`. */
        internal fun words(body: MeshBody, isMine: Boolean): String = when (body) {
            is MeshBody.Text -> body.text
            is MeshBody.Media -> words(body.media)
            is MeshBody.Removed -> when (body.why) {
                MeshRemoval.DELETED -> if (isMine) "You deleted this message" else "Deleted"
                MeshRemoval.TAKEN_BACK -> if (isMine) "You took this back" else "Taken back"
                MeshRemoval.EXPIRED -> "This ${name(body.was)} expired"
                else -> "Message not available"
            }
            is MeshBody.Event -> when (body.event) {
                MeshEvent.SCREENSHOTS_ALLOWED -> if (isMine) "You allowed screenshots" else "Screenshots are fine with them"
                MeshEvent.SCREENSHOTS_OFF -> if (isMine) "You turned screenshots off" else "They turned screenshots off"
                MeshEvent.SCREENSHOT_TAKEN -> if (isMine) "You took a screenshot" else "They took a screenshot"
            }
            MeshBody.Unsupported -> "Update alo to see this"
        }

        private fun name(kind: MeshMediaKind?) = when (kind) {
            MeshMediaKind.PHOTO -> "photo"; MeshMediaKind.VOICE -> "voice note"; MeshMediaKind.MOMENT -> "moment"; MeshMediaKind.CLIP -> "meeting clip"
            MeshMediaKind.VIDEO -> "video"; MeshMediaKind.FILE -> "file"; MeshMediaKind.MEETING -> "meeting"; null -> "message"
        }

        private fun words(m: MeshMedia): String {
            val what = when (m.kind) {
                MeshMediaKind.FILE -> m.name.ifEmpty { "File" }
                MeshMediaKind.MEETING -> if (m.title.isEmpty()) "Meeting" else "Meeting · ${m.title}"
                else -> name(m.kind).replaceFirstChar { it.uppercase() } + if (m.durationMillis > 0) " · %d:%02d".format(m.durationMillis / 60_000, m.durationMillis / 1_000 % 60) else ""
            }
            return listOfNotNull(what, m.transcript?.takeIf { it.isNotBlank() }?.let { "“$it”" }, m.caption.takeIf { it.isNotBlank() }).joinToString("\n")
        }

        /** Null for what needs no saying. */
        internal fun words(e: MeshFailure): String? = when (e.why) {
            MeshFailure.Why.LOCKED -> "Privacy Lock is on"
            MeshFailure.Why.TOO_LARGE -> "That's too long for one message"
            MeshFailure.Why.TOO_MANY_WAITING -> "Too many messages are waiting for them already"
            MeshFailure.Why.GONE -> "That message isn't there any more"
            MeshFailure.Why.NOT_A_CONTACT -> "You don't have their card any more"
            MeshFailure.Why.UNREADABLE, MeshFailure.Why.NOT_YOURS, MeshFailure.Why.NEWER -> "Chats can't be opened on this phone right now"
            MeshFailure.Why.EMPTY, MeshFailure.Why.CLOSED -> null
            else -> "That didn't work"
        }

        /** Under one of yours. Null for the ones that need nothing said. */
        internal fun tick(state: MeshState?, isNear: Boolean, name: String): String? = when (state) {
            is MeshState.Waiting -> if (isNear) "Sending" else if (state.elsewhere) "Waiting for $name, on your other device too" else "Waits until $name is nearby"
            is MeshState.Delivered -> "Delivered"
            is MeshState.Read -> "Read"
            MeshState.NotSent -> "Not sent"
            null -> null
        }
    }
}
