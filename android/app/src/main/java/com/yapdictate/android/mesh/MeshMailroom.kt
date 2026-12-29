package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperMeshKeys

/** What was said over a link lately, never more than so much of it. At worst something is said once more. */
internal class MeshExchange(peer: MeshPeer, me: Bytes) {
    /** Somebody's identity key, or one's own. */
    val identity = peer.identityKey
    val device = peer.device
    val isOwn = identity == me
    val offered = HashSet<Bytes>()
    /** Rosters this side has told, by whose they are. */
    val told = HashMap<Bytes, Bytes>()
    val toldDelivered = HashSet<Bytes>()
    var hasOffered = false
    var hasToldKnown = false
    /** Ops that came over this link since it was last said what is known here. */
    var arrived = 0
    var isOver = false
}

/**
 * Where everything comes together: sealing, opening, putting in order, and carrying. Holds the store and the
 * keys, is used on one thread, and knows nothing of radios. After `YapMeshMailroom.swift`.
 *
 * What's exchanged when two devices meet, the same from both sides:
 *
 *   offer      the ids of what this one holds for the other, or for devices the other is a way to
 *   want       those of them that it doesn't have
 *   envelope   each of those, then `done`
 *   known      how far it has each chat the two share. Whatever is missing is sealed and offered, by
 *              whoever has it: this is how a device that's new, or was away too long, catches up
 *
 * [isLocked] is Privacy Lock, asked right before anything that came is opened, once it is, and last before
 * anything that was said or came is kept. Then nothing of it is.
 */
internal class MeshMailroom(
    val store: MeshStore, val keys: YapperMeshKeys, contacts: List<YapperCard>, private val isLocked: () -> Boolean = { false }, private val now: () -> Long,
) {
    class Limits(
        val waiting: Int = 10_000, val carriedCount: Int = 2_000, val carriedBytes: Long = 32L shl 20, val carriedTotal: Long = 256L shl 20,
        val page: Int = 200, val refusals: Int = 3, val parked: Int = 5_000,
        /** Toward one person. */
        val slips: Int = 2_000,
        /** Of envelopes that were never here, for the devices of one person. */
        val tombstones: Int = 4_000,
    )

    var limits = Limits()
    val db = store.db
    val me: Bytes = keys.card.identityKey
    val privateLog = Mesh.privateLog(me)
    var roster: MeshRoster; private set
    var contacts: Map<Bytes, YapperCard> = emptyMap(); private set
    /** Messages of others that came with what's being taken in. */
    internal val arrivals = ArrayList<Bytes>()
    internal val effects = MeshEffects(this, store, now)
    private val agree: (ByteArray) -> ByteArray = { keys.agree(it) ?: refuse(MeshFailure.Why.MALFORMED) }

    init {
        val entry = MeshRoster.Entry(keys.certificate, false, MeshClock.hlc(now()))
        val kept = store.roster(me)
        roster = if (kept == null) MeshRoster.make(listOf(entry), MeshRoster.nextRevision(0, now()), keys) else kept.merging(listOf(entry), keys, now()) ?: kept
        setContacts(contacts)
        change { keep(roster) }
        // Before anything of it is read: also what ran out while Privacy Lock was on.
        effects.expire()
    }

    /** All of it, or none: also when the lock has come on meanwhile. */
    fun <T> change(body: () -> T): T = db.transaction { body().also { stopIfLocked() } }
    private fun stopIfLocked() { if (isLocked()) refuse(MeshFailure.Why.LOCKED) }

    fun setContacts(cards: List<YapperCard>) { contacts = cards.filter { it.identityKey != me }.groupBy { it.identityKey }.mapValues { (_, same) -> same.maxBy { it.revision } } }

    /** Another device of one's own has taken this one off the list. */
    val isRemoved: Boolean get() = roster.entry(keys.deviceId)?.isRemoved != false
    fun isRemoved(device: Bytes): Boolean = store.device(device)?.entry?.isRemoved == true

    // ---------- devices ----------

    private fun keep(roster: MeshRoster) { store.save(roster); for (entry in roster.entries) learn(entry, roster.identityKey) }

    /** Puts together what's known of a device and what's said of it now. */
    private fun learn(entry: MeshRoster.Entry, of: Bytes) {
        val known = store.device(entry.device)
        // A device id is random. Somebody else's isn't taken over.
        if (known != null && known.identity != of) return
        val merged = known?.entry?.merged(entry) ?: entry
        if (merged == known?.entry) return
        store.save(merged, of)
        if (!merged.isRemoved) return
        // What it wrote after it was removed counts for nothing, also when it came before the news did.
        for ((id, conversation, target) in db.all("SELECT id, conversation, target FROM ops WHERE author_device = ?1 AND hlc > ?2 AND struck = 0", entry.device, merged.since) { Triple(it.blob(0), it.blob(1), it.blobOrNull(2)) }) {
            db.run("UPDATE ops SET struck = 1 WHERE id = ?1", id)
            db.run("UPDATE messages SET hidden = 1 WHERE id = ?1", id)
            // What it deleted stays deleted: the words are gone.
            if (target != null) effects.workOut(target)
            store.refresh(conversation)
        }
        // And nothing more goes to it.
        db.run("UPDATE envelopes SET bytes = NULL WHERE for_device = ?1", entry.device)
        db.run("DELETE FROM sessions WHERE device = ?1", entry.device)
    }

    /** A signed list of somebody's devices, from themselves or from another device of one's own. */
    private fun take(theirs: MeshRoster) {
        if (theirs.identityKey == me) {
            val merged = roster.merging(theirs.entries, keys, now()) ?: return
            keep(merged); roster = merged
        } else if (theirs.identityKey in contacts) {
            val kept = store.roster(theirs.identityKey)
            for (entry in theirs.entries) learn(entry, theirs.identityKey)
            if (theirs.revision > (kept?.revision ?: 0)) store.save(theirs)
        }
    }

    /** Takes a device of one's own off the list. */
    fun removeDevice(device: Bytes) {
        val entry = roster.entry(device)?.takeIf { !it.isRemoved } ?: return
        val next = MeshRoster.make(roster.entries.map { if (it === entry) it.copy(isRemoved = true, since = MeshClock.hlc(now())) else it }, MeshRoster.nextRevision(roster.revision, now()), keys)
        change { keep(next) }
        roster = next
    }

    /** Those that can be sealed to now. */
    private fun reachable(identity: Bytes): List<MeshStore.Device> =
        store.devices(identity).filter { it.id != keys.deviceId && !it.entry.isRemoved && it.entry.certificate.isGood(identity, now() / 1_000) }

    // ---------- writing ----------

    fun send(text: String, to: Bytes, replyTo: Bytes? = null): Bytes {
        check(text)
        val card = contacts[to] ?: refuse(MeshFailure.Why.NOT_A_CONTACT)
        val conversation = Mesh.conversation(me, to)
        return change {
            if (db.int("SELECT COUNT(*) FROM messages WHERE conversation = ?1 AND mine = 1 AND state = 0", conversation) >= limits.waiting) refuse(MeshFailure.Why.TOO_MANY_WAITING)
            store.save(conversation, card)
            write(MeshOp.TEXT, conversation, MeshText(text, replyTo).body, card).also { store.refresh(conversation) }
        }
    }

    fun check(text: String) {
        if (text.isBlank()) refuse(MeshFailure.Why.EMPTY)
        if (text.length > MeshText.LIMIT || text.toByteArray().size + MeshOp.ID > MeshOp.MAX_BODY) refuse(MeshFailure.Why.TOO_LARGE)
    }

    /**
     * An op of this device, kept and sealed for everybody it's for. In a transaction: the op, where it stands,
     * and what each ratchet has become. [peer] is null for what only one's own devices are told.
     */
    fun write(kind: Int, conversation: Bytes, body: ByteArray, peer: YapperCard?): Bytes {
        // One's own last op is always among them, or before one of them.
        val heads = store.heads(conversation); val own = heads.firstOrNull { it.second == keys.deviceId }
        val prev = (listOfNotNull(own) + heads.filter { it != own }).take(MeshOp.MAX_PREV).map { it.first }
        val standing = prev.mapNotNull(store::standing)
        val latest = db.int("SELECT MAX(t) FROM ops WHERE conversation = ?1", conversation).takeIf { it > 0 }
        val number = store.count(MeshStream(keys.deviceId, store.epoch), conversation)
        val op = MeshOp.make(kind, conversation, (store.epoch shl 32) + number + 1, MeshClock.next(latest, now()), MeshClock.depth(standing.map { it.depth }), prev, body, keys)
        insert(op, me, keys.certificate, standing)
        for (device in (peer?.let { reachable(it.identityKey) } ?: emptyList()) + reachable(me)) seal(op, keys.certificate, peer, device)
        return op.id
    }

    /** Puts an op into an envelope for one device. In a transaction. */
    private fun seal(op: MeshOp, author: YapperDeviceCert, peer: YapperCard?, to: MeshStore.Device) {
        val ends = MeshEnds(me, keys.deviceId, to.identity, to.id)
        val ratchet = store.sendingRatchet(to.id) ?: MeshRatchet.begin(ends, to.entry.certificate.boxPublic, agree)
        val (envelope, next) = MeshEnvelope.seal(MeshContent(op, author, peer.takeIf { to.identity == me }).data, ratchet, ends, keys.certificate, now())
        store.save(next, to.id, now())
        keep(envelope, to.id, me, MINE, op.id)
    }

    /** No longer than a month by this phone's own clock, whatever the envelope says. */
    private fun keep(envelope: MeshEnvelope, device: Bytes, source: Bytes, origin: Int, op: Bytes? = null) {
        db.run(
            "INSERT INTO envelopes (id, for_device, session, source, bytes, origin, expires, op, added) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
            envelope.id, device, envelope.header.session, source, envelope.data, origin, minOf(envelope.expires, now() + MeshEnvelope.LIFETIME), op, now(),
        )
    }

    // ---------- the log ----------

    /** `t` is worked out here, from the op and from what it came after, and from nothing else. */
    private fun insert(op: MeshOp, by: Bytes, certificate: YapperDeviceCert, standing: List<MeshStore.Standing>) {
        val id = op.id; val time = MeshClock.time(op.hlc, standing.map { it.time })
        val isStruck = store.device(op.author)?.entry?.let { it.isRemoved && op.hlc > it.since } == true
        db.run(
            "INSERT INTO ops VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 1, ?11, ?12, ?13)",
            id, op.conversation, op.author, op.seq, op.hlc, op.depth, time, op.kind, db.seal(op.data.raw, "ops", id.raw), certificate.data, isStruck, stripped(op.content), effects.target(op),
        )
        for (prev in op.prev) db.run("UPDATE ops SET head = 0 WHERE id = ?1", prev)
        if (!op.isQuiet) {
            db.run(
                "INSERT INTO messages (id, conversation, author, author_device, seq, t, depth, mine, kind, hidden) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                id, op.conversation, by, op.author, op.seq, time, op.depth, by == me, op.kind, isStruck,
            )
            effects.show(op, by, isStruck)
        } else if (!isStruck) effects.takeEffect(op, by, time)
    }

    /** Whether the op stands, or waits for what came before it. Throws when it isn't what it says. [sealer]: whose device sealed it, which need not be the one that wrote it. */
    private fun apply(content: MeshContent, sealer: Bytes): Boolean {
        val op = content.op
        if (store.hasOp(op.id)) return effects.restore(op)
        val peer = if (sealer == me) content.peer?.also { if (it.identityKey == me) refuse(MeshFailure.Why.MALFORMED) } else contacts[sealer] ?: refuse(MeshFailure.Why.NOT_A_CONTACT)
        // Without anybody else it's what only one's own devices tell each other.
        if (op.conversation != (peer?.let { Mesh.conversation(me, it.identityKey) } ?: privateLog) || (op.kind == MeshOp.PRIVATE) != (peer == null) || op.kind == MeshOp.MANIFEST) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        val author = listOfNotNull(peer?.identityKey, me).firstOrNull(content.author::isAuthentic)
        if (author == null || !op.isSignedBy(content.author)) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        // Of a device that's new here. Whether it was removed is for the roster to say.
        if (store.device(op.author) == null) learn(MeshRoster.Entry(content.author, false, op.hlc), author)
        effects.checkBody(op, author)

        val standing = ArrayList<MeshStore.Standing>()
        for (prev in op.prev) standing += store.standing(prev) ?: run {
            db.run("INSERT OR REPLACE INTO parked VALUES (?1, ?2, ?3, ?4)", op.id, prev, db.seal(sealer.raw + content.data, "parked", op.id.raw), now())
            db.run("DELETE FROM parked WHERE rowid IN (SELECT rowid FROM parked ORDER BY added DESC, rowid DESC LIMIT -1 OFFSET ?1)", limits.parked)
            return false
        }
        // A device writes after its own last op, so all of those are here by now. A number that was used before isn't used again.
        if (op.depth != MeshClock.depth(standing.map { it.depth }) || store.count(op.stream, op.conversation) != op.number - 1) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        if (peer != null && store.chat(op.conversation) == null) store.save(op.conversation, contacts[peer.identityKey] ?: peer)
        insert(op, author, content.author, standing)
        if (sealer == me) forgetOld(op)
        return true
    }

    /** This phone is catching up with another device of the same person, where it may have been seen long ago. */
    fun forgetOld(op: MeshOp) { if (MeshClock.millis(op.hlc) < now() - 600_000) arrivals.remove(op.id) }

    /** Applies an op and whatever was waiting for it. How many there were. */
    private fun settle(content: MeshContent, sealer: Bytes): Int {
        if (!apply(content, sealer)) return 0
        var count = 1; val ready = arrayListOf(content.op.id)
        while (ready.isNotEmpty()) {
            for ((waiting, sealed) in db.all("SELECT op_id, content_sealed FROM parked WHERE missing = ?1", ready.removeAt(ready.size - 1)) { it.blob(0) to it.blob(1) }) {
                stopIfLocked()
                val parked = db.open(sealed, "parked", waiting.raw)
                db.run("DELETE FROM parked WHERE op_id = ?1", waiting)
                // One that isn't what it says is dropped, and what waits for it waits on.
                val stands = try { db.attempt { apply(MeshContent.read(parked.copyOfRange(32, parked.size)), Bytes(parked.copyOf(32))) } } catch (e: MeshFailure) { false }
                if (stands) { count++; ready += waiting }
            }
        }
        store.refresh(content.op.conversation)
        return count
    }

    // ---------- a link ----------

    /** The other side has shown who it is. */
    fun begin(peer: MeshPeer): MeshExchange = change {
        take(peer.hello.roster)
        db.run("UPDATE devices SET last_link = ?2 WHERE device = ?1", peer.device, now())
        MeshExchange(peer, me)
    }

    /** Whatever there is to say now that hasn't been said over this link. */
    fun pump(exchange: MeshExchange): List<MeshFrame> {
        if (exchange.isOver) return emptyList()
        val frames = ArrayList<MeshFrame>()
        for ((identity, signed) in if (exchange.isOwn) store.rosters() else listOf(me to roster.data)) {
            if (exchange.told[identity] == signed || identity != me && identity !in contacts) continue
            exchange.told[identity] = signed
            frames += MeshFrame.Roster(signed)
        }
        if (exchange.isOwn) {
            val ids = db.all("SELECT id FROM messages WHERE mine = 1 AND state IN (1, 3) ORDER BY state_at DESC LIMIT ${MeshFrame.MAX_IDS}") { it.blob(0) }.filter { it !in exchange.toldDelivered }
            if (ids.isNotEmpty()) { exchange.toldDelivered += ids; frames += MeshFrame.Delivered(ids) }
        }
        val ids = held(exchange)
        if (ids.isNotEmpty() || !exchange.hasOffered) { exchange.hasOffered = true; exchange.offered += ids; frames += MeshFrame.Offer(ids) }
        return frames
    }

    /** Slips first, then envelopes, the oldest first, and no more at once than are quickly sent. */
    private fun held(exchange: MeshExchange): List<Bytes> {
        val ids = db.all("SELECT id FROM slips WHERE toward = ?1 OR ?2 ORDER BY added, id", exchange.identity, exchange.isOwn) { it.blob(0) }.filter { it !in exchange.offered }.take(MeshFrame.MAX_IDS / 2).toMutableList()
        // To one's own device everything: it may meet somebody first. To a contact what's for their devices.
        var bytes = 0L
        for ((id, size) in db.all(
            """SELECT id, LENGTH(bytes) FROM envelopes WHERE bytes IS NOT NULL AND expires > ?3
                AND (?2 OR for_device IN (SELECT device FROM devices WHERE identity = ?1 AND state = 1)) ORDER BY added, rowid""", exchange.identity, exchange.isOwn, now(),
        ) { it.blob(0) to it.int(1) }) {
            if (id in exchange.offered) continue
            if (ids.size >= MeshFrame.MAX_IDS || bytes >= OFFER_BYTES) break
            ids += id; bytes += size
        }
        return ids
    }

    /** [hasChanged]: the screen, and other links, may want to know. [arrived]: messages of others that are new here. */
    class Answer(var frames: List<MeshFrame> = emptyList(), var hasChanged: Boolean = false, var arrived: List<Bytes> = emptyList(), var live: MeshLive? = null)

    /** Takes in one frame, all of it or nothing. */
    fun handle(frame: MeshFrame, exchange: MeshExchange): Answer {
        arrivals.clear()
        return change {
            val answer = Answer()
            when (frame) {
                is MeshFrame.Roster -> MeshRoster.read(frame.data.raw).let { if (it.identityKey == exchange.identity || exchange.isOwn) { take(it); answer.hasChanged = true } }
                is MeshFrame.Offer -> answer.frames = listOf(MeshFrame.Want(frame.ids.filterNot(::has)))
                is MeshFrame.Want -> {
                    answer.frames = frame.ids.filter { it in exchange.offered }.mapNotNull { hand(it, exchange) } + MeshFrame.Done
                    answer.hasChanged = frame.ids.isNotEmpty()
                }
                is MeshFrame.Envelope -> answer.hasChanged = take(frame.data.raw, if (exchange.isOwn && frame.from != MeshFrame.NOBODY) frame.from else exchange.identity, exchange)
                is MeshFrame.Slip -> answer.hasChanged = take(frame.slip, exchange)
                MeshFrame.Done -> if (!exchange.hasToldKnown || exchange.arrived > 0 && (exchange.arrived >= limits.page / 2 || db.has("SELECT 1 FROM parked"))) {
                    exchange.hasToldKnown = true; exchange.arrived = 0
                    val missing = effects.missing(shared(exchange))
                    answer.frames = listOf(MeshFrame.Known(shared(exchange).take(MeshFrame.MAX_CHATS).map(store::known))) + if (missing.isEmpty()) emptyList() else listOf(MeshFrame.Lacking(missing))
                }
                is MeshFrame.Known -> answer.hasChanged = fill(frame.chats, exchange)
                is MeshFrame.Delivered -> if (exchange.isOwn) {
                    for (id in frame.ids) answer.hasChanged = setDelivered(now(), "id = ?2", id) || answer.hasChanged
                    exchange.toldDelivered += frame.ids
                }
                MeshFrame.Bye -> exchange.isOver = true
                is MeshFrame.Lacking -> answer.hasChanged = giveBack(frame.ids, exchange)
                is MeshFrame.Live -> if (!exchange.isOwn) answer.live = frame.live
                // Files stay on the iPhone and the Mac for now. Whoever asks is told, and asks somebody else.
                is MeshFrame.BlobWant -> answer.frames = listOf(MeshFrame.Blob(frame.id, frame.from, ByteArray(0)))
                is MeshFrame.PieceWant -> answer.frames = frame.pieces.take(1).map { MeshFrame.Blob(frame.id, it, ByteArray(0)) }
                is MeshFrame.Blob, is MeshFrame.Token, is MeshFrame.Unknown -> Unit
            }
            answer.also { it.arrived = arrivals.toList() }
        }
    }

    private fun has(id: Bytes) = db.has("SELECT 1 FROM envelopes WHERE id = ?1", id) || db.has("SELECT 1 FROM slips WHERE id = ?1", id)

    private fun hand(id: Bytes, exchange: MeshExchange): MeshFrame? {
        db.first("SELECT kind, toward, signed FROM slips WHERE id = ?1", id) { MeshSlip(it.int(0) == 2L, it.blob(1), it.blob(2)) }?.let { return MeshFrame.Slip(it) }
        val (data, source, device) = db.first("SELECT bytes, source, for_device FROM envelopes WHERE id = ?1 AND bytes IS NOT NULL", id) { Triple(it.blob(0), it.blob(1), it.blob(2)) } ?: return null
        if (exchange.isOwn && device != exchange.device) db.run("UPDATE envelopes SET handed = 1 WHERE id = ?1", id)
        return MeshFrame.Envelope(if (exchange.isOwn) source else MeshFrame.NOBODY, data)
    }

    // ---------- what the other side lacks ----------

    /** Also when there's none here yet: that's what a new device has to say. */
    private fun shared(exchange: MeshExchange): List<Bytes> =
        if (exchange.isOwn) store.chatIds() + privateLog else if (exchange.identity in contacts) listOf(Mesh.conversation(me, exchange.identity)) else emptyList()

    private fun fill(known: List<MeshKnown>, exchange: MeshExchange): Boolean {
        val device = reachable(exchange.identity).firstOrNull { it.id == exchange.device } ?: return false
        val theirs = known.associateBy { it.conversation }
        var hasChanged = false
        for (conversation in shared(exchange)) {
            val chat = store.chat(conversation)
            if (chat == null && conversation != privateLog) continue
            // There was no more room in what the other side said: of this one nothing is known.
            if (conversation !in theirs && known.size >= MeshFrame.MAX_CHATS) continue
            val missing = ArrayList<List<Any>>()
            for ((stream, count) in store.known(conversation).streams) {
                val has = theirs[conversation]?.streams?.get(stream) ?: 0; val base = stream.epoch shl 32
                if (!exchange.isOwn && has > 0 && store.device(stream.device)?.identity == me)
                    hasChanged = setDelivered(now(), "conversation = ?2 AND author_device = ?3 AND seq > ?4 AND seq <= ?5", conversation, stream.device, base, base + has) || hasChanged
                if (has >= count) continue
                missing.addAll(db.all(
                    """SELECT t, depth, author_device, seq, id FROM ops WHERE conversation = ?1 AND author_device = ?2 AND seq > ?3 AND seq <= ?4 AND NOT EXISTS (
                        SELECT 1 FROM envelopes WHERE op = ops.id AND for_device = ?5 AND bytes IS NOT NULL) ORDER BY seq LIMIT ${limits.page}""", conversation, stream.device, base + has, base + count, device.id,
                ) { listOf<Any>(it.int(0), it.int(1), it.blob(2), it.int(3), it.blob(4)) })
            }
            for (one in missing.sortedWith(compareBy({ it[0] as Long }, { it[1] as Long }, { it[2] as Bytes }, { it[3] as Long })).take(limits.page)) {
                val (op, author) = store.op(one[4] as Bytes) ?: continue
                seal(op, author, chat?.card, device)
                hasChanged = true
            }
        }
        return hasChanged
    }

    /** The other side asks for what ops said. Sealed once more, or that it's gone for everybody. */
    private fun giveBack(ids: List<Bytes>, exchange: MeshExchange): Boolean {
        val device = reachable(exchange.identity).firstOrNull { it.id == exchange.device } ?: return false
        val chats = shared(exchange).toSet()
        val here = ids.take(limits.page).filter { id -> store.op(id)?.first?.let { it.content != MeshOp.WITHHELD && it.conversation in chats } == true }
        for (id in here) { db.run("UPDATE envelopes SET bytes = NULL WHERE op = ?1 AND for_device = ?2 AND origin = $MINE", id, device.id); reseal(id, device) }
        return here.isNotEmpty()
    }

    // ---------- an envelope ----------

    private fun take(data: ByteArray, source: Bytes, exchange: MeshExchange): Boolean {
        val envelope = MeshEnvelope.read(data); val id = envelope.id
        if (has(id)) return false
        // What's for this phone is opened, whatever the clocks of the two say.
        if (envelope.isRoutedTo(keys.deviceId)) return open(envelope, source, exchange)
        if (envelope.expires <= now()) return false
        // Only what's for one's own devices, or what one of them sent. Nobody else's post is taken.
        store.devices(me).firstOrNull { !it.entry.isRemoved && envelope.isRoutedTo(it.id) }?.let { carry(envelope, it.id, source, INBOUND); return true }
        if (!exchange.isOwn) return false
        db.all("SELECT device FROM devices WHERE identity <> ?1 AND state = 1", me) { it.blob(0) }.firstOrNull(envelope::isRoutedTo)?.let { carry(envelope, it, source, OUTBOUND); return true }
        return false
    }

    private fun carry(envelope: MeshEnvelope, device: Bytes, source: Bytes, origin: Int) {
        keep(envelope, device, source, origin)
        // The oldest goes first, and never one that was sealed here. Its id stays, or it would come back.
        trim("for_device = ?1", device, limits.carriedCount, limits.carriedBytes)
        trim("?1 IS NULL", null, Int.MAX_VALUE, limits.carriedTotal)
    }

    private fun trim(which: String, value: Bytes?, count: Int, bytes: Long) {
        val carried = "origin <> $MINE AND bytes IS NOT NULL AND $which"
        var (held, size) = db.first("SELECT COUNT(*), SUM(LENGTH(bytes)) FROM envelopes WHERE $carried", value) { it.int(0) to it.int(1) } ?: return
        if (held <= count && size <= bytes) return
        for ((row, length) in db.all("SELECT rowid, LENGTH(bytes) FROM envelopes WHERE $carried ORDER BY added, rowid", value) { it.int(0) to it.int(1) }) {
            if (held <= count && size <= bytes) break
            db.run("UPDATE envelopes SET bytes = NULL WHERE rowid = ?1", row)
            held--; size -= length
        }
    }

    /** Kept without its bytes: it has been dealt with, and isn't taken again, for longer than whoever sent it goes on offering it. */
    private fun spend(envelope: MeshEnvelope, source: Bytes) {
        keep(envelope, keys.deviceId, source, INBOUND)
        db.run("UPDATE envelopes SET bytes = NULL, expires = ?2 WHERE id = ?1", envelope.id, now() + 2 * MeshEnvelope.LIFETIME)
    }

    /** As good as one that was never here: anybody can make as many of those as they like. */
    private fun refuseIt(envelope: MeshEnvelope) { spend(envelope, MeshFrame.NOBODY); trimTombstones(me) }

    /** The oldest go. An envelope that comes after all is carried until it's too old, and nothing worse. */
    private fun trimTombstones(of: Bytes) {
        db.run(
            """DELETE FROM envelopes WHERE rowid IN (SELECT rowid FROM envelopes WHERE source = ?1 AND bytes IS NULL
                AND for_device IN (SELECT device FROM devices WHERE identity = ?2) ORDER BY added DESC, rowid DESC LIMIT -1 OFFSET ?3)""", MeshFrame.NOBODY, of, limits.tombstones,
        )
    }

    private fun open(envelope: MeshEnvelope, source: Bytes, exchange: MeshExchange): Boolean {
        if (source != me && source !in contacts) return false
        val content = try { db.attempt { unseal(envelope, source) } } catch (e: MeshFailure) {
            if (e.why !in setOf(MeshFailure.Why.NOT_AUTHENTIC, MeshFailure.Why.MALFORMED, MeshFailure.Why.TOO_LARGE, MeshFailure.Why.CLOSED)) throw e
            // Whoever sealed it begins again. Nothing of it was kept but that it was here.
            refuseIt(envelope)
            keep(MeshSlip(true, source, MeshReceipt.reset(envelope.header.session, envelope.id, now(), keys).data))
            return true
        }
        try { exchange.arrived += maxOf(1, db.attempt { settle(content, source) }) } catch (e: MeshFailure) {
            if (e.why != MeshFailure.Why.NOT_AUTHENTIC && e.why != MeshFailure.Why.MALFORMED) throw e
            // It was sealed by them, and isn't what it says. Nobody is told that it arrived.
            refuseIt(envelope)
            return false
        }
        spend(envelope, source)
        keep(MeshSlip(false, source, MeshReceipt.make(listOf(envelope.id), now(), keys).data))
        return true
    }

    /** What's in it. What became of the ratchet is kept in the same transaction as the op. */
    private fun unseal(envelope: MeshEnvelope, source: Bytes): MeshContent {
        val session = envelope.header.session
        val (ratchet, device) = store.ratchet(session) ?: run {
            val opening = envelope.opening ?: refuse(MeshFailure.Why.NOT_AUTHENTIC)
            val certificate = opening.certificate
            // It has to hold now, and not only when this was sealed: it's renewed two months before it ends, and nothing is on its way for longer than one.
            if (!certificate.isGood(source, now() / 1_000) || certificate.deviceId == keys.deviceId) refuse(MeshFailure.Why.NOT_AUTHENTIC)
            learn(MeshRoster.Entry(certificate, false, MeshClock.hlc(now())), source)
            MeshRatchet.answer(MeshEnds(source, certificate.deviceId, me, keys.deviceId), opening.key, certificate.boxPublic, keys.certificate.boxPublic, agree)
                .also { if (it.id != session) refuse(MeshFailure.Why.NOT_AUTHENTIC) } to certificate.deviceId
        }
        if (store.device(device)?.let { it.identity == source && !it.entry.isRemoved } != true) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        val associated = envelope.associated(MeshEnds(source, device, me, keys.deviceId))
        stopIfLocked()
        val opened = ratchet.open(envelope.header, envelope.body, associated, agree) { key, number -> store.skippedKey(session, key, number) }
        try {
            stopIfLocked()
            store.save(opened.next, device, now())
            store.settle(opened, session, now())
            return MeshContent.read(MeshPadding.unpad(opened.plain))
        } finally { opened.plain.fill(0) }
    }

    // ---------- slips ----------

    private fun keep(slip: MeshSlip) {
        db.run("INSERT OR IGNORE INTO slips VALUES (?1, ?2, ?3, ?4, ?5)", slip.id, if (slip.isReset) 2 else 1, slip.toward, slip.data, now())
        // The oldest go. What a receipt would have said comes out as well when two say how far they have a chat.
        db.run("DELETE FROM slips WHERE rowid IN (SELECT rowid FROM slips WHERE toward = ?1 ORDER BY added DESC, rowid DESC LIMIT -1 OFFSET ?2)", slip.toward, limits.slips)
    }

    private fun take(slip: MeshSlip, exchange: MeshExchange): Boolean {
        // For this person, or on its way from one of their own devices.
        if (slip.toward != me && !exchange.isOwn || has(slip.id)) return false
        val said = if (slip.isReset) MeshReceipt.readReset(slip.data.raw) else MeshReceipt.read(slip.data.raw)
        val signer = store.device(said.device)?.takeIf { said.isSignedBy(it.entry.certificate) } ?: return false
        if (slip.isReset) begin(said.session!!, said.envelopes.single(), signer) else {
            var isNew = false
            for (id in said.envelopes) {
                // The news may be here before the envelope. It isn't to be carried any more then.
                if (db.run("INSERT OR IGNORE INTO envelopes (id, for_device, source, origin, expires, added) VALUES (?1, ?2, ?3, $INBOUND, ?4, ?5)", id, said.device, MeshFrame.NOBODY, now() + 2 * MeshEnvelope.LIFETIME, now()) > 0) isNew = true
                // Only of what was for that very device: nobody can have somebody else's dropped.
                val op = db.first("SELECT op FROM envelopes WHERE id = ?1 AND for_device = ?2", id, said.device) { listOf(it.blobOrNull(0)) } ?: continue
                db.run("UPDATE envelopes SET bytes = NULL WHERE id = ?1", id)
                if (signer.identity != me) op[0]?.let { setDelivered(said.at, "id = ?2", it) }
            }
            if (isNew) trimTombstones(signer.identity)
        }
        keep(slip)
        return true
    }

    /** The other device couldn't open something: another session, and everything that's still on its way in the old one is sealed again. */
    private fun begin(session: Bytes, envelope: Bytes, device: MeshStore.Device) {
        val isMine = db.has("SELECT 1 FROM envelopes WHERE id = ?1 AND for_device = ?2 AND session = ?3 AND origin = $MINE", envelope, device.id, session)
        // One that's carried is of no use to anybody any more.
        db.run("UPDATE envelopes SET bytes = NULL WHERE id = ?1 AND for_device = ?2 AND origin <> $MINE", envelope, device.id)
        if (!isMine) return
        db.run("UPDATE sessions SET archived = ?2 WHERE id = ?1 AND archived IS NULL", session, now())
        val ops = db.all("SELECT op FROM envelopes WHERE for_device = ?1 AND session = ?2 AND origin = $MINE AND op IS NOT NULL AND (bytes IS NOT NULL OR id = ?3) ORDER BY added, rowid", device.id, session, envelope) { it.blob(0) }.distinct()
        db.run("UPDATE envelopes SET bytes = NULL WHERE for_device = ?1 AND session = ?2", device.id, session)
        for (id in ops) {
            // Another envelope of the same session was refused before this one, and all were sealed again then.
            if (db.has("SELECT 1 FROM envelopes WHERE op = ?1 AND for_device = ?2 AND bytes IS NOT NULL", id, device.id)) continue
            val count = db.int("SELECT count FROM refusals WHERE op = ?1 AND device = ?2", id, device.id) + 1
            db.run("INSERT OR REPLACE INTO refusals VALUES (?1, ?2, ?3)", id, device.id, count)
            if (count > limits.refusals) db.run("UPDATE messages SET state = 2 WHERE id = ?1 AND mine = 1 AND state = 0", id) else reseal(id, device)
        }
    }

    fun reseal(id: Bytes, to: MeshStore.Device) {
        if (to.entry.isRemoved) return
        val (op, author) = store.op(id) ?: return
        val chat = store.chat(op.conversation)
        if (chat != null || op.conversation == privateLog) seal(op, author, chat?.card, to)
    }

    /** [which] counts its values from ?2. */
    private fun setDelivered(at: Long, which: String, vararg values: Any?): Boolean =
        db.run("UPDATE messages SET state = 1, state_at = ?1 WHERE mine = 1 AND state NOT IN (1, 3) AND $which", at, *values) > 0

    // ---------- every now and then ----------

    /** Lets go of what's of no use any more, and seals again what has waited for a month. */
    fun tidy() = change {
        val now = now(); val month = now - MeshEnvelope.LIFETIME
        effects.stripWhatHasArrived()
        val late = db.all("SELECT op, for_device FROM envelopes WHERE origin = $MINE AND bytes IS NOT NULL AND op IS NOT NULL AND expires <= ?1", now) { it.blob(0) to it.blob(1) }
        db.run("DELETE FROM envelopes WHERE expires <= ?1", now)
        for ((op, device) in late) store.device(device)?.let { reseal(op, it) }
        db.run("DELETE FROM slips WHERE added <= ?1", month)
        db.run("DELETE FROM skipped_keys WHERE at <= ?1", now - MeshRatchet.SKIPPED_MS)
        db.run("DELETE FROM sessions WHERE archived <= ?1", month)
    }

    companion object {
        /** Came for another device of one's own. */
        private const val INBOUND = 0
        /** Sealed here. Never dropped before it has arrived. */
        const val MINE = 1
        /** Sealed by another device of one's own. */
        private const val OUTBOUND = 2
        private const val OFFER_BYTES = 1L shl 20

        /** As it stands in the store: 0 for one with its body, 2 for one that somebody else may still have. */
        fun stripped(content: Int): Int = when (content) { MeshOp.HERE -> 0; MeshOp.WITHHELD -> 2; else -> 1 }
    }
}
