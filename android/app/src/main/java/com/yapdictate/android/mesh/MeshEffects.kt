package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes

/**
 * What ops do to messages. Every device works it out from the ops it has, so it comes out the same whatever
 * way and in whatever order they came. After `YapMeshEffects.swift`:
 *
 *   edit, transcript    the last one of the author, by its place in the chat
 *   reaction            the last one of each person
 *   delete, revoke      win over everything, whenever they come. The words are wiped, the place stays
 *   read, clear         two put together are the larger number of each device
 *   private             the last one, by its place in the log that only one's own devices share
 *
 * Nothing of a message is left once it was deleted, taken back or expired: not in the store, and not in what
 * still waits to be sent.
 */
internal class MeshEffects(private val room: MeshMailroom, private val store: MeshStore, private val now: () -> Long) {
    private val db = store.db
    private val me get() = room.me

    // ---------- what an op says ----------

    /** Which message it's about. */
    fun target(op: MeshOp): Bytes? = if (op.kind in MeshOp.ABOUT && !op.isStripped) Bytes(op.body.copyOf(MeshOp.ID)) else null

    /** Throws when the body isn't what the kind of op says. One without a body says nothing. */
    fun checkBody(op: MeshOp, author: Bytes) {
        if (op.isStripped) return
        when (op.kind) {
            MeshOp.TEXT -> MeshText.read(op.body)
            // Nobody sends something as if it were somebody else's. One of a later alo is shown as such.
            MeshOp.MEDIA -> try { if (MeshMediaBody.read(op.body).owner != author) refuse(MeshFailure.Why.NOT_AUTHENTIC) } catch (e: MeshFailure) { if (e.why != MeshFailure.Why.NEWER) throw e }
            in MeshOp.ABOUT -> MeshAbout.read(op.body, op.kind)
            MeshOp.READ -> MeshReach.read(op.body)
            MeshOp.PRIVATE -> MeshPrivate.read(op.body)
            MeshOp.EVENT -> if (op.body.size !in 1..64) refuse(MeshFailure.Why.MALFORMED)
        }
    }

    // ---------- a message ----------

    /** Puts what a message says into its row, unless there's a reason not to. */
    fun show(op: MeshOp, by: Bytes, isStruck: Boolean = false) {
        val id = op.id
        var body: Bytes? = null; var reply: Bytes? = null; var was: Int? = null; var expires: Long? = null
        if (!op.isStripped) when (op.kind) {
            MeshOp.TEXT -> { body = db.seal(op.body, "messages", id.raw); reply = MeshText.read(op.body).replyTo }
            MeshOp.EVENT -> body = db.seal(op.body, "messages", id.raw)
            MeshOp.MEDIA -> try { MeshMediaBody.read(op.body).let { body = db.seal(op.body, "messages", id.raw); reply = it.replyTo; was = it.media.kind.code; expires = it.expires } } catch (_: MeshFailure) { }
        }
        val removed = if (!op.isStripped) null else if (op.content == MeshOp.EXPIRED) MeshRemoval.EXPIRED else MeshRemoval.MISSING
        val isRead = by == me || reached(READ, op.conversation, op.stream) >= op.number
        // A line about the chat isn't something to be read, but for the one somebody has to know of.
        val isNew = !isRead && !isStruck && removed == null && (op.kind != MeshOp.EVENT || MeshEvent.of(op.body) == MeshEvent.SCREENSHOT_TAKEN)
        db.run("UPDATE messages SET body_sealed = ?2, reply_to = ?3, unread = ?4, removed = ?5, was = ?6, expires = ?7 WHERE id = ?1", id, body, reply, isNew, removed?.code ?: 0, was, expires)
        if (store.value(op.conversation, MeshPrivate.HIDE, id) != null || reached(CLEARED, op.conversation, op.stream) >= op.number) wipe(id, MeshRemoval.HIDDEN)
        else if (isNew) room.arrivals += id
        if (op.kind == MeshOp.EVENT && !isStruck) workOutScreenshots(op.conversation)
        catchUp(op, by)
        if (expires?.let { it <= now() } == true) { room.arrivals -= id; wipe(id, MeshRemoval.EXPIRED) }
    }

    /** What was said about a message before the message itself was here. */
    private fun catchUp(op: MeshOp, by: Bytes) {
        if (!db.has("SELECT 1 FROM ops WHERE target = ?1", op.id)) return
        for (kind in db.all(
            """SELECT DISTINCT kind FROM ops WHERE target = ?1 AND kind IN (${MeshOp.DELETE}, ${MeshOp.REVOKE}) AND conversation = ?2 AND struck = 0 AND stripped = 0
                AND author_device IN (SELECT device FROM devices WHERE identity = ?3)""", op.id, op.conversation, by,
        ) { it.int(0).toInt() }) if (kind == MeshOp.DELETE || op.kind == MeshOp.MEDIA) {
            room.arrivals -= op.id
            wipe(op.id, if (kind == MeshOp.DELETE) MeshRemoval.DELETED else MeshRemoval.TAKEN_BACK)
        }
        workOut(op.id)
    }

    private class Shown(val conversation: Bytes, val author: Bytes, val kind: Int, val removed: MeshRemoval?, val isMine: Boolean, val isWaiting: Boolean)

    private fun shown(id: Bytes): Shown? = db.first("SELECT conversation, author, kind, removed, mine, state FROM messages WHERE id = ?1", id) {
        Shown(it.blob(0), it.blob(1), it.int(2).toInt(), MeshRemoval.of(it.int(3).toInt()), it.flag(4), it.int(5) == 0L)
    }

    // ---------- what the quiet ones do ----------

    fun takeEffect(op: MeshOp, by: Bytes, time: Long) {
        if (op.isStripped) return
        when (op.kind) {
            MeshOp.DELETE, MeshOp.REVOKE -> {
                val target = MeshAbout.read(op.body, op.kind).target; val message = shown(target) ?: return
                if (message.conversation == op.conversation && message.author == by && (op.kind == MeshOp.DELETE || message.kind == MeshOp.MEDIA)) wipe(target, if (op.kind == MeshOp.DELETE) MeshRemoval.DELETED else MeshRemoval.TAKEN_BACK)
            }
            MeshOp.EDIT, MeshOp.TRANSCRIPT, MeshOp.REACTION -> {
                val target = MeshAbout.read(op.body, op.kind).target; val message = shown(target) ?: return
                if (message.conversation != op.conversation) return
                // Late: the message is gone, and what was said of it goes as well.
                if (message.removed != null && message.removed != MeshRemoval.MISSING) strip(op.id, if (message.removed == MeshRemoval.HIDDEN) MeshOp.WITHHELD else MeshOp.GONE) else workOut(target)
            }
            MeshOp.READ -> for ((stream, number) in MeshReach.read(op.body).streams) {
                reach(READ, op.conversation, by, stream, number)
                val base = stream.epoch shl 32
                if (by == me) db.run("UPDATE messages SET unread = 0 WHERE unread = 1 AND conversation = ?1 AND author_device = ?2 AND seq > ?3 AND seq <= ?4", op.conversation, stream.device, base, base + number)
                else db.run("UPDATE messages SET state = 3, state_at = ?5 WHERE mine = 1 AND state <> 3 AND conversation = ?1 AND author_device = ?2 AND seq > ?3 AND seq <= ?4", op.conversation, stream.device, base, base + number, MeshClock.millis(op.hlc))
            }
            MeshOp.PRIVATE -> takePrivate(MeshPrivate.read(op.body), op.id, time)
        }
    }

    /** The last op of a kind that's about a message, of one person, and its `t`. */
    private fun last(kind: Int, target: Bytes, by: Bytes): Pair<MeshAbout, Long>? = db.first(
        """SELECT id, t FROM ops WHERE target = ?1 AND kind = ?2 AND struck = 0 AND stripped = 0 AND conversation = (SELECT conversation FROM messages WHERE id = ?1)
            AND author_device IN (SELECT device FROM devices WHERE identity = ?3) ORDER BY t DESC, depth DESC, author_device DESC, seq DESC, id DESC LIMIT 1""", target, kind, by,
    ) { it.blob(0) to it.int(1) }?.let { (id, t) -> store.op(id)?.let { MeshAbout.read(it.first.body, kind) to t } }

    /** Its words, its transcript and its reactions, from all the ops about it. */
    fun workOut(target: Bytes) {
        val message = shown(target)?.takeIf { it.removed == null } ?: return
        if (message.kind == MeshOp.TEXT) store.op(target)?.first?.takeIf { !it.isStripped }?.let { op ->
            val first = MeshText.read(op.body); val edit = last(MeshOp.EDIT, target, message.author)
            db.run("UPDATE messages SET body_sealed = ?2, edited_t = ?3 WHERE id = ?1", target, db.seal(MeshText(edit?.first?.rest?.text() ?: first.text, first.replyTo).body, "messages", target.raw), edit?.second)
        }
        if (message.kind == MeshOp.MEDIA) last(MeshOp.TRANSCRIPT, target, message.author)?.let { db.run("UPDATE messages SET transcript_sealed = ?2 WHERE id = ?1", target, db.seal(it.first.rest, "transcripts", target.raw)) }
        db.run("DELETE FROM reactions WHERE message = ?1", target)
        for (who in db.all("SELECT DISTINCT identity FROM ops JOIN devices ON device = author_device WHERE target = ?1 AND kind = ${MeshOp.REACTION}", target) { it.blob(0) }) {
            val (about, time) = last(MeshOp.REACTION, target, who)?.takeIf { it.first.rest.isNotEmpty() } ?: continue
            db.run("INSERT INTO reactions VALUES (?1, ?2, ?3, ?4)", target, who, db.seal(about.rest, "reactions", target.raw + who.raw), time)
        }
    }

    // ---------- taking it out ----------

    /** Takes the words, the transcript and the reactions out of a message. */
    fun wipe(id: Bytes, why: MeshRemoval) {
        val message = shown(id) ?: return
        if (message.kind == MeshOp.EVENT) {
            // What the chat goes by isn't forgotten when its line is deleted.
            db.run("UPDATE messages SET hidden = 1, unread = 0 WHERE id = ?1", id)
            return store.refresh(message.conversation)
        }
        if (message.removed == null || message.removed.weight < why.weight) db.run("UPDATE messages SET removed = ?2 WHERE id = ?1", id, why.code)
        if (why == MeshRemoval.HIDDEN) db.run("UPDATE messages SET hidden = 1 WHERE id = ?1", id)
        db.run("UPDATE messages SET body_sealed = NULL, reply_to = NULL, edited_t = NULL, unread = 0, expires = NULL, transcript_sealed = NULL WHERE id = ?1", id)
        db.run("DELETE FROM reactions WHERE message = ?1", id)
        // One's own that nobody has yet is still for them, though not for oneself any more. See `tidy`.
        if (why != MeshRemoval.HIDDEN || !message.isMine || !message.isWaiting)
            for (op in db.all("SELECT id FROM ops WHERE (id = ?1 OR target = ?1) AND kind NOT IN (${MeshOp.DELETE}, ${MeshOp.REVOKE}) AND stripped <> 1", id) { it.blob(0) })
                strip(op, when (why) { MeshRemoval.EXPIRED -> MeshOp.EXPIRED; MeshRemoval.HIDDEN -> MeshOp.WITHHELD; else -> MeshOp.GONE })
        store.refresh(message.conversation)
    }

    /**
     * The op stays where it is, and what it said is gone, also from what still waits to be sent. Not when it
     * only goes for oneself: what's sealed for others can't be read here, and is theirs.
     */
    private fun strip(id: Bytes, content: Int) {
        val op = store.op(id)?.first ?: return
        if (op.isStripped && (op.content != MeshOp.WITHHELD || content == MeshOp.WITHHELD)) return
        db.run("UPDATE ops SET signed_sealed = ?2, stripped = ?3 WHERE id = ?1", id, db.seal(op.stripped(content).data.raw, "ops", id.raw), MeshMailroom.stripped(content))
        if (content == MeshOp.WITHHELD) return
        val waiting = db.all("SELECT DISTINCT for_device FROM envelopes WHERE op = ?1 AND origin = ${MeshMailroom.MINE} AND bytes IS NOT NULL", id) { it.blob(0) }
        db.run("UPDATE envelopes SET bytes = NULL WHERE op = ?1 AND origin = ${MeshMailroom.MINE}", id)
        for (device in waiting) store.device(device)?.let { room.reseal(id, it) }
    }

    /** What was deleted for oneself before anybody had it, and has arrived since. */
    fun stripWhatHasArrived() {
        for (id in db.all(
            """SELECT ops.id FROM ops JOIN messages ON messages.id = ops.id OR messages.id = ops.target
                WHERE messages.removed = ${MeshRemoval.HIDDEN.code} AND messages.state <> 0 AND ops.stripped = 0 AND ops.kind NOT IN (${MeshOp.DELETE}, ${MeshOp.REVOKE})""",
        ) { it.blob(0) }) strip(id, MeshOp.WITHHELD)
    }

    /** Takes out what's over by now, and says when the next one is. */
    fun expire(): Long? {
        val due = db.all("SELECT id FROM messages WHERE expires IS NOT NULL AND expires <= ?1", now()) { it.blob(0) }
        if (due.isNotEmpty()) room.change { due.forEach { wipe(it, MeshRemoval.EXPIRED) } }
        return db.first("SELECT MIN(expires) FROM messages WHERE expires IS NOT NULL") { listOf(it.intOrNull(0)) }?.first()
    }

    // ---------- getting it back ----------

    /** Ops of which only the place came: whoever passed them on had deleted the message for themselves. */
    fun missing(chats: List<Bytes>): List<Bytes> {
        val ids = ArrayList<Bytes>()
        for (chat in chats) if (ids.size < MeshFrame.MAX_IDS) ids += db.all(
            """SELECT id FROM ops WHERE conversation = ?1 AND stripped = 2 AND NOT EXISTS (
                SELECT 1 FROM messages WHERE id IN (ops.id, ops.target) AND removed NOT IN (0, ${MeshRemoval.MISSING.code})) ORDER BY t DESC LIMIT ?2""", chat, MeshFrame.MAX_IDS - ids.size,
        ) { it.blob(0) }
        return ids
    }

    /** An op that's here already comes once more. If only its place is known, and nobody has deleted what it's about, it's taken in after all. */
    fun restore(op: MeshOp): Boolean {
        val (known, certificate) = store.op(op.id) ?: return false
        if (op.content == MeshOp.WITHHELD || known.content != MeshOp.WITHHELD) return false
        val author = store.device(op.author)?.identity ?: return false
        if (!op.isSignedBy(certificate)) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        checkBody(op, author)
        val about = if (op.isQuiet) target(op) else op.id
        val removed = about?.let(::shown)?.removed
        if (removed != null && removed != MeshRemoval.MISSING) {
            // The message is gone. What it was about is enough to know, so that it isn't asked for once more.
            db.run("UPDATE ops SET target = ?2 WHERE id = ?1 AND id <> ?2", op.id, about)
            return false
        }
        db.run("UPDATE ops SET signed_sealed = ?2, stripped = ?3, target = ?4 WHERE id = ?1", op.id, db.seal(op.data.raw, "ops", op.id.raw), MeshMailroom.stripped(op.content), target(op))
        if (op.isQuiet) takeEffect(op, author, store.standing(op.id)?.time ?: return false) else { show(op, author); room.forgetOld(op) }
        return true
    }

    // ---------- how far ----------

    private fun reached(kind: Int, conversation: Bytes, stream: MeshStream): Long =
        db.int("SELECT number FROM reaches WHERE kind = ?1 AND conversation = ?2 AND identity = ?3 AND device = ?4 AND epoch = ?5", kind, conversation, me, stream.device, stream.epoch)

    private fun reach(kind: Int, conversation: Bytes, who: Bytes, stream: MeshStream, number: Long) {
        if (db.run("UPDATE reaches SET number = MAX(number, ?6) WHERE kind = ?1 AND conversation = ?2 AND identity = ?3 AND device = ?4 AND epoch = ?5", kind, conversation, who, stream.device, stream.epoch, number) == 0)
            db.run("INSERT INTO reaches VALUES (?1, ?2, ?3, ?4, ?5, ?6)", kind, conversation, who, stream.device, stream.epoch, number)
    }

    // ---------- only for oneself ----------

    private fun takePrivate(said: MeshPrivate, op: Bytes, time: Long) {
        fun isNewer(known: MeshStore.Value) = compareValuesBy(time to op, known.time to known.op, { it.first }, { it.second }) > 0
        when (said.key) {
            // The item is a log of a group. Between two people the chat is the log.
            MeshPrivate.CLEAR -> { val log = if (said.item == MeshPrivate.NOTHING) said.chat else said.item; for ((stream, number) in MeshReach.read(said.value).streams) {
                reach(CLEARED, log, me, stream, number)
                val base = stream.epoch shl 32
                for (id in db.all("SELECT id FROM messages WHERE conversation = ?1 AND author_device = ?2 AND seq > ?3 AND seq <= ?4 AND hidden = 0", log, stream.device, base, base + number) { it.blob(0) }) wipe(id, MeshRemoval.HIDDEN)
            } }
            MeshPrivate.HIDE -> {
                store.save(byteArrayOf(1), said.chat, said.key, said.item, time, op)
                if (shown(said.item)?.conversation == said.chat) wipe(said.item, MeshRemoval.HIDDEN)
            }
            MeshPrivate.PIN, MeshPrivate.MUTE, MeshPrivate.DRAFT -> {
                store.value(said.chat, said.key)?.let { known ->
                    // A draft of before is of no use to anybody, and holds words.
                    if (said.key == MeshPrivate.DRAFT) strip(if (isNewer(known)) known.op else op, MeshOp.GONE)
                    if (!isNewer(known)) return
                }
                store.save(said.value, said.chat, said.key, MeshPrivate.NOTHING, time, op)
            }
            // Joining a group, and how far it's read: groups aren't on Android yet.
        }
    }

    // ---------- screenshots ----------

    /** Both have to allow them: each protects what they wrote. */
    private fun workOutScreenshots(conversation: Bytes) {
        val chat = store.chat(conversation) ?: return
        val said = db.all(
            """SELECT id, (SELECT identity FROM devices WHERE device = author_device) FROM ops WHERE conversation = ?1 AND kind = ${MeshOp.EVENT} AND struck = 0 AND stripped = 0
                ORDER BY t DESC, depth DESC, author_device DESC, seq DESC, id DESC""", conversation,
        ) { it.blob(0) to it.blob(1) }
        fun allows(who: Bytes): Boolean = said.filter { it.second == who }.firstNotNullOfOrNull { (id, _) -> store.op(id)?.let { MeshEvent.of(it.first.body) }?.takeIf { it != MeshEvent.SCREENSHOT_TAKEN } } == MeshEvent.SCREENSHOTS_ALLOWED
        db.run("UPDATE conversations SET shots = ?2 WHERE id = ?1", conversation, (if (allows(me)) 1 else 0) or (if (allows(chat.peer)) 2 else 0))
    }

    private fun happen(event: MeshEvent, conversation: Bytes) = room.change {
        val chat = store.chat(conversation) ?: refuse(MeshFailure.Why.GONE)
        room.write(MeshOp.EVENT, conversation, byteArrayOf(event.code.toByte()), chat.card)
        store.refresh(conversation)
    }

    private fun shots(conversation: Bytes) = db.int("SELECT shots FROM conversations WHERE id = ?1", conversation)
    fun allowScreenshots(allowed: Boolean, conversation: Bytes) { if ((shots(conversation) and 1 == 1L) != allowed) happen(if (allowed) MeshEvent.SCREENSHOTS_ALLOWED else MeshEvent.SCREENSHOTS_OFF, conversation) }
    /** The other one is told, unless screenshots are allowed. */
    fun tellOfScreenshot(conversation: Bytes) { if (store.chat(conversation) != null && shots(conversation) != 3L) happen(MeshEvent.SCREENSHOT_TAKEN, conversation) }

    // ---------- doing it ----------

    /** Something about a message that's there. */
    private fun tell(kind: Int, id: Bytes, rest: ByteArray, onlyMine: Boolean) = room.change {
        val message = shown(id)?.takeIf { it.removed == null && (!onlyMine || it.isMine) } ?: refuse(MeshFailure.Why.GONE)
        val chat = store.chat(message.conversation) ?: refuse(MeshFailure.Why.GONE)
        room.write(kind, message.conversation, MeshAbout(id, rest).body, chat.card)
        store.refresh(message.conversation)
    }

    fun edit(id: Bytes, text: String) {
        room.check(text)
        if (shown(id)?.kind != MeshOp.TEXT) refuse(MeshFailure.Why.GONE)
        tell(MeshOp.EDIT, id, text.toByteArray(), onlyMine = true)
    }

    /** For everybody. */
    fun delete(id: Bytes) = tell(if (shown(id)?.kind == MeshOp.MEDIA) MeshOp.REVOKE else MeshOp.DELETE, id, ByteArray(0), onlyMine = true)

    /** Null takes it back. */
    fun react(id: Bytes, emoji: String?) {
        val rest = emoji.orEmpty().toByteArray()
        if (!MeshAbout.isOneOrNone(emoji.orEmpty())) refuse(MeshFailure.Why.MALFORMED)
        MeshAbout.read(id.raw + rest, MeshOp.REACTION)
        tell(MeshOp.REACTION, id, rest, onlyMine = false)
    }

    /** All there is now. Whoever wrote it is told, once for all that's new. False if there was nothing. */
    fun markRead(conversation: Bytes): Boolean {
        if (!db.has("SELECT 1 FROM messages WHERE conversation = ?1 AND unread = 1 AND hidden = 0", conversation)) return false
        room.change {
            val chat = store.chat(conversation) ?: refuse(MeshFailure.Why.GONE)
            val theirs = store.devices(chat.peer).map { it.id }.toSet()
            room.write(MeshOp.READ, conversation, MeshReach(store.known(conversation).streams.filterKeys { it.device in theirs }).data, chat.card)
            store.refresh(conversation)
        }
        return true
    }

    // ---------- told to one's own devices ----------

    private fun tellMyself(chat: Bytes, key: Int, value: ByteArray, item: Bytes = MeshPrivate.NOTHING) = room.change {
        room.write(MeshOp.PRIVATE, room.privateLog, MeshPrivate(chat, key, item, value).body, null)
        store.refresh(chat)
    }

    fun setPinned(conversation: Bytes, on: Boolean) = tellMyself(conversation, MeshPrivate.PIN, byteArrayOf(if (on) 1 else 0))
    fun setMuted(conversation: Bytes, on: Boolean) = tellMyself(conversation, MeshPrivate.MUTE, byteArrayOf(if (on) 1 else 0))
    /** Deleted for oneself, on all of one's devices. */
    fun hide(id: Bytes) = tellMyself((shown(id) ?: refuse(MeshFailure.Why.GONE)).conversation, MeshPrivate.HIDE, byteArrayOf(1), id)
    /** Everything that's in it now, for oneself. It comes back with the next message. */
    fun clear(conversation: Bytes) = tellMyself(conversation, MeshPrivate.CLEAR, MeshReach(store.known(conversation).streams).data)

    private companion object {
        const val READ = 1
        const val CLEARED = 2
    }
}
