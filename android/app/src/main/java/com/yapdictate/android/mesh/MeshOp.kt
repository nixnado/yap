package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperId
import com.yapdictate.android.yapper.YapperMeshKeys

/** Which beginning of a device's numbers something is from. They begin again when it has lost its chats. */
internal data class MeshStream(val device: Bytes, val epoch: Long) : Comparable<MeshStream> {
    override fun compareTo(other: MeshStream) = compareValuesBy(this, other, { it.device }, { it.epoch })
}

/**
 * One thing that was said or done in a chat. Signed by the device it was written on, and never changed.
 *
 *   version 2 ‖ kind (1) ‖ conversation (16) ‖ author device (16) ‖ seq (8) ‖ hlc (8) ‖ depth (8)
 *   ‖ how many (1) ‖ the ids of what it was written after (16 each) ‖ the mark of the body (32)
 *   ‖ signature (64) ‖ what became of the body (1) ‖ salt (16) ‖ the body with its length (4)
 *
 * `seq` is two numbers of 32 bits: when the chats on that device began, and 1, 2, 3… from there.
 *
 * What's signed holds the mark of the body and not the body. So the body can be taken out for good, and the
 * op keeps its id, its place and its signature. The salt goes with it: without that nobody can try out what
 * a short one may have said. A [kind] that isn't known here keeps its place in the chat and isn't shown.
 */
internal class MeshOp private constructor(
    val kind: Int, val conversation: Bytes, val author: Bytes, val seq: Long, val hlc: Long, val depth: Long, val prev: List<Bytes>,
    /** [HERE], or why there's no body. */
    val content: Int,
    /** Empty when it's gone. */
    val body: ByteArray, val signed: ByteArray, val data: Bytes,
) {
    val id: Bytes by lazy { Bytes(Mesh.hash("op", signed).copyOf(ID)) }
    val stream get() = MeshStream(author, seq ushr 32)
    val number get() = seq and 0xFFFF_FFFFL
    val isStripped get() = content != HERE
    /** Does something to the chat and isn't a message in it. */
    val isQuiet get() = kind in QUIET

    /** The same one without its body, which nothing that's left tells anything of. */
    fun stripped(content: Int = GONE): MeshOp { require(content != HERE); return read(data.raw.copyOf(signed.size + Mesh.SIGNATURE) + content) }

    fun isSignedBy(certificate: YapperDeviceCert): Boolean = certificate.deviceId == author &&
        YapperId.isSigned(signed, data.raw.copyOfRange(signed.size, signed.size + Mesh.SIGNATURE), certificate.signPublic, PURPOSE)

    override fun equals(other: Any?) = other is MeshOp && other.data == data
    override fun hashCode() = data.hashCode()
    override fun toString() = "MeshOp($kind)"

    companion object {
        const val TEXT = 1
        const val MEDIA = 2
        const val EDIT = 3
        const val TRANSCRIPT = 4
        const val DELETE = 5
        const val REVOKE = 6
        const val REACTION = 7
        const val READ = 8
        const val PRIVATE = 9
        /** Something that happened in the chat and is told in a line of it. */
        const val EVENT = 10
        /** Who's in a group from here on. Groups aren't on Android yet. */
        const val MANIFEST = 11
        val QUIET = setOf(EDIT, TRANSCRIPT, DELETE, REVOKE, REACTION, READ, PRIVATE)
        /** Those that are about one message, which their body begins with. */
        val ABOUT = setOf(EDIT, TRANSCRIPT, DELETE, REVOKE, REACTION)

        const val GONE = 0
        const val HERE = 1
        /** Gone because its time was over. */
        const val EXPIRED = 2
        /** Only whoever it came from doesn't have it: they deleted the message for themselves. */
        const val WITHHELD = 3

        const val ID = 16
        const val MAX_PREV = 8
        const val MAX_BODY = 60_000
        private const val PURPOSE = "mesh-op"

        private fun mark(salt: ByteArray, body: ByteArray) = Mesh.hash("body", salt, body)

        /** Makes one, signed by this device. */
        fun make(kind: Int, conversation: Bytes, seq: Long, hlc: Long, depth: Long, prev: List<Bytes>, body: ByteArray, keys: YapperMeshKeys, salt: ByteArray = Mesh.random(16)): MeshOp {
            if (prev.size > MAX_PREV || body.size > MAX_BODY) refuse(MeshFailure.Why.TOO_LARGE)
            val signed = MeshWriter().byte(2).byte(kind).raw(conversation).raw(keys.deviceId).u64(seq).u64(hlc).u64(depth).byte(prev.size)
                .apply { prev.sorted().forEach { raw(it) } }.raw(mark(salt, body)).data
            return read(MeshWriter().raw(signed).raw(keys.sign(signed, PURPOSE)).byte(HERE).raw(salt).long(body).data)
        }

        /** Reads one without believing it: see [isSignedBy]. That the body is the one with the mark is looked at here. */
        fun read(data: ByteArray): MeshOp {
            if (data.isEmpty()) refuse(MeshFailure.Why.MALFORMED)
            if (data[0] != 2.toByte()) refuse(MeshFailure.Why.NEWER)
            val from = MeshReader(data, 1)
            val kind = from.byte(); val conversation = from.bytes(16); val author = from.bytes(16)
            val seq = from.bounded(); val hlc = from.bounded(); val depth = from.bounded(); val count = from.byte()
            if (count > MAX_PREV || seq and 0xFFFF_FFFFL == 0L || depth <= 0) refuse(MeshFailure.Why.MALFORMED)
            val prev = List(count) { from.bytes(ID) }
            val mark = from.take(32)
            val signed = data.copyOf(data.size - from.left)
            from.take(Mesh.SIGNATURE)
            val content = from.byte().also { if (it !in GONE..WITHHELD) refuse(MeshFailure.Why.MALFORMED) }
            val body = if (content != HERE) ByteArray(0) else {
                val salt = from.take(16)
                from.long(MAX_BODY).also { if (!mark(salt, it).contentEquals(mark)) refuse(MeshFailure.Why.NOT_AUTHENTIC) }
            }
            from.end()
            // One way to write it, and nothing twice.
            if (!prev.zipWithNext().all { (a, b) -> a < b }) refuse(MeshFailure.Why.MALFORMED)
            return MeshOp(kind, conversation, author, seq, hlc, depth, prev, content, body, signed, Bytes(data))
        }
    }
}

private fun ByteArray.orNone() = Bytes(this).takeIf { any { it != 0.toByte() } }

/** The body of a text: what it answers, or sixteen zeros, and the words. */
internal class MeshText(val text: String, val replyTo: Bytes? = null) {
    val body: ByteArray get() = (replyTo?.raw ?: ByteArray(MeshOp.ID)) + text.toByteArray()

    companion object {
        const val LIMIT = 16_000
        fun read(body: ByteArray): MeshText {
            val from = MeshReader(body); val reply = from.take(MeshOp.ID).orNone(); val text = from.rest().text()
            return if (text.isEmpty()) refuse(MeshFailure.Why.MALFORMED) else MeshText(text, reply)
        }
    }
}

/** Edit, transcript, delete, revoke and reaction: all of them are about one message. */
internal class MeshAbout(val target: Bytes, val rest: ByteArray = ByteArray(0)) {
    val body: ByteArray get() = target.raw + rest

    companion object {
        private const val EMOJI_BYTES = 32
        fun read(body: ByteArray, kind: Int): MeshAbout {
            val from = MeshReader(body); val target = from.bytes(MeshOp.ID); val rest = from.rest()
            when (kind) {
                MeshOp.EDIT -> if (rest.text().isEmpty()) refuse(MeshFailure.Why.MALFORMED)
                MeshOp.TRANSCRIPT -> Unit
                // Whether it's one character isn't asked of others: an emoji from a later Unicode is several to an older
                // phone, and whatever was written after an op that's refused would wait for it for good.
                MeshOp.REACTION -> if (rest.size > EMOJI_BYTES || rest.text().any { it.isISOControl() }) refuse(MeshFailure.Why.MALFORMED)
                else -> if (rest.isNotEmpty()) refuse(MeshFailure.Why.MALFORMED)
            }
            return MeshAbout(target, rest)
        }

        /** One character as a person counts them, however many it's made of. */
        fun isOneOrNone(text: String): Boolean = text.isEmpty() || ONE.matches(text)
        private val ONE = Regex("\\X")
    }
}

/**
 * How far somebody has a chat, by the numbers of the devices that wrote it. Two of them put together are the
 * larger number of each device, in whatever order they come.
 */
internal class MeshReach(val streams: Map<MeshStream, Long>) {
    val data: ByteArray get() = MeshWriter().apply { for ((s, n) in streams.toSortedMap()) raw(s.device).u32(s.epoch).u32(n) }.data

    companion object {
        const val MAX_STREAMS = 1_000
        fun read(data: ByteArray): MeshReach {
            val from = MeshReader(data); val streams = HashMap<MeshStream, Long>()
            while (!from.isAtEnd) {
                if (streams.size >= MAX_STREAMS) refuse(MeshFailure.Why.TOO_LARGE)
                val stream = MeshStream(from.bytes(16), from.u32())
                streams[stream] = from.u32()
            }
            return MeshReach(streams)
        }
    }
}

/** Something only one's own devices are told. [key] is one of those below, or of a later alo. */
internal class MeshPrivate(val chat: Bytes, val key: Int, val item: Bytes, val value: ByteArray) {
    val body: ByteArray get() = chat.raw + key + item.raw + value

    companion object {
        const val PIN = 1
        const val MUTE = 2
        /** Deleted for oneself. */
        const val HIDE = 3
        const val DRAFT = 4
        /** The chat was deleted, up to here ([MeshReach]). */
        const val CLEAR = 5
        const val JOIN = 6
        const val READ = 7
        val KNOWN = PIN..READ
        val NOTHING = Bytes(ByteArray(MeshOp.ID))

        fun read(body: ByteArray): MeshPrivate {
            val from = MeshReader(body)
            return MeshPrivate(from.bytes(16), from.byte(), from.bytes(MeshOp.ID), from.rest()).also { if (it.key == CLEAR || it.key == READ) MeshReach.read(it.value) }
        }
    }
}

/**
 * Something sealed for one device. Whoever carries it sees which envelope it is, a tag that only those who
 * know the device can place, how long it's worth keeping, and one of five lengths.
 *
 *   version 1 ‖ kind (1) ‖ route (8) ‖ expires (8) ‖ header ‖ ciphertext
 *
 *   kind 1   header: session (8) ‖ ratchet key (32) ‖ pn (4) ‖ n (4)
 *   kind 3   header: E (32) ‖ the sender's certificate (162) ‖ then as kind 1
 */
internal class MeshEnvelope private constructor(
    val route: Bytes, val expires: Long, val opening: Opening?, val header: RatchetHeader, val body: ByteArray, val data: Bytes,
) {
    /** What comes with the first envelopes of a session, so that it can be begun without a server. */
    class Opening(val key: Bytes, val certificate: YapperDeviceCert)

    val id: Bytes by lazy { Bytes(Mesh.hash("envelope", data.raw).copyOf(ID)) }
    fun isRoutedTo(device: Bytes): Boolean = route == route(device, expires)
    /** What the seal covers besides the content. [ends] begins with whoever sent it. */
    fun associated(ends: MeshEnds): ByteArray = data.raw.copyOf(data.size - body.size) + ends.data

    companion object {
        const val ID = 12
        const val LIFETIME = 30 * 86_400_000L
        private const val WEEK = 7 * 86_400_000L
        private const val MAX_BYTES = 18 + 32 + YapperDeviceCert.BYTES + 48 + 65_536 + 16

        /** Another one every week. Device ids are random and only told inside links, so nobody else can work it out. */
        fun route(device: Bytes, expires: Long): Bytes =
            Bytes(Mesh.hash("route", MeshWriter().raw(device).u64((expires - LIFETIME).coerceAtLeast(0) / WEEK).data).copyOf(8))

        /** [ends] begins with this device. What becomes of [ratchet] has to be kept with the envelope. */
        fun seal(content: ByteArray, ratchet: MeshRatchet, ends: MeshEnds, certificate: YapperDeviceCert, now: Long): Pair<MeshEnvelope, MeshRatchet> {
            val expires = now + LIFETIME; val opening = ratchet.opening
            val front = MeshWriter().byte(1).byte(if (opening == null) 1 else 3).raw(route(ends.otherDevice, expires)).u64(expires)
                .apply { if (opening != null) raw(opening).raw(certificate.data) }.data
            val sealed = ratchet.seal(MeshPadding.pad(content)) { front + it + ends.data }
            return read(front + sealed.header.data + sealed.body) to sealed.next
        }

        fun read(data: ByteArray): MeshEnvelope {
            if (data.isEmpty()) refuse(MeshFailure.Why.MALFORMED)
            if (data[0] != 1.toByte()) refuse(MeshFailure.Why.NEWER)
            if (data.size > MAX_BYTES) refuse(MeshFailure.Why.TOO_LARGE)
            val from = MeshReader(data, 1)
            val kind = from.byte().also { if (it != 1 && it != 3) refuse(MeshFailure.Why.NEWER) }
            val route = from.bytes(8); val expires = from.bounded()
            val opening = if (kind == 1) null else Opening(from.bytes(32), fromCard { YapperDeviceCert.read(from.take(YapperDeviceCert.BYTES)) })
            val header = RatchetHeader.read(from); val body = from.rest()
            if (body.size - 16 !in MeshPadding.SIZES) refuse(MeshFailure.Why.MALFORMED)
            return MeshEnvelope(route, expires, opening, header, body, Bytes(data))
        }
    }
}

/**
 * An op on its way to one device, with what that device may not know yet.
 *
 *   version 1 ‖ who the chat is with: their card with its length (4), empty but for one's own devices
 *   ‖ the certificate of the device that wrote it, with its length (4) ‖ the op
 */
internal class MeshContent(val op: MeshOp, val author: YapperDeviceCert, val peer: YapperCard?) {
    val data: ByteArray get() = MeshWriter().byte(1).long(peer?.data?.raw ?: ByteArray(0)).long(author.data.raw).raw(op.data).data

    companion object {
        fun read(data: ByteArray): MeshContent {
            val from = MeshReader(data)
            if (from.byte() != 1) refuse(MeshFailure.Why.NEWER)
            val card = from.long(400)
            val peer = if (card.isEmpty()) null else fromCard { YapperCard.read(card) }
            val author = fromCard { YapperDeviceCert.read(from.long(YapperDeviceCert.BYTES)) }
            return MeshContent(MeshOp.read(from.rest()), author, peer)
        }
    }
}

/**
 * "I have these", or "I couldn't open this one", signed by the device that envelopes were for. It goes back
 * by any way there is.
 *
 *   receipt   version 1 ‖ device (16) ‖ how many (2) ‖ envelope ids (12 each) ‖ at (8) ‖ signature (64)
 *   reset     version 1 ‖ device (16) ‖ session (8) ‖ envelope id (12) ‖ at (8) ‖ signature (64)
 */
internal class MeshReceipt private constructor(val device: Bytes, val envelopes: List<Bytes>, val session: Bytes?, val at: Long, val data: Bytes) {
    fun isSignedBy(certificate: YapperDeviceCert): Boolean = certificate.deviceId == device && data.raw.let {
        YapperId.isSigned(it.copyOf(it.size - Mesh.SIGNATURE), it.copyOfRange(it.size - Mesh.SIGNATURE, it.size), certificate.signPublic, if (session == null) RECEIPT else RESET)
    }

    companion object {
        private const val RECEIPT = "mesh-receipt"
        private const val RESET = "mesh-reset"
        private const val MAX_IDS = 1_000

        fun make(envelopes: List<Bytes>, now: Long, keys: YapperMeshKeys): MeshReceipt {
            val signed = MeshWriter().byte(1).raw(keys.deviceId).u16(envelopes.size).apply { envelopes.forEach { raw(it) } }.u64(now).data
            return read(signed + keys.sign(signed, RECEIPT))
        }
        fun reset(session: Bytes, envelope: Bytes, now: Long, keys: YapperMeshKeys): MeshReceipt {
            val signed = MeshWriter().byte(1).raw(keys.deviceId).raw(session).raw(envelope).u64(now).data
            return readReset(signed + keys.sign(signed, RESET))
        }

        private fun begin(data: ByteArray): MeshReader {
            if (data.isEmpty()) refuse(MeshFailure.Why.MALFORMED)
            if (data[0] != 1.toByte()) refuse(MeshFailure.Why.NEWER)
            return MeshReader(data, 1)
        }
        fun read(data: ByteArray): MeshReceipt = begin(data).run {
            val device = bytes(16); val count = u16().also { if (it !in 1..MAX_IDS) refuse(MeshFailure.Why.MALFORMED) }
            val ids = List(count) { bytes(MeshEnvelope.ID) }; val at = bounded()
            take(Mesh.SIGNATURE); end()
            MeshReceipt(device, ids, null, at, Bytes(data))
        }
        fun readReset(data: ByteArray): MeshReceipt = begin(data).run {
            val device = bytes(16); val session = bytes(8); val envelope = bytes(MeshEnvelope.ID); val at = bounded()
            take(Mesh.SIGNATURE); end()
            MeshReceipt(device, listOf(envelope), session, at, Bytes(data))
        }
    }
}
