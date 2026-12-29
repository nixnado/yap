package com.yapdictate.android.mesh

import com.google.crypto.tink.subtle.X25519
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.Curves
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperDeviceKeys
import com.yapdictate.android.yapper.YapperDeviceKind
import com.yapdictate.android.yapper.YapperMeshKeys
import com.yapdictate.android.yapper.YapperRoot
import com.yapdictate.android.yapper.YapperTag
import com.yapdictate.android.yapper.hex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The bytes of chats, against vectors worked out without any of this code. An iPhone and a Mac are held to the same. */
class MeshVectorTest {
    private val golden = javaClass.getResource("/yap_mesh_vectors.txt")!!.readText().lines().filter { '=' in it && !it.startsWith("#") }.associate { it.substringBefore('=') to it.substringAfter('=') }
    private fun hex(text: String) = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun bytes(name: String) = hex(golden.getValue(name))
    private fun run(from: Int, count: Int) = ByteArray(count) { (from + it).toByte() }
    /** What the script calls `noiseSecret`: 32 bytes that count up. */
    private val noiseSecret = run(0x70, 32)
    /** What it calls `linkSecret`, from the two seeds as the script does it, and with nothing of what's tested here. */
    private val linkSecret: ByteArray by lazy {
        fun mac(key: ByteArray, message: ByteArray) = javax.crypto.Mac.getInstance("HmacSHA256").run { init(javax.crypto.spec.SecretKeySpec(key, "HmacSHA256")); doFinal(message) }
        fun hkdf(secret: ByteArray, domain: String, info: ByteArray) = mac(mac(domain.toByteArray(), secret), info + 1.toByte())
        val id = "yap.yapper-id.v1"; val mesh = "yap.mesh.v1"
        val (mine, theirs) = listOf(run(0x01, 32), run(0x81, 32)).map { hkdf(it, id, "$id/discovery-agree".toByteArray()) }
        val keys = listOf(mine, theirs).map { X25519.publicFromPrivate(it) }.sortedWith(java.util.Arrays::compareUnsigned)
        val pair = hkdf(X25519.computeSharedSecret(mine, X25519.publicFromPrivate(theirs)), id, "$id/contact-pair".toByteArray() + keys[0] + keys[1])
        hkdf(pair, mesh, "$mesh/link-psk".toByteArray())
    }
    private val clock = golden.getValue("at").toLong() * 1_000

    private fun keys(who: String) = YapperMeshKeys(
        YapperCard.read(bytes("${who}Card")), YapperDeviceCert.read(bytes("${who}Cert")), YapperDeviceKeys.read(bytes("${who}Device")), YapperRoot(Bytes(bytes("${who}Seed"))),
    )
    private val ada = keys("ada")
    private val ben = keys("ben")
    private fun agree(who: YapperMeshKeys): (ByteArray) -> ByteArray = { who.agree(it)!! }
    private fun why(what: () -> Unit): MeshFailure.Why? = try { what(); null } catch (e: MeshFailure) { e.why }

    /** On a phone that can't do it itself Tink does, and nobody may be able to tell. */
    @Test fun bothWaysOfDoingTheArithmeticAreTheSame() {
        assertEquals("this computer does it itself", Curves.Native to Curves.Native, Curves.signs to Curves.agrees)
        repeat(20) { n ->
            val seed = Mesh.random(32); val message = Mesh.random(n * 9); val key = com.google.crypto.tink.subtle.Ed25519Sign.KeyPair.newKeyPairFromSeed(seed).publicKey
            val signature = Curves.Tink.sign(seed, message)
            assertArrayEquals(signature, Curves.Native.sign(seed, message))
            val wrong = signature.copyOf().also { it[n] = (it[n].toInt() xor 4).toByte() }
            for (kind in listOf(Curves.Tink, Curves.Native)) assertEquals(listOf(true, false, false), listOf(kind.isSigned(key, signature, message), kind.isSigned(key, wrong, message), kind.isSigned(key, signature, message + 1)))
            val theirs = com.google.crypto.tink.subtle.X25519.publicFromPrivate(Mesh.random(32))
            assertArrayEquals(Curves.Tink.agree(seed, theirs), Curves.Native.agree(seed, theirs))
        }
        for (nothing in listOf(ByteArray(32), ByteArray(32).also { it[0] = 1 })) assertEquals(null to null, Curves.Tink.agree(Mesh.random(32), nothing) to Curves.Native.agree(Mesh.random(32), nothing))
    }

    @Test fun aCertificateMadeHereIsWhatAMacWouldHaveMade() {
        val made = YapperDeviceKeys.read(bytes("adaDevice")).certificate(YapperDeviceKind.IPHONE, YapperRoot(Bytes(bytes("adaSeed"))), clock / 1_000)
        assertArrayEquals(bytes("adaCert"), made.data.raw)
        assertTrue(made.isGood(ada.card.identityKey, clock / 1_000))
        assertFalse(made.isAuthentic(ben.card.identityKey))
        assertFalse(made.isGood(ada.card.identityKey, clock / 1_000 + 366 * 86_400))
        assertTrue(made.needsRenewal(clock / 1_000 + 306 * 86_400))
    }

    // From the cacophony vectors for Noise_XX_25519_ChaChaPoly_SHA256.
    private val s = listOf("e61ef9919cde45dd5f82166404bd08e38bceb5dfdfded0a34c8df7ed542214d1", "4a3acbfdb163dec651dfa3194dece676d437029c62a408b4c5ea9114246e4893").map(::hex)
    private val e = listOf("893e28b9dc6ca8d611ab664754b8ceb7bac5117349a4439a6b0569da977c464a", "bbdb4cdbd309f1a1f2e1456967fe288cadd6f712d65dc7b7793d5e63da6b375b").map(::hex)
    private val words = listOf("Ludwig von Mises", "Murray Rothbard", "F. A. Hayek", "Carl Menger").map { it.toByteArray() }

    private fun shake(secrets: Map<Int, ByteArray>, prologue: ByteArray, wire: List<ByteArray>): ByteArray {
        val (a, b) = List(2) { i -> MeshNoise(i == 0, secrets, prologue, com.google.crypto.tink.subtle.X25519.publicFromPrivate(s[i]), { Mesh.agree(s[i], it) }, e[i]) }
        for (i in 0..2) {
            val (from, to) = if (i % 2 == 0) a to b else b to a
            val message = from.write(words[i])
            wire.getOrNull(i)?.let { assertArrayEquals("message $i", it, message) }
            assertArrayEquals("message $i", words[i], to.read(message))
        }
        assertArrayEquals(a.hash, b.hash)
        val (send, _) = b.split(); val (_, receive) = a.split()
        val fourth = send.seal(words[3])
        wire.getOrNull(3)?.let { assertArrayEquals(it, fourth) }
        assertArrayEquals(words[3], receive.open(fourth))
        return a.hash
    }

    @Test fun noiseIsThePublishedOneAndTheGoldenOne() {
        assertEquals("c8e5f64e846193be2a834104c2a009868d6c9f3bd3c186299888b488b2f1f58e", shake(emptyMap(), "John Galt".toByteArray(), emptyList()).hex())
        assertEquals(golden["noiseHash"], shake(mapOf(0 to noiseSecret), MeshNoise.LINK, (1..4).map { bytes("noise$it") }).hex())
    }

    @Test fun noSecretIsWrittenDownWithTheVectors() {
        assertEquals(emptyList<String>(), golden.keys.filter { "secret" in it.lowercase() })
        assertArrayEquals(run(0x01, 32), bytes("adaSeed")); assertArrayEquals(run(0x81, 32), bytes("benSeed"))
    }

    @Test fun theSecretOfTheTwoAndItsHint() {
        for ((mine, theirs) in listOf(ada to ben, ben to ada)) {
            val candidate = MeshCandidate(theirs.card.identityKey, mine.pairKey(theirs.card)!!)
            assertArrayEquals(linkSecret, candidate.secret)
            assertArrayEquals(bytes("linkHint"), candidate.hint(com.google.crypto.tink.subtle.X25519.publicFromPrivate(e[0])))
        }
    }

    @Test fun anOp() {
        val op = MeshOp.read(bytes("op"))
        assertEquals(golden["opID"], op.id.raw.hex())
        assertEquals(golden["conversation"], op.conversation.raw.hex())
        assertEquals(op.conversation, Mesh.conversation(ben.card.identityKey, ada.card.identityKey))
        assertTrue(op.isSignedBy(ada.certificate))
        assertFalse(op.isSignedBy(ben.certificate))
        assertEquals("On my way — 牛" to null, MeshText.read(op.body).let { it.text to it.replyTo })
        assertEquals(3L to clock, op.number to MeshClock.millis(op.hlc))
        // Ed25519 signs the same thing the same way here, as Node does, so all of it can be compared.
        val made = MeshOp.make(MeshOp.TEXT, op.conversation, op.seq, op.hlc, 5, op.prev.reversed(), MeshText("On my way — 牛").body, ada, run(0xc0, 16))
        assertEquals(op, made)
        assertArrayEquals(bytes("strippedOp"), op.stripped().data.raw)
        assertEquals(op.id, op.stripped().id)
        assertTrue(op.stripped(MeshOp.EXPIRED).isSignedBy(ada.certificate))
        assertFalse("On my way" in String(op.stripped().data.raw, Charsets.ISO_8859_1))
        // Another body under the same signature.
        assertEquals(MeshFailure.Why.NOT_AUTHENTIC, why { MeshOp.read(op.data.raw.copyOf().also { it[it.size - 1] = (it.last().toInt() xor 1).toByte() }) })
    }

    @Test fun aRosterAReceiptAndAReset() {
        val roster = MeshRoster.read(bytes("roster"))
        assertEquals(listOf(MeshRoster.Entry(ada.certificate, false, MeshClock.hlc(clock))), roster.entries)
        assertEquals(MeshRoster.nextRevision(0, clock), roster.revision)
        assertEquals(roster.data, MeshRoster.make(roster.entries, roster.revision, ada).data)
        val receipt = MeshReceipt.read(bytes("receipt"))
        assertTrue(receipt.isSignedBy(ben.certificate) && !receipt.isSignedBy(ada.certificate))
        assertEquals(receipt.data, MeshReceipt.make(listOf(Bytes(bytes("firstEnvelopeID"))), clock, ben).data)
        val reset = MeshReceipt.readReset(bytes("reset"))
        assertTrue(reset.isSignedBy(ben.certificate))
        assertEquals(reset.data, MeshReceipt.reset(Bytes(bytes("sessionID")), Bytes(bytes("firstEnvelopeID")), clock, ben).data)
    }

    /** Node sealed the first for Ben, and the answer for Ada. */
    @Test fun aSessionBothWays() {
        val first = MeshEnvelope.read(bytes("firstEnvelope"))
        val ends = MeshEnds(ada.card.identityKey, ada.deviceId, ben.card.identityKey, ben.deviceId)
        assertEquals(golden["firstEnvelopeID"], first.id.raw.hex())
        assertEquals(golden["route"], first.route.raw.hex())
        assertTrue(first.isRoutedTo(ben.deviceId) && !first.isRoutedTo(ada.deviceId))
        assertEquals(ada.certificate, first.opening!!.certificate)
        // Ada's side makes the same bytes from the same keys.
        val content = MeshContent(MeshOp.read(bytes("op")), ada.certificate, null)
        val (sealed, mine) = MeshEnvelope.seal(content.data, MeshRatchet.begin(ends, ben.certificate.boxPublic, agree(ada), run(0x41, 32), run(0x51, 32)), ends, ada.certificate, clock)
        assertEquals(first.data, sealed.data)
        assertEquals(golden["sessionID"], mine.id.raw.hex())
        // Ben's side opens them.
        val theirs = MeshRatchet.answer(ends, first.opening.key, ada.certificate.boxPublic, ben.certificate.boxPublic, agree(ben))
        val opened = theirs.open(first.header, first.body, first.associated(ends), agree(ben)) { _, _ -> null }
        assertArrayEquals(content.data, MeshPadding.unpad(opened.plain))
        val second = MeshEnvelope.read(bytes("replyEnvelope"))
        assertNull(second.opening)
        val back = MeshEnds(ben.card.identityKey, ben.deviceId, ada.card.identityKey, ada.deviceId)
        val answer = MeshRatchet.read(mine.data).open(second.header, second.body, second.associated(back), agree(ada)) { _, _ -> null }
        val reply = MeshContent.read(MeshPadding.unpad(answer.plain)).op
        assertEquals("Bring the tripod" to golden["opID"], MeshText.read(reply.body).let { it.text to it.replyTo!!.raw.hex() })
        assertTrue(reply.isSignedBy(ben.certificate))
    }

    @Test fun messagesThatComeLateOrNeverAreNoTrouble() {
        val ends = MeshEnds(ada.card.identityKey, ada.deviceId, ben.card.identityKey, ben.deviceId)
        var a = MeshRatchet.begin(ends, ben.certificate.boxPublic, agree(ada))
        val sealed = (0 until 5).map { n -> a.seal(byteArrayOf(n.toByte())) { it }.also { a = it.next } }
        var b = MeshRatchet.answer(ends, a.opening!!, ada.certificate.boxPublic, ben.certificate.boxPublic, agree(ben))
        val kept = HashMap<Pair<Bytes, Long>, Bytes>()
        fun open(n: Int): Int = b.open(sealed[n].header, sealed[n].body, sealed[n].header.data, agree(ben)) { key, number -> kept[key to number] }.let { o ->
            b = MeshRatchet.read(o.next.data); o.skipped.forEach { kept[it.ratchet to it.number] = it.key }; o.used?.let { kept.remove(it.ratchet to it.number) }
            o.plain.single().toInt()
        }
        assertEquals(listOf(3, 0, 4, 2), listOf(3, 0, 4, 2).map(::open))
        assertEquals(1, kept.size)
        // The same one twice opens nothing, and changes nothing.
        val before = b
        assertEquals(MeshFailure.Why.NOT_AUTHENTIC, why { open(4) })
        assertEquals(before, b)
        assertEquals(1, open(1))
    }

    @Test fun contactsKnowEachOtherAndNobodyElseDoes() {
        val token = run(1, 8); val now = clock / 1_000
        val tags = YapperTag.tags(ada, listOf(ben.card), token, now)
        assertEquals(16, tags.size)
        assertEquals(listOf(ada.card), YapperTag.matches(tags, ben, listOf(ada.card), token, now + 500))
        assertEquals(emptyList<YapperCard>(), YapperTag.matches(tags, ben, listOf(ada.card), run(2, 8), now))
        assertEquals(emptyList<YapperCard>(), YapperTag.matches(tags, ben, listOf(ada.card), token, now + 3_600))
    }

    @Test fun aDeviceFromALaterAloIsLeftOutAndTheRestCounts() {
        val root = YapperRoot(Bytes(bytes("adaSeed"))); val at = clock / 1_000
        fun signed(kind: Int, by: YapperRoot = root): ByteArray {
            val body = ada.certificate.data.raw.copyOf(YapperDeviceCert.BYTES - 64).also { it[1] = kind.toByte(); it[2] = 0x55 }
            return body + by.sign(by.identityKey.raw + body, YapperDeviceCert.PURPOSE)
        }
        fun roster(later: ByteArray): ByteArray {
            val front = MeshWriter().byte(1).raw(ada.card.identityKey).u32(7).byte(2).raw(ada.certificate.data).byte(1).u64(at).raw(later).byte(1).u64(at).data
            return front + ada.signAsIdentity(front, "mesh-roster")
        }
        assertEquals(listOf(ada.deviceId), MeshRoster.read(roster(signed(9))).entries.map { it.device })
        assertEquals(MeshFailure.Why.NOT_AUTHENTIC, why { MeshRoster.read(roster(signed(9, YapperRoot(Bytes(bytes("benSeed")))))) })
        assertEquals(MeshFailure.Why.MALFORMED, why { MeshRoster.read(roster(signed(0))) })
        assertEquals(2, MeshRoster.read(roster(signed(4))).entries.size)
    }
}
