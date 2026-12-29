package com.yapdictate.android.mesh

import com.google.crypto.tink.subtle.X25519
import com.yapdictate.android.yapper.Bytes

// The Double Ratchet between two devices, as Signal published it, begun without a server: whoever writes
// first needs only the certificate of the other device.
//
//   E     a key pair made for this session
//   SK    HKDF(X25519(my box key, theirs) ‖ X25519(E, theirs), salt: domain,
//              info: domain/session ‖ IK_a ‖ IK_b ‖ device_a ‖ device_b ‖ E)
//
// The other device's first ratchet key is its box key.

/** The two ends of a session, the one that began it first; or whoever sends, and then whoever receives. */
internal data class MeshEnds(val identity: Bytes, val device: Bytes, val otherIdentity: Bytes, val otherDevice: Bytes) {
    val data: ByteArray get() = identity.raw + otherIdentity.raw + device.raw + otherDevice.raw
}

/** [previous] is how many there were in the chain before this one. */
internal data class RatchetHeader(val session: Bytes, val key: Bytes, val previous: Long, val number: Long) {
    val data: ByteArray get() = MeshWriter().raw(session).raw(key).u32(previous).u32(number).data
    companion object { fun read(from: MeshReader) = RatchetHeader(from.bytes(8), from.bytes(32), from.u32(), from.u32()) }
}

/** The key of a message that hasn't come yet. */
internal data class SkippedKey(val ratchet: Bytes, val number: Long, val key: Bytes)

/** One session, as it's kept. A value: nothing of it changes when a message can't be opened. */
internal data class MeshRatchet(
    val id: Bytes,
    /** The public half of `E`, for as long as the other side hasn't answered. Null on its side. */
    val opening: Bytes?,
    private val root: Bytes,
    /** Null is the box key of this device. */
    private val mine: Bytes?, private val minePublic: Bytes, private val theirs: Bytes?,
    private val sending: Bytes?, private val receiving: Bytes?,
    private val sent: Long = 0, private val received: Long = 0, private val previous: Long = 0,
) {
    val canSend: Boolean get() = sending != null
    override fun toString() = "MeshRatchet(redacted)"

    class Sealed(val next: MeshRatchet, val header: RatchetHeader, val body: ByteArray)

    /** [associated]: what goes in front of the header, the header, and who it's from and for. */
    fun seal(plain: ByteArray, associated: (ByteArray) -> ByteArray): Sealed {
        if (sending == null || sent >= MAX_COUNT) refuse(MeshFailure.Why.CLOSED)
        val (chain, key) = next(sending)
        val header = RatchetHeader(id, minePublic, previous, sent)
        // A key is used once, so there's nothing for a nonce to tell apart.
        return Sealed(copy(sending = chain, sent = sent + 1), header, Mesh.seal(key.raw, ByteArray(12), associated(header.data), plain))
    }

    class Opened(val next: MeshRatchet, val plain: ByteArray, val used: SkippedKey?, val skipped: List<SkippedKey>)

    /** [agree] is X25519 with this device's box key; [kept] a key put aside for a message that came late. */
    fun open(header: RatchetHeader, body: ByteArray, associated: ByteArray, agree: (ByteArray) -> ByteArray, kept: (Bytes, Long) -> Bytes?): Opened {
        if (header.session != id) refuse(MeshFailure.Why.MALFORMED)
        kept(header.key, header.number)?.let { return Opened(this, Mesh.open(it.raw, ByteArray(12), associated, body), SkippedKey(header.key, header.number, it), emptyList()) }
        val skipped = ArrayList<SkippedKey>()
        var now = this
        if (header.key != theirs || receiving == null) now = now.skipTo(header.previous, skipped).turn(header.key, agree)
        now = now.skipTo(header.number, skipped)
        if (now.receiving == null || now.received != header.number) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        if (now.received >= MAX_COUNT) refuse(MeshFailure.Why.CLOSED)
        val (chain, key) = next(now.receiving)
        val plain = Mesh.open(key.raw, ByteArray(12), associated, body)
        // They have the session, or they couldn't have answered in it.
        return Opened(now.copy(receiving = chain, received = now.received + 1, opening = null), plain, null, skipped)
    }

    private fun skipTo(number: Long, skipped: MutableList<SkippedKey>): MeshRatchet {
        if (receiving == null || theirs == null || number <= received) return this
        if (number - received + skipped.size > MAX_SKIPPED) refuse(MeshFailure.Why.TOO_LARGE)
        var chain: Bytes = receiving
        for (n in received until number) next(chain).let { (after, key) -> skipped += SkippedKey(theirs, n, key); chain = after }
        return copy(receiving = chain, received = number)
    }

    /** The other side has made a new key: so does this one. */
    private fun turn(key: Bytes, agree: (ByteArray) -> ByteArray): MeshRatchet {
        val (middle, receiving) = step(root, if (mine != null) Mesh.agree(mine.raw, key.raw) else agree(key.raw))
        val new = Mesh.random(32)
        val (root, sending) = step(middle, Mesh.agree(new, key.raw))
        return copy(root = root, theirs = key, receiving = receiving, received = 0, previous = sent, sent = 0, mine = Bytes(new), minePublic = Bytes(X25519.publicFromPrivate(new)), sending = sending)
    }

    /** Only ever sealed. */
    val data: ByteArray get() = MeshWriter().byte(1).raw(id).raw(root).raw(minePublic).apply {
        for (part in listOf(opening, mine, theirs, sending, receiving)) long(part?.raw ?: ByteArray(0))
        for (number in listOf(sent, received, previous)) u32(number)
    }.data

    companion object {
        /** How many message keys one step may leave out, and how many are kept of a session. */
        const val MAX_SKIPPED = 1_000
        const val SKIPPED_MS = 30 * 86_400_000L
        private const val MAX_COUNT = 0xFFFF_FFFFL

        private fun step(root: Bytes, secret: ByteArray): Pair<Bytes, Bytes> =
            Mesh.hkdf(secret, root.raw, Mesh.label("ratchet"), 64).let { Bytes(it.copyOf(32)) to Bytes(it.copyOfRange(32, 64)) }
        /** The chain after this one, and the key of one message. */
        private fun next(chain: Bytes): Pair<Bytes, Bytes> = Bytes(Mesh.mac(chain.raw, byteArrayOf(2))) to Bytes(Mesh.mac(chain.raw, byteArrayOf(1)))
        private fun secret(one: ByteArray, two: ByteArray, ends: MeshEnds, opening: ByteArray) =
            Bytes(Mesh.hkdf(one + two, Mesh.DOMAIN.toByteArray(), Mesh.label("session") + ends.data + opening))
        fun id(ends: MeshEnds, opening: ByteArray) = Bytes(Mesh.hash("session-id", ends.data, opening).copyOf(8))

        /** Begins one with a device that hasn't been heard of. [ends] begins with this device. */
        fun begin(ends: MeshEnds, theirBox: Bytes, agree: (ByteArray) -> ByteArray, key: ByteArray = Mesh.random(32), ratchet: ByteArray = Mesh.random(32)): MeshRatchet {
            val opening = X25519.publicFromPrivate(key)
            val (root, sending) = step(secret(agree(theirBox.raw), Mesh.agree(key, theirBox.raw), ends, opening), Mesh.agree(ratchet, theirBox.raw))
            return MeshRatchet(id(ends, opening), Bytes(opening), root, Bytes(ratchet), Bytes(X25519.publicFromPrivate(ratchet)), theirBox, sending, null)
        }

        /** The other half of one that was begun by another device. [ends] begins with that one. */
        fun answer(ends: MeshEnds, opening: Bytes, theirBox: Bytes, myBox: Bytes, agree: (ByteArray) -> ByteArray) =
            MeshRatchet(id(ends, opening.raw), null, secret(agree(theirBox.raw), agree(opening.raw), ends, opening.raw), null, myBox, null, null, null)

        fun read(data: ByteArray): MeshRatchet {
            val from = MeshReader(data)
            if (from.byte() != 1) refuse(MeshFailure.Why.NEWER)
            val id = from.bytes(8); val root = from.bytes(32); val minePublic = from.bytes(32)
            val (opening, mine, theirs, sending, receiving) = List(5) { from.long(32).takeIf { it.isNotEmpty() }?.let(::Bytes) }
            return MeshRatchet(id, opening, root, mine, minePublic, theirs, sending, receiving, from.u32(), from.u32(), from.u32()).also { from.end() }
        }
    }
}
