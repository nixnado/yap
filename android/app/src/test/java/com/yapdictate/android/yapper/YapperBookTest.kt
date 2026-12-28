package com.yapdictate.android.yapper

import com.yapdictate.android.yapper.YapperFailure.Why
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rules of `YapperBook.swift`: who somebody is, and what two devices make of what each of them knows. */
class YapperBookTest {
    private fun root(n: Int) = YapperRoot(Bytes(ByteArray(32) { (n + it).toByte() }))
    private fun share(n: Int, name: String, revision: UInt = 1u, vararg moves: YapperMove) = YapperShare(YapperCard.make(root(n), name, revision = revision), moves.toList())
    private fun YapperBook.add(share: YapperShare, trust: YapperTrust = YapperTrust.LINK, at: Double = 10.0) = take(share, trust, null, at).first
    private fun why(what: () -> Unit): Why? = try { what(); null } catch (e: YapperFailure) { e.why }
    private val YapperBook.names get() = sorted.map { it.name }

    @Test fun aCardIsTakenOnce() {
        val (book, first) = YapperBook().take(share(1, "Ana"), YapperTrust.LINK, null, 1.0)
        assertTrue(first is Taken.Added)
        val (same, again) = book.take(share(1, "Ana"), YapperTrust.LINK, null, 2.0)
        assertTrue(again is Taken.Unchanged)
        assertSame(book, same)
        val (seen, scanned) = book.take(share(1, "Ana"), YapperTrust.SCANNED, null, 3.0)
        assertTrue(scanned is Taken.Updated)
        assertEquals(YapperTrust.SCANNED, seen.contacts.single().trust)
        // From a link afterwards they're still somebody you've met, and an older card doesn't undo a newer one.
        val (newer, _) = seen.take(share(1, "Ana B", 4u), YapperTrust.LINK, null, 4.0)
        assertEquals(listOf("Ana B"), newer.names)
        assertEquals(YapperTrust.SCANNED, newer.contacts.single().trust)
        assertEquals(listOf("Ana B"), newer.add(share(1, "Ana", 2u)).names)
    }

    @Test fun youArentYourOwnContact() = assertEquals(Why.YOURSELF, why { YapperBook().take(share(1, "Me"), YapperTrust.SCANNED, root(1).identityKey, 1.0) })

    @Test fun whoMovesTakesTheirPlaceWithThem() {
        val book = YapperBook().add(share(1, "Ana"), YapperTrust.VERIFIED).add(share(2, "Ben")).copy(teams = listOf(YapperTeam("T", "Kitchen", listOf(YapperId.id(root(1).identityKey)), 1.0)))
        val move = YapperMove.make(root(1), root(3), 100)
        val (next, taken) = book.take(share(3, "Ana", 1u, move), YapperTrust.LINK, null, 20.0)
        assertTrue(taken is Taken.Moved)
        assertEquals(listOf("Ana", "Ben"), next.names)
        val ana = next.contact(YapperId.id(root(1).identityKey))!!
        assertEquals(YapperId.id(root(3).identityKey), ana.id)
        assertEquals(YapperTrust.VERIFIED, ana.trust)
        assertEquals(listOf(ana.id), next.teams.single().members)
        // Whoever hands out the old card now may not be her.
        assertEquals(Why.ANOTHER_KEY, why { next.add(share(1, "Ana", 9u)) })
    }

    @Test fun twoDevicesComeToTheSame() {
        val both = YapperBook().add(share(1, "Ana"), at = 1.0).add(share(2, "Ben"), at = 1.0)
        val phone = both.verified(true, YapperId.id(root(1).identityKey), 5.0).add(share(4, "Dev"), at = 6.0)
        val mac = both.without(YapperId.id(root(2).identityKey), 7.0).add(share(1, "Ana B", 3u), at = 3.0)
        for (book in listOf(phone.merged(mac, null), mac.merged(phone, null))) {
            assertEquals(listOf("Ana B", "Dev"), book.names)
            assertEquals(YapperTrust.VERIFIED, book.contact(YapperId.id(root(1).identityKey))!!.trust)
        }
        // Added again after that, he's back, and stays.
        val again = phone.merged(mac, null).add(share(2, "Ben"), at = 9.0)
        assertEquals(listOf("Ana B", "Ben", "Dev"), again.merged(mac, null).names)
        assertEquals(listOf("Ana B", "Dev"), phone.merged(mac, root(2).identityKey).names)
    }

    @Test fun aNumberThatDidntMatchCountsOnBoth() {
        val ana = YapperId.id(root(1).identityKey)
        val book = YapperBook().add(share(1, "Ana"), YapperTrust.VERIFIED, 1.0)
        assertEquals(YapperTrust.LINK, book.merged(book.verified(false, ana, 2.0), null).contact(ana)!!.trust)
        assertEquals(Why.UNKNOWN, why { book.verified(true, "nobody", 1.0) })
    }

    /** This phone has no use for these, and the Mac would miss them. */
    @Test fun whatOnlyTheMacUsesIsPassedOn() {
        val ana = YapperId.id(root(1).identityKey)
        val book = YapperBook().add(share(1, "Ana"))
        val mac = book.copy(contacts = book.contacts.map { it.copy(avatar = YapperAvatar(Bytes(ByteArray(32)), 7u), voice = YapperVoiceLink(listOf("v"), 8u)) })
        val back = YapperHandoff.json.run { decodeFromString<YapperBook>(encodeToString(YapperBook.serializer(), book.merged(mac, null))) }
        assertEquals(7uL, back.contact(ana)!!.avatar!!.revision)
        assertEquals(listOf("v"), back.contact(ana)!!.voice!!.ids)
        assertNull(back.without(ana, 20.0).add(share(1, "Ana"), at = 30.0).contact(ana)!!.avatar!!.hash)
    }
}
