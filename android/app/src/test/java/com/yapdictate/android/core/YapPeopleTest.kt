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

    @Test fun whatYouSayTwiceIsKeptTwice() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.said(ana.id, "app.one", "ok", MessageKeep.WEEK)
        now += 5_000
        people.said(ana.id, "app.one", "ok", MessageKeep.WEEK)
        assertEquals(2, people.messages(ana.id).value.size)
        // And both come back in the app's own notification.
        people.heard(ana.id, listOf(YapMessage("app.one", "ok", now - 4_900, mine = true), YapMessage("app.one", "ok", now + 90, mine = true)), MessageKeep.WEEK)
        assertEquals(2, people.messages(ana.id).value.size)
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

    @Test fun somebodyAddedTwiceBecomesOne() {
        val people = people()
        val ana = people.add("Ana", YapThemeMode.OCEAN, chat)
        val again = people.add("ana.b", chat = other)
        people.update(again.id) { it.copy(replies = listOf("Coming")) }
        people.heard(ana.id, listOf(from("app.one", "first", now - 30), from("app.one", "third", now - 10)), MessageKeep.WEEK)
        people.heard(again.id, listOf(from("app.two", "second", now - 20)), MessageKeep.WEEK)
        people.merge(ana.id, again.id)
        for (seen in listOf(people, people())) {
            val one = seen.people.value.single()
            assertEquals("Ana" to YapThemeMode.OCEAN, one.name to one.theme)
            assertEquals(listOf(chat, other), one.chats)
            assertEquals(listOf("Coming"), one.replies)
            assertEquals(listOf("first", "second", "third"), seen.messages(ana.id).value.map { it.text })
            assertEquals(ana.id, seen.whose("app.two", "chat-2")!!.id)
        }
        assertFalse(File(folder.root, "${again.id}.sealed").exists())
        people.merge(ana.id, ana.id)
        assertEquals("not with themselves", 3, people.messages(ana.id).value.size)
    }

    @Test fun whatTheyWroteWaitsUntilYouveSeenIt() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.link(ana.id, other)
        people.heard(ana.id, listOf(from("app.one", "one", now - 30), from("app.one", "two", now - 20)), MessageKeep.WEEK)
        people.heard(ana.id, listOf(from("app.two", "three", now - 10)), MessageKeep.WEEK)
        // Notifications repeat themselves.
        people.heard(ana.id, listOf(from("app.one", "one", now - 30), from("app.one", "two", now - 20)), MessageKeep.WEEK)
        assertEquals(mapOf("app.one" to 2, "app.two" to 1), people.find(ana.id)!!.unseen)
        assertEquals(now - 10, people.find(ana.id)!!.wroteAtMillis)
        assertEquals("still there next time", 3, people().find(ana.id)!!.waiting)

        people.seen(ana.id, "app.one")
        assertEquals(mapOf("app.two" to 1), people.find(ana.id)!!.unseen)
        people.seen(ana.id)
        assertEquals(0, people.find(ana.id)!!.waiting)
    }

    @Test fun answeringSaysYouveSeenIt() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        people.link(ana.id, other)
        people.heard(ana.id, listOf(from("app.one", "one", now - 30), from("app.two", "two", now - 20)), MessageKeep.WEEK)
        people.said(ana.id, "app.one", "yes", MessageKeep.WEEK)
        assertEquals("only where you answered", mapOf("app.two" to 1), people.find(ana.id)!!.unseen)
        // Answered on another device, and then they wrote again.
        people.heard(ana.id, listOf(YapMessage("app.two", "ok", now - 10, mine = true), from("app.two", "three", now - 5)), MessageKeep.WEEK)
        assertEquals(mapOf("app.two" to 1), people.find(ana.id)!!.unseen)
    }

    @Test fun nothingWaitsFromAChatThatIsntTheirs() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        val ben = people.add("Ben")
        people.heard(ana.id, listOf(from("app.one", "one")), MessageKeep.WEEK)
        people.link(ben.id, chat)
        assertEquals(0, people.find(ana.id)!!.waiting)
        people.heard(ben.id, listOf(from("app.one", "two")), MessageKeep.WEEK)
        people.forgetMessages(ben.id)
        assertEquals(0, people.find(ben.id)!!.waiting)
    }

    @Test fun oneOfTwoTakesOverWhatWaits() {
        val people = people()
        val ana = people.add("Ana", chat = chat)
        val again = people.add("Ana B", chat = other)
        people.heard(ana.id, listOf(from("app.one", "one", now - 9)), MessageKeep.WEEK)
        people.heard(again.id, listOf(from("app.two", "two", now - 4)), MessageKeep.WEEK)
        people.merge(ana.id, again.id)
        assertEquals(mapOf("app.one" to 1, "app.two" to 1), people.find(ana.id)!!.unseen)
        assertEquals(now - 4, people.find(ana.id)!!.wroteAtMillis)
    }

    // ---------- voices ----------

    @Test fun aVoiceIsOnePersonsAndStaysWithThem() {
        val people = people()
        val voice = ChatLink(VOICE_ON_MAC, "1", "Ana")
        val ana = people.add("Ana", chat = voice)
        val ben = people.add("Ben")
        assertEquals(listOf(voice), people.find(ana.id)!!.voices)
        assertEquals("it's no chat to answer in", emptyList<ChatLink>(), people.find(ana.id)!!.chats)
        people.link(ben.id, voice)
        assertEquals(emptyList<ChatLink>(), people.find(ana.id)!!.voices)
        people.merge(ana.id, ben.id)
        assertEquals(listOf(voice), people().find(ana.id)!!.voices)
        people.unlink(ana.id, voice)
        assertEquals(emptyList<ChatLink>(), people.find(ana.id)!!.voices)
    }

    @Test fun whatWasSaidOutLoudCanBeTickedOff() {
        val people = people()
        val ana = people.add("Ana")
        val said = YapMessage(Aloud.SAID, "Can you send me the address?", now)
        people.settle(ana.id, said)
        people.settle(ana.id, YapMessage(Aloud.SAID, "Long ago", now - 30L * 24 * 3_600_000))
        assertEquals(setOf(said.key), people.find(ana.id)!!.settled)
        people.settle(ana.id, said, done = false)
        assertEquals(emptySet<String>(), people.find(ana.id)!!.settled)
    }
}
