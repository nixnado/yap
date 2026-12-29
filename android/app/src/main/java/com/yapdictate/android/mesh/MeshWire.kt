package com.yapdictate.android.mesh

import com.yapdictate.android.core.SealedSync
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperFailure
import com.yapdictate.android.yapper.agreed
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

// Chats between devices that are near each other, without a server. A port of YapMesh, which exists
// twice in Swift (ios/YapCore/Sources/YapMesh and native/Sources/yap-helper/Mesh). All three are held to
// the same vectors (scripts/yap-mesh-vectors.mjs), so the format can't change here alone.
//
//   op         what was said, by whom and after what: signed, and never changed
//   envelope   an op sealed for one device. Whoever carries it can read nothing of it
//   link       two devices that are in reach and have shown each other who they are

/** Why something of the chats wasn't done, or wasn't taken. */
class MeshFailure(val why: Why) : Exception(why.name) {
    enum class Why {
        MALFORMED, NEWER, NOT_AUTHENTIC, TOO_LARGE,
        /** Privacy Lock is on. Nothing was read, and nothing was changed. */
        LOCKED,
        NO_IDENTITY,
        /** The file or its key is there and can't be used. It's left as it is. */
        UNREADABLE,
        /** The chats here are those of another alo ID that was on this phone before. */
        NOT_YOURS,
        NOT_A_CONTACT, EMPTY, TOO_MANY_WAITING,
        /** It was deleted, taken back, or its time is over. */
        GONE, CLOSED,
    }
}

internal fun refuse(why: MeshFailure.Why): Nothing = throw MeshFailure(why)

/** What the alo ID code refuses is refused here as well, in the words of the chats. */
internal inline fun <T> fromCard(read: () -> T): T = try { read() } catch (e: YapperFailure) {
    refuse(when (e.why) { YapperFailure.Why.NEWER -> MeshFailure.Why.NEWER; YapperFailure.Why.NOT_AUTHENTIC -> MeshFailure.Why.NOT_AUTHENTIC; else -> MeshFailure.Why.MALFORMED })
}

internal object Mesh {
    const val DOMAIN = "yap.mesh.v1"
    /** The versions of all this that are spoken here. Compared before any envelope moves. */
    val VERSIONS = 2..2
    const val SIGNATURE = 64
    /** Numbers are kept below this: there's a sign, and room above for what comes after. */
    const val MAX_NUMBER = 1L shl 62

    fun label(purpose: String): ByteArray = "$DOMAIN/$purpose".toByteArray()
    fun sha(vararg parts: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").run { parts.forEach(::update); digest() }
    fun hash(purpose: String, vararg parts: ByteArray): ByteArray = sha(label(purpose), *parts)
    fun mac(key: ByteArray, message: ByteArray): ByteArray = SealedSync.hmac(key, message)
    fun random(count: Int): ByteArray = SealedSync.randomBytes(count)

    /** RFC 5869, for 32 or 64 bytes. */
    fun hkdf(input: ByteArray, salt: ByteArray, info: ByteArray, bytes: Int = 32): ByteArray {
        val key = mac(salt, input)
        val first = mac(key, info + 1)
        return if (bytes <= 32) first.copyOf(bytes) else first + mac(key, first + info + 2)
    }

    fun agree(mine: ByteArray, theirs: ByteArray): ByteArray = agreed(mine, theirs) ?: refuse(MeshFailure.Why.MALFORMED)

    private fun chacha(mode: Int, key: ByteArray, nonce: ByteArray, associated: ByteArray, data: ByteArray): ByteArray =
        Cipher.getInstance("ChaCha20-Poly1305").run {
            init(mode, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
            if (associated.isNotEmpty()) updateAAD(associated)
            doFinal(data)
        }

    fun seal(key: ByteArray, nonce: ByteArray, associated: ByteArray, plain: ByteArray): ByteArray = chacha(Cipher.ENCRYPT_MODE, key, nonce, associated, plain)
    fun open(key: ByteArray, nonce: ByteArray, associated: ByteArray, sealed: ByteArray): ByteArray {
        if (sealed.size < 16) refuse(MeshFailure.Why.NOT_AUTHENTIC)
        return try { chacha(Cipher.DECRYPT_MODE, key, nonce, associated, sealed) } catch (e: GeneralSecurityException) { refuse(MeshFailure.Why.NOT_AUTHENTIC) }
    }

    /** The chat of two people. The same on every device of both. */
    fun conversation(one: Bytes, other: Bytes): Bytes = listOf(one, other).sorted().let { (a, b) -> Bytes(hash("direct", a.raw, b.raw).copyOf(16)) }
    /** Where a person keeps what's only for their own devices: what's pinned, muted, deleted for them, and drafts. */
    fun privateLog(identity: Bytes) = Bytes(hash("private", identity.raw).copyOf(16))
}

internal operator fun ByteArray.plus(byte: Int): ByteArray = this + byte.toByte()

/** Big-endian. The same things are always the same bytes. */
internal class MeshWriter {
    private val out = ByteArrayOutputStream()
    val data: ByteArray get() = out.toByteArray()
    fun byte(value: Int) = apply { out.write(value) }
    fun raw(value: ByteArray) = apply { out.write(value) }
    fun raw(value: Bytes) = raw(value.raw)
    fun u16(value: Int) = byte(value shr 8).byte(value)
    fun u32(value: Long) = raw(ByteBuffer.allocate(4).putInt(value.toInt()).array())
    fun u64(value: Long) = raw(ByteBuffer.allocate(8).putLong(value).array())
    /** With its length, four bytes, in front. */
    fun long(value: ByteArray) = u32(value.size.toLong()).raw(value)
}

internal class MeshReader(data: ByteArray, from: Int = 0) {
    private val from = ByteBuffer.wrap(data, from, data.size - from)
    val left: Int get() = from.remaining()
    val isAtEnd: Boolean get() = left == 0
    fun take(count: Int): ByteArray = if (count < 0 || left < count) refuse(MeshFailure.Why.MALFORMED) else ByteArray(count).also { from.get(it) }
    fun bytes(count: Int) = Bytes(take(count))
    fun rest(): ByteArray = take(left)
    fun byte(): Int = take(1)[0].toInt() and 0xFF
    fun u16(): Int = byte() shl 8 or byte()
    fun u32(): Long = ByteBuffer.wrap(take(4)).int.toLong() and 0xFFFF_FFFFL
    fun u64(): Long = ByteBuffer.wrap(take(8)).long
    /** One that fits where it's kept. */
    fun bounded(): Long = u64().also { if (it !in 0 until Mesh.MAX_NUMBER) refuse(MeshFailure.Why.MALFORMED) }
    fun long(limit: Int): ByteArray = u32().let { if (it > limit) refuse(MeshFailure.Why.TOO_LARGE); take(it.toInt()) }
    fun end() { if (!isAtEnd) refuse(MeshFailure.Why.MALFORMED) }
}

/** Text, or a refusal: what isn't text at all would come out as something else. */
internal fun ByteArray.text(): String = String(this, Charsets.UTF_8).also { if (!it.toByteArray().contentEquals(this)) refuse(MeshFailure.Why.MALFORMED) }

/** What's sealed is filled up to one of five sizes first, so that its length says little. */
internal object MeshPadding {
    val SIZES = listOf(256, 1_024, 4_096, 16_384, 65_536)

    fun pad(content: ByteArray): ByteArray {
        val size = SIZES.firstOrNull { content.size + 4 <= it } ?: refuse(MeshFailure.Why.TOO_LARGE)
        return MeshWriter().long(content).data.copyOf(size)
    }

    fun unpad(padded: ByteArray): ByteArray {
        if (padded.size !in SIZES) refuse(MeshFailure.Why.MALFORMED)
        return MeshReader(padded).long(SIZES.last() - 4).also { if (!pad(it).contentEquals(padded)) refuse(MeshFailure.Why.MALFORMED) }
    }
}

/**
 * What came before what, on devices that were apart and whose clocks don't agree.
 *
 *   hlc    48 bits of milliseconds and 16 bits that count: what a person would call the time
 *   prev   what an op was written after: the truth of it
 *   depth  one more than the deepest of those
 *   t      max(hlc, the latest t among prev + 1): worked out by each device for itself, and the same on
 *          all of them, whatever way and in whatever order the ops came
 */
internal object MeshClock {
    /** How far the clock of somebody else may push this phone's own. */
    private const val MAX_LEAD = 600_000L

    fun hlc(millis: Long): Long = (if (millis in 1 until 4_398_046_511_104) millis else 0) shl 16
    fun millis(time: Long): Long = time ushr 16
    /** The time of an op that's made now, after [latest], the last one of its chat that's known here. */
    fun next(latest: Long?, now: Long): Long = if (latest == null) hlc(now) else maxOf(hlc(now), minOf(latest + 1, hlc(now + MAX_LEAD)))
    fun time(hlc: Long, after: List<Long>): Long = maxOf(hlc, after.maxOrNull()?.plus(1) ?: 0)
    fun depth(after: List<Long>): Long = (after.maxOrNull() ?: 0) + 1
}
