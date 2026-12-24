package com.yapdictate.android.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Pairing v2, the phone's half: how a phone and a Mac that share nothing but a six-digit code agree
 * on a token, with whoever is in between learning neither. A port of `YapPhoneSyncPairV2.swift`,
 * held by `SealedPairingTest` to what the Mac's own code answered. The wire format is Yap for Mac's.
 *
 *   1  phone → Mac   /v1/pair/challenge   ephemeral key, nonce, commitment to a second nonce
 *      Mac → phone                        ephemeral key, nonce, its own lasting key, id, macProof
 *   2  The phone checks macProof. Wrong: it stops, having sent nothing that is secret.
 *   3  phone → Mac   /v1/pair/finish      clientProof, and sealed: who it is, the second nonce
 *      Both show the match code, and a person says on both that it's the same.
 *      Mac → phone                        sealed: the token
 *
 *   transcript  domain ‖ everything in the two messages of step 1, each part with its length
 *   secret      X25519(ephemeral, ephemeral) ‖ X25519(phone's ephemeral, Mac's lasting key)
 *   pair key    PBKDF2-SHA256(secret ‖ PIN, salt: SHA256(transcript))
 *   match code  HKDF(secret, salt: SHA256(transcript), info: label ‖ second nonce) mod 10,000
 *
 * Somebody nearby can work out the PIN from the Mac's proof, given time, and stand in the middle.
 * Then the two match codes differ, and as the phone commits to the second nonce before it hears
 * from the Mac, there's one try at making them agree, at 1 in 10,000.
 */
internal object SealedPairing {
    const val CHALLENGE_PATH = "/v1/pair/challenge"
    const val FINISH_PATH = "/v1/pair/finish"
    private const val DOMAIN = "yap.phone-sync.pair.v2"
    private const val NONCE_BYTES = 32
    private const val MAX_MAC_ID_BYTES = 256
    /** Slow on purpose, for whoever tries all the PINs. */
    private const val ITERATIONS = 200_000
    private const val MAC_LABEL = "yap-pair-v2-mac"
    private const val PHONE_LABEL = "yap-pair-v2-client"
    private const val MATCH_LABEL = "yap-pair-v2-sas"

    /** The other side doesn't know the PIN, or isn't who it says. */
    class NotAuthentic : Exception("not authentic")
    /** What came isn't an answer to this at all. */
    class Malformed : Exception("malformed")

    // ---------- on the wire: bytes are base64 ----------

    @Serializable
    data class ChallengeRequest(val clientEphemeralPubKey: String, val clientNonce: String, val clientCommitment: String)

    @Serializable
    data class ChallengeResponse(
        val macEphemeralPubKey: String,
        val macNonce: String,
        /** The Mac's lasting key, the same for every phone. */
        val macE2EEPubKey: String,
        val macId: String,
        val macProof: String,
    )

    @Serializable
    data class FinishRequest(val macNonce: String, val clientProof: String, val sealed: String)

    @Serializable
    data class FinishResponse(val sealed: String)

    /** Who the phone is. Only ever sent sealed. */
    @Serializable
    data class Introduction(val deviceId: String, val deviceName: String, val phoneE2EEPubKey: String, val clientReveal: String)

    private val json = Json { ignoreUnknownKeys = true }

    // ---------- keys ----------

    /** An X25519 key of this phone's. Android does the arithmetic. */
    class PrivateKey(private val raw: ByteArray = SealedSync.randomBytes(32)) {
        init { if (raw.size != 32) throw Malformed() }

        /** The base point times the key: that's what the public half is. */
        val publicKey: ByteArray by lazy { agree(BASE_POINT) }

        /** Throws [NotAuthentic] for a key made to agree on nothing. */
        fun agree(theirs: ByteArray): ByteArray {
            if (theirs.size != 32) throw Malformed()
            val shared = try {
                KeyAgreement.getInstance("XDH").run {
                    val keys = KeyFactory.getInstance("XDH")
                    init(keys.generatePrivate(PKCS8EncodedKeySpec(PKCS8 + raw)))
                    doPhase(keys.generatePublic(X509EncodedKeySpec(X509 + theirs)), true)
                    generateSecret()
                }
            } catch (e: GeneralSecurityException) {
                throw NotAuthentic()
            }
            if (shared.all { it == 0.toByte() }) throw NotAuthentic()
            return shared
        }

        fun encoded(): String = b64(raw)
        override fun toString() = "PrivateKey(redacted)"

        companion object {
            /** What comes before the 32 bytes of an X25519 key in the two formats Java reads (RFC 8410). */
            private val PKCS8 = hex("302e020100300506032b656e04220420")
            private val X509 = hex("302a300506032b656e032100")
            private val BASE_POINT = ByteArray(32).also { it[0] = 9 }

            fun decoded(text: String): PrivateKey? = runCatching { PrivateKey(Base64.getDecoder().decode(text)) }.getOrNull()

            /** Not every phone from before Android 13 has X25519. */
            val isSupported: Boolean by lazy { runCatching { PrivateKey().publicKey }.isSuccess }

            private fun hex(text: String) = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        }
    }

    /** What both sides have after step 1. Never prints any of it. */
    class Secrets(shared: ByteArray, lasting: ByteArray, pin: String, private val transcript: ByteArray) {
        private val secret = shared + lasting
        private val salt = sha256(transcript)
        private val pairKey = stretch(secret + pin.toByteArray(), salt)

        fun proof(label: String) = SealedSync.hmac(pairKey, label.toByteArray() + transcript)

        /** [extra] is only there for the Mac's answer, which takes the phone's lasting key to open as well. */
        private fun messageKey(purpose: String, extra: ByteArray) =
            SecretKeySpec(SealedSync.hkdf(pairKey + extra, salt, "$DOMAIN/$purpose".toByteArray(), 32), "ChaCha20")

        /** The nonce, then what's sealed with it. */
        fun seal(plain: ByteArray, purpose: String, extra: ByteArray = ByteArray(0)): ByteArray {
            val nonce = SealedSync.randomBytes(12)
            return nonce + Cipher.getInstance("ChaCha20-Poly1305").run {
                init(Cipher.ENCRYPT_MODE, messageKey(purpose, extra), IvParameterSpec(nonce))
                updateAAD(transcript)
                doFinal(plain)
            }
        }

        fun open(sealed: ByteArray, purpose: String, extra: ByteArray): ByteArray {
            if (sealed.size < 12 + 16) throw NotAuthentic()
            return try {
                Cipher.getInstance("ChaCha20-Poly1305").run {
                    init(Cipher.DECRYPT_MODE, messageKey(purpose, extra), IvParameterSpec(sealed.copyOf(12)))
                    updateAAD(transcript)
                    doFinal(sealed, 12, sealed.size - 12)
                }
            } catch (e: GeneralSecurityException) {
                throw NotAuthentic()
            }
        }

        fun matchCode(reveal: ByteArray): String {
            val bytes = SealedSync.hkdf(secret, salt, MATCH_LABEL.toByteArray() + reveal, 8)
            return "%04d".format(java.util.Locale.ROOT, java.lang.Long.remainderUnsigned(ByteBuffer.wrap(bytes).long, 10_000L))
        }

        override fun toString() = "Secrets(redacted)"
    }

    /**
     * PBKDF2-HMAC-SHA256, for the one block of output that's needed. Java's own only takes a password
     * that is text, and this one starts with 64 bytes that aren't.
     */
    private fun stretch(password: ByteArray, salt: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(password, "HmacSHA256")) }
        val block = mac.doFinal(salt + byteArrayOf(0, 0, 0, 1))
        val key = block.copyOf()
        repeat(ITERATIONS - 1) {
            mac.update(block)
            mac.doFinal(block, 0)
            for (i in key.indices) key[i] = (key[i].toInt() xor block[i].toInt()).toByte()
        }
        return key
    }

    // ---------- the phone ----------

    /** The phone, before the Mac has answered. */
    class Phone(
        /** This phone's own key, the same for every Mac. */
        private val lasting: PrivateKey,
        private val ephemeral: PrivateKey = PrivateKey(),
        nonce: ByteArray = SealedSync.randomBytes(NONCE_BYTES),
        private val reveal: ByteArray = SealedSync.randomBytes(NONCE_BYTES),
    ) {
        val request = ChallengeRequest(b64(ephemeral.publicKey), b64(nonce), b64(sha256("$DOMAIN/commit".toByteArray() + reveal)))

        /** Throws unless whoever answered knows the PIN and holds the key it names. Takes a moment, on purpose. */
        fun verify(response: ChallengeResponse, pin: String): VerifiedMac {
            val macEphemeral = raw(response.macEphemeralPubKey, 32)
            val macLasting = raw(response.macE2EEPubKey, 32)
            val macNonce = raw(response.macNonce, NONCE_BYTES)
            val macId = response.macId.toByteArray()
            if (macId.size > MAX_MAC_ID_BYTES) throw Malformed()
            val transcript = ByteArrayOutputStream().apply {
                write(DOMAIN.toByteArray())
                for (part in listOf(
                    raw(request.clientEphemeralPubKey, 32), raw(request.clientNonce, NONCE_BYTES), raw(request.clientCommitment, 32),
                    macEphemeral, macNonce, macLasting, macId,
                )) {
                    write(ByteBuffer.allocate(4).putInt(part.size).array())
                    write(part)
                }
            }.toByteArray()
            val secrets = Secrets(ephemeral.agree(macEphemeral), ephemeral.agree(macLasting), pin, transcript)
            if (!MessageDigest.isEqual(secrets.proof(MAC_LABEL), raw(response.macProof, 32))) throw NotAuthentic()
            return VerifiedMac(response, secrets.matchCode(reveal), reveal, lasting, macLasting, secrets)
        }
    }

    /** The Mac, once it has shown that it knows the PIN. */
    class VerifiedMac(
        private val answer: ChallengeResponse,
        /** The Mac shows the same four digits, unless somebody is in between. */
        val matchCode: String,
        private val reveal: ByteArray,
        private val lasting: PrivateKey,
        private val macLasting: ByteArray,
        private val secrets: Secrets,
    ) {
        val macId: String get() = answer.macId
        val publicKey: String get() = answer.macE2EEPubKey

        fun finish(deviceId: String, deviceName: String): FinishRequest {
            val introduction = Introduction(deviceId, deviceName, b64(lasting.publicKey), b64(reveal))
            return FinishRequest(
                answer.macNonce, b64(secrets.proof(PHONE_LABEL)),
                b64(secrets.seal(json.encodeToString(introduction).toByteArray(), "to-mac")),
            )
        }

        fun open(response: FinishResponse): ByteArray =
            secrets.open(raw(response.sealed), "to-phone", extra = lasting.agree(macLasting))
    }

    private fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)
    private fun b64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    private fun raw(text: String, size: Int? = null): ByteArray {
        val bytes = try { Base64.getDecoder().decode(text) } catch (e: IllegalArgumentException) { throw Malformed() }
        if (size != null && bytes.size != size) throw Malformed()
        return bytes
    }
}
