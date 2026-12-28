package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class ChatMatchTest {
    @get:Rule val folder = TemporaryFolder()
    private fun chat(app: String, title: String, key: String = "id-$app-$title") = ChatLink(app, key, title)
    private fun seen(vararg chats: ChatLink) = chats.mapIndexed { i, it -> SeenChat(it, 1_000L - i) }
    private fun person(name: String, vararg chats: ChatLink) = YapPerson(id = "p-$name", name = name, chats = chats.toList())
    private fun find(people: List<YapPerson>, vararg chats: ChatLink, apart: Set<String> = emptySet()) = ChatMatch.find(people, seen(*chats), apart)

    @Test fun oneNameIsWrittenManyWays() {
        for (same in listOf("ana banerjee", "Ana Banerjee \uD83C\uDF38", "ana.banerjee", "AnaBanerjee22", "Aná Banerjee")) assertEquals(same, Likeness.NAME, ChatMatch.likeName("Ana Banerjee", same))
        for (close in listOf("Ana", "ana.b", "anab", "its_ana_banerjee", "Ana B.")) assertEquals(close, Likeness.SIMILAR, ChatMatch.likeName(close, "Ana Banerjee"))
        for (other in listOf("Ana Costa", "Anabel", "Banerjee", "Ben", "+1 555 010 0199", "", "\uD83C\uDF38", "An")) assertNull(other, ChatMatch.likeName("Ana Banerjee", other))
    }

    @Test fun aNumberIsTheSameHoweverItsWritten() {
        assertEquals(Likeness.NUMBER, ChatMatch.like(chat("green", "Ana", "15550100199@s.example.net"), chat("sms", "+1 (555) 010-0199")))
        assertNull(ChatMatch.like(chat("green", "Ana", "15550100199@s.example.net"), chat("sms", "+1 (555) 010-0123")))
        assertNull("too long to be one", ChatMatch.like(chat("a", "Ana", "340282366841710300"), chat("b", "Ben", "940282366841710300")))
    }

    @Test fun aChatIsOfferedToWhoeverItFits() {
        val ana = person("Ana Banerjee", chat("green", "Ana Banerjee"))
        val found = find(listOf(ana, person("Ben")), chat("photo", "ana.b"), chat("sms", "Ana Banerjee"), chat("photo", "carla")).single()
        assertEquals(ana, found.person)
        assertEquals(listOf("photo", "sms"), found.chats.map { it.app })
        assertEquals("no surer than the least sure of them", Likeness.SIMILAR, found.why)
    }

    @Test fun twoPeopleItCouldBeIsNoAnswer() {
        val people = listOf(person("Ana Banerjee"), person("Ana Costa"))
        assertEquals(emptyList<Match>(), find(people, chat("photo", "Ana"), chat("sms", "Ana")))
        assertEquals("p-Ana Costa", find(people, chat("photo", "ana costa")).single().person!!.id)
    }

    @Test fun aNamesakeInTheSameAppIsSomebodyElse() {
        val ana = person("Ana", chat("green", "Ana", "15550100199@x"))
        assertEquals(emptyList<Match>(), find(listOf(ana), chat("green", "Ana", "15550100123@x")))
        assertEquals(1, find(listOf(ana), chat("photo", "Ana", "t1"), chat("photo", "Ana", "t2")).single().chats.size)
    }

    @Test fun somebodyNotAddedYetIsFoundByTheirChats() {
        val found = find(emptyList(), chat("green", "Ana"), chat("photo", "ana.banerjee"), chat("sms", "Ana Banerjee"), chat("sms", "Ben")).single()
        assertNull(found.person)
        assertEquals("Ana Banerjee", found.name)
        assertEquals(3, found.chats.size)
    }

    @Test fun linkedChatsAndWrongGuessesArentAskedAbout() {
        val sms = chat("sms", "Ana")
        assertEquals(emptyList<Match>(), find(listOf(person("Ana", sms)), sms))
        val book = book()
        val ana = person("Ana")
        for (people in listOf(listOf(ana), emptyList())) {
            val chats = arrayOf(sms, chat("photo", "Ana"))
            book.keepApart(find(people, *chats).single())
            assertEquals(emptyList<Match>(), find(people, *chats, apart = book().apart.value))
        }
    }

    @Test fun somebodyAddedTwiceIsNoticed() {
        val one = person("Ana Banerjee", chat("green", "Ana Banerjee"))
        val two = person("ana.b", chat("photo", "ana.b"))
        val found = find(listOf(one, two)).single()
        assertEquals(one to two, found.person to found.other)
        assertEquals("both in one app, so two people", emptyList<Match>(), find(listOf(one, person("Ana", chat("green", "Ana")))))
        book().keepApart(found)
        assertEquals(emptyList<Match>(), find(listOf(one, two), apart = book().apart.value))
    }

    // ---------- the book ----------

    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private fun book() = ChatBook(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined)

    @Test fun chatsAreRememberedAndCantBeRead() {
        book().run { saw(chat("green", "Ana"), 5); saw(chat("sms", "Ben"), 9); saw(chat("green", "Ana"), 12) }
        assertEquals(listOf("Ben", "Ana"), book().seen.value.map { it.link.title })
        val written = File(folder.root, "chats.sealed").readText(Charsets.ISO_8859_1)
        for (word in listOf("Ana", "Ben", "green")) assertFalse(word in written)
    }

    @Test fun forgettingLeavesNothingBehind() {
        val book = book()
        book.saw(chat("green", "Ana"), 5)
        book.forget()
        assertFalse(File(folder.root, "chats.sealed").exists())
        assertEquals(emptyList<SeenChat>(), book().seen.value)
    }
}
