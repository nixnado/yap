package com.yapdictate.android.mesh

import com.yapdictate.android.core.CapturePass
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.MessageKeep
import com.yapdictate.android.core.Vault
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPeople
import com.yapdictate.android.core.YapSettings
import com.yapdictate.android.people.NearChats
import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperShare
import com.yapdictate.android.yapper.YapperTrust
import com.yapdictate.android.yapper.YapperVault
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

/** What the app makes of the engine: the switch, the lock, and whose page something is on. */
class NearChatsTest {
    @get:Rule val folder = TemporaryFolder()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default.limitedParallelism(1))
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private val settings = MutableStateFlow(YapSettings())
    private val said = ArrayList<String>()
    private var started = 0
    @Volatile private var passes = true
    private val nowhere = object : MeshTransport {
        override fun start(ad: MeshAd, seen: (MeshSeen) -> Unit) { started++ }
        override suspend fun dial(id: String): MeshChannel = throw java.io.IOException()
        override fun stop() {}
    }
    private val isLocked get() = settings.value.privacyLockEnabled
    private val ids by lazy { YapperVault(File(folder.root, "id.sealed"), vault, { isLocked }).also { it.open(); it.create("Ada", "", 0) } }
    private val people by lazy { YapPeople(File(folder.root, "people").apply { mkdirs() }, vault, scope) }
    private val dir by lazy { File(folder.root, "mesh") }
    private val near by lazy { NearChats(dir, vault, ids, people, settings, { isLocked }, nowhere, ::TestDb, scope, pass = { CapturePass(this) { !isLocked && passes }.takeIf { it.isOpen } }) { said += it } }
    private val ben = MeshBench.Person("Ben")

    @After fun end() { near.engine.lock(); scope.cancel() }
    private fun eventually(what: String, isSo: () -> Boolean) = runBlocking { withTimeout(8_000) { while (!isSo()) delay(10) }.let { what } }

    @Test fun nothingHappensUntilItsTurnedOn() = runBlocking<Unit> {
        ids.take(YapperShare(ben.card), YapperTrust.SCANNED)
        near.mayBeNoticed = true; near.start(); delay(300)
        assertEquals("no radio, no file, and no certificate for this phone", listOf(0, false, false), listOf(started, dir.exists(), "certificate\":\"" in String(vault.read(File(folder.root, "id.sealed"))!!)))
        assertFalse(near.mayWrite(ben.card.id))
        settings.value = settings.value.copy(nearChats = true)
        eventually("it's on") { near.mayWrite(ben.card.id) && started > 0 }
        settings.value = settings.value.copy(nearChats = false)
        eventually("and off again") { !near.status.value.isOpen && !near.mayWrite(ben.card.id) }
    }

    @Test fun itsPartOfTheirConversationAndGoneUnderLock() = runBlocking<Unit> {
        ids.take(YapperShare(ben.card), YapperTrust.SCANNED)
        val who = people.add("Ben from work", chat = ChatLink("app.one", "c", "Ben"))
        people.link(who.id, ChatLink(YAPPER_ID, ben.card.id, "Ben"))
        people.heard(who.id, listOf(YapMessage("app.one", "in their app", 5)), MessageKeep.ALWAYS)
        settings.value = settings.value.copy(nearChats = true); near.start()
        eventually("it's on") { near.mayWrite(ben.card.id) }
        assertTrue(near.send(ben.card.id, "  from alo  "))
        val talk = near.messages(ben.card.id)
        assertEquals(listOf("from alo"), withTimeout(8_000) { talk.first { it.isNotEmpty() } }.map { it.text })
        assertTrue(withTimeout(8_000) { talk.first { it.isNotEmpty() } }.single().let { it.mine && it.app == YAPPER_ID && it.near!!.state == MeshState.Waiting(false) })
        val waiting = talk.first().single()
        assertFalse("a tick alone is a change the screen hears of", waiting == waiting.copy(near = waiting.near!!.copy(state = MeshState.Delivered(1))))
        assertFalse("and it's never written down with the others", "near" in kotlinx.serialization.json.Json.encodeToString(YapMessage.serializer(), waiting))
        assertEquals("kept with the chats and nowhere else", listOf("in their app"), people.messages(who.id).value.map { it.text })
        assertEquals("what it says until they're near", "Waits until Ben is nearby", NearChats.tick(MeshState.Waiting(false), false, "Ben"))
        settings.value = settings.value.copy(privacyLockEnabled = true)
        assertFalse(near.mayWrite(ben.card.id))
        eventually("shut") { !near.status.value.isOpen && near.chats.value.isEmpty() }
        assertEquals(emptyList<YapMessage>(), talk.first())
        assertFalse(near.send(ben.card.id, "no"))
        settings.value = settings.value.copy(privacyLockEnabled = false); ids.open()
        assertEquals(listOf("from alo"), withTimeout(8_000) { talk.first { it.isNotEmpty() } }.map { it.text })
        near.erase()
        assertFalse(dir.exists())
    }

    @Test fun whatWaitsForYouIsOnTheirPage() = runBlocking<Unit> {
        ids.take(YapperShare(ben.card), YapperTrust.SCANNED)
        val who = people.add("Ben"); people.link(who.id, ChatLink(YAPPER_ID, ben.card.id, "Ben"))
        people.near(who.id, 2, 77)
        assertEquals(2 to 77L, people.find(who.id)!!.let { it.waiting to it.wroteAtMillis })
        // Opening the conversation settles it here; the chat itself is asked again with the next change.
        people.seen(who.id); assertEquals(0, people.find(who.id)!!.waiting)
        people.near(who.id, 1, 70); people.unlink(who.id, ChatLink(YAPPER_ID, ben.card.id, "Ben"))
        assertEquals("nothing waits where there's no way to them", 0, people.find(who.id)!!.waiting)
        assertEquals(77L, people.find(who.id)!!.wroteAtMillis)
    }

    /** From the engine's thread to the main one is a moment in which the lock can come on, and go off again. */
    @Test fun whatIsOnItsWayToTheScreenEndsWithTheLock() = runBlocking<Unit> {
        settings.value = settings.value.copy(nearChats = true); near.start()
        val shown = java.util.concurrent.CopyOnWriteArrayList<MeshArrival>()
        near.onArrival = { new, pass -> if (pass.isOpen) shown += new }
        val new = MeshArrival(MeshMessage(Bytes(ByteArray(16)), Bytes(ByteArray(16)), false, 1, MeshBody.Text("hello"), null, null, null, emptyList(), true), ben.card, false)
        fun arrives(meanwhile: () -> Unit) = runBlocking {
            // The main thread is busy until this is over.
            val isBusy = java.util.concurrent.CountDownLatch(1); val goOn = java.util.concurrent.CountDownLatch(1)
            val busy = scope.launch { isBusy.countDown(); goOn.await() }
            isBusy.await()
            near.engine.onArrival(listOf(new)); meanwhile()
            goOn.countDown(); busy.join(); scope.launch {}.join()
        }
        arrives { }
        assertEquals(1, shown.size)
        arrives { passes = false }
        assertEquals("nothing more", 1, shown.size)
        near.engine.onArrival(listOf(new)); scope.launch {}.join()
        assertEquals("nor without a pass", 1, shown.size)
    }
}
