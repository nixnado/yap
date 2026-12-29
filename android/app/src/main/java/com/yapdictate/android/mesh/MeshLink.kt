package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperMeshKeys

// What two devices say to each other once they're in reach.
//
//   dialler    hint (4) ‖ Noise 1      the token the other one shows now
//   listener   Noise 2                 who it is
//   dialler    Noise 3                 who it is
//
// The hint is made with a secret that only the two have. When it fits nobody the listener closes the
// connection and hasn't sent a single byte. The token is in the first message so that one that was
// recorded is of no use once the listener shows another.

/** Why there's no link. */
internal class LinkProblem(val why: Why) : Exception(why.name) {
    enum class Why {
        /** Nobody this phone knows, or something that isn't alo. Nothing was sent. */
        STRANGER,
        /** A device that knows the secret of the two and isn't signed by the contact's key. */
        WRONG_IDENTITY, EXPIRED, REMOVED,
        /** The two have no version in common. */
        VERSIONS, LOCKED,
    }
}

private fun stop(why: LinkProblem.Why): Nothing = throw LinkProblem(why)

/** What one device says of itself. The versions come first and stay there, so that an alo that knows no more than this can tell. */
internal class MeshHello(
    val certificate: YapperDeviceCert, val roster: MeshRoster, val cardRevision: Long,
    /** What this device shows nearby now: it isn't dialled again when that's seen. */
    val token: Bytes, val app: String, val versions: IntRange = Mesh.VERSIONS,
) {
    val data: ByteArray get() = MeshWriter().byte(versions.first).byte(versions.last).raw(certificate.data).long(roster.data.raw).u32(cardRevision).raw(token)
        .long(app.toByteArray().let { it.copyOf(minOf(32, it.size)) }).data

    companion object {
        const val TOKEN = 8
        fun versions(data: ByteArray): IntRange = MeshReader(data).run { (byte()..byte()).also { if (it.isEmpty()) refuse(MeshFailure.Why.MALFORMED) } }

        fun read(data: ByteArray): MeshHello {
            val from = MeshReader(data, 2)
            // What a later alo puts after this is left alone.
            return MeshHello(
                fromCard { YapperDeviceCert.read(from.take(YapperDeviceCert.BYTES)) }, MeshRoster.read(from.long(MeshRoster.MAX_BYTES)), from.u32(),
                from.bytes(TOKEN), String(from.long(32)), versions(data),
            )
        }
    }
}

/** Somebody a link may be made with. */
internal class MeshCandidate(val identityKey: Bytes, shared: ByteArray) {
    val secret: ByteArray = Mesh.hkdf(shared, Mesh.DOMAIN.toByteArray(), Mesh.label("link-psk"))
    fun hint(ephemeral: ByteArray): ByteArray = Mesh.mac(secret, Mesh.label("link-hint") + ephemeral).copyOf(MeshHandshake.HINT)
    override fun toString() = "MeshCandidate(redacted)"
}

/** The other end of a link, once it has shown who it is. */
internal class MeshPeer(val identityKey: Bytes, val hello: MeshHello) { val device: Bytes get() = hello.certificate.deviceId }

/** One handshake, from either side. Holds no channel: it takes and gives messages. [isRemoved]: whether a device was taken off its owner's list. */
internal class MeshHandshake(private val keys: YapperMeshKeys, private val hello: MeshHello, private val now: Long, private val isRemoved: (Bytes) -> Boolean) {
    private var noise: MeshNoise? = null
    private var candidate: MeshCandidate? = null
    /** Whose secret fitted. */
    val identity: Bytes? get() = candidate?.identityKey

    private fun noise(isInitiator: Boolean, with: MeshCandidate) =
        MeshNoise(isInitiator, mapOf(0 to with.secret), MeshNoise.LINK, keys.certificate.boxPublic.raw, { keys.agree(it) ?: refuse(MeshFailure.Why.MALFORMED) })

    // ---------- the one that dials ----------

    fun dial(to: MeshCandidate, token: Bytes): ByteArray {
        val noise = noise(true, to).also { this.noise = it }
        candidate = to
        return to.hint(noise.ephemeralPublic) + noise.write(token.raw)
    }

    /** The last message, and who it was: null when the two have no version in common. It's sent all the same, or the other side wouldn't know why. */
    fun finish(answer: ByteArray): Pair<ByteArray, MeshPeer?> {
        val noise = noise ?: stop(LinkProblem.Why.STRANGER)
        val payload = try { noise.read(answer) } catch (e: MeshFailure) { stop(LinkProblem.Why.STRANGER) }
        val peer = try { checked(payload) } catch (e: LinkProblem) { if (e.why == LinkProblem.Why.VERSIONS) null else throw e }
        return noise.write(hello.data) to peer
    }

    // ---------- the one that listens ----------

    /**
     * Throws [LinkProblem.Why.STRANGER], and then nothing at all is to be sent. [tokens]: what this phone
     * shows, and what it showed before that. [isNew]: whether this key hasn't opened a connection already.
     */
    fun answer(first: ByteArray, among: List<MeshCandidate>, tokens: List<Bytes>, isNew: (Bytes) -> Boolean): ByteArray {
        if (first.size != FIRST) stop(LinkProblem.Why.STRANGER)
        val hint = first.copyOf(HINT); val message = first.copyOfRange(HINT, first.size); val ephemeral = message.copyOf(32)
        // Four bytes can fit somebody by chance. The first message only opens for the one it's from.
        for (one in among) {
            if (!one.hint(ephemeral).contentEquals(hint)) continue
            val noise = noise(false, one)
            val token = try { Bytes(noise.read(message)) } catch (e: MeshFailure) { continue }
            if (token !in tokens || !isNew(Bytes(ephemeral))) stop(LinkProblem.Why.STRANGER)
            this.noise = noise; candidate = one
            return noise.write(hello.data)
        }
        stop(LinkProblem.Why.STRANGER)
    }

    fun accept(last: ByteArray): MeshPeer = checked(try { noise?.read(last) } catch (e: MeshFailure) { null } ?: stop(LinkProblem.Why.STRANGER))

    // ---------- both ----------

    private fun checked(payload: ByteArray): MeshPeer {
        val identity = candidate!!.identityKey
        val versions = try { MeshHello.versions(payload) } catch (e: MeshFailure) { stop(LinkProblem.Why.WRONG_IDENTITY) }
        if (versions.first > hello.versions.last || versions.last < hello.versions.first) stop(LinkProblem.Why.VERSIONS)
        val theirs = try { MeshHello.read(payload) } catch (e: MeshFailure) { stop(LinkProblem.Why.WRONG_IDENTITY) }
        val certificate = theirs.certificate
        if (!certificate.isAuthentic(identity)) stop(LinkProblem.Why.WRONG_IDENTITY)
        if (!certificate.isInTime(now / 1_000)) stop(LinkProblem.Why.EXPIRED)
        if (theirs.roster.identityKey != identity || noise!!.remoteStatic != certificate.boxPublic || certificate.deviceId == keys.deviceId) stop(LinkProblem.Why.WRONG_IDENTITY)
        if (theirs.roster.entry(certificate.deviceId)?.isRemoved != false || isRemoved(certificate.deviceId)) stop(LinkProblem.Why.REMOVED)
        return MeshPeer(identity, theirs)
    }

    fun cipher(now: Long): LinkCipher = noise!!.split().let { (send, receive) -> LinkCipher(send, receive, now) }

    companion object {
        const val HINT = 4
        /** The hint, a key, and a token with its seal. */
        const val FIRST = HINT + 32 + MeshHello.TOKEN + 16
    }
}

/** Seals what goes over a link. A frame that's longer than one Noise message goes in several. */
internal class LinkCipher(private val send: NoiseCipher, private val receive: NoiseCipher, private var rekeyedAt: Long) {
    private var countAtRekey = 0L
    private var part = ByteArray(0)

    fun seal(frame: ByteArray, now: Long): List<ByteArray> {
        if (frame.size > MAX_FRAME) refuse(MeshFailure.Why.TOO_LARGE)
        return (0..(frame.size - 1).coerceAtLeast(0) step CHUNK).map { at ->
            val end = minOf(frame.size, at + CHUNK)
            val isDue = send.count - countAtRekey >= REKEY_COUNT - 1 || kotlin.math.abs(now - rekeyedAt) >= REKEY_MS
            val flags = (if (end < frame.size) MORE else 0) or (if (isDue) REKEYS else 0)
            send.seal(byteArrayOf(flags.toByte()) + frame.copyOfRange(at, end)).also { if (isDue) { send.rekey(); rekeyedAt = now; countAtRekey = send.count } }
        }
    }

    /**
     * Null when there's more of the frame to come. [isLocked] is asked right before anything is opened, and
     * again before what was in it is given to anybody. By then it's written over.
     */
    fun open(message: ByteArray, isLocked: () -> Boolean): ByteArray? {
        if (isLocked()) locked()
        val plain = receive.open(message)
        try {
            if (isLocked()) locked()
            if (plain.isEmpty()) refuse(MeshFailure.Why.MALFORMED)
            val flags = plain[0].toInt()
            if (flags and REKEYS != 0) receive.rekey()
            if (part.size + plain.size - 1 > MAX_FRAME) refuse(MeshFailure.Why.TOO_LARGE)
            val all = part.copyOf(part.size + plain.size - 1)
            plain.copyInto(all, part.size, 1)
            forget(); part = all
            return if (flags and MORE != 0) null else part.also { part = ByteArray(0) }
        } finally { plain.fill(0) }
    }

    private fun locked(): Nothing { forget(); refuse(MeshFailure.Why.LOCKED) }
    /** What there is of a frame that isn't whole yet. */
    fun forget() { part.fill(0); part = ByteArray(0) }

    companion object {
        const val CHUNK = 60_000
        /** Room for the largest piece of a file. */
        const val MAX_FRAME = 1_024 * 1_024 + 1_024
        private const val REKEY_COUNT = 1L shl 20
        private const val REKEY_MS = 900_000L
        private const val MORE = 1
        /** After this one the sender goes on with another key. */
        private const val REKEYS = 2
    }
}

/** What somebody is doing in a chat at this moment. */
enum class MeshLive(internal val code: Int) { NOTHING(0), TYPING(1), RECORDING(2) }

/** How far one device has everything of a chat: for each device that wrote in it, up to which number. */
internal data class MeshKnown(val conversation: Bytes, val streams: Map<MeshStream, Long>)

/** A receipt or a reset on its way to whoever sealed the envelope. [toward] is their identity key. */
internal class MeshSlip(val isReset: Boolean, val toward: Bytes, val data: Bytes) { val id: Bytes by lazy { Bytes(Mesh.hash("slip", data.raw).copyOf(MeshEnvelope.ID)) } }

/** One thing that's said over a link. The numbers are those of `YapMeshFrame`. */
internal sealed interface MeshFrame {
    class Roster(val data: Bytes) : MeshFrame
    /** The ids of what this side holds for the other, or for those it carries for. */
    class Offer(val ids: List<Bytes>) : MeshFrame
    class Want(val ids: List<Bytes>) : MeshFrame
    /** [from]: whom it was taken from, only told to one's own devices. Thirty-two zeros otherwise. */
    class Envelope(val from: Bytes, val data: Bytes) : MeshFrame
    class Slip(val slip: MeshSlip) : MeshFrame
    class Live(val live: MeshLive) : MeshFrame
    data object Bye : MeshFrame
    /** All that was wanted has been sent. */
    data object Done : MeshFrame
    class Known(val chats: List<MeshKnown>) : MeshFrame
    /** Ops of one's own that somebody has, for one's own devices. */
    class Delivered(val ids: List<Bytes>) : MeshFrame
    /** What this device shows nearby from now on. */
    class Token(val token: Bytes) : MeshFrame
    /** Messages of which only the place is known here. Whoever has their words sends them once more. */
    class Lacking(val ids: List<Bytes>) : MeshFrame
    /** Pieces of the file of a message, from this one on. */
    class BlobWant(val id: Bytes, val from: Long) : MeshFrame
    /** One piece, sealed as it lies on the disk. Empty when this side doesn't have it. */
    class Blob(val id: Bytes, val index: Long, val piece: ByteArray) : MeshFrame
    /** Pieces of a large file, by their numbers. */
    class PieceWant(val id: Bytes, val pieces: List<Long>) : MeshFrame
    /** From a later alo, or for something that isn't done here yet, as groups are. Left alone. */
    class Unknown(val type: Int) : MeshFrame

    val bytes: ByteArray get() = MeshWriter().apply {
        fun ids(type: Int, ids: List<Bytes>) { byte(type).u16(ids.size); ids.forEach { raw(it) } }
        when (val f = this@MeshFrame) {
            is Roster -> byte(1).raw(f.data)
            is Offer -> ids(2, f.ids)
            is Want -> ids(3, f.ids)
            is Envelope -> byte(4).raw(f.from).raw(f.data)
            is Slip -> byte(5).byte(if (f.slip.isReset) 2 else 1).raw(f.slip.toward).raw(f.slip.data)
            is BlobWant -> byte(6).raw(f.id).u32(f.from)
            is Blob -> byte(7).raw(f.id).u32(f.index).raw(f.piece)
            is Live -> byte(8).byte(f.live.code)
            Bye -> byte(9)
            Done -> byte(10)
            is Known -> { byte(11); for (chat in f.chats) { raw(chat.conversation).u16(chat.streams.size); for ((s, n) in chat.streams.toSortedMap()) raw(s.device).u32(s.epoch).u32(n) } }
            is Delivered -> ids(12, f.ids)
            is Token -> byte(13).raw(f.token)
            is Lacking -> ids(15, f.ids)
            is PieceWant -> { byte(22).raw(f.id).u16(f.pieces.size); f.pieces.forEach { u32(it) } }
            is Unknown -> byte(f.type)
        }
    }.data

    companion object {
        const val MAX_IDS = 1_000
        /** In one frame. More than anybody has. */
        const val MAX_CHATS = 4_096
        val NOBODY = Bytes(ByteArray(32))

        fun read(data: ByteArray): MeshFrame {
            val from = MeshReader(data)
            fun ids(size: Int): List<Bytes> {
                val count = from.u16().also { if (it > MAX_IDS) refuse(MeshFailure.Why.TOO_LARGE) }
                return List(count) { from.bytes(size) }.also { from.end() }
            }
            return when (val type = from.byte()) {
                1 -> Roster(Bytes(from.rest()))
                2 -> Offer(ids(MeshEnvelope.ID))
                3 -> Want(ids(MeshEnvelope.ID))
                4 -> Envelope(from.bytes(32), Bytes(from.rest()))
                5 -> { val kind = from.byte(); val toward = from.bytes(32); if (kind in 1..2) Slip(MeshSlip(kind == 2, toward, Bytes(from.rest()))) else Unknown(5) }
                6 -> BlobWant(from.bytes(MeshOp.ID), from.u32()).also { from.end() }
                7 -> Blob(from.bytes(MeshOp.ID), from.u32(), from.rest())
                8 -> { val code = from.byte(); MeshLive.entries.firstOrNull { it.code == code }?.let(::Live) ?: Unknown(8) }
                9 -> Bye
                10 -> Done
                11 -> Known(buildList {
                    while (!from.isAtEnd) {
                        if (size >= MAX_CHATS) refuse(MeshFailure.Why.TOO_LARGE)
                        val chat = from.bytes(16); val count = from.u16().also { if (it > MeshReach.MAX_STREAMS) refuse(MeshFailure.Why.TOO_LARGE) }
                        add(MeshKnown(chat, buildMap { repeat(count) { put(MeshStream(from.bytes(16), from.u32()), from.u32()) } }))
                    }
                })
                12 -> Delivered(ids(MeshOp.ID))
                13 -> Token(from.bytes(MeshHello.TOKEN)).also { from.end() }
                15 -> Lacking(ids(MeshOp.ID))
                22 -> { val id = from.bytes(MeshOp.ID); val count = from.u16().also { if (it > 64) refuse(MeshFailure.Why.TOO_LARGE) }; PieceWant(id, List(count) { from.u32() }).also { from.end() } }
                else -> Unknown(type)
            }
        }
    }
}
