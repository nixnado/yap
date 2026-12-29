package com.yapdictate.android.yapper

import com.google.crypto.tink.subtle.Ed25519Sign
import com.google.crypto.tink.subtle.Ed25519Verify
import com.google.crypto.tink.subtle.X25519
import java.security.GeneralSecurityException
import java.security.InvalidKeyException
import java.security.KeyFactory
import java.security.PrivateKey
import java.security.PublicKey
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.KeyAgreement

/**
 * The arithmetic behind every signature and every shared secret. Newer Androids do it themselves, dozens of times
 * faster than anything written in Java, which a long chat that's catching up can tell. Whether this one does, and
 * does it right, is tried once; elsewhere it's Tink, which gives the same bytes.
 */
internal object Curves {
    interface Kind {
        fun sign(seed: ByteArray, message: ByteArray): ByteArray
        fun isSigned(key: ByteArray, signature: ByteArray, message: ByteArray): Boolean
        /** Null for a key that agrees on nothing: anybody could have made that secret. */
        fun agree(mine: ByteArray, theirs: ByteArray): ByteArray?
    }

    object Tink : Kind {
        override fun sign(seed: ByteArray, message: ByteArray): ByteArray = Ed25519Sign(seed).sign(message)
        override fun isSigned(key: ByteArray, signature: ByteArray, message: ByteArray) = try { Ed25519Verify(key).verify(signature, message); true } catch (e: GeneralSecurityException) { false }
        override fun agree(mine: ByteArray, theirs: ByteArray): ByteArray? = try { X25519.computeSharedSecret(mine, theirs).takeIf(::isASecret) } catch (e: InvalidKeyException) { null }
    }

    object Native : Kind {
        private fun hex(text: String) = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        private val edPrivate = hex("302e020100300506032b657004220420"); private val edPublic = hex("302a300506032b6570032100")
        private val xPrivate = hex("302e020100300506032b656e04220420"); private val xPublic = hex("302a300506032b656e032100")
        private fun private(kind: String, front: ByteArray, raw: ByteArray): PrivateKey = KeyFactory.getInstance(kind).generatePrivate(PKCS8EncodedKeySpec(front + raw))
        private fun public(kind: String, front: ByteArray, raw: ByteArray): PublicKey = KeyFactory.getInstance(kind).generatePublic(X509EncodedKeySpec(front + raw))

        override fun sign(seed: ByteArray, message: ByteArray): ByteArray = Signature.getInstance("Ed25519").run { initSign(private("Ed25519", edPrivate, seed)); update(message); sign() }
        override fun isSigned(key: ByteArray, signature: ByteArray, message: ByteArray) =
            try { Signature.getInstance("Ed25519").run { initVerify(public("Ed25519", edPublic, key)); update(message); verify(signature) } } catch (e: GeneralSecurityException) { false }
        override fun agree(mine: ByteArray, theirs: ByteArray): ByteArray? = try {
            KeyAgreement.getInstance("XDH").run { init(private("XDH", xPrivate, mine)); doPhase(public("XDH", xPublic, theirs), true); generateSecret() }.takeIf { it.size == 32 && isASecret(it) }
        } catch (e: GeneralSecurityException) { null }
    }

    private fun isASecret(it: ByteArray) = it.any { b -> b != 0.toByte() }

    /** What this phone does itself, if it does it as it should. */
    val signs: Kind by lazy {
        val seed = ByteArray(32) { (it * 7 + 1).toByte() }; val message = "tried once".toByteArray(); val key = Ed25519Sign.KeyPair.newKeyPairFromSeed(seed).publicKey
        val good = Tink.sign(seed, message)
        if (works { Native.sign(seed, message).contentEquals(good) && Native.isSigned(key, good, message) && !Native.isSigned(key, good, message + 1) }) Native else Tink
    }
    val agrees: Kind by lazy {
        val mine = ByteArray(32) { (it * 5 + 3).toByte() }; val theirs = X25519.publicFromPrivate(ByteArray(32) { (it * 11 + 9).toByte() })
        if (works { Native.agree(mine, theirs).contentEquals(Tink.agree(mine, theirs)) && Native.agree(mine, ByteArray(32)) == null }) Native else Tink
    }

    private fun works(what: () -> Boolean) = try { what() } catch (e: Exception) { false }
    private operator fun ByteArray.plus(byte: Int) = this + byte.toByte()
}
