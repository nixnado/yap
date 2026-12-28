package com.yapdictate.android.yapper

import com.yapdictate.android.core.SealedPairing
import com.yapdictate.android.core.SealedSync
import com.yapdictate.android.yapper.YapperFailure.Why
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Everything another device of the same person needs to be them too. Only ever sealed. */
@Serializable
internal data class YapperBundle(
    val seed: Bytes, val card: YapperCard, val moves: List<YapperMove>, val book: YapperBook, val avatar: YapperAvatar? = null,
    /** Photos to be sent. This phone keeps none, so it asks for none and has none to give. */
    val wants: List<Bytes>? = null, val photos: List<Bytes>? = null,
) {
    val share: YapperShare get() = YapperShare(card, moves)
    /** Throws unless the seed is that of the card. */
    fun root(): YapperRoot = YapperRoot(seed).also { if (!card.isOf(it)) fail(Why.NOT_AUTHENTIC) }
    override fun toString() = "YapperBundle(redacted)"
}

/**
 * One alo ID on a phone and its paired Mac: `POST /v1/sync/yapper-id`, asked by the phone. A port of
 * `YapperHandoff.swift`.
 *
 * The seed is total impersonation, so it only goes over a pairing that's held to encryption, and is
 * sealed once more inside: HPKE in its authenticated mode (RFC 9180), from the lasting key of one device
 * to that of the other, as pairing proved them. The pairing's token doesn't open it.
 */
internal object YapperHandoff {
    const val PATH = "/v1/sync/yapper-id"
    const val NONCE_BYTES = 16

    enum class Direction(val code: Byte) { TO_MAC(1), TO_PHONE(2) }

    @Serializable
    enum class Operation {
        /** Who the Mac is, if anybody. */
        @SerialName("status") STATUS,
        /** Here's who I am. Somebody at the Mac has to say yes. */
        @SerialName("send") SEND,
        /** Who are you? The same. */
        @SerialName("fetch") FETCH,
        /** We're the same person already: here are my contacts, give me yours. */
        @SerialName("merge") MERGE,
        /** Bring the two in step. The Mac refuses rather than replace anybody. */
        @SerialName("auto") AUTOMATIC,
    }

    @Serializable data class Phone(val card: YapperCard? = null)
    @Serializable data class Standing(val digest: Bytes? = null, val wasErased: Boolean = false, val forgottenID: String? = null)
    @Serializable data class Envelope(val encapsulatedKey: Bytes, val ciphertext: Bytes)
    @Serializable data class Request(val operation: Operation, val nonce: Bytes, val envelope: Envelope? = null, val phone: Phone? = null)
    @Serializable data class Answer(val card: YapperCard? = null, val envelope: Envelope? = null, val standing: Standing? = null)

    /** Swift reads what isn't there as nothing, and insists on everything else. */
    val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }

    private fun info(direction: Direction, phone: ByteArray, mac: ByteArray, nonce: Bytes) = YapperId.label("handoff") + direction.code + phone + mac + nonce.raw

    fun seal(bundle: YapperBundle, direction: Direction, mine: SealedPairing.PrivateKey, theirs: ByteArray, nonce: Bytes, ephemeral: SealedPairing.PrivateKey = SealedPairing.PrivateKey()): Envelope {
        val toMac = direction == Direction.TO_MAC
        val info = info(direction, if (toMac) mine.publicKey else theirs, if (toMac) theirs else mine.publicKey, nonce)
        val shared = Hpke.shared(ephemeral.agree(theirs) + mine.agree(theirs), ephemeral.publicKey + theirs + mine.publicKey)
        return Envelope(Bytes(ephemeral.publicKey), Bytes(Hpke.cipher(Cipher.ENCRYPT_MODE, shared, info).doFinal(json.encodeToString(bundle).toByteArray())))
    }

    /** Throws unless the other device sealed it for this one, this way and for this request, and the seed in it is that of the card in it. */
    fun open(envelope: Envelope, direction: Direction, mine: SealedPairing.PrivateKey, theirs: ByteArray, nonce: Bytes): YapperBundle {
        val toMac = direction == Direction.TO_MAC
        val info = info(direction, if (toMac) theirs else mine.publicKey, if (toMac) mine.publicKey else theirs, nonce)
        val plain = try {
            val enc = envelope.encapsulatedKey.raw
            val shared = Hpke.shared(mine.agree(enc) + mine.agree(theirs), enc + mine.publicKey + theirs)
            Hpke.cipher(Cipher.DECRYPT_MODE, shared, info).doFinal(envelope.ciphertext.raw)
        } catch (e: GeneralSecurityException) {
            fail(Why.NOT_AUTHENTIC)
        } catch (e: SealedPairing.NotAuthentic) {
            fail(Why.NOT_AUTHENTIC)
        } catch (e: SealedPairing.Malformed) {
            fail(Why.NOT_AUTHENTIC)
        }
        return try { json.decodeFromString<YapperBundle>(String(plain)) } catch (e: SerializationException) { fail(Why.MALFORMED) }.also { it.root() }
    }

    /** The four digits both devices show, so that a yes is about this request and no other. */
    fun matchCode(nonce: Bytes, phone: ByteArray, mac: ByteArray): String =
        "%04d".format(Locale.ROOT, java.lang.Long.remainderUnsigned(ByteBuffer.wrap(YapperId.hash("handoff-code", phone, mac, nonce.raw)).long, 10_000L))
}

/** RFC 9180 with X25519, HKDF-SHA256 and ChaCha20-Poly1305, authenticated, for one message. */
private object Hpke {
    private val kem = "KEM".toByteArray() + byteArrayOf(0, 0x20)
    private val suite = "HPKE".toByteArray() + byteArrayOf(0, 0x20, 0, 1, 0, 3)
    private const val AUTHENTICATED: Byte = 2

    private fun extract(salt: ByteArray, suite: ByteArray, label: String, input: ByteArray) =
        // To HMAC no key and one of zeros are the same, and Java won't have the first.
        SealedSync.hmac(salt.ifEmpty { ByteArray(32) }, "HPKE-v1".toByteArray() + suite + label.toByteArray() + input)

    /** Up to one block of output: nothing here needs more. */
    private fun expand(key: ByteArray, suite: ByteArray, label: String, info: ByteArray, bytes: Int) =
        SealedSync.hmac(key, byteArrayOf(0, bytes.toByte()) + "HPKE-v1".toByteArray() + suite + label.toByteArray() + info + 1).copyOf(bytes)

    private fun ByteArray.ifEmpty(other: () -> ByteArray) = if (isEmpty()) other() else this

    fun shared(agreed: ByteArray, context: ByteArray): ByteArray = expand(extract(ByteArray(0), kem, "eae_prk", agreed), kem, "shared_secret", context, 32)

    fun cipher(mode: Int, shared: ByteArray, info: ByteArray): Cipher {
        val context = byteArrayOf(AUTHENTICATED) + extract(ByteArray(0), suite, "psk_id_hash", ByteArray(0)) + extract(ByteArray(0), suite, "info_hash", info)
        val secret = extract(shared, suite, "secret", ByteArray(0))
        return Cipher.getInstance("ChaCha20-Poly1305").apply {
            init(mode, SecretKeySpec(expand(secret, suite, "key", context, 32), "ChaCha20"), IvParameterSpec(expand(secret, suite, "base_nonce", context, 12)))
        }
    }
}
