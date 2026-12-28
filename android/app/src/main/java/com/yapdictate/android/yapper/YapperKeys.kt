package com.yapdictate.android.yapper

import com.google.crypto.tink.subtle.Ed25519Sign
import com.google.crypto.tink.subtle.Ed25519Verify
import com.google.crypto.tink.subtle.X25519
import com.yapdictate.android.core.SealedSync
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.util.Base64

/**
 * alo ID: one person's identity on every device of theirs, without an account. It was called Yapper ID
 * before, and still is wherever devices talk to each other. A port of `YapperKeys.swift`, held to the
 * same vectors by `YapperIdTest` (`scripts/yapper-id-vectors.mjs`); the format can't change here alone.
 *
 *   seed    32 random bytes
 *   IK      Ed25519, from HKDF-SHA256(seed, salt: domain, info: domain/identity-sign)
 *   DK      X25519, the same with domain/discovery-agree
 *
 * Whoever has the seed is that person. It leaves this phone sealed for a paired Mac, or in a recovery
 * kit, and in no other way.
 */
internal object YapperId {
    const val DOMAIN = "yap.yapper-id.v1"
    const val KEY_BYTES = 32
    const val SIGNATURE_BYTES = 64

    fun label(purpose: String): ByteArray = "$DOMAIN/$purpose".toByteArray()

    fun derive(secret: ByteArray, purpose: String, context: ByteArray = ByteArray(0)): ByteArray =
        SealedSync.hkdf(secret, DOMAIN.toByteArray(), label(purpose) + context, KEY_BYTES)

    fun hash(purpose: String, vararg parts: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").run { update(label(purpose)); parts.forEach(::update); digest() }

    /** What alo calls somebody by: 32 hex digits made from their identity key. */
    fun id(identityKey: Bytes): String = hash("id", identityKey.raw).copyOf(16).hex()

    /** Whether [signature] is that of [key] over [message], for [purpose] and no other. */
    fun isSigned(message: ByteArray, signature: ByteArray, key: Bytes, purpose: String): Boolean {
        if (key.size != KEY_BYTES || signature.size != SIGNATURE_BYTES) return false
        return try {
            Ed25519Verify(key.raw).verify(signature, label(purpose) + message)
            true
        } catch (e: GeneralSecurityException) {
            false
        }
    }
}

/** Why a card, a link or a kit is not taken. */
class YapperFailure(val why: Why) : Exception(why.name) {
    enum class Why {
        MALFORMED,
        /** Made by a newer alo. */
        NEWER,
        /** The signature isn't that of the key it names. */
        NOT_AUTHENTIC,
        /** That's you. */
        YOURSELF,
        /** The same person with another key, or one they've moved on from, and nothing signed to say so. */
        ANOTHER_KEY,
        FULL,
        /** They aren't a contact any more. */
        UNKNOWN,
        NO_NAME,
        NO_ID,
        /** There's one here already. */
        ALREADY,
        LOCKED,
        /** The file is there and can't be opened. It's left as it is. */
        UNREADABLE,
        NOT_SAVED,
        WEAK_PASSPHRASE,
        /** Another passphrase, or a damaged kit: the two can't be told apart. */
        WRONG_PASSPHRASE,
    }
}

internal fun fail(why: YapperFailure.Why): Nothing = throw YapperFailure(why)

/** Bytes that are the same when they say the same. Written as base64, as Swift writes its `Data`. */
@Serializable(BytesAsBase64::class)
class Bytes(val raw: ByteArray) : Comparable<Bytes> {
    val size: Int get() = raw.size
    override fun equals(other: Any?) = other is Bytes && raw.contentEquals(other.raw)
    override fun hashCode() = raw.contentHashCode()
    override fun compareTo(other: Bytes): Int {
        for (i in 0 until minOf(size, other.size)) (raw[i].toInt() and 0xFF).compareTo(other.raw[i].toInt() and 0xFF).let { if (it != 0) return it }
        return size.compareTo(other.size)
    }
    /** Some of these are secret, so none of them is ever printed. */
    override fun toString() = "Bytes($size)"
}

internal object BytesAsBase64 : KSerializer<Bytes> {
    override val descriptor = PrimitiveSerialDescriptor("yapper.Bytes", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Bytes) = encoder.encodeString(Base64.getEncoder().encodeToString(value.raw))
    override fun deserialize(decoder: Decoder) = try { Bytes(Base64.getDecoder().decode(decoder.decodeString())) } catch (e: IllegalArgumentException) { throw SerializationException("not base64") }
}

internal fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }

/** All there is to being somebody. */
internal class YapperRoot(val seed: Bytes = Bytes(SealedSync.randomBytes(YapperId.KEY_BYTES))) {
    init { if (seed.size != YapperId.KEY_BYTES) fail(YapperFailure.Why.MALFORMED) }

    private val signing by lazy { YapperId.derive(seed.raw, "identity-sign") }
    val identityKey: Bytes by lazy { Bytes(Ed25519Sign.KeyPair.newKeyPairFromSeed(signing).publicKey) }
    val discoveryKey: Bytes by lazy { Bytes(X25519.publicFromPrivate(YapperId.derive(seed.raw, "discovery-agree"))) }

    fun sign(message: ByteArray, purpose: String): ByteArray = Ed25519Sign(signing).sign(YapperId.label(purpose) + message)

    override fun toString() = "YapperRoot(redacted)"
}

/** Big-endian. The same things are always the same bytes. */
internal class YapperWriter {
    private val out = ByteArrayOutputStream()
    val data: ByteArray get() = out.toByteArray()
    fun byte(value: Int) = apply { out.write(value) }
    fun raw(value: ByteArray) = apply { out.write(value) }
    fun raw(value: Bytes) = raw(value.raw)
    fun int(value: UInt) = raw(ByteBuffer.allocate(4).putInt(value.toInt()).array())
    fun long(value: Long) = raw(ByteBuffer.allocate(8).putLong(value).array())
    /** With its length, one byte, in front. */
    fun short(text: String) = apply { val bytes = text.toByteArray(); require(bytes.size < 256); byte(bytes.size); raw(bytes) }
}

internal class YapperReader(data: ByteArray) {
    private val from = ByteBuffer.wrap(data)
    val isAtEnd: Boolean get() = !from.hasRemaining()
    fun take(count: Int): ByteArray = if (from.remaining() < count) fail(YapperFailure.Why.MALFORMED) else ByteArray(count).also { from.get(it) }
    fun rest(): ByteArray = take(from.remaining())
    fun byte(): Int = take(1)[0].toInt() and 0xFF
    fun int(): UInt = ByteBuffer.wrap(take(4)).int.toUInt()
    fun long(): Long = ByteBuffer.wrap(take(8)).long
    fun short(): String {
        val bytes = take(byte())
        val text = String(bytes, Charsets.UTF_8)
        // One way of writing it only: what isn't text at all comes out as something else.
        return if (text.toByteArray().contentEquals(bytes)) text else fail(YapperFailure.Why.MALFORMED)
    }
}

/** For links: no padding, no spaces, and only the one way of writing it. */
internal object YapperBase64 {
    fun encode(data: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(data)
    fun decode(text: String): ByteArray? {
        if (text.isEmpty() || '=' in text) return null
        val data = try { Base64.getUrlDecoder().decode(text) } catch (e: IllegalArgumentException) { return null }
        return data.takeIf { encode(it) == text }
    }
}
