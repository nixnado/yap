package com.yapdictate.android.core

import com.yapdictate.android.core.SealedPairing.ChallengeRequest
import com.yapdictate.android.core.SealedPairing.ChallengeResponse
import com.yapdictate.android.core.SealedPairing.FinishRequest
import com.yapdictate.android.core.SealedPairing.FinishResponse
import com.yapdictate.android.core.SealedPairing.Introduction
import com.yapdictate.android.core.SealedPairing.NotAuthentic
import com.yapdictate.android.core.SealedPairing.Phone
import com.yapdictate.android.core.SealedPairing.PrivateKey
import com.yapdictate.android.core.SealedPairing.Secrets
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.util.Base64
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** What `PhoneSyncPairV2.swift`, Yap for Mac's own code, answered a phone whose random numbers were these. */
private val vectors = SealedPairingTest::class.java.getResource("/sealed_pairing_vectors.txt")!!.readText().lines()
    .filter { it.isNotBlank() }.associate { it.substringBefore(' ') to it.substringAfter(' ') }
private fun vector(name: String) = vectors.getValue(name)
private fun run(from: Int) = ByteArray(32) { (from + it).toByte() }
private fun hex(text: String) = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
private fun b64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
private fun raw(text: String): ByteArray = Base64.getDecoder().decode(text)

class SealedPairingTest {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val pin = vector("pin")
    private val phone = Phone(PrivateKey(run(1)), PrivateKey(run(65)), run(129), run(193))
    private val challenge = json.decodeFromString<ChallengeResponse>(vector("challenge"))

    // ---------- the arithmetic, against the Mac ----------

    @Test fun x25519IsTheOneInRfc7748() {
        val alice = PrivateKey(run(77))
        val bob = PrivateKey(run(9))
        assertArrayEquals(alice.agree(bob.publicKey), bob.agree(alice.publicKey))
        // Section 5.2, the first round of the iterated test: 9 times 9.
        val nine = ByteArray(32).also { it[0] = 9 }
        assertArrayEquals(hex("422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079"), PrivateKey(nine).agree(nine))
    }

    @Test fun matchesTheMacByteForByte() {
        assertEquals(ChallengeRequest(vector("clientEphemeralPubKey"), vector("clientNonce"), vector("clientCommitment")), phone.request)
        assertEquals(vector("phonePubKey"), b64(PrivateKey(run(1)).publicKey))
        val mac = phone.verify(challenge, pin)
        assertEquals("the Mac showed the same number", vector("matchCode"), mac.matchCode)
        val grant = json.decodeFromString<YapSyncPairResponse>(String(mac.open(json.decodeFromString<FinishResponse>(vector("finish")))))
        assertEquals(vector("token"), grant.token)
        assertEquals("test-mac-id", grant.macId)
        assertEquals(challenge.macE2EEPubKey, grant.macE2EEPubKey)
    }

    @Test fun aWrongPinIsNoticedHere() {
        assertThrows(NotAuthentic::class.java) { phone.verify(challenge, "731905") }
        assertThrows(NotAuthentic::class.java) { phone.verify(challenge, "") }
    }

    /** Whatever somebody in between changes, the Mac's proof is for something else then. */
    @Test fun nothingInTheAnswerCanBeChanged() {
        val other = b64(PrivateKey(run(33)).publicKey)
        for (changed in listOf(
            challenge.copy(macEphemeralPubKey = other), challenge.copy(macE2EEPubKey = other), challenge.copy(macNonce = b64(run(5))),
            challenge.copy(macId = "another"), challenge.copy(macProof = b64(run(5))),
            // A key that makes every agreement come out as nothing.
            challenge.copy(macEphemeralPubKey = b64(ByteArray(32))), challenge.copy(macE2EEPubKey = b64(ByteArray(32))),
        )) assertThrows(changed.toString(), NotAuthentic::class.java) { phone.verify(changed, pin) }
        for (nonsense in listOf(
            challenge.copy(macNonce = ""), challenge.copy(macProof = "%%%"), challenge.copy(macE2EEPubKey = b64(ByteArray(31))),
            challenge.copy(macId = "x".repeat(257)),
        )) assertThrows(nonsense.toString(), SealedPairing.Malformed::class.java) { phone.verify(nonsense, pin) }
    }

    @Test fun theSealedAnswerOnlyOpensHere() {
        val sealed = raw(json.decodeFromString<FinishResponse>(vector("finish")).sealed)
        val stranger = Phone(PrivateKey(run(2)), PrivateKey(run(65)), run(129), run(193)).verify(challenge, pin)
        assertThrows("takes the phone's lasting key as well", NotAuthentic::class.java) { stranger.open(FinishResponse(b64(sealed))) }
        val mac = phone.verify(challenge, pin)
        for (i in listOf(0, 12, sealed.size - 1)) {
            val changed = sealed.copyOf().also { it[i] = (it[i].toInt() xor 1).toByte() }
            assertThrows(NotAuthentic::class.java) { mac.open(FinishResponse(b64(changed))) }
        }
        assertThrows(NotAuthentic::class.java) { mac.open(FinishResponse("")) }
    }

    @Test fun nothingSecretIsPrinted() {
        assertEquals("PrivateKey(redacted)", PrivateKey(run(1)).toString())
        assertEquals("Secrets(redacted)", Secrets(run(1), run(2), pin, run(3)).toString())
    }

    // ---------- the conversation ----------

    /** The Mac's half, the way `MacSession` does it, behind a socket. */
    private inner class PretendMac(val knows: String = pin, val isOld: Boolean = false, val approves: (String) -> Boolean = { true }) {
        val token = "c4".repeat(32)
        val lasting = PrivateKey()
        var macId = "mac-id"
        /** The id it says it has, once it's sealed. */
        var grantedId = "mac-id"
        val asked: MutableList<String> = Collections.synchronizedList(mutableListOf())
        val wire: MutableList<String> = Collections.synchronizedList(mutableListOf())
        val codes: MutableList<String> = Collections.synchronizedList(mutableListOf())
        val met: MutableList<Introduction> = Collections.synchronizedList(mutableListOf())
        /** A phone that hung up while the person at the Mac was still looking. */
        val hungUp = CountDownLatch(1)
        private var secrets: Secrets? = null
        private var commitment = ""
        private val socket = ServerSocket(0, 10, InetAddress.getByName("127.0.0.1"))
        private val http = LanHttp()
        val client = SealedPairingClient { http.send(it, "127.0.0.1", socket.localPort) }

        init {
            thread(isDaemon = true) {
                while (true) {
                    val connection = runCatching { socket.accept() }.getOrNull() ?: return@thread
                    connection.use { c ->
                        val input = c.getInputStream()
                        val head = ByteArrayOutputStream()
                        while (!head.toString().endsWith("\r\n\r\n")) head.write(input.read())
                        val size = Regex("(?i)content-length: (\\d+)").find(head.toString())!!.groupValues[1].toInt()
                        val body = String(input.readNBytes(size))
                        val path = head.toString().split(' ')[1]
                        asked += path
                        wire += body
                        val (status, answer) = answer(path, body)
                        c.soTimeout = 1
                        // Nothing more to read, or a connection that was cut: either way nobody's there.
                        val gone = try { input.read() == -1 } catch (e: SocketTimeoutException) { false } catch (e: IOException) { true }
                        if (gone) hungUp.countDown()
                        else runCatching { c.getOutputStream().write("HTTP/1.1 $status X\r\nContent-Length: ${answer.length}\r\nConnection: close\r\n\r\n$answer".toByteArray()) }
                        wire += answer
                    }
                }
            }
        }

        fun stop() = socket.close()

        private fun answer(path: String, body: String): Pair<Int, String> = when {
            isOld -> 404 to """{"error":"Not found"}"""
            path == SealedPairing.CHALLENGE_PATH -> {
                val request = json.decodeFromString<ChallengeRequest>(body)
                val ephemeral = PrivateKey()
                val theirs = raw(request.clientEphemeralPubKey)
                val nonce = SealedSync.randomBytes(32)
                val transcript = ByteArrayOutputStream().apply {
                    write("yap.phone-sync.pair.v2".toByteArray())
                    for (part in listOf(theirs, raw(request.clientNonce), raw(request.clientCommitment), ephemeral.publicKey, nonce, lasting.publicKey, macId.toByteArray())) {
                        write(ByteBuffer.allocate(4).putInt(part.size).array()); write(part)
                    }
                }.toByteArray()
                val made = Secrets(ephemeral.agree(theirs), lasting.agree(theirs), knows, transcript)
                secrets = made
                commitment = request.clientCommitment
                200 to json.encodeToString(ChallengeResponse(b64(ephemeral.publicKey), b64(nonce), b64(lasting.publicKey), macId, b64(made.proof("yap-pair-v2-mac"))))
            }
            else -> {
                val request = json.decodeFromString<FinishRequest>(body)
                val s = secrets!!
                assertArrayEquals(s.proof("yap-pair-v2-client"), raw(request.clientProof))
                val who = json.decodeFromString<Introduction>(String(s.open(raw(request.sealed), "to-mac", ByteArray(0))))
                met += who
                codes += s.matchCode(raw(who.clientReveal))
                if (!approves(codes.last())) 403 to """{"error":"Pairing was declined on this Mac"}"""
                else {
                    val grant = YapSyncPairResponse(token, "Mac", macId = grantedId, macE2EEPubKey = b64(lasting.publicKey))
                    200 to json.encodeToString(FinishResponse(b64(s.seal(json.encodeToString(grant).toByteArray(), "to-phone", lasting.agree(raw(who.phoneE2EEPubKey))))))
                }
            }
        }
    }

    private val identity = PrivateKey()
    private fun PretendMac.pair(with: String = pin, confirm: suspend (String) -> Boolean): Result<YapSyncPairResponse> =
        runBlocking { runCatching { client.pair(identity, with, "PHONE-1", "Test Phone", confirm) } }.also { stop() }

    @Test fun pairsWithoutAWordInTheClear() {
        val mac = PretendMac()
        val shown = mutableListOf<String>()
        assertEquals(mac.token, mac.pair { shown += it; true }.getOrThrow().token)
        assertEquals("the same on both", mac.codes, shown)
        assertEquals(Introduction("PHONE-1", "Test Phone", b64(identity.publicKey), mac.met.single().clientReveal), mac.met.single())
        assertEquals(listOf(SealedPairing.CHALLENGE_PATH, SealedPairing.FINISH_PATH), mac.asked)
        for (secret in listOf("\"$pin\"", mac.token, "Test Phone", "PHONE-1", "\"${shown.single()}\"")) assertFalse(secret, mac.wire.any { secret in it })
    }

    @Test fun aMacThatDoesntKnowThePinIsToldNothing() {
        for ((mac, typed) in listOf(PretendMac(knows = "000000") to pin, PretendMac() to "731905")) {
            val end = mac.pair(with = typed) { error("nothing to compare") }
            assertEquals(SealedPairingClient.WRONG_PIN, end.exceptionOrNull()?.message)
            assertEquals("no name, no proof", listOf(SealedPairing.CHALLENGE_PATH), mac.asked)
        }
    }

    @Test fun aNoOnTheMacEndsTheQuestionHere() {
        val startedAt = System.nanoTime()
        val end = PretendMac(approves = { false }).pair { delay(20_000); true }
        assertEquals(SealedPairingClient.DECLINED_THERE, end.exceptionOrNull()?.message)
        assertTrue(System.nanoTime() - startedAt < 10_000_000_000)
    }

    @Test fun aNoHereEndsTheQuestionOnTheMac() {
        val asked = CountDownLatch(1)
        val said = CountDownLatch(1)
        val mac = PretendMac(approves = { asked.countDown(); said.await(10, TimeUnit.SECONDS); Thread.sleep(200); true })
        val end = mac.pair { asked.await(10, TimeUnit.SECONDS); false }
        assertEquals(SealedPairingClient.DECLINED_HERE, end.exceptionOrNull()?.message)
        said.countDown()
        assertTrue("the phone hung up", mac.hungUp.await(10, TimeUnit.SECONDS))
    }

    @Test fun anOlderMacIsNeverSentThePinUnasked() {
        val mac = PretendMac(isOld = true)
        assertTrue(mac.pair { error("nothing to compare") }.exceptionOrNull() is PairingCantBeSealed)
        assertEquals(listOf(SealedPairing.CHALLENGE_PATH), mac.asked)
        assertFalse(mac.wire.any { pin in it })
    }

    @Test fun theMacHasToBeTheOneItSaidItWas() {
        val end = PretendMac().apply { grantedId = "another" }.pair { true }
        assertEquals(SealedTransport.NOT_BELIEVED, end.exceptionOrNull()?.message)
    }

    /** Someone who worked the PIN out talks to both as the other. Each side is then in an exchange of its own. */
    @Test fun someoneInBetweenIsGivenAwayByTheNumbers() {
        val shown = mutableListOf<String>()
        val macs = List(3) { PretendMac().also { m -> m.pair { shown += it; true } } }
        // One in ten thousand is the same by chance. Not all three.
        assertNotEquals(1, shown.toSet().size)
        assertEquals(shown, macs.flatMap { it.codes })
        assertTrue(shown.all { it.length == 4 })
    }
}
