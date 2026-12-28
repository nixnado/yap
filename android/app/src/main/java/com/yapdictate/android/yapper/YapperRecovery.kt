package com.yapdictate.android.yapper

import com.yapdictate.android.core.SealedSync
import com.yapdictate.android.yapper.YapperFailure.Why
import java.security.GeneralSecurityException
import java.text.Normalizer
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * The recovery kit: the only way back when every device is gone. Nobody else can reset an identity,
 * since there's nobody else. A port of `YapperRecovery.swift`, so a kit made on one opens on the other.
 *
 *   version 1 ‖ iterations (4) ‖ salt (16) ‖ nonce (12) ‖ ChaCha20-Poly1305 (seed ‖ share) ‖ tag (16)
 *
 *   key  PBKDF2-SHA256(passphrase, salt, iterations), then HKDF for domain/recovery-kit
 *   AAD  domain/recovery-kit ‖ everything before the nonce
 */
internal object YapperRecovery {
    /** Slow on purpose, for whoever finds the paper and tries passphrases. */
    private const val ITERATIONS = 600_000
    /** A kit that asks for less isn't one of alo's, and one that asks for much more would hang. */
    private val allowed = 100_000u..5_000_000u
    const val SHORTEST = 12
    private const val MAX_BYTES = 1_200
    private const val HEADER = 21
    private const val PREFIX = "yap-recovery-1:"
    private const val LETTERS = "abcdefghjkmnpqrstuvwxyz023456789"

    /** The same for every keyboard it's typed on. */
    private fun normal(passphrase: String): String = Normalizer.normalize(passphrase.trim(), Normalizer.Form.NFKC)

    fun isStrong(passphrase: String): Boolean = normal(passphrase).let { it.codePointCount(0, it.length) >= SHORTEST && it.codePoints().distinct().count() >= 6 }

    /** "k7mf-2xqd-…": 100 bits, without letters that look like others. */
    fun suggestion(): String = SealedSync.randomBytes(20).map { LETTERS[(it.toInt() and 0xFF) % LETTERS.length] }.joinToString("").chunked(4).joinToString("-")

    private fun key(passphrase: String, salt: ByteArray, iterations: Int): SecretKeySpec {
        // By hand: Java's own takes letters, and what it makes of those beyond ASCII isn't the same everywhere.
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(normal(passphrase).toByteArray(), "HmacSHA256")) }
        val block = mac.doFinal(salt + byteArrayOf(0, 0, 0, 1))
        val key = block.copyOf()
        repeat(iterations - 1) {
            mac.update(block)
            mac.doFinal(block, 0)
            for (i in key.indices) key[i] = (key[i].toInt() xor block[i].toInt()).toByte()
        }
        return SecretKeySpec(YapperId.derive(key, "recovery-kit"), "ChaCha20")
    }

    private fun cipher(mode: Int, key: SecretKeySpec, nonce: ByteArray, header: ByteArray) = Cipher.getInstance("ChaCha20-Poly1305").apply {
        init(mode, key, IvParameterSpec(nonce))
        updateAAD(YapperId.label("recovery-kit") + header)
    }

    /** Takes a moment: not for the main thread. */
    fun seal(root: YapperRoot, share: YapperShare, passphrase: String, salt: ByteArray = SealedSync.randomBytes(16), nonce: ByteArray = SealedSync.randomBytes(12)): ByteArray {
        if (!isStrong(passphrase)) fail(Why.WEAK_PASSPHRASE)
        val header = YapperWriter().byte(1).int(ITERATIONS.toUInt()).raw(salt).data
        return header + nonce + cipher(Cipher.ENCRYPT_MODE, key(passphrase, salt, ITERATIONS), nonce, header).doFinal(root.seed.raw + share.data)
    }

    /** Takes a moment: not for the main thread. */
    fun open(kit: ByteArray, passphrase: String): Pair<YapperRoot, YapperShare> {
        if (kit.size <= HEADER + 28 + YapperId.KEY_BYTES || kit.size > MAX_BYTES) fail(Why.MALFORMED)
        val from = YapperReader(kit)
        if (from.byte() != 1) fail(Why.NEWER)
        val iterations = from.int().takeIf { it in allowed } ?: fail(Why.MALFORMED)
        val salt = from.take(16)
        val nonce = from.take(12)
        val plain = try {
            cipher(Cipher.DECRYPT_MODE, key(passphrase, salt, iterations.toInt()), nonce, kit.copyOf(HEADER)).doFinal(from.rest())
        } catch (e: GeneralSecurityException) {
            fail(Why.WRONG_PASSPHRASE)
        }
        val root = YapperRoot(Bytes(plain.copyOf(YapperId.KEY_BYTES)))
        val share = YapperShare.read(plain.copyOfRange(YapperId.KEY_BYTES, plain.size))
        if (!share.card.isOf(root)) fail(Why.MALFORMED)
        return root to share
    }

    /** For a file or paper. Not a link: opening one must never lead to replacing an identity. */
    fun text(kit: ByteArray): String = PREFIX + YapperBase64.encode(kit)

    /** Spaces and line breaks don't matter: it may have been copied from a page. */
    fun kit(text: String): ByteArray? {
        if (text.length > 16_384) return null
        val joined = text.filterNot { it.isWhitespace() }
        val at = joined.indexOf(PREFIX).takeIf { it >= 0 } ?: return null
        return YapperBase64.decode(joined.substring(at + PREFIX.length).takeWhile { it.code < 128 && (it.isLetterOrDigit() || it == '-' || it == '_') })?.takeIf { it.size <= MAX_BYTES }
    }
}
