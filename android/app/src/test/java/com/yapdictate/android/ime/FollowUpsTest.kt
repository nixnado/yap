package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class FollowUpsTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private var locked = false
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private val file get() = File(folder.root, "followups.sealed")
    private fun followUps() = FollowUps(file, vault, { locked }, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined) { now }
    private val none = emptyList<String>()

    /** [first] and then [next] went to [chat], [times] times, with a while in between. */
    private fun FollowUps.pair(first: String, next: String, times: Int = 2, chat: String? = "ana") = repeat(times) {
        now += HOUR / 6
        sent(first, chat)
        now += 5_000
        sent(next, chat)
        now += HOUR / 6
    }

    private fun kind(text: String) = SentMessage.of(text)?.kind

    @Test fun plainMessagesAreTold() {
        val expected = mapOf(
            "On my way" to MessageKind.OnMyWay, "omw!" to MessageKind.OnMyWay, "Leaving now, be there soon" to MessageKind.OnMyWay,
            "Running late, sorry" to MessageKind.RunningLate, "I’ll be late" to MessageKind.RunningLate, "Stuck in traffic" to MessageKind.RunningLate,
            "I’m here" to MessageKind.Arrived, "Just got here" to MessageKind.Arrived, "Thanks so much!" to MessageKind.Thanks, "thank you" to MessageKind.Thanks,
            "Can you send me the file?" to MessageKind.Request, "Could you call me" to MessageKind.Request, "Want to get lunch?" to MessageKind.Invitation,
            "Are you free tomorrow?" to MessageKind.Invitation, "Did it ship?" to MessageKind.Question, "See you at 7" to MessageKind.Plan,
            "My bad" to MessageKind.Apology, "Good night" to MessageKind.GoodNight, "Happy birthday, Ben!" to MessageKind.Birthday,
            "Congrats on the job!" to MessageKind.Congratulations,
        )
        for ((text, kind) in expected) assertEquals(text, kind, kind(text))
    }

    @Test fun whatIsNotPlainIsLeftAlone() {
        for (text in listOf(
            "ok", "👍", "Not on my way yet", "I'm not running late", "No thanks", "Thanks to the rain we lost", "I'm here for you", "Sorry for your loss",
            "The plan is on hold", "Estoy en camino", "मैं आ रहा हूँ", "She said thanks", "How are you?", "Really?", "Are you ok?", "Can you believe it?",
            "They’re running late", "She is on her way", "See you soon!", "I never got the thanks I was promised",
        )) assertNull(text, kind(text))
    }

    @Test fun yapsOwnAreShortHarmlessAndFitOnlyAPlainMessage() {
        for (kind in MessageKind.entries) {
            val texts = MessageKinds.next(kind)
            assertTrue(texts.size >= 3)
            for (text in texts) assertTrue(text, text.length <= 32 && SentMessage.of(text)!!.isShort)
        }
        val followUps = followUps()
        assertEquals(listOf("See you soon!", "Need anything?", "Text me if anything changes"), followUps.offer("On my way", null))
        assertEquals(none, followUps.offer("The blue one", null))
        assertFalse("it says that already", "Sorry!" in followUps.offer("Running late, sorry", null))
    }

    @Test fun aPairIsOfferedOnceItHappenedTwice() {
        val followUps = followUps()
        followUps.pair("The blue one", "In a medium!", times = 1)
        assertEquals("once may be an app's clear button", none, followUps.offer("The blue one", "ana"))
        followUps.pair("The blue one", "In a medium!", times = 1)
        assertEquals(listOf("In a medium!"), followUps.offer("the BLUE one.", "ana"))
    }

    @Test fun fromTheCertainToTheLikely() {
        val followUps = followUps()
        followUps.pair("On my way", "Bring the dog")
        followUps.pair("omw", "Put the kettle on")
        assertEquals(listOf("Bring the dog", "Put the kettle on", "See you soon!"), followUps.offer("On my way", "ana"))
        assertEquals(setOf("Bring the dog", "Put the kettle on"), followUps.offer("Heading over", "ana").take(2).toSet())
    }

    @Test fun whatYouTellThemComesBeforeWhatYouTellOthers() {
        val followUps = followUps()
        followUps.pair("The blue one", "Love you", times = 5, chat = "ana")
        followUps.pair("The blue one", "In a medium", times = 3, chat = "ben")
        assertEquals("In a medium", followUps.offer("The blue one", "ben").first())
        assertEquals("Love you", followUps.offer("The blue one", "ana").first())
    }

    @Test fun messagesToDifferentPeopleDontFollowEachOther() {
        val followUps = followUps()
        repeat(3) {
            now += HOUR
            followUps.sent("The blue one", "ana")
            followUps.sent("In a medium", "ben")
        }
        assertEquals(none, followUps.offer("The blue one", "ana"))
        assertFalse(file.exists())
    }

    @Test fun norDoMessagesFarApart() {
        val followUps = followUps()
        repeat(3) {
            now += HOUR
            followUps.sent("The blue one", null)
            now += HOUR / 10
            followUps.sent("In a medium", null)
        }
        assertEquals(none, followUps.offer("The blue one", null))
    }

    @Test fun whatHappensOnceInAWhileIsNotOffered() {
        val followUps = followUps()
        followUps.pair("ok", "Wash the car")
        for (n in listOf("one", "two", "three", "four", "five", "six", "seven", "eight")) followUps.pair("ok", "Then $n", times = 1)
        assertEquals("two of ten", none, followUps.offer("ok", "ana"))
    }

    @Test fun aHabitOfTheTimeOfDayIsForThemAlone() {
        val followUps = followUps()
        now = java.time.ZonedDateTime.of(2027, 1, 20, 19, 0, 0, 0, java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
        for (first in listOf("Lights are off", "Doors are locked")) followUps.pair(first, "Love you")
        assertEquals(listOf("Love you"), followUps.offer("The cat is in", "ana"))
        assertEquals(none, followUps.offer("The cat is in", "ben"))
        now += 12 * HOUR
        assertEquals("another part of the day", none, followUps.offer("The cat is in", "ana"))
    }

    @Test fun whatWasJustSentIsNotOfferedAgain() {
        val followUps = followUps()
        followUps.sent("see you soon", "ana")
        followUps.sent("On my way", "ana")
        assertFalse("See you soon!" in followUps.offer("On my way", "ana"))
        assertTrue("See you soon!" in followUps.offer("On my way", "ben"))
        followUps.pair("Bring the dog", "bring the dog!", times = 3)
        assertEquals("the same again didn't go through", none, followUps.offer("Bring the dog", "ben"))
    }

    @Test fun whatYouTookBackOutIsNotOfferedAgain() {
        val followUps = followUps()
        followUps.undone("See you soon!", "On my way", null)
        assertEquals("Need anything?", followUps.offer("On my way", null).first())
        followUps.pair("The blue one", "In a medium")
        followUps.undone("In a medium", "The blue one", "ana")
        assertEquals(none, followUps.offer("The blue one", "ana"))
        followUps.pair("The blue one", "In a medium")
        assertEquals(listOf("In a medium"), followUps.offer("The blue one", "ana"))
    }

    @Test fun nothingSecretIsKeptOrAnswered() {
        val followUps = followUps()
        for (text in listOf("my password is hunter2", "The code is 482913", "write to ana@example.com", "https://example.com/a?b=c", "4242 4242 4242 4242")) {
            followUps.pair("The blue one", text)
            followUps.pair(text, "In a medium")
            assertEquals(text, none, followUps.offer(text, "ana"))
        }
        followUps.pair("ok", "one two three four five six seven eight nine ten eleven twelve thirteen")
        followUps.pair("ok", "two\nlines")
        assertFalse(file.exists())
    }

    @Test fun itIsKeptSealedAndTheFirstMessageAndTheChatOnlyAsNumbers() {
        followUps().pair("The blue one", "In a medium", chat = "app.one/ana")
        assertEquals(listOf("In a medium"), followUps().offer("The blue one", "app.one/ana"))
        assertFalse("medium" in file.readText(Charsets.ISO_8859_1))
        val saved = String(vault.read(file)!!)
        assertTrue("In a medium" in saved)
        assertFalse("blue" in saved || "app.one" in saved)
    }

    @Test fun underPrivacyLockThereIsNothingNotEvenYapsOwn() {
        val followUps = followUps()
        followUps.pair("On my way", "Bring the dog")
        val saved = file.readBytes()
        followUps.sent("On my way", "ana")
        locked = true
        assertEquals(none, followUps.offer("On my way", "ana"))
        followUps.pair("On my way", "Under the lock", times = 3)
        assertTrue(saved.contentEquals(file.readBytes()))
        locked = false
        followUps.sent("Under the lock", "ana")
        assertEquals("Bring the dog", followUps.offer("On my way", "ana").first())
        assertFalse("Under the lock" in followUps.offer("On my way", "ana"))
    }

    @Test fun forgetting() {
        val followUps = followUps()
        followUps.pair("The blue one", "In a medium")
        locked = true
        followUps.forgetAll()
        assertFalse(file.exists())
        locked = false
        assertEquals(none, followUps.offer("The blue one", "ana"))
        assertEquals(none, followUps().offer("The blue one", "ana"))
    }

    @Test fun aFileThatCantBeReadIsSetAside() {
        file.writeBytes(ByteArray(64) { 7 })
        val followUps = followUps()
        followUps.pair("The blue one", "In a medium")
        assertTrue(ByteArray(64) { 7 }.contentEquals(folder.root.listFiles()!!.single { "unreadable" in it.name }.readBytes()))
        assertEquals(listOf("In a medium"), followUps().offer("The blue one", "ana"))
    }

    @Test fun itStaysSmallAndQuick() {
        val disk = SlowDisk()
        val followUps = FollowUps(file, vault, { locked }, CoroutineScope(Dispatchers.Unconfined), disk) { now }
        disk.work()
        fun word(n: Int) = "${'a' + n / 26 % 26}${'a' + n % 26}${'a' + n / 676}"
        for (n in 0 until 900) followUps.pair(if (n % 3 == 0) "On my way" else "Message ${word(n)}", "This is about as long as they get ${word(n)}", times = 1)
        disk.work()
        assertTrue("${file.length()}", file.length() < 200_000)
        repeat(300) { followUps.offer("On my way, leaving now", "ana") }
        val fastest = (0 until 50).minOf { val from = System.nanoTime(); followUps.offer("On my way, leaving now", "ana"); System.nanoTime() - from } / 1e6
        println("FollowUps.offer, full: %.2f ms, %d bytes".format(fastest, file.length()))
        assertTrue("$fastest ms", fastest < 5)
    }

    private companion object { const val HOUR = 60 * 60_000L }
}
