package com.yapdictate.android.mesh

import com.yapdictate.android.mesh.MeshBench.Device
import com.yapdictate.android.mesh.MeshBench.Person
import com.yapdictate.android.mesh.MeshBench.meet
import com.yapdictate.android.mesh.MeshBench.words
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperDeviceKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.random.Random

/** What becomes of a chat on devices that meet now and then. The same is asked of the iPhone and the Mac. */
class MeshRoomTest {
    @get:Rule val folder = TemporaryFolder()
    private val ada = Person("Ada"); private val ben = Person("Ben")
    private fun device(who: Person, vararg contacts: Person, kind: YapperDeviceKind = YapperDeviceKind.ANDROID) = Device(folder.root, who, contacts.toList(), kind = kind)
    private fun why(what: () -> Unit): MeshFailure.Why? = try { what(); null } catch (e: MeshFailure) { e.why }

    /**
     * Two people with two devices each write, change, delete, part and meet at random, their clocks up to two
     * days apart. Once everybody has met, all four have the same chat in the same order. `MESH_SEEDS` for a long run.
     */
    @Test fun allDevicesEndWithTheSameWhateverWasDone() {
        val seeds = System.getenv("MESH_SEEDS")?.toInt() ?: 120
        val pool = Executors.newFixedThreadPool(4)
        val problems = pool.invokeAll((0 until seeds).map { seed -> Callable { try { problem(Random(seed))?.let { "seed $seed: $it" } } catch (e: Throwable) { "seed $seed: $e ${e.stackTrace.firstOrNull { "Mesh" in it.className }}" } } }).mapNotNull { it.get() }
        pool.shutdown()
        assertEquals(emptyList<String>(), problems.take(5))
    }

    private fun problem(r: Random): String? {
        val people = listOf(Person("Ada"), Person("Ben"))
        val all = List(4) { i -> Device(folder.root, people[i / 2], listOf(people[1 - i / 2]), MeshBench.START + r.nextLong(-86_400_000, 86_400_000), if (i % 2 == 0) YapperDeviceKind.ANDROID else YapperDeviceKind.MAC) }
        fun other(i: Int) = people[1 - i / 2]
        var sent = 0
        repeat(r.nextInt(14, 34)) {
            val i = r.nextInt(4); val d = all[i]
            all.forEach { it.clock += r.nextLong(900_000) }
            val here = d.messages(other(i)).filter { it.body is MeshBody.Text }; val mine = here.filter { it.isMine }
            when (r.nextInt(16)) {
                in 0..5 -> d.say("$i.${sent++}", other(i), here.randomOrNull(r)?.id.takeIf { r.nextInt(4) == 0 })
                6 -> mine.randomOrNull(r)?.let { d.room.effects.edit(it.id, "${it.words}+$i") }
                7 -> mine.randomOrNull(r)?.let { d.room.effects.delete(it.id) }
                8, 9 -> here.randomOrNull(r)?.let { d.room.effects.react(it.id, listOf("👍", "❤️", "👨‍👩‍👧", null).random(r)) }
                10 -> d.info(other(i))?.let { d.room.effects.markRead(it.id) }
                11 -> d.reopen()
                else -> {
                    val with = all[(i + r.nextInt(1, 4)) % 4]
                    // Out of reach again before all was said, or with some of it lost.
                    val limit = if (r.nextBoolean()) Int.MAX_VALUE else r.nextInt(1, 30); val loss = if (r.nextBoolean()) 0.0 else r.nextDouble(0.3)
                    meet(d, with, limit) { r.nextDouble() < loss }
                }
            }
        }
        repeat(4) { for ((a, b) in (0..3).flatMap { a -> (a + 1..3).map { a to it } }.shuffled(r)) meet(all[a], all[b]) }
        fun seen(i: Int) = all[i].messages(other(i)).map { m -> Triple(m.id, m.words, m.reactions.map { it.emoji to (it.isMine == (i / 2 == 0)) }.sortedBy { it.toString() }) to (m.quote?.id to m.atMillis) }
        val order = all[0].order(other(0)); val seen = seen(0)
        if (seen.size != sent) return "${seen.size} of $sent"
        for (i in 0..3) {
            if (all[i].order(other(i)) != order) return "device $i has another order"
            if (seen(i) != seen) return "device $i shows something else"
            if (all[i].count("SELECT COUNT(*) FROM parked") != 0L) return "device $i still waits for something"
            if (all[i].count("SELECT COUNT(*) FROM messages WHERE mine = 1 AND state NOT IN (1, 3)") != 0L) return "device $i doesn't know that it arrived"
            // Nothing is ever sealed in vain.
            if (all[i].count("SELECT COUNT(*) FROM refusals") != 0L) return "device $i had something refused"
        }
        for (i in 0..2 step 2) if (all[i].messages(other(i)).map { it.isUnread to (it.state is MeshState.Read) } != all[i + 1].messages(other(i)).map { it.isUnread to (it.state is MeshState.Read) }) return "read on one of $i's devices and not on the other"
        all.forEach { it.close() }
        return null
    }

    @Test fun aMessageAndItsAnswer() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other)
        val first = phone.say("Are you coming?", ben)
        assertEquals(MeshState.Waiting(false), phone.messages(ben).single().state)
        meet(phone, other)
        assertTrue(phone.messages(ben).single().state is MeshState.Delivered)
        assertEquals(1, other.info(ada)!!.unread)
        other.say("On my way", ada, replyTo = first)
        other.room.effects.markRead(other.chat(ada))
        meet(phone, other)
        assertEquals(listOf("Are you coming?", "On my way"), phone.texts(ben))
        val (asked, answer) = phone.messages(ben)
        assertTrue(asked.state is MeshState.Read)
        assertEquals(MeshQuote(first, true, MeshBody.Text("Are you coming?")), answer.quote)
        assertEquals(0 to 1, other.info(ada)!!.unread to phone.info(ben)!!.unread)
    }

    /** Ada's phone never meets Ben's: Ada's Mac carries it, Ben's Mac takes it, and the ticks find their way back. */
    @Test fun fromMyPhoneToTheirsByWayOfTwoMacs() {
        val phone = device(ada, ben); val mac = device(ada, ben, kind = YapperDeviceKind.MAC)
        val theirMac = device(ben, ada, kind = YapperDeviceKind.MAC); val theirs = device(ben, ada, kind = YapperDeviceKind.IPHONE)
        for ((a, b) in listOf(phone to mac, theirMac to theirs, mac to theirMac, phone to mac, theirMac to theirs)) meet(a, b)
        phone.say("by way of two", ben)
        meet(phone, mac)
        assertEquals(MeshState.Waiting(true), phone.messages(ben).single().state)
        assertEquals(listOf("by way of two"), mac.texts(ben))
        meet(mac, theirMac); meet(theirMac, theirs)
        assertEquals(listOf("by way of two"), theirs.texts(ada))
        meet(theirMac, theirs); meet(mac, theirMac); meet(phone, mac)
        assertTrue(phone.messages(ben).single().state is MeshState.Delivered)
    }

    @Test fun aNewPhoneGetsAllOfItFromTheMac() {
        val mac = device(ada, ben, kind = YapperDeviceKind.MAC); val other = device(ben, ada)
        meet(mac, other)
        repeat(230) { mac.say("a$it", ben); if (it % 5 == 0) { meet(mac, other); other.say("b$it", ada) } }
        meet(mac, other)
        val phone = device(ada, ben)
        repeat(3) { meet(mac, phone) }
        assertEquals(276, phone.order(ben).size)
        assertEquals(mac.order(ben), phone.order(ben))
        // And it can go on from there, with somebody who had never heard of it.
        phone.say("from the phone", ben)
        meet(phone, other)
        assertEquals("from the phone", other.texts(ada).last())
        assertEquals(phone.order(ben), other.order(ada))
    }

    /** alo was deleted and installed again. The keys are those from before, and numbers don't begin again at one. */
    @Test fun aPhoneThatLostItsChatsIsntTakenForItsOldSelf() {
        val phone = device(ada, ben); val mac = device(ada, ben, kind = YapperDeviceKind.MAC); val other = device(ben, ada)
        for ((a, b) in listOf(phone to mac, phone to other, mac to other)) meet(a, b)
        repeat(5) { phone.say("$it", ben) }
        meet(phone, mac); meet(phone, other)
        phone.clock += 3_600_000
        phone.loseChats()
        assertEquals(emptyList<String>(), phone.texts(ben))
        phone.say("new here", ben)
        repeat(2) { for ((a, b) in listOf(phone to other, phone to mac, mac to other)) meet(a, b) }
        assertEquals(listOf("0", "1", "2", "3", "4", "new here"), other.texts(ada))
        assertEquals(phone.order(ben), other.order(ada))
        assertEquals(mac.order(ben), other.order(ada))
    }

    @Test fun editsReactionsAndDeleting() {
        val phone = device(ada, ben); val mac = device(ada, ben, kind = YapperDeviceKind.MAC); val other = device(ben, ada)
        val all = listOf(phone to mac, phone to other, mac to other)
        all.forEach { (a, b) -> meet(a, b) }
        val one = phone.say("at six", ben); val two = phone.say("a secret", ben)
        all.forEach { (a, b) -> meet(a, b) }
        phone.room.effects.edit(one, "at seven")
        mac.clock += 1_000; mac.room.effects.edit(one, "at eight")
        other.room.effects.react(one, "👍")
        assertEquals("only whoever wrote it may change it", MeshFailure.Why.GONE, why { other.room.effects.edit(one, "at nine") })
        assertEquals(MeshFailure.Why.GONE, why { other.room.effects.delete(two) })
        assertEquals("one character", MeshFailure.Why.MALFORMED, why { other.room.effects.react(one, "no") })
        mac.room.effects.delete(two)
        repeat(2) { all.forEach { (a, b) -> meet(a, b) } }
        for (d in listOf(phone, mac)) assertEquals(listOf("at eight", "(DELETED)"), d.texts(ben))
        assertEquals(listOf("at eight", "(DELETED)"), other.texts(ada))
        assertEquals(listOf(MeshReaction(false, "👍")), phone.messages(ben)[0].reactions)
        assertTrue(other.messages(ada)[0].editedAtMillis != null)
        // It's gone from what is kept of the op as well, on every device.
        for (d in listOf(phone, mac, other)) assertTrue(d.room.store.op(two)!!.first.isStripped)
        // An emoji this phone counts as several, as one from a later Unicode would be, is taken and doesn't stop what follows.
        other.room.change { other.room.write(MeshOp.REACTION, other.chat(ada), MeshAbout(one, "🧑🚀".toByteArray()).body, ada.card) }
        other.say("after it", ada)
        meet(phone, other)
        assertEquals(listOf("🧑🚀") to "after it", phone.messages(ben).let { m -> m[0].reactions.map { it.emoji } to m.last().words })
        other.room.effects.react(one, null)
        meet(phone, other)
        assertEquals(emptyList<MeshReaction>(), phone.messages(ben)[0].reactions)
    }

    @Test fun deletedForMeIsGoneOnMyDevicesAndStaysOnTheirs() {
        val phone = device(ada, ben); val mac = device(ada, ben, kind = YapperDeviceKind.MAC); val other = device(ben, ada)
        val all = listOf(phone to mac, phone to other, mac to other)
        all.forEach { (a, b) -> meet(a, b) }
        val id = other.say("for both", ada)
        val unsent = phone.say("not sent yet", ben)
        phone.room.effects.hide(unsent)
        all.forEach { (a, b) -> meet(a, b) }
        phone.room.effects.hide(id)
        repeat(2) { all.forEach { (a, b) -> meet(a, b) } }
        assertEquals(emptyList<String>(), phone.texts(ben) + mac.texts(ben))
        assertEquals("what was sent still arrives", setOf("for both", "not sent yet"), other.texts(ada).toSet())
    }

    @Test fun pinnedMutedAndClearedGoToOnesOwnDevicesAndNobodyElse() {
        val phone = device(ada, ben); val mac = device(ada, ben, kind = YapperDeviceKind.MAC); val other = device(ben, ada)
        meet(phone, mac); meet(phone, other)
        phone.say("hello", ben)
        phone.room.effects.setPinned(phone.chat(ben), true); phone.room.effects.setMuted(phone.chat(ben), true)
        meet(phone, mac); meet(phone, other)
        assertEquals(true to true, mac.info(ben)!!.let { it.isPinned to it.isMuted })
        assertEquals(false to false, other.info(ada)!!.let { it.isPinned to it.isMuted })
        assertEquals(0L, other.room.db.int("SELECT COUNT(*) FROM ops WHERE kind = ${MeshOp.PRIVATE}"))
        mac.room.effects.clear(mac.chat(ben))
        meet(phone, mac)
        assertEquals(emptyList<String>(), phone.texts(ben))
        other.say("still there?", ada)
        meet(phone, other)
        assertEquals("it comes back with the next message", listOf("still there?"), phone.texts(ben))
    }

    @Test fun whatARemovedDeviceWritesAfterwardsCountsForNothing() {
        val phone = device(ada, ben); val lost = device(ada, ben, kind = YapperDeviceKind.IPHONE); val other = device(ben, ada)
        for ((a, b) in listOf(phone to lost, phone to other, lost to other)) meet(a, b)
        lost.say("before", ben); meet(lost, other)
        phone.clock += 60_000
        phone.room.removeDevice(lost.keys.deviceId)
        lost.clock += 120_000
        lost.say("after", ben); meet(lost, other)
        meet(phone, other)
        assertEquals(listOf("before"), other.texts(ada))
        assertTrue(other.room.isRemoved(lost.keys.deviceId))
        // And nothing more is sealed for it.
        other.say("only for the phone", ada)
        assertEquals(0L, other.room.db.int("SELECT COUNT(*) FROM envelopes WHERE for_device = ?1 AND bytes IS NOT NULL", lost.keys.deviceId))
        meet(phone, lost)
        assertTrue(lost.room.isRemoved)
    }

    @Test fun nobodyElsesPostIsTaken() {
        val cat = Person("Cat")
        val phone = device(ada, ben, cat); val other = device(ben, ada, cat); val third = device(cat, ada, ben)
        for ((a, b) in listOf(phone to other, phone to third, other to third)) meet(a, b)
        phone.say("for Ben only", ben)
        meet(phone, third)
        assertEquals(0L, third.room.db.int("SELECT COUNT(*) FROM envelopes WHERE bytes IS NOT NULL"))
        assertEquals(emptyList<MeshChat>(), third.room.store.chats())
        // Cat says it's from Ada. It isn't signed by her.
        val stranger = Device(folder.root, cat, listOf(ben)); meet(stranger, other)
        assertEquals(emptyList<String>(), other.texts(ada))
    }

    /** The store of the other device is from an older copy of itself: its ratchet has gone back, and what comes can't be opened. */
    @Test fun whatCantBeOpenedIsSealedAnew() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other)
        phone.say("one", ben); meet(phone, other); other.say("two", ada); meet(phone, other)
        other.room.db.run("DELETE FROM sessions"); other.room.db.run("DELETE FROM skipped_keys")
        phone.say("three", ben)
        repeat(2) { meet(phone, other) }
        assertEquals(listOf("one", "two", "three"), other.texts(ada))
        assertTrue(phone.messages(ben).last().state is MeshState.Delivered)
    }

    @Test fun afterAMonthTheSenderSealsAgain() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other)
        phone.say("patience", ben)
        for (d in listOf(phone, other)) { d.clock += 31 * 86_400_000L; d.room.tidy() }
        meet(phone, other)
        assertEquals(listOf("patience"), other.texts(ada))
    }

    // ---------- Privacy Lock, and what's on the disk ----------

    @Test fun nothingIsKeptThatCameWhenTheLockWentOn() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other)
        phone.isLocked = true
        assertEquals(MeshFailure.Why.LOCKED, why { phone.say("no", ben) })
        other.say("while locked", ada)
        assertEquals(MeshFailure.Why.LOCKED, why { meet(phone, other) })
        phone.isLocked = false
        assertEquals(emptyList<String>(), phone.texts(ben))
        meet(phone, other)
        assertEquals("it comes once the lock is off", listOf("while locked"), phone.texts(ben))
    }

    private fun Device.sessions() = room.db.all("SELECT id, state_sealed FROM sessions ORDER BY id") { it.blob(0) to it.blob(1) }

    @Test fun nothingIsKeptWhicheverMomentTheLockComesOnIn() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other)
        var moments = 0
        for (moment in 1..20) {
            val text = "at moment $moment"; other.say(text, ada)
            var asked = 0; var isTaking = false
            val before = phone.texts(ben); val sessions = phone.sessions()
            phone.asked = { if (isTaking && ++asked == moment) phone.isLocked = true }
            val why = why { meet(phone, other) { isTaking = it is MeshFrame.Envelope; false } }
            phone.asked = {}; phone.isLocked = false
            if (why == null) { assertEquals(text, phone.texts(ben).last()); break }
            moments++
            assertEquals(MeshFailure.Why.LOCKED, why)
            assertEquals("moment $moment", before, phone.texts(ben))
            assertEquals(sessions, phone.sessions())
            meet(phone, other)
            assertEquals("and it isn't lost", text, phone.texts(ben).last())
        }
        assertEquals("before it's opened, once it is, and before it's kept", 3, moments)
    }

    @Test fun noWordAndNoNameIsInTheClearAndWhatsDeletedIsGone() {
        val zoe = Person("Zoe Quillfeather"); val phone = device(ada, zoe); val other = device(zoe, ada)
        meet(phone, other)
        val id = phone.say("the marmalade is under the stairs", zoe)
        phone.say("quite", zoe, id); phone.room.effects.react(id, "👍")
        val sealed = phone.room.db.first("SELECT signed_sealed FROM ops WHERE id = ?1", id) { it.blob(0) }!!
        fun disk() = String(phone.path.readBytes(), Charsets.ISO_8859_1)
        for (word in listOf("marmalade", "Quillfeather", "quite")) assertFalse(word, word in disk())
        assertTrue(String(sealed.raw, Charsets.ISO_8859_1) in disk())
        phone.room.effects.delete(id)
        assertFalse("not even what was sealed", String(sealed.raw, Charsets.ISO_8859_1) in disk())
    }

    @Test fun somebodyElsesChatsAreLeftAlone() {
        val phone = device(ada, ben); phone.say("mine", ben)
        val key = Mesh.random(32); val file = folder.newFile("other.db").also { it.delete() }
        MeshStore(TestDb(file, key), ada.identity, MeshBench.START).db.close()
        assertEquals(MeshFailure.Why.NOT_YOURS, why { MeshStore(TestDb(file, key), ben.identity, MeshBench.START) })
        assertEquals(MeshFailure.Why.UNREADABLE, why { MeshStore(TestDb(file, Mesh.random(32)), ada.identity, MeshBench.START) })
        TestDb(file, key).run { execute("PRAGMA user_version = 9"); close() }
        assertEquals(MeshFailure.Why.NEWER, why { MeshStore(TestDb(file, key), ada.identity, MeshBench.START) })
    }

    @Test fun screenshotsAreOffUntilBothAllowThem() {
        val phone = device(ada, ben); val other = device(ben, ada)
        meet(phone, other); phone.say("look", ben); meet(phone, other)
        assertFalse(phone.info(ben)!!.allowsScreenshots)
        phone.room.effects.tellOfScreenshot(phone.chat(ben)); meet(phone, other)
        assertEquals("(SCREENSHOT_TAKEN)" to true, other.messages(ada).last().let { it.words to it.isUnread })
        phone.room.effects.allowScreenshots(true, phone.chat(ben)); meet(phone, other)
        assertFalse(other.info(ada)!!.allowsScreenshots)
        other.room.effects.allowScreenshots(true, other.chat(ada)); meet(phone, other)
        assertTrue(phone.info(ben)!!.allowsScreenshots && other.info(ada)!!.allowsScreenshots)
        val before = phone.messages(ben).size
        phone.room.effects.tellOfScreenshot(phone.chat(ben))
        assertEquals(before, phone.messages(ben).size)
        other.room.effects.allowScreenshots(false, other.chat(ada)); meet(phone, other)
        assertFalse(phone.info(ben)!!.allowsScreenshots)
    }
}
