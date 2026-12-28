package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Delay
import kotlinx.coroutines.DisposableHandle
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.coroutines.CoroutineContext

class MacFollowerTest {
    /** A clock that only moves when it's told to, and everything that waits for it. */
    @OptIn(InternalCoroutinesApi::class)
    private class Clock : CoroutineDispatcher(), Delay {
        var now = 0L
        private val soon = ArrayDeque<Runnable>()
        private val later = ArrayList<Pair<Long, Runnable>>()
        override fun dispatch(context: CoroutineContext, block: Runnable) { soon += block }
        override fun scheduleResumeAfterDelay(timeMillis: Long, continuation: CancellableContinuation<Unit>) { later += now + timeMillis to Runnable { with(continuation) { resumeUndispatched(Unit) } } }
        override fun invokeOnTimeout(timeMillis: Long, block: Runnable, context: CoroutineContext) = DisposableHandle { }
        fun settle() { while (soon.isNotEmpty()) soon.removeFirst().run() }
        fun pass(ms: Long) {
            val end = now + ms
            settle()
            while (true) { val next = later.minByOrNull { it.first }?.takeIf { it.first <= end } ?: break; later -= next; now = next.first; next.second.run(); settle() }
            now = end
        }
    }

    private val clock = Clock()
    private val asked = ArrayList<Long>()
    private var answers = true
    private var allowed = MutableStateFlow(true)
    private val front = MutableStateFlow(false)
    private val reading = MutableStateFlow(false)
    private val follower = MacFollower({ allowed.value }, { clock.now }) { asked += clock.now; answers }
    private val job = Job()
    private fun start() { CoroutineScope(clock + job).launch { follower.follow(front, reading, allowed) }; clock.settle() }
    @After fun stop() = job.cancel()
    private val minute = 60_000L

    @Test fun openingYapAsksOnce() {
        start(); clock.pass(10 * minute)
        assertTrue("closed", asked.isEmpty())
        front.value = true; clock.pass(30 * minute)
        assertEquals(1, asked.size)
        front.value = false; clock.pass(10_000); front.value = true; clock.pass(5_000)
        assertEquals("a while later it asks again", 2, asked.size)
        front.value = false; clock.pass(10_000); front.value = true; clock.pass(minute)
        assertEquals("but not each time you look away", 2, asked.size)
    }

    @Test fun readingAlongItAsksEveryTwoMinutes() {
        start(); front.value = true; reading.value = true; clock.pass(10 * minute + 1)
        assertEquals((0L..5L).map { it * 2 * minute }, asked)
        reading.value = false; clock.pass(20 * minute)
        assertEquals("another page", 6, asked.size)
    }

    @Test fun aMacThatsAwayIsAskedLessAndLess() {
        answers = false
        start(); front.value = true; reading.value = true; clock.pass(60 * minute)
        assertEquals(listOf(0L, 4L, 12L, 28L, 44L, 60L).map { it * minute }, asked)
        answers = true; clock.pass(16 * minute + 4 * minute)
        assertEquals("and as before once it's back", listOf(76L, 78L, 80L).map { it * minute }, asked.takeLast(3))
    }

    @Test fun lockedOrSwitchedOffItStops() {
        start(); front.value = true; reading.value = true; clock.pass(minute)
        allowed.value = false; clock.pass(20 * minute)
        assertEquals(1, asked.size)
        assertFalse(runBlocking { follower.look() })
        assertEquals(1, asked.size)
        allowed.value = true; clock.pass(1)
        assertEquals("on again, at once", 2, asked.size)
    }

    @Test fun onlyAMacThatEncryptsIsFollowed() {
        val sealed = YapSyncState(host = "192.168.1.9", token = "t", sealedKey = "k")
        assertTrue(mayFollowMac(YapSettings(), sealed))
        assertFalse(mayFollowMac(YapSettings(), sealed.copy(sealedKey = null)))
        assertFalse(mayFollowMac(YapSettings(), YapSyncState()))
        assertFalse(mayFollowMac(YapSettings(privacyLockEnabled = true), sealed))
        assertFalse(mayFollowMac(YapSettings(followMac = false), sealed))
        assertFalse(mayFollowMac(YapSettings(autoSyncEnabled = false), sealed))
    }
}
