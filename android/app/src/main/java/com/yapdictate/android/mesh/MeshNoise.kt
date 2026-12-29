package com.yapdictate.android.mesh

import com.google.crypto.tink.subtle.X25519
import com.yapdictate.android.yapper.Bytes
import java.nio.ByteBuffer
import java.nio.ByteOrder

// The Noise Protocol Framework, revision 34, for one pattern: XX, over X25519, ChaCha20-Poly1305 and
// SHA-256, with secrets both sides have already mixed in where a "psk" modifier says.
//
//   -> psk, e
//   <- e, ee, s, es
//   -> s, se
//
// Chats talk Noise_XXpsk0: without the secret of the two, not even the first message can be opened.

/** ChaCha20-Poly1305 with a number that goes up. */
internal class NoiseCipher(private var key: ByteArray? = null) {
    var count = 0L; private set

    private fun nonce(count: Long): ByteArray = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putInt(0).putLong(count).array()

    fun seal(plain: ByteArray, associated: ByteArray = ByteArray(0)): ByteArray =
        key?.let { Mesh.seal(it, nonce(count), associated, plain).also { count++ } } ?: plain

    fun open(sealed: ByteArray, associated: ByteArray = ByteArray(0)): ByteArray =
        key?.let { Mesh.open(it, nonce(count), associated, sealed).also { count++ } } ?: sealed

    /** Another key made from this one, which can't be worked back. The last number there is, is for this. */
    fun rekey() { key = key?.let { Mesh.seal(it, nonce(-1L), ByteArray(0), ByteArray(32)).copyOf(32) } }
}

/** One handshake, used by one side. [agree] is X25519 with the private half of [staticPublic], wherever that's kept. */
internal class MeshNoise(
    private val isInitiator: Boolean, private val secrets: Map<Int, ByteArray>, prologue: ByteArray, private val staticPublic: ByteArray,
    private val agree: (ByteArray) -> ByteArray, private val ephemeral: ByteArray = Mesh.random(32),
) {
    /** The first thing that's sent, which isn't a secret. */
    val ephemeralPublic: ByteArray = X25519.publicFromPrivate(ephemeral)
    private var remoteEphemeral = ByteArray(0)
    var remoteStatic: Bytes = Bytes(ByteArray(0)); private set
    /** Unique to this handshake, and the same on both sides. */
    var hash: ByteArray; private set
    private var chain: ByteArray
    private var cipher = NoiseCipher()
    /** How many of the three messages there have been. */
    private var step = 0
    private val isMyTurn get() = step < 3 && (step % 2 == 0) == isInitiator

    init {
        val name = "Noise_XX${secrets.keys.sorted().joinToString("+") { "psk$it" }}_25519_ChaChaPoly_SHA256".toByteArray()
        hash = if (name.size <= 32) name.copyOf(32) else Mesh.sha(name)
        chain = hash
        mixHash(prologue)
    }

    private fun mixHash(data: ByteArray) { hash = Mesh.sha(hash, data) }

    private fun derive(input: ByteArray, count: Int): List<ByteArray> {
        val key = Mesh.mac(chain, input)
        return (1..count).runningFold(ByteArray(0)) { last, i -> Mesh.mac(key, last + i) }.drop(1)
    }

    private fun mixKey(input: ByteArray) { val (next, key) = derive(input, 2); chain = next; cipher = NoiseCipher(key) }

    private fun mixSecret(number: Int) {
        val (next, extra, key) = derive(secrets[number] ?: return, 3)
        chain = next; mixHash(extra); cipher = NoiseCipher(key)
    }

    private fun mixEphemeral(key: ByteArray) { mixHash(key); if (secrets.isNotEmpty()) mixKey(key) }
    private fun seal(plain: ByteArray): ByteArray = cipher.seal(plain, hash).also(::mixHash)
    private fun open(sealed: ByteArray): ByteArray = cipher.open(sealed, hash).also { mixHash(sealed) }

    fun write(payload: ByteArray): ByteArray {
        if (!isMyTurn) refuse(MeshFailure.Why.MALFORMED)
        val out = MeshWriter()
        if (step == 0) mixSecret(0)
        if (step < 2) { out.raw(ephemeralPublic); mixEphemeral(ephemeralPublic) }
        if (step == 1) mixKey(Mesh.agree(ephemeral, remoteEphemeral))
        // `es` for the responder, `se` for the initiator: one's own long-lived key either way.
        if (step > 0) { out.raw(seal(staticPublic)); mixKey(agree(remoteEphemeral)) }
        mixSecret(step + 1)
        out.raw(seal(payload))
        step++
        return out.data
    }

    /** The payload. A handshake that threw is over. */
    fun read(message: ByteArray): ByteArray {
        if (step >= 3 || isMyTurn) refuse(MeshFailure.Why.MALFORMED)
        val from = MeshReader(message)
        if (step == 0) mixSecret(0)
        if (step < 2) { remoteEphemeral = from.take(32); mixEphemeral(remoteEphemeral) }
        if (step == 1) mixKey(Mesh.agree(ephemeral, remoteEphemeral))
        if (step > 0) { remoteStatic = Bytes(open(from.take(48))); mixKey(Mesh.agree(ephemeral, remoteStatic.raw)) }
        mixSecret(step + 1)
        return open(from.rest()).also { step++ }
    }

    /** The keys of the link: what this side sends with, and what it receives with. */
    fun split(): Pair<NoiseCipher, NoiseCipher> {
        if (step != 3) refuse(MeshFailure.Why.MALFORMED)
        val (first, second) = derive(ByteArray(0), 2)
        return if (isInitiator) NoiseCipher(first) to NoiseCipher(second) else NoiseCipher(second) to NoiseCipher(first)
    }

    companion object { val LINK = Mesh.label("link") }
}
