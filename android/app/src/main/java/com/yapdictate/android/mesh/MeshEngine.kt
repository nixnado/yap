package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperId
import com.yapdictate.android.yapper.YapperMeshKeys
import com.yapdictate.android.yapper.YapperTag
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/** Who this phone is and whom it knows, as long as Privacy Lock is off. */
internal class MeshPeople(val keys: YapperMeshKeys, val contacts: List<YapperCard>)

/** What the engine is doing. Holds no name and no key; people are here by their alo ID. */
data class MeshStatus(
    /** Contacts nearby can find this phone, and it looks for them. */
    val isOut: Boolean = false, val isOpen: Boolean = false,
    /** Those who have a device linked now. */
    val near: Set<String> = emptySet(),
    /** Another device of one's own is linked. */
    val ownIsNear: Boolean = false,
    val live: Map<String, MeshLive> = emptyMap(),
    /** Contacts whose alo has no version in common with this one. */
    val needsUpdate: Set<String> = emptySet(),
    /** Contacts a device claimed to be of and isn't. */
    val wrongIdentity: Set<String> = emptySet(),
    val trouble: Trouble? = null, val isNetworkMissing: Boolean = false,
) {
    enum class Trouble {
        /** The file or its key can't be used. */
        UNREADABLE,
        /** The chats here are those of another alo ID. */
        NOT_YOURS,
        /** This phone was taken off the list of its owner's devices. */
        REMOVED,
    }
}

/**
 * How many bytes wait to be sent, on every link and on all of them together. Whoever asks for more than [each]
 * without taking it isn't talked to any longer. When there's more than [total], those who have the most waiting are
 * let go of, until there isn't. What's sealed for a link only opens in order, so nothing can be left out of the
 * middle, and nothing is lost: it's still in the store, and offered again.
 */
internal class MeshWaiting<L : Any>(@Volatile var each: Int = 24 shl 20, @Volatile var total: Int = 64 shl 20) {
    private val bytes = LinkedHashMap<L, Int>()
    @Volatile var all = 0; private set

    fun begin(link: L) { drop(link); bytes[link] = 0 }
    /** So much more is to go over [link]. Whoever has to be let go of for it, and doesn't count any more. */
    fun add(link: L, size: Int): List<L> {
        val now = (bytes[link] ?: return listOf(link)) + size
        bytes[link] = now; all += size
        val over = ArrayList<L>()
        if (now > each) { drop(link); over += link }
        while (all > total) bytes.maxBy { it.value }.key.let { drop(it); over += it }
        return over
    }
    fun sent(link: L, size: Int) { bytes[link]?.let { bytes[link] = it - size; all -= size } }
    fun drop(link: L) { all -= bytes.remove(link) ?: 0 }
}

/**
 * Chats on this phone: the store, the links and the timers, held to Privacy Lock and to [mayBeNoticed]. After
 * `YapMeshEngine.swift`.
 *
 * Everything happens on one thread. [lock] waits for the step that's running, which is short, and when it
 * returns there's no listener, no record, no link, no open file and no key here.
 */
internal class MeshEngine(
    private val transport: MeshTransport, private val people: () -> MeshPeople?, private val open: (owner: Bytes) -> MeshStore,
    /** Read afresh each time that it matters. What can't be told counts as locked. */
    private val isLocked: () -> Boolean,
    /** Its own switch, Ghost Mode, and whether the phone is in use. */
    private val mayBeNoticed: () -> Boolean, private val now: () -> Long = System::currentTimeMillis,
    /** Goes up in the moment in which Privacy Lock comes on. This way it's noticed even when it's off again already. */
    private val timesLocked: () -> Long = { 0 },
) {
    /** [isOver]: Privacy Lock is on, or was since this was opened. Then nothing is opened, kept or shown with it any more. */
    private class Session(val room: MeshMailroom, /** Of [shuts], when it was opened. */ val opened: Long, val isOver: () -> Boolean) {
        var candidates: List<MeshCandidate> = emptyList()
        val links = HashMap<Bytes, Link>()
        fun findCandidates() {
            val keys = room.keys
            candidates = listOf(MeshCandidate(keys.card.identityKey, keys.ownDevicesKey)) + room.contacts.values.sortedBy { it.id }.mapNotNull { card -> keys.pairKey(card)?.let { MeshCandidate(card.identityKey, it) } }
        }
    }

    private class Link(val channel: MeshChannel, val exchange: MeshExchange, val cipher: LinkCipher, /** The device that dialled. */ val dialler: Bytes, var token: Bytes) {
        val outbox = Channel<ByteArray>(Channel.UNLIMITED)
        var job: Job? = null
        /** What this side has told last of what's done here, and when. */
        var told = MeshLive.NOTHING to 0L
        fun end() { exchange.isOver = true; outbox.cancel(); channel.close(); job?.cancel(); cipher.forget() }
    }

    private class Attempt(val token: Bytes, val firstSeen: Long, var next: Long) { var failures = 0; var isRunning = false }

    private val thread = Executors.newSingleThreadExecutor { Thread(it, "yap-chats").apply { isDaemon = true } }
    private val queue = thread.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + queue)

    private val _status = MutableStateFlow(MeshStatus())
    val status: StateFlow<MeshStatus> = _status.asStateFlow()
    private val _revision = MutableStateFlow(0)
    /** Goes up with every change in a chat. */
    val revision: StateFlow<Int> = _revision.asStateFlow()
    /** Messages of others that are new, for a notification. Called on the engine's thread. */
    @Volatile var onArrival: (List<MeshArrival>) -> Unit = {}

    /** Goes up before [lock] waits for anything, so that the step that's running stops where it is. */
    private val shuts = AtomicLong()
    internal val waiting = MeshWaiting<Any>()

    // All of this on the engine's thread.
    private var session: Session? = null
    private var isRunning = false
    private var token: Bytes? = null
    private var lastToken: Bytes? = null
    private var tokenMade = 0L
    private var shown: MeshAd? = null
    private val usedKeys = LinkedHashSet<Bytes>()
    private var sightings: Map<String, MeshSighting> = emptyMap()
    private val attempts = HashMap<String, Attempt>()
    /** Connections that haven't shown yet who they are. */
    private val strangers = HashSet<MeshChannel>()
    private var isPumping = false
    private var lastTidy = 0L
    private var ticker: Job? = null
    private var expiry: Job? = null

    private fun state(change: (MeshStatus) -> MeshStatus) { _status.value = change(_status.value) }
    private fun changed() { _revision.value++ }

    // ---------- Privacy Lock ----------

    /** Shuts everything before this returns. Not from the engine's own thread. */
    fun lock() { shuts.incrementAndGet(); thread.submit(::shut).get() }

    /** Something that decides whether this phone may be noticed is another now, or a contact came or went. */
    fun refresh() { scope.launch { reloadPeople(); settle() } }

    private fun shut() {
        // First what others can see and hear, then the file, then what's in memory.
        silence()
        ticker?.cancel(); ticker = null
        expiry?.cancel(); expiry = null
        session?.room?.db?.close()
        session = null
        token = null; lastToken = null; usedKeys.clear(); isPumping = false
        scope.coroutineContext.cancelChildren()
        _status.value = MeshStatus()
        changed()
    }

    /** The lock came on since [opened], one of [shuts]. When it's off again already, nobody else would begin anew. */
    private fun shutAfterLock(opened: Long? = session?.opened) {
        val goesOn = opened == shuts.get() && !isLocked()
        shut()
        if (goesOn) scope.launch { settle() }
    }

    /** Every use of the store goes through here. Null under lock, and for somebody without an alo ID. */
    private fun session(): Session? {
        session?.let { if (it.isOver()) shutAfterLock() else return it }
        // Before the lock is asked: one that comes on after this is another number.
        val shut = shuts.get(); val times = timesLocked()
        val isOver = { shuts.get() != shut || timesLocked() != times || isLocked() }
        if (isOver()) { if (isRunning) shut(); return null }
        return try {
            val who = people() ?: return null
            val store = open(who.keys.card.identityKey)
            val room = try { MeshMailroom(store, who.keys, who.contacts, isOver, now) } catch (e: Throwable) { store.db.close(); throw e }
            Session(room, shut, isOver).also {
                it.findCandidates()
                session = it
                state { s -> s.copy(isOpen = true, trouble = if (room.isRemoved) MeshStatus.Trouble.REMOVED else null) }
                ticker = scope.launch { while (true) { delay(TICK); tick() } }
                watchExpiry()
            }
        } catch (e: MeshFailure) {
            if (e.why == MeshFailure.Why.LOCKED) shutAfterLock(shut) else state { it.copy(trouble = if (e.why == MeshFailure.Why.NOT_YOURS) MeshStatus.Trouble.NOT_YOURS else MeshStatus.Trouble.UNREADABLE) }
            null
        } catch (e: Exception) {
            state { it.copy(trouble = MeshStatus.Trouble.UNREADABLE) }
            null
        }
    }

    /** No transport, no link, and nobody known to be near. */
    private fun silence() {
        if (isRunning) transport.stop()
        isRunning = false
        shown = null; tokenMade = 0; sightings = emptyMap(); attempts.clear()
        strangers.toList().forEach { it.close() }; strangers.clear()
        session?.links?.let { links -> links.values.toList().also { links.clear() }.forEach { waiting.drop(it); it.end() } }
        state { it.copy(isOut = false, near = emptySet(), ownIsNear = false, live = emptyMap(), isNetworkMissing = false) }
    }

    // ---------- being near ----------

    private fun settle() { if (session() != null) { settlePresence(); pumpSoon() } }

    private fun isOut(session: Session) = !session.room.isRemoved && !session.isOver() && mayBeNoticed()

    /** The one place that starts a transport. */
    private fun settlePresence() {
        val session = session ?: return
        if (session.room.isRemoved) state { it.copy(trouble = MeshStatus.Trouble.REMOVED) }
        if (!isOut(session)) { if (isRunning || status.value.isOut) silence(); return }
        val now = now(); val keys = session.room.keys
        if (shown == null || kotlin.math.abs(now - tokenMade) >= TOKEN_MS || status.value.isNetworkMissing) {
            if (shown == null || kotlin.math.abs(now - tokenMade) >= TOKEN_MS) {
                lastToken = token
                token = Bytes(Mesh.random(MeshHello.TOKEN)); tokenMade = now
                for (link in session.links.values.toList()) send(MeshFrame.Token(token!!), link)
            }
            val token = token!!
            val ad = MeshAd(token, YapperTag.ownDevices(keys, token.raw, YapperTag.bucket(now / 1_000)), YapperTag.tags(keys, session.room.contacts.values.toList(), token.raw, now / 1_000))
            shown = ad; isRunning = true
            transport.start(ad) { seen -> scope.launch { take(seen) } }
        }
        state { it.copy(isOut = true) }
        dialAll()
    }

    /** Asked again before every step of a link: what was so when it began may not be so any more. */
    private fun mayLink(): Session? {
        val session = session ?: return null
        if (session.isOver()) { shutAfterLock(); return null }
        if (!isRunning) return null
        if (!isOut(session)) { silence(); return null }
        return session
    }

    private fun take(seen: MeshSeen) {
        if (mayLink() == null) { if (seen is MeshSeen.Incoming) seen.channel.close(); return }
        when (seen) {
            is MeshSeen.Available -> state { it.copy(isNetworkMissing = !seen.isIt) }
            is MeshSeen.Sighted -> {
                sightings = seen.all.associateBy { it.id }
                attempts.entries.removeAll { it.key !in sightings && !it.value.isRunning }
                dialAll()
            }
            // It's among the strangers before anything is begun with it: whatever ends everything closes it as well.
            is MeshSeen.Incoming -> if (strangers.size >= MAX_STRANGERS) seen.channel.close() else { strangers += seen.channel; scope.launch { shake(seen.channel, null) { listen(seen.channel) } } }
        }
    }

    // ---------- making a link ----------

    private fun dialAll() {
        val session = session ?: return; val now = now()
        for (sighting in sightings.values) {
            val theirs = sighting.ad.token
            if (theirs == token) continue
            var attempt = attempts[sighting.id]
            // It has begun again since. What failed before says nothing about now.
            if (attempt == null || attempt.token != theirs && !attempt.isRunning) attempt = Attempt(theirs, now, now).also { attempts[sighting.id] = it }
            if (attempt.isRunning || attempt.next > now || session.links.values.any { it.token == theirs }) continue
            // The device with the smaller token dials. When it doesn't, for whatever reason, the other one does.
            if (token!! > theirs && now - attempt.firstSeen < PATIENCE) {
                attempt.next = attempt.firstSeen + PATIENCE
                scope.launch { delay(PATIENCE + 50); if (mayLink() != null) dialAll() }
                continue
            }
            val candidate = candidate(sighting.ad, session) ?: continue
            attempt.isRunning = true
            scope.launch {
                val problem = try {
                    val channel = transport.dial(sighting.id)
                    shake(channel, candidate.identityKey) { introduce(channel, candidate, theirs) }
                } catch (e: CancellationException) { throw e } catch (e: Exception) { e }
                attempt.isRunning = false
                attempt.failures = if (problem == null) 0 else attempt.failures + 1
                attempt.next = now() + minOf(120_000L, 5_000L shl attempt.failures.coerceAtMost(5))
                if (problem != null && mayLink() != null) dialAll()
            }
        }
    }

    private fun candidate(ad: MeshAd, session: Session): MeshCandidate? {
        val keys = session.room.keys; val seconds = now() / 1_000; val bucket = YapperTag.bucket(seconds)
        if ((bucket - 1..bucket + 1).any { YapperTag.ownDevices(keys, ad.token.raw, it) == ad.ownTag }) return session.candidates.first()
        val card = YapperTag.matches(ad.tags, keys, session.room.contacts.values.toList(), ad.token.raw, seconds).firstOrNull() ?: return null
        return session.candidates.firstOrNull { it.identityKey == card.identityKey }
    }

    private fun handshake(session: Session): MeshHandshake {
        val room = session.room
        return MeshHandshake(room.keys, MeshHello(room.keys.certificate, room.roster, room.keys.card.revision.toLong(), token!!, APP), now()) { room.isRemoved(it) }
    }

    /** One handshake, for as long as it may take. What went wrong, or null. Whoever isn't known isn't answered: not with an error, not with a byte. */
    private suspend fun shake(channel: MeshChannel, with: Bytes?, body: suspend () -> Unit): Exception? {
        strangers += channel
        // Whoever waits for a message can't be interrupted, only closed.
        val limit = scope.launch { delay(HANDSHAKE); channel.close() }
        return try { body(); null } catch (e: CancellationException) { channel.close(); throw e } catch (e: Exception) {
            channel.close()
            if (e is LinkProblem && with != null) note(e, with)
            e
        } finally { limit.cancel(); strangers -= channel }
    }

    private fun linking(): Session = mayLink() ?: throw LinkProblem(LinkProblem.Why.LOCKED)

    private suspend fun introduce(channel: MeshChannel, candidate: MeshCandidate, theirs: Bytes) {
        val handshake = handshake(linking())
        channel.send(handshake.dial(candidate, theirs))
        val answer = channel.receive(MAX_HELLO)
        linking()
        val (last, peer) = handshake.finish(answer)
        channel.send(last)
        join(channel, peer ?: throw LinkProblem(LinkProblem.Why.VERSIONS), handshake, isDialler = true)
    }

    private suspend fun listen(channel: MeshChannel) {
        val first = channel.receive(MeshHandshake.FIRST)
        val session = linking(); val handshake = handshake(session)
        channel.send(handshake.answer(first, session.candidates, listOfNotNull(token, lastToken)) { usedKeys.add(it).also { if (usedKeys.size > 10_000) usedKeys.remove(usedKeys.first()) } })
        val last = channel.receive(MAX_HELLO)
        linking()
        try { join(channel, handshake.accept(last), handshake, isDialler = false) } catch (e: LinkProblem) { handshake.identity?.let { note(e, it) }; throw e }
    }

    private fun note(problem: LinkProblem, who: Bytes) {
        val session = session ?: return
        if (who == session.room.me) return
        val id = YapperId.id(who)
        when (problem.why) {
            LinkProblem.Why.VERSIONS -> state { it.copy(needsUpdate = it.needsUpdate + id) }
            LinkProblem.Why.WRONG_IDENTITY -> state { it.copy(wrongIdentity = it.wrongIdentity + id) }
            else -> Unit
        }
    }

    /** Both have shown who they are. */
    private fun join(channel: MeshChannel, peer: MeshPeer, handshake: MeshHandshake, isDialler: Boolean) {
        val session = linking(); val room = session.room
        // They may have been taken off the contacts since the first message.
        if (peer.identityKey != room.me && peer.identityKey !in room.contacts) throw LinkProblem(LinkProblem.Why.STRANGER)
        val dialler = if (isDialler) room.keys.deviceId else peer.device
        session.links[peer.device]?.let { old ->
            // Both dialled: of the two the one from the smaller device stays, and both see it the same way. A second one from the same side means that the first is dead.
            if (old.dialler != dialler && dialler > old.dialler) { old.token = peer.hello.token; return channel.close() }
            end(old)
        }
        val id = YapperId.id(peer.identityKey)
        state { it.copy(needsUpdate = it.needsUpdate - id, wrongIdentity = it.wrongIdentity - id) }
        val link = Link(channel, room.begin(peer), handshake.cipher(now()), dialler, peer.hello.token)
        session.links[peer.device] = link; waiting.begin(link)
        link.job = scope.launch {
            launch { try { for (message in link.outbox) { channel.send(message); waiting.sent(link, message.size) } } catch (e: CancellationException) { throw e } catch (e: Exception) { end(link) } }
            // One at a time: what comes faster than it can be dealt with waits on the other side.
            try { while (true) receive(channel.receive(0xFFFF), link) } catch (e: CancellationException) { throw e } catch (e: Exception) { end(link) }
        }
        showLinks(session)
        // It's up to date with everything, or needs to be told.
        pump(link, session)
        changed()
    }

    private fun end(link: Link) {
        val session = session
        val wasHere = session != null && session.links[link.exchange.device] === link
        if (wasHere) { session!!.links.remove(link.exchange.device); showLinks(session) }
        waiting.drop(link); link.end()
        if (wasHere) scope.launch { if (mayLink() != null) dialAll() }
    }

    private fun showLinks(session: Session) {
        val near = session.links.values.filter { !it.exchange.isOwn }.map { YapperId.id(it.exchange.identity) }.toSet()
        state { s -> s.copy(near = near, ownIsNear = session.links.values.any { it.exchange.isOwn }, live = s.live.filterKeys { it in near }) }
    }

    /** It holds for six seconds, unless it's told again. */
    private fun show(live: MeshLive, who: Bytes) {
        val id = YapperId.id(who)
        liveJobs.remove(id)?.cancel()
        state { it.copy(live = if (live == MeshLive.NOTHING) it.live - id else it.live + (id to live)) }
        if (live != MeshLive.NOTHING) liveJobs[id] = scope.launch { delay(LIVE_MS); state { it.copy(live = it.live - id) } }
    }
    private val liveJobs = HashMap<String, Job>()

    // ---------- over a link ----------

    private fun send(frame: MeshFrame, link: Link) {
        if (link.exchange.isOver) return
        try {
            for (message in link.cipher.seal(frame.bytes, now())) {
                waiting.add(link, message.size).forEach { end(it as Link) }
                if (link.exchange.isOver) return
                if (link.outbox.trySend(message).isFailure) return end(link)
            }
        } catch (e: MeshFailure) { end(link) }
    }

    private fun receive(message: ByteArray, link: Link) {
        val session = mayLink()
        if (session == null || session.links[link.exchange.device] !== link) return end(link)
        try {
            val plain = link.cipher.open(message, session.isOver) ?: return
            val frame = try { MeshFrame.read(plain) } finally { plain.fill(0) }
            if (frame is MeshFrame.Token) link.token = frame.token
            val answer = session.room.handle(frame, link.exchange)
            // The lock may have come on while this was being opened. Nothing of it is said or shown then.
            if (session.isOver()) return shutAfterLock()
            answer.frames.forEach { send(it, link) }
            answer.live?.let { show(it, link.exchange.identity) }
            tell(answer.arrived, session)
            if (frame == MeshFrame.Bye) return end(link)
            if (frame is MeshFrame.Want) pump(link, session)
            if (!answer.hasChanged) return
            // Somebody was taken off a list: also this phone, or a device that's linked now.
            if (frame is MeshFrame.Roster) {
                session.links.values.filter { session.room.isRemoved(it.exchange.device) }.forEach(::end)
                if (session.room.isRemoved) settlePresence()
            }
            pumpSoon()
            changed()
        } catch (e: MeshFailure) {
            when (e.why) {
                MeshFailure.Why.LOCKED -> shutAfterLock()
                // From a newer alo. The rest is still good.
                MeshFailure.Why.NEWER -> Unit
                else -> end(link)
            }
        } catch (e: RuntimeException) {
            // Also when there was no room to keep it: nothing was acknowledged, so it's sent again.
            end(link)
        }
    }

    private fun tell(arrived: List<Bytes>, session: Session) {
        if (arrived.isEmpty() || session.isOver()) return
        val store = session.room.store; val muted = store.privates(MeshPrivate.MUTE).filter { it.third.firstOrNull() == 1.toByte() }.map { it.first }.toSet()
        val told = arrived.mapNotNull { id -> store.message(id)?.takeIf { it.isUnread }?.let { m -> store.chat(m.conversation)?.let { MeshArrival(m, it.card, m.conversation in muted) } } }
        if (told.isNotEmpty() && !session.isOver()) onArrival(told)
        watchExpiry()
    }

    private fun pump(link: Link, session: Session) { try { session.room.pump(link.exchange).forEach { send(it, link) } } catch (e: Exception) { end(link) } }

    /** Once for all that has happened by then. */
    private fun pumpSoon() {
        if (isPumping || session == null) return
        isPumping = true
        scope.launch { isPumping = false; mayLink()?.let { s -> s.links.values.toList().forEach { pump(it, s) } } }
    }

    // ---------- now and then ----------

    private fun tick() {
        val session = session ?: return
        if (session.isOver()) return shutAfterLock()
        if (kotlin.math.abs(now() - lastTidy) >= 3_600_000) { lastTidy = now(); runCatching { session.room.tidy() } }
        settlePresence()
    }

    /** What runs out is taken out at that moment, on the sender's devices as on the others. */
    private fun watchExpiry() {
        expiry?.cancel()
        val session = session ?: return
        val next = runCatching { session.room.effects.expire() }.getOrNull() ?: return
        expiry = scope.launch { delay((next - now()).coerceIn(50, 3_600_000)); changed(); watchExpiry() }
    }

    private fun reloadPeople() {
        val session = session ?: return
        if (session.isOver()) return shutAfterLock()
        val who = runCatching(people).getOrNull()
        // Nobody any more, or somebody else.
        if (who == null || who.keys.card.identityKey != session.room.me) return shut()
        if (who.contacts.associateBy { it.identityKey } == session.room.contacts) return
        session.room.setContacts(who.contacts); session.findCandidates()
        session.links.values.filter { !it.exchange.isOwn && it.exchange.identity !in session.room.contacts }.forEach(::end)
        // The tags are for those who are contacts now.
        tokenMade = 0
    }

    // ---------- for the screen ----------

    private suspend fun <T> perform(body: (Session) -> T): T = withContext(queue) {
        val session = session() ?: refuse(if (isLocked()) MeshFailure.Why.LOCKED else when (status.value.trouble) { MeshStatus.Trouble.NOT_YOURS -> MeshFailure.Why.NOT_YOURS; MeshStatus.Trouble.UNREADABLE -> MeshFailure.Why.UNREADABLE; else -> MeshFailure.Why.NO_IDENTITY })
        body(session).also { if (session.isOver()) { shutAfterLock(); refuse(MeshFailure.Why.LOCKED) } }
    }

    /** Something that's kept before this returns, and on its way when somebody is near. */
    private suspend fun <T> keep(body: (Session) -> T): T = perform { s -> body(s).also { pumpSoon(); changed() } }

    suspend fun chats(): List<MeshChat> = perform { it.room.store.chats() }
    /** The last [limit] with this contact, the oldest first. */
    suspend fun messages(with: Bytes, limit: Int = 60): List<MeshMessage> = perform { it.room.store.messages(Mesh.conversation(it.room.me, with), limit) }
    suspend fun devices(of: Bytes): List<MeshDevice> = perform { it.room.store.deviceList(of) }
    /** The id of the message. */
    suspend fun send(text: String, to: Bytes, replyTo: Bytes? = null): Bytes = keep { it.room.send(text, to, replyTo) }
    suspend fun edit(id: Bytes, text: String) = keep { it.room.effects.edit(id, text) }
    /** For everybody. */
    suspend fun delete(id: Bytes) = keep { it.room.effects.delete(id) }
    /** For oneself. */
    suspend fun hide(id: Bytes) = keep { it.room.effects.hide(id) }
    suspend fun react(id: Bytes, emoji: String?) = keep { it.room.effects.react(id, emoji) }
    suspend fun markRead(with: Bytes) = perform { if (it.room.effects.markRead(Mesh.conversation(it.room.me, with))) { pumpSoon(); changed() } }
    suspend fun setPinned(with: Bytes, on: Boolean) = keep { it.room.effects.setPinned(Mesh.conversation(it.room.me, with), on) }
    suspend fun setMuted(with: Bytes, on: Boolean) = keep { it.room.effects.setMuted(Mesh.conversation(it.room.me, with), on) }
    suspend fun clear(with: Bytes) = keep { it.room.effects.clear(Mesh.conversation(it.room.me, with)) }
    suspend fun allowScreenshots(with: Bytes, allowed: Boolean) = keep { it.room.effects.allowScreenshots(allowed, Mesh.conversation(it.room.me, with)) }
    suspend fun tellOfScreenshot(with: Bytes) = keep { it.room.effects.tellOfScreenshot(Mesh.conversation(it.room.me, with)) }

    /** Tells their devices that are near what's done here. Never kept and never carried. */
    fun tell(live: MeshLive, to: Bytes) {
        scope.launch {
            val session = mayLink() ?: return@launch
            for (link in session.links.values.filter { it.exchange.identity == to }) {
                if (link.told.first == live && (live == MeshLive.NOTHING || now() - link.told.second < LIVE_PACE)) continue
                link.told = live to now()
                send(MeshFrame.Live(live), link)
            }
        }
    }

    companion object {
        private const val APP = "alo android"
        /** Another token this often, and with it another name and other tags. */
        private const val TOKEN_MS = 600_000L
        private const val TICK = 15_000L
        private const val HANDSHAKE = 10_000L
        private const val PATIENCE = 8_000L
        /** The longest message in which a device says who it is. */
        private const val MAX_HELLO = 8_192
        private const val MAX_STRANGERS = 32
        /** How often it's told that somebody is typing, and how long that holds. */
        private const val LIVE_PACE = 3_000L
        private const val LIVE_MS = 6_000L
    }
}
