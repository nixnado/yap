package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineDispatcher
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
import kotlin.coroutines.CoroutineContext

/** A disk that does nothing until it's told to. */
internal class SlowDisk : CoroutineDispatcher() {
    private val waiting = ArrayDeque<Runnable>()
    override fun dispatch(context: CoroutineContext, block: Runnable) { waiting += block }
    fun work() { while (waiting.isNotEmpty()) waiting.removeFirst().run() }
}

class SentenceBookTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private var locked = false
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private val file get() = File(folder.root, "sentences.sealed")
    private fun book(disk: CoroutineDispatcher = Dispatchers.Unconfined) = SentenceBook(file, vault, { locked }, CoroutineScope(Dispatchers.Unconfined), disk) { now }
    private fun SentenceBook.learn(sentence: String, times: Int) = repeat(times) { learn(sentence) }
    private fun days(n: Int) { now += n * 24 * 60 * 60_000L }

    @Test fun itIsOfSomeUseOnTheFirstDay() {
        val all = SentenceStarters.phrases
        assertTrue("${all.size}", all.size >= 280)
        assertEquals("one is there twice", all.size, all.map { it.id }.toSet().size)
        for (phrase in all) {
            assertTrue(phrase.text, phrase.words.size in 3..12)
            assertTrue(phrase.text, Wording.isHarmless(phrase.text))
        }
        val book = book()
        assertEquals("On my way in a few minutes", book.finish("").first())
        assertEquals(3, book.finish("").size)
        assertEquals("a sentence begins here too", 3, book.finish("Done. ").size)
        assertEquals(3, book.finish("Done!\n").size)
        assertTrue("what you think" in book.finish("Let me know "))
        assertTrue("with no space yet", "what you think" in book.finish("ok, let me know"))
        assertTrue("and see how it looks" in book.finish("test it"))
        assertEquals(listOf("way in a few minutes"), book.finish("On my", limit = 1))
    }

    @Test fun nothingToGoOnIsNothingToSay() {
        val book = book()
        for (text in listOf("the ", "she bought a zebra ", "thi", "it was a ", "Done.", "Really?")) assertEquals(text, emptyList<String>(), book.finish(text))
        assertEquals(emptyList<String>(), book.finish("", limit = 0))
    }

    @Test fun whatYouWroteComesBeforeYapsOwn() {
        val book = book()
        book.learn("Let me know once the kubelet restarts.")
        assertEquals("once the kubelet restarts", book.finish("let me know ").first())
        assertEquals("from the middle too", listOf("the kubelet restarts"), book.finish("know once "))
        assertEquals("whatever its capitals", listOf("restarts"), book.finish("Once THE kubelet"))
        assertEquals("one everyday word says nothing", emptyList<String>(), book.finish("he took the "))
        assertFalse("once is no habit", "Let me know once the kubelet restarts" in book.finish("", 50))
        book.learn("let me know once the kubelet restarts")
        assertEquals("Let me know once the kubelet restarts", book.finish("").first())
    }

    @Test fun habitsGrowAndFade() {
        val book = book()
        book.learn("Ping the staging server before lunch", 2)
        book.learn("Ping the staging cluster after standup", 5)
        assertEquals(listOf("cluster after standup", "server before lunch"), book.finish("ping the staging "))
        days(120)
        book.learn("Ping the staging server before lunch")
        assertEquals("server before lunch", book.finish("ping the staging ").first())
    }

    @Test fun whatYouTookBackOutStaysAwayUntilYouWriteItAgain() {
        val book = book()
        book.learn("Book the big room for Monday", 2)
        assertEquals("big room for Monday", book.finish("Book the ").first())
        book.unlearn("Book the big room for Monday")
        assertFalse("big room for Monday" in book.finish("Book the ", 50))
        book.learn("Book the big room for Monday")
        assertTrue("big room for Monday" in book.finish("Book the ", 50))
    }

    @Test fun oneOfYapsOwnThatYouTookBackOutIsGoneOnlyThere() {
        val book = book()
        book.unlearn("Let me know how it goes")
        assertFalse("how it goes" in book.finish("let me know ", 50))
        assertFalse("how it goes" in book.finish("ok, let me know ", 50))
        assertTrue("how it goes" in book.finish("I'll let you know ", 50))
        book.unlearn("Sounds good, see you then")
        assertFalse("Sounds good, see you then" in book.finish("", 50))
        assertFalse("still the next time", "how it goes" in book().finish("let me know ", 50))
    }

    @Test fun nothingSecretIsKept() {
        val book = book()
        val secrets = listOf(
            "my password is hunter2", "Ana's password hunter2 still works", "the PIN is my birthday", "the code is 482913", "the door code is 4821",
            "write to ana@example.com today", "see https://example.com/a for more", "look at example.com for more", "card 4242 4242 4242 4242 please",
            "try 4 8 2 1 at the door", "use hunter2!Horse to get in", "my number is 555 0100",
        )
        for (text in secrets) book.learn(text, 2)
        assertFalse("not even a file", file.exists())
    }

    @Test fun onlySentencesAreKept() {
        val book = book()
        for (text in listOf("", "ok", "see you", "🔥 🔥 🔥", "HELP ME RIGHT NOW", "a ${"x".repeat(40)} b c", "one two three four five six seven eight nine ten eleven twelve thirteen")) book.learn(text, 2)
        assertFalse(file.exists())
        book.learn("If the build is green by noon, we ship it to everyone, and then we all go home early")
        assertEquals("a long one in its parts", listOf("it to everyone"), book.finish("we ship "))
        book.learn("The demo went well. Dr. Rao liked the graphs!")
        assertEquals("two are two", listOf("liked the graphs"), book.finish("Dr. Rao "))
    }

    @Test fun otherScriptsWorkToo() {
        val book = book()
        book.learn("मैं घर आ रहा हूँ", 2)
        assertEquals("रहा हूँ", book.finish("मैं घर आ").first())
        book.learn("Zoë's café is open late")
        assertEquals("is open late", book.finish("zoë’s café ").first())
    }

    @Test fun itIsThereTheNextTimeAndNobodyElseCanReadIt() {
        book().learn("Water the ficus every morning")
        assertEquals(listOf("every morning"), book().finish("water the ficus "))
        assertFalse("ficus" in file.readText(Charsets.ISO_8859_1))
    }

    @Test fun privacyLockEmptiesItAndLeavesTheFile() {
        val book = book()
        book.learn("Water the ficus every morning", 2)
        val saved = file.readBytes()
        locked = true
        assertEquals(emptyList<String>(), book.finish("water the ficus "))
        assertFalse("Water the ficus every morning" in book.finish("", 50))
        assertTrue("Yap's own are still there", book.finish("").isNotEmpty())
        book.learn("Typed under the lock tonight", 2)
        book.unlearn("Water the ficus every morning")
        assertEquals("one that starts locked reads nothing", emptyList<String>(), book().finish("water the ficus "))
        assertTrue(saved.contentEquals(file.readBytes()))
        locked = false
        assertEquals(listOf("every morning"), book.finish("water the ficus "))
        assertEquals(emptyList<String>(), book.finish("typed under the "))
    }

    @Test fun nobodyWaitsForTheDisk() {
        book().learn("Water the ficus every morning")
        val disk = SlowDisk()
        val book = book(disk)
        assertEquals("not read yet", emptyList<String>(), book.finish("water the ficus "))
        book.learn("Water the fern on Sundays")
        disk.work()
        assertEquals("what came before it was read counts", listOf("every morning"), book.finish("water the ficus "))
        assertEquals(listOf("on Sundays"), book.finish("water the fern "))
        assertEquals(2, listOf("ficus every morning", "fern on Sundays").count { it in book().finish("water the ", 50) })
    }

    @Test fun lockedWhileItIsReadNothingComesOut() {
        book().learn("Water the ficus every morning")
        val disk = SlowDisk()
        val book = book(disk)
        locked = true
        disk.work()
        assertEquals(emptyList<String>(), book.finish("water the ficus "))
        locked = false
        book.refresh()
        disk.work()
        assertEquals(listOf("every morning"), book.finish("water the ficus "))
    }

    @Test fun forgettingIsForGoodUnderTheLockToo() {
        val book = book()
        book.learn("Forget that I said this", 2)
        locked = true
        book.forgetAll()
        assertEquals(0, folder.root.listFiles()!!.size)
        locked = false
        assertEquals(emptyList<String>(), book.finish("forget that I "))
        assertEquals(emptyList<String>(), book().finish("forget that I "))
        book.learn("Start over from here on")
        assertEquals(listOf("from here on"), book().finish("start over "))
    }

    @Test fun forgottenWhileItIsReadItStaysForgotten() {
        book().learn("Forget that I said this")
        val disk = SlowDisk()
        val book = book(disk)
        book.forgetAll()
        disk.work()
        assertEquals(emptyList<String>(), book.finish("forget that I "))
        assertFalse(file.exists())
    }

    @Test fun aFileThatCantBeReadIsSetAsideNotWrittenOver() {
        book().learn("Water the ficus every morning")
        val broken = file.readBytes().also { it[20] = (it[20].toInt() xor 1).toByte() }
        file.writeBytes(broken)
        val book = book()
        book.learn("Better than what was there")
        val aside = folder.root.listFiles()!!.single { "unreadable" in it.name }
        assertTrue(broken.contentEquals(aside.readBytes()))
        assertEquals(listOf("what was there"), book().finish("better than "))
    }

    @Test fun thereIsAnEndToHowMuchIsKeptAndItStaysQuick() {
        val disk = SlowDisk()
        val book = book(disk)
        disk.work()
        book.learn("Keep this one around for good", 5)
        fun word(n: Int) = "${'a' + n / 26 % 26}${'a' + n % 26}q"
        for (n in 0 until 1_300) { now += 1_000; book.learn("${word(n)} wonderfully ${word(n + 9)} ${word(n + 77)} ${'a' + n / 676}z we should keep going") }
        disk.work()
        assertTrue("${file.length()}", file.length() < 300_000)
        assertEquals("what counts for most stays", "one around for good", book().finish("keep this ").first())
        repeat(300) { book.finish("we should keep this ") }
        val fastest = (0 until 50).minOf { val from = System.nanoTime(); book.finish("we should keep this "); System.nanoTime() - from } / 1e6
        println("SentenceBook.finish, full: %.2f ms, %d bytes".format(fastest, file.length()))
        assertTrue("$fastest ms", fastest < 10)
    }

    @Test fun whereASentenceBegins() {
        for (text in listOf("", "  ", "Done. ", "Really? ", "He said \"no.\" ", "one\n", "(")) assertEquals(text, 0, Wording.open(text)?.size)
        assertNull(Wording.open("Done."))
        assertEquals(listOf("Dr.", "Rao"), Wording.open("Hi. Dr. Rao ")!!.map { it.text })
        assertEquals(listOf("costs", "3.50", "now"), Wording.open("It is. costs 3.50 now")!!.map { it.text })
    }
}
