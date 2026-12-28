package com.yapdictate.android.core

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Files that only Yap on this phone can read. The key is made in Android's keystore and never leaves
 * it, so a copy of the files is worth nothing anywhere else.
 */
internal class Vault(private val key: () -> SecretKey = ::phoneKey) {

    /** What's in [file], or null if there's no such file. Throws [Unreadable] if it isn't what was written there. */
    fun read(file: File): ByteArray? {
        if (!file.exists()) return null
        val bytes = file.readBytes()
        if (bytes.size < IV_BYTES + TAG_BITS / 8) throw Unreadable()
        return try {
            cipher(Cipher.DECRYPT_MODE, file, GCMParameterSpec(TAG_BITS, bytes, 0, IV_BYTES)).doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES)
        } catch (e: GeneralSecurityException) {
            throw Unreadable()
        }
    }

    /** All of it or none: what was there before stays until the new one is complete. */
    fun write(file: File, plain: ByteArray) {
        file.parentFile?.mkdirs()
        val cipher = cipher(Cipher.ENCRYPT_MODE, file, null)
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeBytes(cipher.iv + cipher.doFinal(plain))
        check(tmp.renameTo(file)) { "couldn't replace ${file.name}" }
    }

    class Unreadable : Exception("not readable")

    private fun cipher(mode: Int, file: File, iv: GCMParameterSpec?): Cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
        if (iv == null) init(mode, key()) else init(mode, key(), iv)
        // One person's file can't be passed off as another's.
        updateAAD(file.name.toByteArray())
    }

    private companion object {
        const val IV_BYTES = 12
        const val TAG_BITS = 128
        const val ALIAS = "yap-people"

        fun phoneKey(): SecretKey {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(
                    KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build()
                )
                generateKey()
            }
        }
    }
}
