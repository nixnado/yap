package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import javax.crypto.spec.SecretKeySpec

/** Saying whose a chat is, from the keyboard. */
class ChatLinkingTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private fun people() = YapPeople(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined) { now }
    private fun book() = ChatBook(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined)
    private fun chat(app: String, title: String, key: String = "id-$title") = ChatLink(app, key, title)
    private fun seen(vararg chats: ChatLink) = chats.mapIndexed { i, it -> SeenChat(it, 1_000L - i) }

    // ---------- what a chat goes by ----------

    @Test fun aChatsIdIsItsShortcutOrItsThread() {
        assertEquals("s1", chatId("s1", "direct|5550100;thread_id:123"))
        assertEquals("123", chatId(null, "direct|5550100;thread_id:123"))
        assertEquals("123", chatId(" ", "thread_id=123"))
        for (tag in listOf(null, "", "direct|5550100", "other_thread_id:9")) assertNull(tag, chatId(null, tag))
    }

    /** People change what they're called. It's the same chat, with the same person. */
    @Test fun aChatKnownByNameKeepsItsPersonWhenItsIdIsKnown() {
        val people = people()
        val named = chat("photo", "ana.b", key = "ana.b")
        val known = chat("photo", "ana.b", key = "123")
        val ana = people.add("Ana", chat = named)
        people.rename(named, known)
        assertEquals(ana.id, people.whose("photo", "123")!!.id)
        assertNull(people.whose("photo", "ana.b"))
        assertEquals(1, people.find(ana.id)!!.chats.size)
        // Somebody else has that one: it isn't taken from them.
        val ben = people.add("Ben", chat = chat("photo", "ben", key = "ben"))
        people.rename(chat("photo", "ben", key = "ben"), known)
        assertEquals(ana.id, people.whose("photo", "123")!!.id)
        assertEquals("ben", people.find(ben.id)!!.chats.single().key)
    }

    @Test fun theBookRemembersWhatYouSaidUnderTheNewId() {
        val book = book()
        val named = chat("photo", "ana.b", key = "ana.b")
        val known = chat("photo", "ana.b", key = "123")
        val ana = YapPerson(id = "a", name = "Ana")
        book.saw(named, 1)
        book.notWith(ana, listOf(named))
        book.leave(named)
        book.rename(named, known)
        val again = book()
        assertEquals(listOf(known), again.seen.value.map { it.link })
        assertTrue(ChatMatch.pair("a", known.id) in again.apart.value)
        assertTrue(again.isLeft(known))
        assertFalse(again.isLeft(named))
    }

    @Test fun onceItCouldBeAnsweredItStaysSo() {
        val book = book()
        val c = chat("photo", "ana.b")
        book.saw(c, 1); assertNull(book.seen.value.single().answers)
        book.saw(c, 2, answers = false); assertEquals(false, book.seen.value.single().answers)
        book.saw(c, 3, answers = true)
        book.saw(c, 4, answers = false)
        assertEquals("a heart has no reply button", true, book().seen.value.single().answers)
    }

    // ---------- who, and which ----------

    private val ana = YapPerson(id = "a", name = "Ana Banerjee", chats = listOf(chat("green", "Ana Banerjee")), usedAtMillis = 1)
    private val ben = YapPerson(id = "b", name = "Ben", usedAtMillis = 3)
    private val cleo = YapPerson(id = "c", name = "Cleo", chats = listOf(chat("photo", "cleo")), usedAtMillis = 9)

    @Test fun theLikeliestComesFirstAndThenTheLatest() {
        val c = chat("photo", "ana.b")
        assertEquals("one with a chat there already goes last", listOf(ana, ben, cleo), ChatLinking.who(c, listOf(cleo, ben, ana), emptySet()))
        assertEquals("not whom you've said it isn't", listOf(ben, cleo), ChatLinking.who(c, listOf(cleo, ben, ana), setOf(ChatMatch.pair("a", c.id))))
    }

    @Test fun onlyChatsThatCouldBeTheirsAreOffered() {
        val anas = chat("photo", "ana.b")
        val other = chat("photo", "dora")
        val here = chat("photo", "eli")
        val book = seen(other, anas, chat("photo", "cleo"), chat("green", "zed"), here)
        val all = listOf(ana, ben, cleo)
        assertEquals("where you are, then by name", listOf(here, anas, other), ChatLinking.which(ana, "photo", here, all, book, emptySet()))
        assertEquals(listOf(anas, other, here), ChatLinking.which(ana, "photo", null, all, book, emptySet()))
        assertEquals("they've one there already", emptyList<ChatLink>(), ChatLinking.which(cleo, "photo", here, all, book, emptySet()))
        assertEquals(listOf(other), ChatLinking.which(ana, "photo", null, all, book, setOf(ChatMatch.pair("a", anas.id), ChatMatch.pair("a", here.id))))
    }

    @Test fun takingItBackLeavesWhatThereWas() {
        val people = people()
        val ana = people.add("Ana", chat = chat("green", "Ana"))
        people.heard(ana.id, listOf(YapMessage("green", "hello there", now - 9)), MessageKeep.WEEK)
        val before = people.messages(ana.id).value
        val wrong = chat("photo", "dora")
        people.link(ana.id, wrong)
        people.heard(ana.id, listOf(YapMessage("photo", "not for you", now - 5)), MessageKeep.WEEK)
        people.heard(ana.id, listOf(YapMessage("green", "still me", now - 2)), MessageKeep.WEEK)
        people.takeBack(ana.id, wrong, before)
        val again = people()
        assertEquals(listOf("hello there", "still me"), again.messages(ana.id).value.map { it.text })
        assertEquals(listOf("green"), again.find(ana.id)!!.chats.map { it.app })
        assertTrue(again.find(ana.id)!!.unseen.keys.none { it == "photo" })
    }

    @Test fun whatYouveDealtWithIsRememberedOnlyWhileItsHere() {
        val people = people()
        val ana = people.add("Ana", chat = chat("green", "Ana"))
        val m = YapMessage("green", "Can you bring the charger?", now - 9)
        people.heard(ana.id, listOf(m), MessageKeep.WEEK)
        people.settle(ana.id, m)
        assertEquals(setOf(m.key), people().find(ana.id)!!.settled)
        people.settle(ana.id, m, done = false)
        assertTrue(people.find(ana.id)!!.settled.isEmpty())
        people.settle(ana.id, m)
        people.forgetMessages(ana.id)
        assertTrue(people.find(ana.id)!!.settled.isEmpty())
    }

    // ---------- the chat in front of you ----------

    private val sense = ChatSense { now }
    private val dora = chat("photo", "dora")
    private fun guess(app: String = "photo", hint: String? = "Message", people: List<YapPerson> = listOf(ana, cleo), loose: List<ChatLink> = listOf(dora)) = sense.guess(app, hint, people, loose)

    @Test fun aStrangersNotificationSaysWhichChatItIs() {
        sense.opened("photo", null, byYou = true, chat = dora)
        assertEquals(Guess.Stranger(dora), guess())
        assertEquals("only for the field it led to", Guess.Nobody, guess())
    }

    @Test fun aStrangerYouveSinceAddedIsThem() {
        sense.opened("photo", null, byYou = true, chat = dora)
        val added = YapPerson(id = "d", name = "Dora", chats = listOf(dora))
        assertEquals(Guess.Sure(added), guess(people = listOf(ana, added), loose = emptyList()))
    }

    /** Tapping a group must not leave you with whoever you tapped before it. */
    @Test fun aGroupIsNobody() {
        sense.opened("photo", "c", byYou = true)
        sense.opened("photo", null, byYou = true)
        assertEquals(Guess.Nobody, guess())
    }

    @Test fun severalStrangersAtOnceSayNothing() {
        sense.opened("photo", null, byYou = false, chat = dora)
        sense.opened("photo", null, byYou = false, chat = chat("photo", "eli"))
        assertEquals(Guess.Nobody, guess())
    }

    @Test fun aNameInTheFieldFindsAStrangerOnlyIfItsNobodyElses() {
        assertEquals(Guess.Stranger(dora), guess(hint = "Message @dora"))
        assertEquals("two chats by that name", Guess.Nobody, guess(hint = "Message dora", loose = listOf(dora, chat("photo", "Dora", key = "other"))))
        val twin = YapPerson(id = "d", name = "Dora", chats = listOf(chat("photo", "dora", key = "hers")))
        assertEquals("hers, as far as anyone can tell", Guess.Sure(twin), guess(hint = "Message dora", people = listOf(twin)))
        assertEquals(Guess.Nobody, guess(app = "mail", hint = "Message dora"))
    }
}
