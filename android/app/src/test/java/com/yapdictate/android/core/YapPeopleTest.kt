package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

class YapPeopleTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private val key: SecretKey = SecretKeySpec(ByteArray(32) { it.toByte() }, "AES")
    private val vault = Vault { key }
    private fun people() = YapPeople(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined) { now }
    private val chat = ChatLink("app.one", "chat-1", "Ana")
    private val other = ChatLink("app.two", "chat-2", "ana.b")
    private fun from(app: String, text: String, at: Long = now) = YapMessage(app, text, at)

    @Test fun theyAreStillThereNextTime() {
        val ana = people().run {
            add("  Ana ", YapThemeMode.OCEAN, chat).also { p ->
                update(p.id) { it.copy(replies = listOf("On my way")) }
                heard(p.id, listOf(from("app.one", "hello there")), MessageKeep.WEEK)
            }
        }
        val again = people()
        assertEquals("Ana", again.find(ana.id)!!.name)
        assertEquals(YapThemeMode.OCEAN, again.find(ana.id)!!.theme)
        assertEquals(listOf("On my way"), again.find(ana.id)!!.replies)
        assertEquals(ana.id, again.whose("app.one", "chat-1")!!.id)
        assertEquals(listOf("hello there"), again.messages(ana.id).value.map { it.text })
    }

    @Test fun nothingOnTheDiskCanBeRead() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.heard(ana.id, listOf(from("app.one", "hello there")), MessageKeep.WEEK)
        val files = folder.root.listFiles()!!
        assertEquals(2, files.size)
        for (file in files) for (word in listOf("Ana", "hello", "app.one")) assertFalse(file.name, word in file.readText(Charsets.ISO_8859_1))
    }

    @Test fun aFileThatWasTamperedWithIsSetAsideNotWrittenOver() {
        val ana = people().add("Ana")
        val file = File(folder.root, "people.sealed")
        file.writeBytes(file.readBytes().also { it[20] = (it[20].toInt() xor 1).toByte() })
        val again = people()
        assertTrue(again.people.value.isEmpty())
        again.add("Ben")
        assertEquals(1, folder.root.listFiles()!!.count { "unreadable" in it.name })
        assertNull(again.find(ana.id))
        assertEquals(listOf("Ben"), people().people.value.map { it.name })
    }

    @Test fun oneFileCantBePassedOffAsAnother() {
        vault.write(File(folder.root, "a"), "one".toByteArray())
        File(folder.root, "a").copyTo(File(folder.root, "b"))
        assertEquals("one", String(vault.read(File(folder.root, "a"))!!))
        assertThrows(Vault.Unreadable::class.java) { vault.read(File(folder.root, "b")) }
        assertNull(vault.read(File(folder.root, "c")))
    }

    @Test fun aChatIsWithOnePersonOnly() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        val ben = people.add("Ben")
        people.link(ana.id, other)
        assertEquals(2, people.find(ana.id)!!.chats.size)
        people.link(ben.id, chat)
        assertEquals(listOf(other), people.find(ana.id)!!.chats)
        assertEquals(ben.id, people.whose("app.one", "chat-1")!!.id)
        people.unlink(ben.id, chat)
        assertNull(people.whose("app.one", "chat-1"))
    }

    /** A notification says the last few again every time something's added. */
    @Test fun everythingIsKeptOnce() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        val first = from("app.one", "are you there?", now - 3_000)
        val second = from("app.one", "are you there?", now - 1_000)
        people.heard(ana.id, listOf(first), MessageKeep.WEEK)
        people.heard(ana.id, listOf(first, second), MessageKeep.WEEK)
        people.heard(ana.id, listOf(first, second), MessageKeep.WEEK)
        assertEquals("asked twice, kept twice", 2, people.messages(ana.id).value.size)
    }

    @Test fun yourAnswerComingBackIsntASecondOne() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.said(ana.id, "app.one", "yes ", MessageKeep.WEEK)
        people.heard(ana.id, listOf(YapMessage("app.one", "yes", now + 900, mine = true)), MessageKeep.WEEK)
        assertEquals(listOf("yes"), people.messages(ana.id).value.map { it.text })
        now += 10 * 60_000
        people.said(ana.id, "app.one", "yes", MessageKeep.WEEK)
        assertEquals("said again later", 2, people.messages(ana.id).value.size)
    }

    @Test fun oneConversationAcrossApps() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.link(ana.id, other)
        people.heard(ana.id, listOf(from("app.two", "third", now - 1), from("app.two", "first", now - 3)), MessageKeep.WEEK)
        people.heard(ana.id, listOf(from("app.one", "second", now - 2)), MessageKeep.WEEK)
        assertEquals(listOf("first", "second", "third"), people.messages(ana.id).value.map { it.text })
    }

    @Test fun messagesGoWhenTheirTimeIsUp() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.heard(ana.id, listOf(from("app.one", "old", now - MessageKeep.DAY.millis), from("app.one", "new", now - 5)), MessageKeep.DAY)
        assertEquals("already over when it came", listOf("new"), people.messages(ana.id).value.map { it.text })
        now += MessageKeep.DAY.millis
        people.purge(MessageKeep.ALWAYS)
        assertEquals(1, people.messages(ana.id).value.size)
        people.purge(MessageKeep.DAY)
        assertTrue(people.messages(ana.id).value.isEmpty())
        assertFalse(File(folder.root, "${ana.id}.sealed").exists())
    }

    @Test fun removingSomeoneRemovesEveryWord() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.heard(ana.id, listOf(from("app.one", "hello")), MessageKeep.ALWAYS)
        val file = File(folder.root, "${ana.id}.sealed")
        assertTrue(file.exists())
        people.remove(ana.id)
        people.heard(ana.id, listOf(from("app.one", "late")), MessageKeep.ALWAYS)
        assertFalse(file.exists())
        assertTrue(people.messages(ana.id).value.isEmpty())
        assertNull(people.whose("app.one", "chat-1"))
    }

    @Test fun theOneYouLastWroteToComesFirst() {
        val people = people()
        val ana = people.add("Ana")
        now += 5
        people.add("Ben")
        assertEquals("Ben", people.people.value.first().name)
        people.used(ana.id)
        assertEquals("Ana", people.people.value.first().name)
    }

    @Test fun aNameThatStartsWithAnEmojiHasAnInitial() {
        assertEquals("🦊", YapPerson(name = "🦊 Fox").initial)
        assertEquals("A", YapPerson(name = " ana").initial)
        assertEquals("?", YapPerson(name = "").initial)
        assertNotNull(YapPerson().id)
    }
}
