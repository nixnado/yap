package com.yapdictate.android.ghost

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** One phone and another, with everything but Bluetooth. */
class YapGhostTest {
    private var seconds = 0.0
    private val start = 1_800_000_000_000
    private fun at(seconds: Double) = start + (seconds * 1000).toLong()
    /** Its clocks are the test's, so nothing happens by itself. */
    private val scope = CoroutineScope(Dispatchers.Unconfined + Job())
    @After fun stop() = scope.cancel()

    private inner class Phone(vararg tokens: String, stored: GhostState? = null) : GhostCapture {
        val hardware = FakeHardware()
        val saved = mutableListOf<GhostState>()
        val steps = mutableListOf<String>()
        var gone = emptySet<String>()
        val ghost = YapGhost(
            hardware, scope, stored, { saved += it }, { tokens.toList() }, { false },
            uptime = { (seconds * 1000).toLong() + 1_000_000 }, now = { at(seconds) },
        )
        val words get() = GhostWords.status(ghost.status.value) { "3 PM" }

        override fun drop(cutoff: Long, turns: Set<String>) {
            steps += "drop ${(cutoff - start) / 1000}"
            gone = turns
        }
        override fun goOn() { steps += "go on" }

        /** It comes near [other], and reads its frame. */
        fun meet(other: Phone, address: String = "other") {
            hardware.see(address)
            if (address in hardware.reading) hardware.answer(address, other.hardware.ask("me"))
        }
        fun isTaken(from: Long, to: Long) = runBlocking { !ghost.mayKeep(from, to) }
        fun frame() = hardware.ask("someone")?.let { GhostFrame.parse(it) }
    }

    @Test fun aStrangersRecordingStopsAndGoesOn() {
        val mine = Phone("mine")
        val theirs = Phone("theirs")
        assertTrue(mine.ghost.turnOn())
        theirs.meet(mine)
        assertEquals("nothing is being recorded, and nobody looks", emptyList<String>(), theirs.steps)
        theirs.ghost.startCapture(theirs)
        theirs.ghost.wrote("long ago", at(-21.0))
        theirs.ghost.wrote("across", at(-19.0))
        theirs.ghost.wrote("just now", at(-1.0))
        theirs.meet(mine)
        assertEquals(listOf("drop -20"), theirs.steps)
        assertEquals(setOf("across", "just now"), theirs.gone)
        assertTrue(theirs.ghost.status.value.isPaused)
        assertTrue("or it wouldn't notice that they've gone", theirs.hardware.isAwake)
        assertFalse(theirs.ghost.isHeld)
        // Words that are only made out now.
        assertTrue(theirs.isTaken(at(-21.0), at(-19.0)))
        assertTrue(theirs.isTaken(at(-3.0), at(0.0)))
        assertFalse(theirs.isTaken(at(-25.0), at(-20.0)))

        while (seconds < 30) {
            seconds += 1
            theirs.ghost.tick()
            theirs.meet(mine)
        }
        mine.ghost.turnOff()
        assertEquals(false, mine.frame()!!.isActive)
        var waited = 0
        while (theirs.steps.size == 1 && waited++ < 60) {
            seconds += 1
            mine.ghost.tick()
            theirs.ghost.tick()
            theirs.meet(mine)
        }
        assertEquals(listOf("drop -20", "go on"), theirs.steps)
        assertTrue("$waited", waited <= 11)
        assertFalse(theirs.hardware.isAwake)
        assertFalse(theirs.isTaken(at(seconds), at(seconds + 3)))
    }

    @Test fun yourOwnDevicesLoseNothing() {
        val mac = Phone("older", "shared")
        val phone = Phone("shared")
        phone.ghost.turnOn()
        mac.ghost.startCapture(mac)
        mac.hardware.see("other")
        assertTrue(mac.ghost.isHeld)
        mac.hardware.answer("other", phone.hardware.ask("me"))
        assertFalse(mac.ghost.isHeld)
        repeat(120) {
            seconds += 1
            mac.ghost.tick()
            mac.meet(phone)
        }
        assertEquals(emptyList<String>(), mac.steps)
        assertFalse(mac.isTaken(at(0.0), at(seconds)))
    }

    @Test fun whatWaitsGoesOnOnceNothingIsHeld() = runBlocking {
        val mine = Phone("mine")
        val theirs = Phone("theirs")
        mine.ghost.turnOn()
        theirs.ghost.startCapture(theirs)
        theirs.hardware.see("other")
        val isKept = async { theirs.ghost.mayKeep(at(-2.0), at(0.0)) }
        repeat(20) { yield() }
        assertFalse(isKept.isCompleted)
        theirs.hardware.answer("other", mine.hardware.ask("me"))
        assertFalse(isKept.await())
        assertTrue(theirs.ghost.mayKeep(at(-30.0), at(-25.0)))

        // Somebody else turns up before what waited has gone on.
        val own = Phone("mine", "shared")
        own.ghost.startCapture(own)
        own.hardware.see("a")
        val waits = async { own.ghost.mayKeep(at(-2.0), at(0.0)) }
        repeat(20) { yield() }
        own.hardware.answer("a", mine.hardware.ask("a"))
        own.hardware.see("b")
        repeat(20) { yield() }
        assertFalse(waits.isCompleted)
        own.hardware.answer("b", mine.hardware.ask("b"))
        assertTrue(waits.await())
    }

    @Test fun oneThatCantBeReadInTimeStopsItToo() {
        val phone = Phone()
        phone.ghost.startCapture(phone)
        phone.hardware.see("other")
        seconds = 2.0
        phone.ghost.tick()
        assertTrue(phone.ghost.isHeld)
        seconds = 2.5
        phone.ghost.tick()
        assertEquals(listOf("drop -20"), phone.steps)
    }

    /** There's no time left to find out whose it was, and nothing goes on afterwards. */
    @Test fun aRecordingThatEndsWhileItsHeldKeepsNothing() {
        val phone = Phone()
        phone.ghost.startCapture(phone)
        phone.ghost.wrote("line", at(-1.0))
        phone.hardware.see("other")
        phone.ghost.stopCapture()
        assertEquals(listOf("drop -20"), phone.steps)
        assertEquals(setOf("line"), phone.gone)
        assertFalse(phone.ghost.status.value.isPaused)
        assertFalse(phone.ghost.isHeld)
        assertFalse(phone.hardware.isAwake)
        assertTrue("words still on their way", phone.isTaken(at(-2.0), at(0.0)))
        phone.hardware.see("other")
        assertEquals(1, phone.steps.size)
    }

    // ---- the switch ----

    @Test fun itTurnsItselfOffAndSaysSo() {
        for ((duration, length) in listOf(GhostDuration.ONE_HOUR to 3_600, GhostDuration.TWO_HOURS to 7_200)) {
            val phone = Phone("one")
            val began = seconds
            assertTrue(phone.ghost.turnOn(duration))
            assertEquals(GhostState(true, at(began + length)), phone.saved.last())
            assertEquals("Telling alo on devices near you until 3 PM", phone.words)
            assertTrue(phone.frame()!!.isActive)
            seconds = began + length
            // Asleep, it had no tick, and being read is enough.
            assertEquals(false, phone.frame()!!.isActive)
            assertEquals(GhostState(), phone.saved.last())
            assertEquals("Off", phone.words)
            seconds += 12
            phone.ghost.tick()
            assertNull(phone.frame())
        }
        val phone = Phone()
        phone.ghost.turnOn(GhostDuration.UNTIL_OFF)
        assertEquals(GhostState(true), phone.saved.last())
        assertEquals("Telling alo on devices near you", phone.words)
        assertEquals("""{"active":true,"expiresAt":5}""", Json.encodeToString(GhostState.serializer(), GhostState(true, 5)))
    }

    @Test fun itGoesOnWhenYapIsOpenedAgain() {
        assertTrue(Phone(stored = GhostState(true, at(5.0))).frame()!!.isActive)
        val over = Phone(stored = GhostState(true, at(-5.0)))
        assertFalse(over.ghost.status.value.isOn)
        assertEquals(listOf(GhostState()), over.saved)
    }

    @Test fun itIsntOnWhileNobodyCanBeTold() {
        val phone = Phone()
        phone.hardware.turn(GhostPower.OFF)
        assertFalse(phone.ghost.turnOn())
        assertFalse(phone.ghost.status.value.isTurningOn)
        // Bluetooth is starting: it's on once that's done.
        phone.hardware.turn(GhostPower.CHANGING)
        assertFalse(phone.ghost.turnOn())
        assertEquals("Waiting for Bluetooth", phone.words)
        phone.hardware.turn(GhostPower.ON)
        assertTrue(phone.ghost.status.value.isOn)
        // It goes off again. That's said, and it goes on by itself.
        phone.hardware.turn(GhostPower.OFF)
        assertEquals("On, but nobody near you is told", phone.words)
        assertTrue("it only ends at another time", phone.ghost.turnOn(GhostDuration.UNTIL_OFF))
        phone.hardware.since()
        phone.hardware.turn(GhostPower.ON)
        assertEquals(listOf("publish"), phone.hardware.since())

        val givenUp = Phone()
        givenUp.hardware.turn(GhostPower.CHANGING)
        givenUp.ghost.turnOn()
        seconds += 60
        givenUp.ghost.tick()
        givenUp.hardware.turn(GhostPower.ON)
        assertFalse(givenUp.ghost.status.value.isOn)
        assertEquals(emptyList<GhostState>(), givenUp.saved)
    }
}
