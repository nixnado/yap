package com.yapdictate.android.yapper

import com.yapdictate.android.core.MacAnswer
import com.yapdictate.android.core.SealedPairing
import com.yapdictate.android.core.Vault
import com.yapdictate.android.yapper.YapperFailure.Why
import com.yapdictate.android.yapper.YapperHandoff.Direction
import com.yapdictate.android.yapper.YapperHandoff.Operation
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.Base64
import javax.crypto.spec.SecretKeySpec

class YapperVaultTest {
    @get:Rule val folder = TemporaryFolder()
    private var locked = false
    private var now = 1_800_000_000_000L
    private fun vault(name: String = "yapper.sealed") = YapperVault(File(folder.root, name), Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }, { locked }) { now }.also { it.open() }
    private fun why(what: () -> Unit): Why? = try { what(); null } catch (e: YapperFailure) { e.why }
    private fun share(n: Int, name: String) = YapperShare(YapperCard.make(YapperRoot(Bytes(ByteArray(32) { (n + it).toByte() })), name, revision = 1u))

    @Test fun youAreStillYouNextTime() {
        val first = vault()
        assertNull(first.me.value!!.card)
        first.create("Ana Banerjee", "Kitchen and garden", 3)
        first.take(share(9, "Ben"), YapperTrust.SCANNED)
        val again = vault().me.value!!
        assertEquals(first.me.value, again)
        assertEquals(listOf("Ana Banerjee", "Kitchen and garden", 3), again.card!!.run { listOf(name, line, color) })
        assertEquals(listOf("Ben"), again.book.sorted.map { it.name })
        assertEquals(Why.ALREADY, why { vault().create("Somebody", "", 0) })
    }

    /** Being one of your devices begins when chats are switched on, and is over once this phone is somebody else. */
    @Test fun thisPhoneIsADeviceOnlyOnceItsAsked() {
        val v = vault()
        assertEquals(Why.NO_ID, why { v.meshKeys() })
        v.create("Ana", "", 0)
        val keys = v.meshKeys()
        assertTrue(keys.certificate.isGood(v.me.value!!.card!!.identityKey, now / 1_000))
        assertEquals(YapperDeviceKind.ANDROID, keys.certificate.kind)
        assertEquals("the same phone tomorrow", keys.certificate, vault().meshKeys().certificate)
        now += 320L * 86_400_000
        vault().meshKeys().certificate.let { assertEquals(keys.deviceId, it.deviceId); assertTrue(it.issuedAt > keys.certificate.issuedAt) }
        locked = true
        assertEquals(Why.LOCKED, why { v.meshKeys() })
        locked = false
        val other = YapperVault(File(folder.root, "other.sealed"), Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }, { false }) { now }.also { it.open(); it.create("Ana on the Mac", "", 0) }
        val again = vault().also { it.adopt(other.bundle()) }
        assertTrue("nobody can tell that it was this phone", again.meshKeys().deviceId != keys.deviceId)
    }

    @Test fun anotherNameIsStillTheSamePerson() {
        val v = vault()
        v.create("Ana", "", 0)
        val before = v.me.value!!.card!!
        v.edit("Ana", "", 0)
        assertEquals(before, v.me.value!!.card)
        v.edit("Bea", "", 1)
        val after = v.me.value!!.card!!
        assertEquals(before.id, after.id)
        assertEquals("B", after.monogram)
        assertTrue(after.revision > before.revision)
        assertEquals(Why.NO_NAME, why { v.edit(" ", "", 0) })
    }

    @Test fun underTheLockThereIsNobody() {
        val v = vault()
        v.create("Ana", "", 0)
        val file = File(folder.root, "yapper.sealed").readBytes()
        locked = true
        v.letGo()
        assertNull(v.me.value)
        v.open()
        assertNull(v.me.value)
        for (what in listOf<() -> Unit>({ v.create("Eve", "", 0) }, { v.edit("Eve", "", 0) }, { v.take(share(2, "Ben"), YapperTrust.LINK) }, { v.bundle() }, { v.kit("correct horse battery") }, { v.erase() }, { v.startOver() }, { v.preview(share(2, "Ben"), YapperTrust.LINK) }))
            assertEquals(Why.LOCKED, why(what))
        assertTrue(file.contentEquals(File(folder.root, "yapper.sealed").readBytes()))
        locked = false
        v.open()
        assertEquals("Ana", v.me.value!!.card!!.name)
    }

    @Test fun aFileThatCantBeReadIsNeverWrittenOver() {
        vault().create("Ana", "", 0)
        val file = File(folder.root, "yapper.sealed")
        file.writeBytes(file.readBytes().also { it[30] = (it[30].toInt() xor 1).toByte() })
        val v = vault()
        assertTrue(v.me.value!!.isUnreadable)
        assertEquals(Why.UNREADABLE, why { v.create("Eve", "", 0) })
        v.startOver()
        assertFalse(v.me.value!!.isUnreadable)
        assertEquals(1, folder.root.listFiles()!!.count { "unreadable" in it.name })
    }

    @Test fun nothingOnTheDiskCanBeRead() {
        vault().run { create("Ana Banerjee", "", 0); take(share(2, "Ben Costa"), YapperTrust.LINK) }
        val text = File(folder.root, "yapper.sealed").readText(Charsets.ISO_8859_1)
        for (word in listOf("Ana", "Ben", "seed", Base64.getEncoder().encodeToString("Ana Banerjee".toByteArray()).take(12))) assertFalse(word, word in text)
    }

    @Test fun aKitBringsYouBackAndSaysWhoYouWere() {
        val v = vault()
        v.create("Ana", "", 0)
        val kit = v.kit("correct horse battery")
        val id = v.me.value!!.card!!.id
        val other = vault("other.sealed")
        other.create("Somebody", "", 0)
        val was = other.me.value!!.card!!.identityKey
        other.take(share(2, "Ben"), YapperTrust.LINK)
        other.restore(kit, "correct horse battery")
        val me = other.me.value!!
        assertEquals(id, me.card!!.id)
        assertEquals("the contacts stay", listOf("Ben"), me.book.sorted.map { it.name })
        assertEquals("and those who knew the other one can follow", listOf(was), me.share!!.formerKeys)
        assertEquals("Ana", YapperShare.of(me.share!!.webLink).card.name)
    }

    // ---------- the Mac ----------

    private val phoneKey = SealedPairing.PrivateKey(ByteArray(32) { (0x51 + it).toByte() })
    private val macKey = SealedPairing.PrivateKey(ByteArray(32) { (0x71 + it).toByte() })
    private val asked = ArrayList<Operation>()

    /** What `YapperHandoffEngine.swift` does, with a vault of its own. [yes] is whoever sits at it. */
    private fun mac(theirs: YapperVault, yes: Boolean = true, refuse: Pair<Int, String>? = null) = fun(body: String): MacAnswer {
        if (refuse != null) return MacAnswer(refuse.first, body = """{"error":"No","code":"${refuse.second}"}""".toByteArray())
        val request = YapperHandoff.json.decodeFromString<YapperHandoff.Request>(body)
        asked += request.operation
        val given = request.envelope?.let { YapperHandoff.open(it, Direction.TO_MAC, macKey, phoneKey.publicKey, request.nonce) }
        fun answer(a: YapperHandoff.Answer) = MacAnswer(200, body = YapperHandoff.json.encodeToString(a).toByteArray())
        when (request.operation) {
            Operation.STATUS -> return answer(YapperHandoff.Answer(theirs.me.value!!.card, standing = YapperHandoff.Standing(Bytes(theirs.me.value!!.book.toString().toByteArray()))))
            Operation.SEND, Operation.FETCH -> { if (!yes) return MacAnswer(403, body = """{"error":"Declined","code":"not_allowed"}""".toByteArray()); given?.let(theirs::adopt) }
            Operation.MERGE -> theirs.merge(given!!)
            Operation.AUTOMATIC -> if (given != null) try { theirs.adoptIfNobody(given) } catch (e: YapperFailure) { return MacAnswer(409) }
        }
        return answer(YapperHandoff.Answer(envelope = YapperHandoff.seal(theirs.bundle(), Direction.TO_PHONE, macKey, phoneKey.publicKey, request.nonce)))
    }
    private fun client(mine: YapperVault, mac: (String) -> MacAnswer) = YapperMac(mine, { YapperPairing(phoneKey, macKey.publicKey) }) { body, _ -> mac(body) }
    private fun trouble(what: suspend () -> Unit): MacTrouble.Kind? = try { runBlocking { what() }; null } catch (e: MacTrouble) { e.kind }

    @Test fun thisPhoneBecomesWhoTheMacIs() = runBlocking {
        val mine = vault(); val theirs = vault("mac.sealed")
        theirs.create("Ana", "", 2); theirs.take(share(2, "Ben"), YapperTrust.SCANNED)
        val client = client(mine, mac(theirs))
        val who = client.look() as MacIs.Somebody
        assertEquals("Ana", who.card.name)
        client.use(who.card)
        assertEquals(theirs.me.value!!.card, mine.me.value!!.card)
        assertEquals(listOf("Ben"), mine.me.value!!.book.sorted.map { it.name })
        assertEquals(MacIs.Same, client.look())
        // Whoever was added on one is known to the other, and nothing goes over when there's nothing new.
        mine.take(share(3, "Cat"), YapperTrust.LINK)
        assertTrue(client.keepInStep())
        assertEquals(listOf("Ben", "Cat"), theirs.me.value!!.book.sorted.map { it.name })
        asked.clear()
        assertTrue(client.keepInStep())
        assertEquals(listOf(Operation.STATUS), asked)
        theirs.remove(share(2, "Ben").card.id); now += 1_000
        client.keepInStep()
        assertEquals(listOf("Cat"), mine.me.value!!.book.sorted.map { it.name })
    }

    @Test fun nobodyIsReplacedUnlessSomebodyAtTheMacSaysYes() = runBlocking {
        val mine = vault(); val theirs = vault("mac.sealed")
        mine.create("Ana", "", 0); theirs.create("Somebody else", "", 0)
        val before = mine.me.value!!.card!!
        val client = client(mine, mac(theirs, yes = false))
        assertEquals("Somebody else", (client.look() as MacIs.Another).card.name)
        assertFalse(client.keepInStep())
        assertEquals(MacTrouble.Kind.DIFFERENT, trouble { client.give() })
        assertEquals(MacTrouble.Kind.DECLINED, trouble { client.send {} })
        assertEquals(MacTrouble.Kind.DECLINED, trouble { client.fetch {} })
        assertEquals(before, mine.me.value!!.card)
        assertEquals("Somebody else", theirs.me.value!!.card!!.name)
        // With a yes, the digits are those both can work out, and it's this phone that's asked last.
        var digits = ""
        val received = client(mine, mac(theirs)).fetch { digits = it }
        assertEquals(4, digits.length)
        assertEquals(before, mine.me.value!!.card)
        client.accept(received)
        assertEquals("Somebody else", mine.me.value!!.card!!.name)
        assertEquals("those who knew you can follow", listOf(before.identityKey), mine.me.value!!.share!!.formerKeys)
    }

    @Test fun aMacThatIsNobodyIsGivenIt() = runBlocking {
        val mine = vault(); val theirs = vault("mac.sealed")
        mine.create("Ana", "", 0)
        val client = client(mine, mac(theirs))
        assertEquals(MacIs.NotYet, client.look())
        client.give()
        assertEquals(mine.me.value!!.card, theirs.me.value!!.card)
    }

    @Test fun aRefusalSaysWhatToDo() {
        val v = vault(); v.create("Ana", "", 0)
        fun kind(status: Int, code: String = "") = trouble { client(v, mac(v, refuse = status to code)).look() }
        assertEquals(MacTrouble.Kind.PAIR_AGAIN, kind(403, "disabled"))
        assertEquals(MacTrouble.Kind.MAC_LOCKED, kind(403, "privacy_locked"))
        assertEquals(MacTrouble.Kind.MAC_TOO_OLD, kind(404))
        assertEquals(MacTrouble.Kind.BUSY, kind(503, "busy"))
        assertEquals(MacTrouble.Kind.MAC_HAS_NONE, kind(503, "unavailable"))
        assertEquals(MacTrouble.Kind.MAC_ERASED, kind(410))
    }

    @Test fun whatWasSealedForSomebodyElseDoesntOpen() {
        val v = vault(); v.create("Ana", "", 0)
        val nonce = Bytes(ByteArray(16)); val other = SealedPairing.PrivateKey()
        val sealed = YapperHandoff.seal(v.bundle(), Direction.TO_MAC, phoneKey, macKey.publicKey, nonce)
        assertEquals("Ana", YapperHandoff.open(sealed, Direction.TO_MAC, macKey, phoneKey.publicKey, nonce).card.name)
        assertEquals(Why.NOT_AUTHENTIC, why { YapperHandoff.open(sealed, Direction.TO_MAC, other, phoneKey.publicKey, nonce) })
        assertEquals("from somebody else", Why.NOT_AUTHENTIC, why { YapperHandoff.open(sealed, Direction.TO_MAC, macKey, other.publicKey, nonce) })
        assertEquals("for another request", Why.NOT_AUTHENTIC, why { YapperHandoff.open(sealed, Direction.TO_MAC, macKey, phoneKey.publicKey, Bytes(ByteArray(16) { 1 })) })
        assertNotEquals(YapperHandoff.matchCode(nonce, phoneKey.publicKey, macKey.publicKey), YapperHandoff.matchCode(Bytes(ByteArray(16) { 1 }), phoneKey.publicKey, macKey.publicKey))
    }

    /** Sealed by the Mac's own code (`YapperHandoff.swift`, `YapperVault.swift`), for a phone with this key. */
    @Test fun whatTheMacsOwnCodeSealedOpensHere() {
        val lines = javaClass.getResource("/yapper_mac_sealed.txt")!!.readText().lines().filter { '=' in it && !it.startsWith("#") }.associate { it.substringBefore('=') to it.substringAfter('=') }
        val (key, text) = lines.getValue("macSealed").split(' ').map { Bytes(Base64.getDecoder().decode(it)) }
        val nonce = Bytes(ByteArray(16) { (0xc0 + it).toByte() })
        val golden = javaClass.getResource("/yapper_id_vectors.txt")!!.readText().lines().first { it.startsWith("handoffCode=") }.substringAfter('=')
        assertEquals(golden, YapperHandoff.matchCode(nonce, phoneKey.publicKey, macKey.publicKey))
        val v = vault()
        v.adoptIfNobody(YapperHandoff.open(YapperHandoff.Envelope(key, text), Direction.TO_PHONE, phoneKey, macKey.publicKey, nonce))
        val me = v.me.value!!
        assertEquals(listOf("Ada Lövelace", "Notes on engines — 牛", 2), me.card!!.run { listOf(name, line, color) })
        assertEquals(listOf("Ben" to YapperTrust.SCANNED, "Cat O’Hara" to YapperTrust.LINK), me.book.sorted.map { it.name to it.trust })
        assertEquals(listOf("Kitchen" to 2), me.book.teams.map { it.name to it.members.size })
        assertEquals(listOf("11111111-2222-3333-4444-555555555555"), me.book.sorted.first().voice!!.ids)
        assertEquals(1, me.book.removed.size)
        val answer = YapperHandoff.json.decodeFromString<YapperHandoff.Answer>(lines.getValue("answer"))
        assertEquals("Ada Lövelace", answer.card!!.name)
        assertEquals(32, answer.standing!!.digest!!.size)
        // For `idcheck open` in the other direction: what this phone would send, a kit and a link.
        System.getenv("YAPPER_OUT")?.let { out ->
            val request = YapperHandoff.Request(Operation.AUTOMATIC, nonce, YapperHandoff.seal(v.bundle(), Direction.TO_MAC, phoneKey, macKey.publicKey, nonce), YapperHandoff.Phone(me.card))
            File(out, "request.json").writeText(YapperHandoff.json.encodeToString(request))
            File(out, "kit.txt").writeText(YapperRecovery.text(v.kit("correct horse battery")))
            File(out, "link.txt").writeText(me.share!!.webLink)
        }
    }
}
