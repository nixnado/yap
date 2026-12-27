package com.yapdictate.android.ghost

import com.yapdictate.android.core.SealedSync
import java.security.MessageDigest

/**
 * Ghost Mode on the air: what a phone that asks not to be recorded says to the ones around it. The
 * wire format is shared with Yap for iPhone and Mac, and can't change here alone.
 *
 *   frame   version (1) ‖ flags (1) ‖ nonce (16) ‖ 4 × tag (8), 50 bytes
 *   nonce   random, and new for every frame
 *   key     HKDF-SHA256(SHA-256(pairing token), salt: domain, info: "own-device")
 *   tag     the first 8 bytes of HMAC-SHA256(key, domain/own ‖ nonce)
 *
 * There are always four tags, and the ones there's no pairing for are random, so a frame doesn't
 * say how many devices someone has. Nothing in it says whose it is, and no two have anything in common.
 */
class GhostFrame internal constructor(val isActive: Boolean, internal val nonce: ByteArray, internal val tags: List<ByteArray>) {
    val bytes: ByteArray
        get() = byteArrayOf(VERSION, if (isActive) ACTIVE else 0) + nonce + tags.reduce(ByteArray::plus)

    companion object {
        const val BYTES = 50
        internal const val SLOTS = 4
        internal const val NONCE_BYTES = 16
        internal const val TAG_BYTES = 8
        internal const val DOMAIN = "yap.ghost.v1"
        private const val VERSION: Byte = 1
        /** Clear means that Ghost Mode is ending. */
        private const val ACTIVE: Byte = 1

        /** Null for anything that isn't a frame of this version. */
        fun parse(bytes: ByteArray): GhostFrame? {
            if (bytes.size != BYTES || bytes[0] != VERSION) return null
            val tagsAt = 2 + NONCE_BYTES
            return GhostFrame(
                isActive = bytes[1].toInt() and ACTIVE.toInt() != 0,
                nonce = bytes.copyOfRange(2, tagsAt),
                tags = List(SLOTS) { bytes.copyOfRange(tagsAt + it * TAG_BYTES, tagsAt + (it + 1) * TAG_BYTES) },
            )
        }
    }
}

/**
 * Your own devices: one key for each pairing this phone is in. A frame made with any of them stops
 * nothing here. Playing someone's frame back gains nobody anything, as only their own devices know it.
 */
class GhostKeyring(tokens: List<String>) {
    private val keys = tokens.distinct().map {
        val root = MessageDigest.getInstance("SHA-256").digest(it.toByteArray())
        SealedSync.hkdf(root, GhostFrame.DOMAIN.toByteArray(), "own-device".toByteArray(), 32)
    }

    /** One that nobody has seen before. Pairings beyond the fourth have no room in it. */
    fun frame(isActive: Boolean): GhostFrame =
        frame(isActive, SealedSync.randomBytes(GhostFrame.NONCE_BYTES)) { SealedSync.randomBytes(GhostFrame.TAG_BYTES) }

    internal fun frame(isActive: Boolean, nonce: ByteArray, filler: () -> ByteArray) =
        GhostFrame(isActive, nonce, List(GhostFrame.SLOTS) { slot -> keys.getOrNull(slot)?.let { tag(it, nonce) } ?: filler() })

    /** Whether [frame] is from a device paired with this one. Takes as long wherever two tags differ. */
    fun recognises(frame: GhostFrame): Boolean =
        keys.map { tag(it, frame.nonce) }.sumOf { own -> frame.tags.count { MessageDigest.isEqual(own, it) } } > 0

    private fun tag(key: ByteArray, nonce: ByteArray) =
        SealedSync.hmac(key, "${GhostFrame.DOMAIN}/own".toByteArray() + nonce).copyOf(GhostFrame.TAG_BYTES)

    override fun toString() = "GhostKeyring(redacted)"
}
