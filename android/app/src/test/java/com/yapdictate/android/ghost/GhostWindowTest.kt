package com.yapdictate.android.ghost

import com.yapdictate.android.ghost.GhostWindow.Effect.Close
import com.yapdictate.android.ghost.GhostWindow.Effect.Hold
import com.yapdictate.android.ghost.GhostWindow.Effect.Open
import com.yapdictate.android.ghost.GhostWindow.Effect.Release
import com.yapdictate.android.ghost.GhostWindow.Reading.Other
import com.yapdictate.android.ghost.GhostWindow.Reading.Own
import com.yapdictate.android.ghost.GhostWindow.Reading.Unreadable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GhostWindowTest {
    private val none = emptyList<GhostWindow.Effect>()
    private fun at(seconds: Double) = 1_800_000_000_000 + (seconds * 1000).toLong()
    private fun at(seconds: Int) = at(seconds.toDouble())

    @Test fun yourOwnDeviceIsHeldForAndReleased() {
        val window = GhostWindow()
        assertEquals(listOf(Hold), window.sighted("mine", -60, at(0)))
        assertEquals(listOf(Release), window.read("mine", Own, at(1)))
        for (second in 2 until 100) assertEquals(none, window.sighted("mine", -40, at(second)))
        assertNull(window.nextDeadline)
    }

    @Test fun aStrangerOpensAndEndingCloses() {
        var window = GhostWindow()
        assertEquals(listOf(Hold), window.sighted("ghost", -70, at(0)))
        assertEquals(listOf(Open(at(-20))), window.read("ghost", Other(true), at(1)))
        assertEquals("not seen for a hundred seconds", listOf(Close, Hold), window.sighted("ghost", -70, at(100)))

        window = GhostWindow()
        window.sighted("ghost", -70, at(0))
        window.read("ghost", Other(true), at(1))
        assertEquals(none, window.read("ghost", Other(false), at(10)))
        assertEquals(at(15), window.nextDeadline)
        // Being seen, or saying it again, doesn't draw it out.
        assertEquals(none, window.sighted("ghost", -40, at(13)))
        assertEquals(none, window.read("ghost", Other(false), at(14)))
        assertEquals(none, window.tick(at(14.9)))
        assertEquals(listOf(Close), window.tick(at(15)))
    }

    @Test fun itClosesTwentySecondsAfterItWasLastSeen() {
        val window = GhostWindow()
        window.sighted("ghost", -70, at(0))
        window.read("ghost", Other(true), at(1))
        assertEquals(none, window.sighted("ghost", -82, at(15)))
        // Too far away to count, and "not known".
        assertEquals(none, window.sighted("ghost", -83, at(30)))
        assertEquals(none, window.sighted("ghost", 127, at(31)))
        assertEquals(at(35), window.nextDeadline)
        assertEquals(none, window.tick(at(34.9)))
        assertEquals(listOf(Close), window.tick(at(35)))
    }

    @Test fun oneThatCantBeReadIsntTakenForYourOwn() {
        for (reading in listOf(Unreadable, Other(false))) {
            val window = GhostWindow()
            window.sighted("ghost", -60, at(0))
            assertEquals(listOf(Open(at(-20))), window.read("ghost", reading, at(1)))
        }
        val window = GhostWindow()
        window.sighted("mine", -60, at(0))
        assertEquals(none, window.tick(at(2.4)))
        assertEquals(listOf(Open(at(-20))), window.tick(at(2.5)))
        assertEquals("it was your own after all", listOf(Close), window.read("mine", Own, at(4)))
    }

    @Test fun farAwayIsNobody() {
        val window = GhostWindow()
        for (rssi in listOf(-73, -100, 127, 20)) assertEquals(none, window.sighted("far$rssi", rssi, at(0)))
        assertNull(window.nextDeadline)
    }

    @Test fun theCutoffIsNeverMoreThanThirtySecondsBack() {
        assertEquals(at(-20), GhostWindow.cutoff(at(0), at(2.5)))
        assertEquals(at(-20), GhostWindow.cutoff(at(0), at(10)))
        assertEquals(at(470), GhostWindow.cutoff(at(0), at(500)))
        // Yap wasn't run for a minute, with a beacon unread.
        val window = GhostWindow()
        window.sighted("ghost", -60, at(0))
        assertEquals("nobody is left to close it later", listOf(Open(at(30)), Close), window.tick(at(60)))
    }

    @Test fun severalAreWaitedOut() {
        val window = GhostWindow()
        assertEquals(listOf(Hold), window.sighted("mine", -60, at(0)))
        assertEquals(none, window.sighted("first", -60, at(1)))
        assertEquals("the other is still unread", none, window.read("mine", Own, at(1.5)))
        assertEquals(listOf(Open(at(-19))), window.read("first", Other(true), at(2)))
        assertEquals(none, window.sighted("second", -60, at(5)))
        assertEquals("nothing more is taken back", none, window.read("second", Other(true), at(6)))
        assertEquals(none, window.read("first", Other(false), at(7)))
        assertEquals(none, window.tick(at(13)))
        assertEquals("not the one that has ended long ago, over and over", at(26), window.nextDeadline)
        assertEquals(none, window.read("second", Other(false), at(14)))
        assertEquals(listOf(Close), window.tick(at(19)))
    }

    @Test fun anyNumberOfBeaconsIsNoMoreThanOne() {
        val window = GhostWindow()
        val opened = (0 until 5_000).flatMap { index ->
            val now = at(index / 100.0)
            (window.sighted("$index", -50, now) + window.read("$index", Other(true), now)).filterIsInstance<Open>().onEach { assertTrue(it.cutoff >= now - 30_000) }
        }
        assertEquals(1, opened.size)
    }

    @Test fun stoppingGivesBackWhatIsHeld() {
        val window = GhostWindow()
        assertEquals(none, window.stop())
        window.sighted("a", -60, at(0))
        assertEquals(listOf(Release), window.stop())
        window.sighted("b", -60, at(0))
        assertEquals(listOf(Open(at(-20))), window.settleHold(at(1)))
        assertEquals(listOf(Close), window.stop())
        assertNull(window.nextDeadline)
    }

    /** They turned it off, and on again. Their beacon was seen all the while. */
    @Test fun oneThatEndedAndIsTurnedOnAgainIsntOverlooked() {
        fun ended() = GhostWindow().also {
            it.sighted("ghost", -60, at(0))
            it.read("ghost", Other(true), at(1))
            it.read("ghost", Other(false), at(10))
            assertEquals(listOf(Close), it.tick(at(15)))
        }
        for (reading in listOf(Other(true), Unreadable)) {
            val window = ended()
            assertEquals("it may still say that it's ending", none, window.sighted("ghost", -60, at(18)))
            assertEquals(listOf(Open(at(-1))), window.read("ghost", reading, at(19)))
        }
        // Never read again: being seen doesn't keep it known as one that has ended.
        val unread = ended()
        assertEquals(listOf(Hold, Open(at(5))), (16..30).flatMap { unread.sighted("ghost", -60, at(it)) })
        // While it says that it's ending, that's all it is.
        val ending = ended()
        for (half in 32 until 2 * (10 + GhostSession.ENDING_SERVE.toInt() / 1000)) {
            assertEquals(none, ending.sighted("ghost", -60, at(half / 2.0)) + ending.read("ghost", Other(false), at(half / 2.0)))
        }
        assertTrue(GhostWindow.ENDED_MEMORY > GhostSession.ENDING_SERVE && GhostWindow.ENDED_MEMORY < GhostWindow.PRE_ROLL)
    }

    /** A new beacon every few milliseconds, and none of them ever read. */
    @Test fun aFloodOfUnreadBeaconsIsntHeldForForever() {
        val window = GhostWindow()
        assertEquals(listOf(Hold, Open(at(-20))), (0 until 65).flatMap { window.sighted("$it", -60, at(it / 100.0)) })
        for (index in 65 until 2_000) assertEquals(none, window.sighted("$index", -60, at(index / 100.0)))
        val other = GhostWindow()
        repeat(64) { other.sighted("$it", -60, at(0)) }
        assertEquals(listOf(Open(at(-20))), other.read("own", Own, at(1)))
        assertEquals(listOf(Close), other.tick(at(20)))
    }

    @Test fun aClockSetBackMakesNothingLastLonger() {
        val window = GhostWindow()
        window.sighted("ghost", -60, at(0))
        window.read("ghost", Other(true), at(1))
        assertEquals(none, window.tick(at(-86_400)))
        assertEquals(listOf(Close), window.tick(at(-86_400 + 20)))
    }

    // ---- what was heard ----

    @Test fun whatWasSaidInAWindowIsntKept() {
        val quarantine = GhostQuarantine()
        assertFalse(quarantine.contains(at(-25), at(-15)))
        quarantine.open(at(-20), at(0))
        for ((from, to) in listOf(-25 to -19, -20 to -15, -3 to 0, -1 to 2)) assertTrue("$from to $to", quarantine.contains(at(from), at(to)))
        for ((from, to) in listOf(-30 to -20, 0 to 3, 5 to 9)) assertFalse("$from to $to", quarantine.contains(at(from), at(to)))
    }

    @Test fun aWindowTakesTheLinesThatGoOnPastItsCutoff() {
        val recent = GhostRecent()
        for ((line, to) in listOf("before" to 10, "across" to 15, "after" to 25)) recent.add(line, at(to), uptime = to * 1000L)
        assertEquals(setOf("across", "after"), recent.take(at(14), 29_000))
        assertEquals("done with", emptySet<String>(), recent.take(at(0), 29_000))
        recent.add("long ago", at(100), uptime = 0)
        assertEquals("whatever the clock says", emptySet<String>(), recent.take(at(0), 31_000))
    }
}
