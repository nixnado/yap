package com.yapdictate.android.gestures

import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.speech.DictationState
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Delay
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.Runnable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.coroutines.CoroutineContext

class EarTalkTest {
    /** Time only passes when it's told to. */
    @OptIn(InternalCoroutinesApi::class, ExperimentalCoroutinesApi::class)
    private class Clock : CoroutineDispatcher(), Delay {
        var now = 0L
        private val due = ArrayList<Pair<Long, () -> Unit>>()
        override fun dispatch(context: CoroutineContext, block: Runnable) = block.run()
        override fun scheduleResumeAfterDelay(timeMillis: Long, continuation: CancellableContinuation<Unit>) {
            due += now + timeMillis to { if (continuation.isActive) with(continuation) { resumeUndispatched(Unit) } }
        }
        fun pass(ms: Long) {
            val end = now + ms
            while (true) { val next = due.filter { it.first <= end }.minByOrNull { it.first } ?: break; due.remove(next); now = next.first; next.second() }
            now = end
        }
    }

    private val clock = Clock()
    private val ana = YapPerson(id = "ana", name = "Ana")
    private val ben = YapPerson(id = "ben", name = "Ben")
    private val log = ArrayList<String>()
    private var news = listOf<YapMessage>()
    private var itself = true
    private var goes = true
    /** How many lines it gets through before something stops it. */
    private var reads = Int.MAX_VALUE

    private val mic = object : EarTalk.Mic {
        override var isActive = false
        override fun start() { isActive = true; log += "mic on" }
        override fun stop() { isActive = false; log += "mic off" }
        override fun cancel() { isActive = false; log += "mic dropped" }
        override fun reset() {}
    }
    private val voice = object : EarTalk.Voice {
        override suspend fun read(lines: List<String>, onRead: (Int) -> Unit): Boolean { val n = minOf(reads, lines.size); lines.take(n).forEachIndexed { i, s -> kotlinx.coroutines.delay(1_000); log += "read: $s"; onRead(i) }; return n == lines.size }
        override fun hush() { log += "hush" }
    }
    private val host = object : EarTalk.Host {
        override fun fresh(who: YapPerson) = news
        override fun heard(who: YapPerson, messages: List<YapMessage>) { news = news - messages.toSet() }
        override fun buzz(who: YapPerson): Long { log += "buzz ${who.name}"; return 500 }
        override fun written(raw: String) = raw.trim().replaceFirstChar { it.uppercase() }
        override fun sendsItself(who: YapPerson) = itself
        override fun send(who: YapPerson, text: String): Boolean { log += "sent to ${who.name}: $text"; return goes }
        override fun leave(who: YapPerson, text: String) { log += "left for ${who.name}: $text" }
        override fun say(what: String) { log += "said: $what" }
    }
    private val ear = EarTalk(CoroutineScope(clock), mic, voice, host) { clock.now }

    private fun wrote(vararg text: String) { news = text.mapIndexed { i, t -> YapMessage("chat", t, i.toLong()) } }
    private fun speak(text: String) { ear.hears(DictationState.Listening("")); ear.hears(DictationState.Listening(text)) }
    private fun answer(text: String) { speak(text); ear.lowered(false); ear.hears(DictationState.Finishing(text)); ear.hears(DictationState.Done(text)) }

    @Test fun cancellingDropsReadingTheLiveReplyAndThePendingSend() {
        wrote("One")
        ear.raised(ana)
        ear.cancel()
        clock.pass(5000)
        assertFalse("mic on" in log)
        wrote()
        ear.raised(ana)
        answer("first")
        ear.raised(ana)
        speak("second")
        ear.cancel()
        assertEquals("", ear.live)
        assertFalse(mic.isActive)
        ear.raised(ana)
        answer("third")
        ear.cancel()
        clock.pass(5000)
        assertEquals(Ear.Quiet, ear.phase)
        assertFalse(log.any { it.startsWith("sent") || it.startsWith("left") || it.startsWith("read") })
    }

    @Test fun `it reads you what's new, listens, and sends what you said a moment after`() {
        wrote("Are you still coming?", "I can save you a seat")
        assertTrue(ear.raised(ana))
        assertTrue(ear.isReading)
        clock.pass(5_000)
        assertEquals(listOf("buzz Ana", "read: Are you still coming?", "read: I can save you a seat", "mic on"), log)
        answer("yes, leaving now")
        assertEquals("Yes, leaving now", (ear.phase as Ear.Going).text)
        clock.pass(2_900)
        assertFalse(log.any { it.startsWith("sent") })
        clock.pass(200)
        assertEquals("sent to Ana: Yes, leaving now", log.last())
        assertEquals(Ear.Quiet, ear.phase)
    }

    @Test fun `with nothing new it's your turn at once`() { ear.raised(ana); assertEquals(listOf("mic on"), log) }

    @Test fun `a message that comes in while it's reading is read as well`() {
        wrote("One")
        ear.raised(ana); clock.pass(700)
        news = news + YapMessage("chat", "Two", 9)
        clock.pass(5_000)
        assertEquals(listOf("read: One", "read: Two", "mic on"), log.drop(1))
    }

    @Test fun `if it can't be read, you can still answer`() { wrote("One"); reads = 0; ear.raised(ana); clock.pass(1_000); assertEquals(listOf("buzz Ana", "mic on"), log); assertEquals(1, news.size) }

    @Test fun `touched, it waits in the bar and isn't sent`() {
        ear.raised(ana); answer("see you")
        clock.pass(1_000); ear.hold(); clock.pass(10_000)
        assertEquals("left for Ana: See you", log.last())
        assertFalse(log.any { it.startsWith("sent") })
    }

    @Test fun `lowered while it's reading, nothing is recorded or sent`() {
        wrote("One", "Two")
        ear.raised(ana); clock.pass(900); ear.lowered(false); clock.pass(20_000)
        assertFalse(log.any { it == "mic on" || it.startsWith("sent") })
        assertEquals(Ear.Quiet, ear.phase)
        assertEquals(2, news.size)
    }

    @Test fun `lifted again, it goes on from where it was`() {
        wrote("One", "Two", "Three")
        ear.raised(ana); clock.pass(2_900); ear.lowered(false); clock.pass(20_000)
        ear.raised(ana); clock.pass(5_000)
        assertEquals(listOf("read: One", "read: Two", "read: Three"), log.filter { it.startsWith("read") })
        assertTrue(ear.phase is Ear.YourTurn)
    }

    @Test fun `saying nothing sends nothing`() {
        ear.raised(ana); ear.lowered(heardNothing = true); clock.pass(10_000)
        assertEquals(listOf("mic on", "mic dropped"), log)
        log.clear()
        ear.raised(ana); ear.hears(DictationState.Listening("")); ear.lowered(false); ear.hears(DictationState.Error("Didn't catch that")); clock.pass(10_000)
        assertEquals(listOf("mic on", "mic off"), log)
    }

    @Test fun `lifted again before it goes, it's said over`() {
        ear.raised(ana); answer("see you at six")
        clock.pass(1_000)
        assertTrue(ear.raised(ana)); clock.pass(10_000)
        answer("see you at seven"); clock.pass(3_100)
        assertEquals(listOf("sent to Ana: See you at seven"), log.filter { it.startsWith("sent") || it.startsWith("left") })
    }

    @Test fun `lifted again and then nothing, the first answer isn't lost`() {
        ear.raised(ana); answer("see you at six"); clock.pass(1_000)
        ear.raised(ana); ear.lowered(heardNothing = true); clock.pass(10_000)
        assertEquals("left for Ana: See you at six", log.last())
        assertFalse(log.any { it.startsWith("sent") })
    }

    @Test fun `an answer on its way to one person never goes to another`() {
        ear.raised(ana); answer("see you"); ear.raised(ben); answer("not today"); clock.pass(5_000)
        assertEquals(listOf("left for Ana: See you", "sent to Ben: Not today"), log.filter { it.startsWith("sent") || it.startsWith("left") })
    }

    @Test fun `with the conversation gone before you saw it, it isn't sent`() {
        ear.raised(ana); speak("see you"); ear.lowered(false); ear.away(); ear.hears(DictationState.Done("see you")); clock.pass(10_000)
        assertEquals("left for Ana: See you", log.last())
        log.clear()
        ear.raised(ana); speak("see you"); ear.away(); clock.pass(10_000)
        assertEquals(listOf("mic on", "mic dropped", "left for Ana: See you"), log)
    }

    @Test fun `what you saw going goes, even if you've left`() { ear.raised(ana); answer("see you"); ear.away(); clock.pass(3_100); assertEquals("sent to Ana: See you", log.last()) }

    @Test fun `where it can't be sent from here, or you'd rather not, it waits`() {
        itself = false
        ear.raised(ana); answer("see you"); clock.pass(10_000)
        assertEquals("left for Ana: See you", log.last())
        itself = true; goes = false; log.clear()
        ear.raised(ana); answer("see you"); clock.pass(3_100)
        assertEquals(listOf("sent to Ana: See you", "left for Ana: See you"), log.takeLast(2))
    }

    @Test fun `the microphone taken away keeps what you'd said`() {
        ear.raised(ana); speak("see you at"); ear.hears(DictationState.Idle); clock.pass(10_000)
        assertEquals("left for Ana: See you at", log.last())
        assertFalse(log.any { it.startsWith("sent") })
    }

    @Test fun `a dictation of anybody else's is none of its business`() {
        assertFalse(ear.hears(DictationState.Done("two tickets")))
        mic.isActive = true
        assertFalse(ear.raised(ana))
        assertTrue(log.isEmpty())
    }
}
