package com.yapdictate.android.mesh

import com.yapdictate.android.mesh.MeshBench.Person
import com.yapdictate.android.mesh.MeshBench.words
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceKind
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

/** Whole engines, over real connections on this computer. Only how they find each other is made up. */
class MeshEngineTest {
    @get:Rule val folder = TemporaryFolder()

    private class Room { val present = LinkedHashMap<String, Place>() }

    /** [slow]: long messages never get out. [came]: once a message is here, and before the engine has it. */
    private inner class Odd(private val real: MeshChannel, private val place: Place) : MeshChannel by real {
        override suspend fun send(bytes: ByteArray) { if (place.slow && bytes.size > 4_000) kotlinx.coroutines.awaitCancellation(); real.send(bytes) }
        override suspend fun receive(limit: Int) = real.receive(limit).also { place.came(it) }
    }

    private inner class Place(private val room: Room) : MeshTransport {
        @Volatile var slow = false
        @Volatile var came: (ByteArray) -> Unit = {}
        val name = java.util.UUID.randomUUID().toString()
        var ad: MeshAd? = null; var seen: ((MeshSeen) -> Unit)? = null; var listening: Listening? = null
        private val dialling = Dialling()
        override fun start(ad: MeshAd, seen: (MeshSeen) -> Unit) = synchronized(room) {
            this.ad = MeshAd.read(ad.record); this.seen = seen
            if (listening == null) listening = Listening { seen(MeshSeen.Incoming(Odd(it, this))) }
            room.present[name] = this
            seen(MeshSeen.Available(true)); tellAll()
        }
        private fun tellAll() = room.present.values.forEach { one -> one.seen?.invoke(MeshSeen.Sighted(room.present.values.filter { it !== one }.map { MeshSighting(it.name, it.ad!!) })) }
        override suspend fun dial(id: String): MeshChannel = Odd(dialling.connect(listOf(InetSocketAddress(InetAddress.getLoopbackAddress(), synchronized(room) { room.present.getValue(id).listening!!.port }))), this)
        override fun stop() = synchronized(room) { listening?.close(); listening = null; seen = null; room.present.remove(name); dialling.stop(); tellAll() }
    }

    private inner class Alo(val person: Person, vararg contacts: Person, room: Room, kind: YapperDeviceKind = YapperDeviceKind.ANDROID) {
        val keys = person.keys(kind, System.currentTimeMillis())
        var contacts: List<YapperCard> = contacts.map { it.card }
        @Volatile var isLocked = false
        @Volatile var timesLocked = 0L
        @Volatile var isOut = true
        val arrived = java.util.concurrent.CopyOnWriteArrayList<MeshArrival>()
        val place = Place(room)
        private val key = Mesh.random(32); private val file = File(folder.root, "${place.name}.db")
        val engine = MeshEngine(place, { MeshPeople(keys, this.contacts) }, { MeshStore(TestDb(file, key), it, System.currentTimeMillis()) }, { isLocked }, { isOut }, timesLocked = { timesLocked }).also { all += it; it.onArrival = { new -> arrived += new } }
        fun texts(with: Person) = runBlocking { engine.messages(with.identity, 1_000).map { it.words } }
        fun messages(with: Person) = runBlocking { engine.messages(with.identity, 1_000) }
    }

    private val all = ArrayList<MeshEngine>()
    @After fun end() = all.forEach { it.lock() }

    private fun eventually(what: String, seconds: Int = 15, isSo: () -> Boolean) = runBlocking {
        val end = System.currentTimeMillis() + seconds * 1_000
        while (!isSo()) { if (System.currentTimeMillis() > end) throw AssertionError("not in time: $what"); delay(15) }
    }

    private val ada = Person("Ada"); private val ben = Person("Ben"); private val cat = Person("Cat")

    @Test fun twoContactsFindEachOtherAndTalk() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.send("written before anybody was near", ben.identity)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near == setOf(ben.card.id) && b.engine.status.value.near == setOf(ada.card.id) }
        eventually("it arrives") { b.texts(ada) == listOf("written before anybody was near") }
        val said = b.engine.send("and an answer", ada.identity, b.messages(ada).single().id)
        eventually("so does the answer") { a.texts(ben).last() == "and an answer" }
        eventually("and the tick") { b.messages(ada).last().state is MeshState.Delivered }
        assertEquals(listOf("and an answer"), a.arrived.map { it.message.words })
        a.engine.react(said, "👍"); a.engine.markRead(ben.identity)
        eventually("read, and liked") { b.messages(ada).last().let { it.state is MeshState.Read && it.reactions == listOf(MeshReaction(false, "👍")) } }
        a.engine.tell(MeshLive.TYPING, ben.identity)
        eventually("typing") { b.engine.status.value.live == mapOf(ada.card.id to MeshLive.TYPING) }
        a.engine.tell(MeshLive.NOTHING, ben.identity)
        eventually("not typing") { b.engine.status.value.live.isEmpty() }
    }

    @Test fun aLongChatGoesInBothDirectionsAtOnce() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room); val mac = Alo(ada, ben, room = room, kind = YapperDeviceKind.MAC)
        repeat(150) { a.engine.send("a$it", ben.identity); b.engine.send("b$it ${"long ".repeat(it * 20)}", ada.identity) }
        listOf(a, b, mac).forEach { it.engine.refresh() }
        eventually("all of it is on all three", 40) { a.texts(ben).size == 300 && b.texts(ada) == a.texts(ben) && mac.texts(ben) == a.texts(ben) }
        assertTrue(a.engine.status.value.ownIsNear)
        eventually("every tick") { (a.messages(ben) + b.messages(ada) + mac.messages(ben)).filter { it.isMine }.all { it.state is MeshState.Delivered } }
    }

    @Test fun aStrangerGetsNotOneByte() {
        val room = Room(); val a = Alo(ada, ben, room = room); val c = Alo(cat, ada, room = room)
        a.engine.refresh(); c.engine.refresh()
        eventually("both are out") { a.place.listening != null && c.place.listening != null }
        val port = a.place.listening!!.port
        for (first in listOf(ByteArray(MeshHandshake.FIRST) { 7 }, "GET / HTTP/1.1".toByteArray(), ByteArray(0))) Socket(InetAddress.getLoopbackAddress(), port).use { s ->
            s.soTimeout = 12_000
            s.getOutputStream().write(MeshWriter().u16(first.size).raw(first).data)
            assertEquals("closed without an answer", -1, s.getInputStream().read())
        }
        // Somebody who has this person's card, and isn't in their contacts, isn't linked either.
        Thread.sleep(500)
        assertEquals(emptySet<String>(), a.engine.status.value.near + c.engine.status.value.near)
    }

    @Test fun nothingIsLeftWhenTheLockGoesOn() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near.isNotEmpty() && b.engine.status.value.near.isNotEmpty() }
        a.isLocked = true; a.engine.lock()
        assertEquals(MeshStatus(), a.engine.status.value)
        assertNull(a.place.listening)
        assertFalse(a.place.name in room.present)
        assertEquals(MeshFailure.Why.LOCKED, try { a.engine.send("no", ben.identity); null } catch (e: MeshFailure) { e.why })
        eventually("they see that nobody is there") { b.engine.status.value.near.isEmpty() }
        b.engine.send("while it was locked", ada.identity)
        delay(300)
        a.engine.refresh(); delay(200)
        assertFalse("not even when somebody asks", a.engine.status.value.isOpen)
        a.isLocked = false; a.engine.refresh()
        eventually("it comes once the lock is off", 25) { a.texts(ben) == listOf("while it was locked") }
    }

    @Test fun aGhostFallsSilentAndKeepsItsChats() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near.isNotEmpty() }
        a.isOut = false; a.engine.refresh()
        eventually("silent") { a.place.listening == null && !a.engine.status.value.isOut }
        assertEquals(MeshStatus(isOpen = true), a.engine.status.value)
        a.engine.send("for later", ben.identity)
        assertEquals(listOf("for later"), a.texts(ben))
        a.isOut = true; a.engine.refresh()
        eventually("and then it goes", 25) { b.texts(ada) == listOf("for later") }
    }

    @Test fun somebodyWhoIsNoContactAnyMoreIsLetGo() {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near.isNotEmpty() && b.engine.status.value.near.isNotEmpty() }
        a.contacts = emptyList(); a.engine.refresh()
        eventually("let go") { a.engine.status.value.near.isEmpty() && b.engine.status.value.near.isEmpty() }
    }

    /** The lock comes on when something is here already, and nobody has told the engine yet. */
    @Test fun whatIsHereWhenTheLockComesOnIsntOpened() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near.isNotEmpty() && b.engine.status.value.near.isNotEmpty() }
        a.place.came = { if (it.size > 200) { a.timesLocked++; a.isLocked = true } }
        b.engine.send("as it was being locked", ada.identity)
        eventually("shut by itself") { a.isLocked && a.engine.status.value == MeshStatus() }
        assertEquals(emptyList<MeshArrival>(), a.arrived)
        assertNull(a.place.listening)
        a.place.came = {}; a.isLocked = false; a.engine.refresh()
        eventually("it comes once the lock is off", 25) { a.texts(ben) == listOf("as it was being locked") }
    }

    /** It was on for so short a time that whoever asks now is told that it's off. */
    @Test fun aLockThatIsOffAgainEndsWhatWasOpenAllTheSame() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, room = room); val b = Alo(ben, ada, room = room)
        a.engine.refresh(); b.engine.refresh()
        eventually("they link") { a.engine.status.value.near.isNotEmpty() && b.engine.status.value.near.isNotEmpty() }
        val names = java.util.concurrent.CopyOnWriteArrayList<Bytes>(); a.place.ad?.let { names += it.token }
        a.place.came = { if (it.size > 200) { a.place.came = {}; a.timesLocked++ } }
        b.engine.send("in between", ada.identity)
        eventually("it began anew, under another name") { a.place.ad?.token.let { it != null && it !in names } }
        eventually("and it comes over another link", 25) { a.texts(ben) == listOf("in between") }
        assertEquals(1, a.arrived.size)
    }

    @Test fun whoeverTakesNothingIsLetGoBeforeTheOthers() = runBlocking<Unit> {
        val room = Room(); val a = Alo(ada, ben, cat, room = room); val b = Alo(ben, ada, room = room); val c = Alo(cat, ada, room = room)
        a.engine.waiting.total = 100_000; a.place.slow = true
        val long = "long ".repeat(2_000)
        val met = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
        val watch = launch(kotlinx.coroutines.Dispatchers.Default) { a.engine.status.collect { met += it.near } }
        a.engine.send(long, cat.identity); repeat(12) { a.engine.send(long, ben.identity) }
        listOf(a, b, c).forEach { it.engine.refresh() }
        eventually("the one with the most is let go") { a.engine.status.value.near == setOf(cat.card.id) && a.engine.waiting.all in 10_000..40_000 && b.arrived.isEmpty() && ben.card.id in met }
        watch.cancel()
        // Nothing was lost by it.
        a.engine.waiting.total = 64 shl 20; a.place.slow = false
        eventually("it comes after all", 30) { b.texts(ada).size == 12 }
        a.engine.lock()
        assertEquals("nothing is left waiting", 0, a.engine.waiting.all)
    }
}
