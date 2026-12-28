package com.yapdictate.android.yapper

import com.yapdictate.android.yapper.YapperFailure.Why
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** What an iPhone and a Mac make of an ID is what this phone makes of it, byte for byte. Everybody in here is made up. */
class YapperIdTest {
    private val golden = javaClass.getResource("/yapper_id_vectors.txt")!!.readText().lines().filter { '=' in it && !it.startsWith("#") }.associate { it.substringBefore('=') to it.substringAfter('=') }
    private fun bytes(name: String) = golden.getValue(name).chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun root(who: String) = YapperRoot(Bytes(bytes("${who}Seed")))
    private fun why(what: () -> Unit): Why? = try { what(); null } catch (e: YapperFailure) { e.why }

    @Test fun oneSeedIsTheSamePersonEverywhere() {
        val ada = root("ada")
        assertArrayEquals(bytes("adaIdentity"), ada.identityKey.raw)
        assertArrayEquals(bytes("adaDiscovery"), ada.discoveryKey.raw)
        assertEquals(golden["adaID"], YapperId.id(ada.identityKey))
    }

    @Test fun aCardFromAnIPhoneIsRead() {
        val card = YapperCard.read(bytes("adaCard"))
        assertEquals(listOf("Ada Lövelace", "Notes on engines — 牛", "AL", 2, 7u), listOf(card.name, card.line, card.monogram, card.color, card.revision))
        assertTrue(card.isOf(root("ada")))
        assertFalse(card.isOf(root("ben")))
        assertEquals(golden["badge"], card.badge.cells.joinToString("") { if (it) "1" else "0" })
    }

    /** Ed25519 signs the same thing the same way each time, so all of it can be compared. */
    @Test fun aCardMadeHereIsWhatAnIPhoneWouldHaveMade() {
        assertArrayEquals(bytes("adaCard"), YapperCard.make(root("ada"), " Ada Lövelace\n", "Notes on engines — 牛", 2, revision = 7u).data.raw)
        assertArrayEquals(bytes("benCard"), YapperCard.make(root("ben"), "Ben", revision = 1u).data.raw)
        assertArrayEquals(bytes("moved"), YapperMove.make(root("ada"), root("cat"), golden.getValue("at").toLong()).data.raw)
    }

    @Test fun nothingInACardCanBeChanged() {
        val card = bytes("adaCard")
        for (i in card.indices) assertNotNull("byte $i", why { YapperCard.read(card.copyOf().also { it[i] = (it[i].toInt() xor 1).toByte() }) })
        assertEquals(Why.NEWER, why { YapperCard.read(card.copyOf().also { it[0] = 2 }) })
        assertEquals(Why.MALFORMED, why { YapperCard.read(card.copyOf(80)) })
        assertEquals(Why.MALFORMED, why { YapperCard.read(ByteArray(0)) })
    }

    /** A name that hides something, or turns the text around it, isn't a name, whoever signed it. */
    @Test fun aNameIsWhatItLooksLike() {
        assertEquals("Ana Banerjee", YapperName.name("\u202E Ana\u200B Baner\u0007jee \n"))
        assertEquals("", YapperName.name(" \u200E\n "))
        assertEquals(48, YapperName.name("n".repeat(90)).length)
        // Not cut in the middle of a letter, and the same when it's done again.
        val long = YapperName.name("é️🇮🇳".repeat(40))
        assertTrue(long.toByteArray().size <= 96)
        assertEquals(long, YapperName.name(long))
        assertEquals("AB", YapperName.initials("ana  banerjee costa"))
        assertEquals("A", YapperName.initials("ana"))
        val ada = root("ada")
        val body = YapperWriter().byte(1).raw(ada.identityKey).raw(ada.discoveryKey).int(1u).byte(0).short("A").short("Ada\u202E").short("").data
        assertEquals(Why.MALFORMED, why { YapperCard.read(body + ada.sign(body, "card")) })
    }

    @Test fun aLinkIsReadUnderEitherName() {
        val link = golden.getValue("link")
        assertEquals(link, YapperShare.of(link).link)
        val web = YapperShare.of(link).webLink
        assertTrue(web.startsWith("https://yap.raj.how/id#"))
        for (it in listOf(web, web.replace("yap.raj.how", "alo.raj.how"), link.replace("yap://", "alo://"), " $link\n", web.replace("/id#", "/id/#"))) assertEquals("Ada Lövelace", YapperShare.of(it).card.name)
        for (it in listOf("https://example.com/id#abc", "http://yap.raj.how/id#abc", "https://yap.raj.how/ids#abc", "https://yap.raj.how.example.com/id#x", "https://a@yap.raj.how/id#x", "yap://people", "hello", null)) assertFalse("$it", YapperShare.isLink(it))
        // It's one of these, so nobody else opens it, and there's nothing in it.
        assertTrue(YapperShare.isLink("yap://id/nonsense"))
        assertEquals(Why.MALFORMED, why { YapperShare.of("yap://id/n=") })
        assertEquals(Why.NOT_AUTHENTIC, why { YapperShare.of(link.dropLast(3) + "AAA") })
    }

    @Test fun whoMovedSaysWhoTheyWere() {
        val share = YapperShare.read(bytes("movedShare"))
        assertEquals("Ada Lövelace", share.card.name)
        assertEquals(listOf(root("ada").identityKey), share.formerKeys)
        assertArrayEquals(bytes("movedShare"), share.data)
        // One that leads nowhere is no reason to believe anything.
        assertEquals(Why.NOT_AUTHENTIC, why { YapperShare.read(byteArrayOf('M'.code.toByte(), 1) + bytes("moved") + bytes("benCard")) })
    }

    @Test fun bothReadOutTheSameNumber() {
        val ada = root("ada").identityKey; val ben = root("ben").identityKey
        assertEquals(golden["safetyCode"], YapperSafetyCode.code(ada, ben))
        assertEquals(golden["safetyCode"], YapperSafetyCode.code(ben, ada))
    }

    @Test fun aKitFromAnIPhoneOpensHereAndTheOtherWayRound() {
        val passphrase = golden.getValue("passphrase")
        val (root, share) = YapperRecovery.open(bytes("recoveryKit"), "  $passphrase ")
        assertEquals(root("ada").seed, root.seed)
        assertEquals("Ada Lövelace", share.card.name)
        val made = YapperRecovery.seal(root, share, passphrase, salt = ByteArray(16) { (0x10 + it).toByte() }, nonce = ByteArray(12) { (0x30 + it).toByte() })
        assertArrayEquals(bytes("recoveryKit"), made)
        assertArrayEquals(made, YapperRecovery.kit("My kit:\n" + YapperRecovery.text(made).chunked(40).joinToString("\n") + " (keep it safe)"))
        assertEquals(Why.WRONG_PASSPHRASE, why { YapperRecovery.open(made, "correct horse batterz") })
        assertNull(YapperRecovery.kit("yap://id/abc"))
        assertFalse(YapperRecovery.isStrong("aaaaaaaaaaaaaaaa"))
        assertFalse(YapperRecovery.isStrong("short one"))
        assertTrue(YapperRecovery.isStrong(YapperRecovery.suggestion()))
    }

    @Test fun nothingSecretIsEverPrinted() {
        val ada = root("ada")
        val bundle = YapperBundle(ada.seed, YapperCard.read(bytes("adaCard")), emptyList(), YapperBook())
        for (text in listOf("$ada", "$bundle", "${ada.seed}")) assertFalse(text, "0102" in text || "Lövelace" in text || "1, 2" in text)
        if (YapperId.DOMAIN != "yap.yapper-id.v1") fail("the wire's name isn't ours to change")
    }
}
