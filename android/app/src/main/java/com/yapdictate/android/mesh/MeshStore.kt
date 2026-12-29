package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperId

/** What's in the file of the chats, and the questions that are asked of it. [owner] is the identity key of whose chats these are. */
internal class MeshStore(val db: MeshDb, private val owner: Bytes, now: Long) {
    init {
        when (db.int("PRAGMA user_version")) {
            0L -> db.transaction {
                SCHEMA.split(";").map { it.trim() }.filter { it.isNotEmpty() }.forEach(db::execute)
                setMeta("owner", owner.raw)
                // Numbers begin here: seconds since 2020. A phone that lost its chats and kept its keys begins later, and doesn't use a number twice.
                setMeta("epoch", MeshWriter().u32((now / 1_000 - 1_577_836_800).coerceIn(1, (1L shl 30) - 1)).data)
                db.execute("PRAGMA user_version = $VERSION")
            }
            VERSION -> if (Bytes(meta("owner") ?: refuse(MeshFailure.Why.UNREADABLE)) != owner) refuse(MeshFailure.Why.NOT_YOURS)
            else -> refuse(MeshFailure.Why.NEWER)
        }
    }

    // ---------- small things ----------

    private fun meta(key: String): ByteArray? = db.first("SELECT sealed FROM meta WHERE key = ?1", key) { it.blob(0) }?.let { db.open(it, "meta", key.toByteArray()) }
    private fun setMeta(key: String, value: ByteArray) { db.run("INSERT OR REPLACE INTO meta VALUES (?1, ?2)", key, db.seal(value, "meta", key.toByteArray())) }
    val epoch: Long by lazy { MeshReader(meta("epoch") ?: refuse(MeshFailure.Why.UNREADABLE)).u32() }

    // ---------- devices ----------

    class Device(val identity: Bytes, val entry: MeshRoster.Entry) { val id: Bytes get() = entry.device }

    fun roster(identity: Bytes): MeshRoster? = db.first("SELECT signed FROM rosters WHERE identity = ?1", identity) { it.blob(0) }?.let { MeshRoster.read(it.raw) }
    /** As they were signed, by whose they are, without checking them again. */
    fun rosters(): List<Pair<Bytes, Bytes>> = db.all("SELECT identity, signed FROM rosters ORDER BY identity") { it.blob(0) to it.blob(1) }
    fun save(roster: MeshRoster) { db.run("INSERT OR REPLACE INTO rosters VALUES (?1, ?2, ?3)", roster.identityKey, roster.revision, roster.data) }

    private fun device(row: MeshRow) = Device(row.blob(0), MeshRoster.Entry(YapperDeviceCert.read(row.blob(1).raw), row.int(2) != 1L, row.int(3)))
    fun device(id: Bytes): Device? = db.first("SELECT identity, certificate, state, since FROM devices WHERE device = ?1", id, row = ::device)
    fun devices(identity: Bytes): List<Device> = db.all("SELECT identity, certificate, state, since FROM devices WHERE identity = ?1 ORDER BY device", identity, row = ::device)
    fun save(entry: MeshRoster.Entry, identity: Bytes) {
        val state = if (entry.isRemoved) 2 else 1
        if (db.run("UPDATE devices SET certificate = ?2, state = ?3, since = ?4 WHERE device = ?1 AND identity = ?5", entry.device, entry.certificate.data, state, entry.since, identity) == 0)
            db.run("INSERT OR IGNORE INTO devices (device, identity, certificate, state, since) VALUES (?1, ?2, ?3, ?4, ?5)", entry.device, identity, entry.certificate.data, state, entry.since)
    }
    /** Those in use, and when each last had a link to this one. */
    fun deviceList(identity: Bytes): List<MeshDevice> = db.all("SELECT device, certificate, last_link FROM devices WHERE identity = ?1 AND state = 1 ORDER BY last_link DESC, device", identity) {
        MeshDevice(it.blob(0), YapperDeviceCert.read(it.blob(1).raw).kind, it.intOrNull(2))
    }

    // ---------- sessions ----------

    fun ratchet(id: Bytes): Pair<MeshRatchet, Bytes>? = db.first("SELECT state_sealed, device FROM sessions WHERE id = ?1", id) { it.blob(0) to it.blob(1) }
        ?.let { (sealed, device) -> MeshRatchet.read(db.open(sealed, "sessions", id.raw)) to device }
    /** The one to send with. Two devices that began at once both end up with the same. */
    fun sendingRatchet(device: Bytes): MeshRatchet? =
        db.all("SELECT id FROM sessions WHERE device = ?1 AND archived IS NULL ORDER BY id", device) { it.blob(0) }.firstNotNullOfOrNull { id -> ratchet(id)?.first?.takeIf { it.canSend } }
    fun save(ratchet: MeshRatchet, device: Bytes, now: Long) {
        val sealed = db.seal(ratchet.data, "sessions", ratchet.id.raw)
        if (db.run("UPDATE sessions SET state_sealed = ?2 WHERE id = ?1", ratchet.id, sealed) == 0)
            db.run("INSERT INTO sessions (id, device, state_sealed, created) VALUES (?1, ?2, ?3, ?4)", ratchet.id, device, sealed, now)
    }

    /** Which key it is, down to its number: no two can change places. */
    private fun place(session: Bytes, ratchet: Bytes, number: Long) = MeshWriter().raw(session).raw(ratchet).u32(number).data
    fun skippedKey(session: Bytes, ratchet: Bytes, number: Long): Bytes? =
        db.first("SELECT key_sealed FROM skipped_keys WHERE session = ?1 AND ratchet = ?2 AND n = ?3", session, ratchet, number) { it.blob(0) }?.let { Bytes(db.open(it, "skipped_keys", place(session, ratchet, number))) }
    fun settle(opened: MeshRatchet.Opened, session: Bytes, now: Long) {
        opened.used?.let { db.run("DELETE FROM skipped_keys WHERE session = ?1 AND ratchet = ?2 AND n = ?3", session, it.ratchet, it.number) }
        if (opened.skipped.isEmpty()) return
        for (k in opened.skipped) db.run("INSERT OR REPLACE INTO skipped_keys VALUES (?1, ?2, ?3, ?4, ?5)", session, k.ratchet, k.number, db.seal(k.key.raw, "skipped_keys", place(session, k.ratchet, k.number)), now)
        db.run("DELETE FROM skipped_keys WHERE rowid IN (SELECT rowid FROM skipped_keys WHERE session = ?1 ORDER BY at DESC, rowid DESC LIMIT -1 OFFSET ${MeshRatchet.MAX_SKIPPED})", session)
    }

    // ---------- ops ----------

    class Standing(val time: Long, val depth: Long)

    fun hasOp(id: Bytes): Boolean = db.has("SELECT 1 FROM ops WHERE id = ?1", id)
    fun standing(id: Bytes): Standing? = db.first("SELECT t, depth FROM ops WHERE id = ?1", id) { Standing(it.int(0), it.int(1)) }
    fun op(id: Bytes): Pair<MeshOp, YapperDeviceCert>? = db.first("SELECT signed_sealed, certificate FROM ops WHERE id = ?1", id) { it.blob(0) to it.blob(1) }
        ?.let { (sealed, certificate) -> MeshOp.read(db.open(sealed, "ops", id.raw)) to YapperDeviceCert.read(certificate.raw) }
    /** How many there are of one beginning of a device's numbers. */
    fun count(stream: MeshStream, conversation: Bytes): Long = (stream.epoch shl 32).let {
        db.int("SELECT COUNT(*) FROM ops WHERE conversation = ?1 AND author_device = ?2 AND seq > ?3 AND seq <= ?4", conversation, stream.device, it, it + 0xFFFF_FFFFL)
    }
    /** Those that nothing has been written after yet, the latest first. */
    fun heads(conversation: Bytes): List<Pair<Bytes, Bytes>> =
        db.all("SELECT id, author_device FROM ops WHERE conversation = ?1 AND head = 1 ORDER BY t DESC, depth DESC, id", conversation) { it.blob(0) to it.blob(1) }
    /** An op stands on what came before it, one of the same device among them, so what's here of a device has no gaps. */
    fun known(conversation: Bytes): MeshKnown = MeshKnown(conversation, db.all("SELECT author_device, seq >> 32, COUNT(*) FROM ops WHERE conversation = ?1 GROUP BY 1, 2", conversation) {
        MeshStream(it.blob(0), it.int(1)) to it.int(2)
    }.toMap())

    // ---------- chats ----------

    class Chat(val id: Bytes, val peer: Bytes, val card: YapperCard)

    fun chat(id: Bytes): Chat? = db.first("SELECT peer, card_sealed FROM conversations WHERE id = ?1", id) { it.blob(0) to it.blob(1) }
        ?.let { (peer, sealed) -> Chat(id, peer, YapperCard.read(db.open(sealed, "conversations", id.raw))) }
    fun chatIds(): List<Bytes> = db.all("SELECT id FROM conversations ORDER BY id") { it.blob(0) }
    fun save(id: Bytes, card: YapperCard) {
        val sealed = db.seal(card.data.raw, "conversations", id.raw)
        if (db.run("UPDATE conversations SET card_sealed = ?2 WHERE id = ?1", id, sealed) == 0) db.run("INSERT INTO conversations (id, peer, card_sealed) VALUES (?1, ?2, ?3)", id, card.identityKey, sealed)
    }
    /** The last line of the list and how much is unread, worked out from the messages. */
    fun refresh(conversation: Bytes) {
        val last = db.first("SELECT id, t FROM messages WHERE conversation = ?1 AND hidden = 0 ORDER BY t DESC, depth DESC, author_device DESC, seq DESC, id DESC LIMIT 1", conversation) { it.blob(0) to it.int(1) }
        db.run("UPDATE conversations SET last = ?2, sort_t = ?3, unread = (SELECT COUNT(*) FROM messages WHERE conversation = ?1 AND unread = 1 AND hidden = 0) WHERE id = ?1", conversation, last?.first, last?.second ?: 0)
    }

    /** Those with something in them, the pinned ones first. */
    fun chats(): List<MeshChat> {
        val said = privates(MeshPrivate.PIN, MeshPrivate.MUTE, MeshPrivate.DRAFT)
        fun value(chat: Bytes, key: Int) = said.firstOrNull { it.first == chat && it.second == key }?.third
        return db.all("SELECT id, last, sort_t, unread, shots FROM conversations WHERE last IS NOT NULL ORDER BY sort_t DESC, id") { r -> listOf(r.blob(0), r.blob(1), r.int(2), r.int(3), r.int(4)) }.mapNotNull { (id, last, t, unread, shots) ->
            val chat = chat(id as Bytes) ?: return@mapNotNull null
            MeshChat(
                id, YapperId.id(chat.peer), chat.card, message(last as Bytes), (unread as Long).toInt(), MeshClock.millis(t as Long),
                value(id, MeshPrivate.PIN)?.firstOrNull() == 1.toByte(), value(id, MeshPrivate.MUTE)?.firstOrNull() == 1.toByte(), String(value(id, MeshPrivate.DRAFT) ?: ByteArray(0)),
                shots == 3L, (shots as Long) and 1 == 1L,
            )
        }.sortedByDescending { it.isPinned }
    }

    // ---------- what's only for oneself ----------

    class Value(val value: ByteArray, val time: Long, val op: Bytes)

    private fun place(chat: Bytes, key: Int, item: Bytes) = chat.raw + key + item.raw
    fun privates(vararg keys: Int): List<Triple<Bytes, Int, ByteArray>> =
        db.all("SELECT chat, key, item, value_sealed FROM privates WHERE key IN (${keys.joinToString()})") { listOf(it.blob(0), it.int(1).toInt(), it.blob(2), it.blob(3)) }
            .map { (chat, key, item, sealed) -> Triple(chat as Bytes, key as Int, db.open(sealed as Bytes, "privates", place(chat, key, item as Bytes))) }
    fun value(chat: Bytes, key: Int, item: Bytes = MeshPrivate.NOTHING): Value? =
        db.first("SELECT value_sealed, t, op FROM privates WHERE chat = ?1 AND key = ?2 AND item = ?3", chat, key, item) { Triple(it.blob(0), it.int(1), it.blob(2)) }
            ?.let { (sealed, t, op) -> Value(db.open(sealed, "privates", place(chat, key, item)), t, op) }
    fun save(value: ByteArray, chat: Bytes, key: Int, item: Bytes, time: Long, op: Bytes) {
        db.run("INSERT OR REPLACE INTO privates VALUES (?1, ?2, ?3, ?4, ?5, ?6)", chat, key, item, db.seal(value, "privates", place(chat, key, item)), time, op)
    }

    // ---------- messages ----------

    private class Raw(row: MeshRow) {
        val id = row.blob(0); val author = row.blob(1); val time = row.int(2); val isMine = row.flag(3); val kind = row.int(4).toInt()
        val sealed = row.blobOrNull(5); val replyTo = row.blobOrNull(6)
        val state = when (row.int(7)) {
            1L -> MeshState.Delivered(row.int(8)); 2L -> MeshState.NotSent; 3L -> MeshState.Read(row.int(8)); else -> MeshState.Waiting(row.flag(9))
        }
        val isUnread = row.flag(10); val removed = MeshRemoval.of(row.int(11).toInt()); val was = row.intOrNull(12); val edited = row.intOrNull(13)
        val conversation = row.blob(14); val transcript = row.blobOrNull(15)
    }

    private fun body(raw: Raw): MeshBody {
        raw.removed?.let { why -> return MeshBody.Removed(why, raw.was?.let { was -> MeshMediaKind.entries.firstOrNull { it.code == was.toInt() } }) }
        val plain = db.open(raw.sealed ?: return MeshBody.Unsupported, "messages", raw.id.raw)
        return when (raw.kind) {
            MeshOp.TEXT -> MeshBody.Text(MeshText.read(plain).text)
            MeshOp.MEDIA -> try {
                MeshBody.Media(MeshMediaBody.read(plain).media.let { m -> raw.transcript?.let { m.copy(transcript = MeshMediaBody.transcript(db.open(it, "transcripts", raw.id.raw))) } ?: m })
            } catch (e: MeshFailure) { MeshBody.Unsupported }
            MeshOp.EVENT -> MeshEvent.of(plain)?.let(MeshBody::Event) ?: MeshBody.Unsupported
            else -> MeshBody.Unsupported
        }
    }

    private fun message(raw: Raw): MeshMessage {
        val isHere = raw.removed == null
        val reactions = if (!isHere) emptyList() else db.all("SELECT identity, emoji_sealed FROM reactions WHERE message = ?1 ORDER BY t, identity", raw.id) { it.blob(0) to it.blob(1) }
            .map { (who, sealed) -> MeshReaction(who == owner, String(db.open(sealed, "reactions", raw.id.raw + who.raw))) }
        val quote = raw.replyTo?.takeIf { isHere }?.let { reply ->
            val quoted = db.first("SELECT $COLUMNS FROM messages WHERE id = ?1 AND conversation = ?2 AND hidden = 0", reply, raw.conversation) { Raw(it) }
            MeshQuote(reply, quoted?.isMine == true, quoted?.let(::body))
        }
        return MeshMessage(raw.id, raw.conversation, raw.isMine, MeshClock.millis(raw.time), body(raw), quote, raw.state.takeIf { raw.isMine }, raw.edited?.let(MeshClock::millis), reactions, raw.isUnread)
    }

    fun message(id: Bytes): MeshMessage? = db.first("SELECT $COLUMNS FROM messages WHERE id = ?1 AND hidden = 0", id) { Raw(it) }?.let(::message)
    /** The last [limit] of a chat, the oldest first. */
    fun messages(conversation: Bytes, limit: Int): List<MeshMessage> =
        db.all("SELECT $COLUMNS FROM messages WHERE conversation = ?1 AND hidden = 0 ORDER BY t DESC, depth DESC, author_device DESC, seq DESC, id DESC LIMIT ?2", conversation, limit) { Raw(it) }.asReversed().map(::message)

    companion object {
        /** `PRAGMA user_version`. A file with another one isn't opened, and is left as it is. */
        private const val VERSION = 1L

        private const val COLUMNS = """id, author, t, mine, kind, body_sealed, reply_to, state, state_at,
            EXISTS (SELECT 1 FROM envelopes WHERE op = messages.id AND handed = 1), unread, removed, was, edited_t, conversation, transcript_sealed"""

        /** After `YapMeshStore.swift`, without what's for groups and for files. Times that aren't `t` are in milliseconds. */
        private const val SCHEMA = """
        CREATE TABLE meta (key TEXT PRIMARY KEY, sealed BLOB NOT NULL);
        CREATE TABLE conversations (
            id BLOB PRIMARY KEY, peer BLOB NOT NULL, card_sealed BLOB NOT NULL, last BLOB,
            sort_t INTEGER NOT NULL DEFAULT 0, unread INTEGER NOT NULL DEFAULT 0, shots INTEGER NOT NULL DEFAULT 0);
        CREATE INDEX conversations_order ON conversations(sort_t DESC);
        CREATE TABLE ops (
            id BLOB PRIMARY KEY, conversation BLOB NOT NULL, author_device BLOB NOT NULL, seq INTEGER NOT NULL,
            hlc INTEGER NOT NULL, depth INTEGER NOT NULL, t INTEGER NOT NULL, kind INTEGER NOT NULL,
            signed_sealed BLOB NOT NULL, certificate BLOB NOT NULL, head INTEGER NOT NULL, struck INTEGER NOT NULL,
            stripped INTEGER NOT NULL, target BLOB);
        CREATE UNIQUE INDEX ops_stream ON ops(conversation, author_device, seq);
        CREATE INDEX ops_order ON ops(conversation, t, depth, author_device, seq);
        CREATE INDEX ops_heads ON ops(conversation) WHERE head = 1;
        CREATE INDEX ops_withheld ON ops(conversation) WHERE stripped = 2;
        CREATE INDEX ops_target ON ops(target, kind) WHERE target IS NOT NULL;
        CREATE TABLE messages (
            id BLOB PRIMARY KEY, conversation BLOB NOT NULL, author BLOB NOT NULL, author_device BLOB NOT NULL,
            seq INTEGER NOT NULL, t INTEGER NOT NULL, depth INTEGER NOT NULL, mine INTEGER NOT NULL,
            kind INTEGER NOT NULL, body_sealed BLOB, reply_to BLOB, hidden INTEGER NOT NULL,
            state INTEGER NOT NULL DEFAULT 0, state_at INTEGER, unread INTEGER NOT NULL DEFAULT 0,
            removed INTEGER NOT NULL DEFAULT 0, was INTEGER, edited_t INTEGER, expires INTEGER, transcript_sealed BLOB);
        CREATE INDEX messages_thread ON messages(conversation, t, depth, author_device, seq);
        CREATE INDEX messages_stream ON messages(conversation, author_device, seq);
        CREATE INDEX messages_waiting ON messages(conversation) WHERE mine = 1 AND state = 0;
        CREATE INDEX messages_unread ON messages(conversation) WHERE unread = 1;
        CREATE INDEX messages_expires ON messages(expires) WHERE expires IS NOT NULL;
        CREATE TABLE reactions (
            message BLOB NOT NULL, identity BLOB NOT NULL, emoji_sealed BLOB NOT NULL, t INTEGER NOT NULL,
            PRIMARY KEY (message, identity));
        CREATE TABLE reaches (
            kind INTEGER NOT NULL, conversation BLOB NOT NULL, identity BLOB NOT NULL, device BLOB NOT NULL, epoch INTEGER NOT NULL,
            number INTEGER NOT NULL, PRIMARY KEY (kind, conversation, identity, device, epoch));
        CREATE TABLE privates (
            chat BLOB NOT NULL, key INTEGER NOT NULL, item BLOB NOT NULL, value_sealed BLOB NOT NULL, t INTEGER NOT NULL,
            op BLOB NOT NULL, PRIMARY KEY (chat, key, item));
        CREATE TABLE devices (
            device BLOB PRIMARY KEY, identity BLOB NOT NULL, certificate BLOB NOT NULL, state INTEGER NOT NULL,
            since INTEGER NOT NULL, last_link INTEGER);
        CREATE INDEX devices_of ON devices(identity);
        CREATE TABLE rosters (identity BLOB PRIMARY KEY, revision INTEGER NOT NULL, signed BLOB NOT NULL);
        CREATE TABLE sessions (
            id BLOB PRIMARY KEY, device BLOB NOT NULL, state_sealed BLOB NOT NULL, created INTEGER NOT NULL, archived INTEGER);
        CREATE INDEX sessions_of ON sessions(device);
        CREATE TABLE skipped_keys (
            session BLOB NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, ratchet BLOB NOT NULL, n INTEGER NOT NULL,
            key_sealed BLOB NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (session, ratchet, n));
        CREATE TABLE envelopes (
            id BLOB PRIMARY KEY, for_device BLOB NOT NULL, session BLOB, source BLOB NOT NULL, bytes BLOB,
            origin INTEGER NOT NULL, expires INTEGER NOT NULL, op BLOB, added INTEGER NOT NULL,
            handed INTEGER NOT NULL DEFAULT 0);
        CREATE INDEX envelopes_for ON envelopes(for_device, added);
        CREATE INDEX envelopes_op ON envelopes(op, for_device) WHERE op IS NOT NULL;
        CREATE TABLE refusals (op BLOB NOT NULL, device BLOB NOT NULL, count INTEGER NOT NULL, PRIMARY KEY (op, device));
        CREATE TABLE slips (
            id BLOB PRIMARY KEY, kind INTEGER NOT NULL, toward BLOB NOT NULL, signed BLOB NOT NULL, added INTEGER NOT NULL);
        CREATE INDEX slips_toward ON slips(toward, added);
        CREATE TABLE parked (
            op_id BLOB PRIMARY KEY, missing BLOB NOT NULL, content_sealed BLOB NOT NULL, added INTEGER NOT NULL);
        CREATE INDEX parked_missing ON parked(missing)
        """
    }
}
