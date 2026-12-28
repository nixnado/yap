package com.yapdictate.android.ghost

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer

/** Ghost Mode over Bluetooth, but for Bluetooth itself: [GhostRadio] on a radio made of code. */
class GhostRadioTest {
    private val hardware = FakeHardware()
    private var uptime = 1_000_000L
    private var lock: () -> Boolean = { false }
    private val radio by lazy { GhostRadio(hardware, { lock() }, { uptime }) }
    private val mine = GhostKeyring(listOf("mine"))
    private val signals = mutableListOf<GhostSignal>()

    private fun pass(seconds: Int) = repeat(seconds) { uptime += 1_000; radio.tick() }
    private fun announce() = radio.announce { mine.frame(true).bytes }
    private fun listen() { radio.onSignal = { signals += it }; radio.listen(true) }

    // ---- the frame on the air ----

    @Test fun aFrameIsMadeForWhoeverReadsIt() {
        assertNull("there's nothing to say", radio.let { hardware.ask("one") })
        announce()
        val first = hardware.ask("one")!!
        assertFalse(first.contentEquals(hardware.ask("other")!!))
        val inParts = first.copyOf(22) + hardware.ask("one", 22)!!.copyOf(22) + hardware.ask("one", 44)!!
        assertArrayEquals("in three goes, with somebody else in between", first, inParts)
        assertEquals("that was all of it", 0, hardware.ask("one", 50)!!.size)
        for (offset in listOf(-1, 51)) assertNull(hardware.ask("one", offset))
        assertNull("one that was never begun", hardware.ask("nobody", 22))
        uptime += 6_000
        assertNull("nobody takes that long", hardware.ask("one", 22))
        assertFalse(first.contentEquals(hardware.ask("one")!!))
        radio.announce(null)
        for (offset in listOf(0, 22)) assertNull(hardware.ask("one", offset))
    }

    @Test fun noFrameIsServedTwice() {
        announce()
        val nonces = (0 until 400).map {
            uptime += GhostRadio.FRESH_FRAME_AFTER
            ByteBuffer.wrap(GhostFrame.parse(hardware.ask(if (it % 2 == 0) "one" else "reader $it")!!)!!.nonce)
        }
        assertEquals(400, nonces.toSet().size)
    }

    @Test fun askingFasterGetsTheSameFrame() {
        var made = 0
        radio.announce { ByteArray(50) { (made).toByte() }.also { made++ } }
        val first = hardware.ask("one")!!
        repeat(100) { assertArrayEquals(first, hardware.ask("one")) }
        assertEquals(1, made)
        hardware.ask("other")
        assertEquals(2, made)
        uptime += GhostRadio.FRESH_FRAME_AFTER
        hardware.ask("one")
        assertEquals(3, made)
    }

    // ---- Bluetooth coming and going ----

    @Test fun whatCanBeReachedIsWhatBluetoothSays() {
        assertEquals(GhostReach.READY, radio.reach)
        for ((power, reach) in listOf(GhostPower.OFF to GhostReach.OFF, GhostPower.CHANGING to GhostReach.WAITING, GhostPower.NONE to GhostReach.UNSUPPORTED, GhostPower.ON to GhostReach.READY)) {
            hardware.turn(power)
            assertEquals(reach, radio.reach)
            assertEquals(power != GhostPower.NONE, radio.mayNotice)
        }
    }

    @Test fun aPhoneThatCantAnnounceStillStopsForOthers() {
        hardware.canAnnounce = false
        assertEquals(GhostReach.UNSUPPORTED, radio.reach)
        assertTrue(radio.mayNotice)
        announce()
        listen()
        assertEquals(listOf("scan hard"), hardware.since())
        hardware.see("beacon")
        assertEquals(listOf("beacon"), hardware.reading)
    }

    /** Before Android 12 being found needs no permission, and finding others needs location. */
    @Test fun eitherHalfGoesWithoutTheOther() {
        hardware.mayListen = false
        announce()
        listen()
        assertEquals(listOf("publish"), hardware.since())
        assertEquals(GhostReach.READY to false, radio.reach to radio.mayNotice)
        hardware.mayListen = true
        pass(1)
        assertEquals(listOf("scan hard"), hardware.since())
    }

    @Test fun nothingIsDoneWithoutPermissionAndEverythingOnceItsThere() {
        hardware.mayAnnounce = false
        hardware.mayListen = false
        announce()
        listen()
        pass(60)
        assertEquals(emptyList<String>(), hardware.since())
        assertEquals(GhostReach.NOT_ALLOWED to false, radio.reach to radio.mayNotice)
        hardware.mayAnnounce = true
        hardware.mayListen = true
        radio.refresh()
        assertEquals(listOf("publish", "scan hard"), hardware.since())
        assertEquals(GhostReach.READY to true, radio.reach to radio.mayNotice)
    }

    @Test fun takenBackWhileItRunsItStopsAndDoesntTryForever() {
        announce()
        listen()
        hardware.see("beacon")
        hardware.since()
        // Everything after that is turned down too.
        repeat(3) { hardware.say(GhostEvent.Refused) }
        assertEquals(listOf("release"), hardware.since())
        assertEquals(GhostReach.NOT_ALLOWED to false, radio.reach to radio.mayNotice)
        assertNull(radio.nextTick)
        hardware.see("beacon")
        pass(60)
        assertEquals(emptyList<String>(), hardware.reading)
        assertEquals(emptyList<String>(), hardware.since())
        radio.refresh()
        assertEquals(listOf("publish", "scan hard"), hardware.since())
    }

    @Test fun itGoesOnWhereItWasWhenBluetoothComesBack() {
        announce()
        listen()
        hardware.since()
        for (power in listOf(GhostPower.OFF, GhostPower.CHANGING)) {
            hardware.see("beacon")
            hardware.turn(power)
            assertEquals(listOf("release"), hardware.since())
            assertEquals(emptySet<String>(), hardware.kept)
            assertNull(radio.nextTick)
            pass(40)
            hardware.answer("beacon", ByteArray(50))
            hardware.lose("beacon")
            assertEquals(emptyList<String>(), hardware.since())
            hardware.turn(GhostPower.ON)
            assertEquals("$power", listOf("publish", "scan hard"), hardware.since())
            hardware.turn(GhostPower.ON)
            assertEquals("it was on already", emptyList<String>(), hardware.since())
        }
    }

    @Test fun itWaitsLongerEachTimeItCantAnnounce() {
        assertEquals(listOf(0L, 2_000, 4_000, 8_000, 15_000, 15_000), (0..5).map(GhostRadio::publishAgain))
        announce()
        assertEquals(listOf("publish"), hardware.since())
        for (wait in listOf(2, 4, 8, 15, 15)) {
            repeat(2) { hardware.say(GhostEvent.Published(false)) }
            assertEquals(GhostReach.WAITING, radio.reach)
            pass(wait - 1)
            assertEquals(emptyList<String>(), hardware.since())
            pass(1)
            assertEquals(listOf("publish"), hardware.since())
        }
        hardware.say(GhostEvent.Published(true))
        assertEquals(GhostReach.READY, radio.reach)
        assertNull("nothing left to do", radio.nextTick)
        radio.announce(null)
        assertEquals(listOf("unpublish"), hardware.since())
    }

    @Test fun anAnswerThatDoesntComeIsntWaitedForForever() {
        announce()
        pass(9)
        assertEquals(GhostReach.READY, radio.reach)
        pass(1)
        assertEquals("nobody is told, and it says so", GhostReach.WAITING, radio.reach)
        pass(2)
        assertEquals(listOf("publish", "publish"), hardware.since())
        hardware.say(GhostEvent.Published(true))
        pass(60)
        assertEquals(GhostReach.READY, radio.reach)
        assertEquals(emptyList<String>(), hardware.since())
    }

    // ---- looking ----

    @Test fun itLooksHardAtFirstAndThenLightly() {
        listen()
        assertEquals(listOf("scan hard"), hardware.since())
        pass(9)
        assertEquals(emptyList<String>(), hardware.since())
        pass(1)
        assertEquals(listOf("scan"), hardware.since())
        // Android slows one down that has run for ten minutes.
        pass(299)
        assertEquals(emptyList<String>(), hardware.since())
        pass(1)
        assertEquals(listOf("scan"), hardware.since())
        // Somebody is near, and then it's one of your own.
        hardware.see("beacon")
        pass(20)
        assertEquals(listOf("scan hard"), hardware.since())
        hardware.answer("beacon", ByteArray(50))
        radio.rest("beacon")
        pass(31)
        assertEquals(listOf("scan"), hardware.since())
        radio.listen(false)
        assertEquals(listOf("stop scanning"), hardware.since())
        pass(400)
        assertEquals(emptyList<String>(), hardware.since())
    }

    /** Android turns the sixth start within thirty seconds down, and then nobody is found at all. */
    @Test fun itNeverBeginsToScanTooOften() {
        val starts = mutableListOf<Long>()
        fun note() = hardware.since().forEach { if (it.startsWith("scan")) starts += uptime }
        listen()
        for (step in 0 until 600) {
            when (step % 5) {
                0 -> { radio.listen(false); radio.listen(true) }
                1 -> { hardware.turn(GhostPower.OFF); hardware.turn(GhostPower.ON) }
                2 -> hardware.say(GhostEvent.ScanFailed)
                3 -> hardware.see("beacon $step")
            }
            note()
            pass(1)
            note()
        }
        for (start in starts) assertTrue(starts.count { it in start until start + 30_000 } <= 5)
        assertTrue("and it does go on", starts.size > 40)
    }

    @Test fun aScanThatFailedIsBegunAgain() {
        listen()
        hardware.since()
        hardware.say(GhostEvent.ScanFailed)
        pass(9)
        assertEquals(emptyList<String>(), hardware.since())
        pass(1)
        assertEquals(1, hardware.since().size)
    }

    @Test fun farAwayIsntReadAndNoMoreThanFourAtOnce() {
        listen()
        for (rssi in listOf(GhostWindow.ENTER_RSSI - 1, 127)) hardware.see("far $rssi", rssi)
        assertEquals(emptyList<String>(), hardware.reading)
        repeat(200) { hardware.see("$it") }
        assertEquals(listOf("0", "1", "2", "3"), hardware.reading)
        hardware.answer("0", null)
        assertEquals(GhostRadio.READS_AT_ONCE, hardware.reading.size)
        pass(1)
        assertEquals(GhostRadio.BEACON_LIMIT, hardware.kept.size)
    }

    @Test fun oneThatDoesntAnswerIsTriedAgainAndNotForever() {
        listen()
        hardware.see("beacon")
        repeat(2) {
            hardware.lose("beacon")
            assertEquals("at once", listOf("beacon"), hardware.reading)
        }
        hardware.lose("beacon")
        assertEquals("and then not for a while", emptyList<String>(), hardware.reading)
        pass(5)
        assertEquals(listOf("beacon"), hardware.reading)
        pass(3)
        assertEquals(listOf("beacon"), hardware.reading)
        pass(60)
        assertEquals(emptyList<String>(), hardware.reading)
        assertEquals("gone, and forgotten", emptySet<String>(), hardware.kept)
    }

    // ---- an iPhone in the background ----

    /** All it shows is a bit that others have as well: nothing stops until it has answered. */
    @Test fun anIphoneInTheBackgroundIsAskedFirst() {
        listen()
        hardware.see("iphone", isSure = false)
        assertEquals(listOf("iphone"), hardware.reading)
        assertEquals(emptyList<GhostSignal>(), signals)
        hardware.answer("iphone", mine.frame(true).bytes)
        assertEquals(GhostSignal.Sighted("iphone", -50), signals[0])
        assertTrue(signals[1] is GhostSignal.Read)
        // From here on it's like any other.
        hardware.see("iphone", -60, isSure = false)
        assertEquals(GhostSignal.Sighted("iphone", -60), signals[2])
        pass(5)
        assertEquals(listOf("iphone"), hardware.reading)
    }

    @Test fun anIphoneWithoutYapIsLeftAlone() {
        listen()
        hardware.see("other", isSure = false)
        hardware.answer("other", null)
        repeat(290) {
            pass(1)
            hardware.see("other", isSure = false)
        }
        assertEquals(emptyList<String>(), hardware.reading)
        assertEquals(emptyList<GhostSignal>(), signals)
        // Its Yap came to the front.
        hardware.see("other", isSure = true)
        assertEquals(listOf("other"), hardware.reading)
        assertEquals(1, signals.size)
    }

    /** Worked out from the service, as iPhones do it. Checked against packets from real ones for two other services. */
    @Test fun theBitOfAnIphoneInTheBackground() {
        fun bits(uuid: String): ByteArray {
            var sum = 0
            for (byte in uuid.replace("-", "").chunked(2).map { it.toInt(16) }) {
                sum = sum xor byte
                repeat(8) { sum = (sum shl 1 xor if (sum and 0x80 != 0) 9 else 0) and 0xFF }
            }
            val bit = sum and 0x7F
            return ByteArray(17).also { it[0] = 1; it[1 + bit / 8] = (1 shl bit % 8).toByte() }
        }
        assertEquals("AQAAAAAAAAAAAEAAAAAAAAA=", java.util.Base64.getEncoder().encodeToString(bits("c1f5983c-fa94-4ac8-8e2e-bb86d6de9b21")))
        assertEquals(0x10, bits("00001800-0000-1000-8000-00805F9B34FB")[1 + 13].toInt())
        assertArrayEquals(bits("${GhostBeacon.SERVICE}"), GhostBeacon.BACKGROUND_IPHONE)
        assertArrayEquals(ByteArray(17).also { it[0] = -1; it[10] = 0x40 }, GhostBeacon.BACKGROUND_IPHONE_MASK)
    }

    // ---- Privacy Lock ----

    /**
     * As on iPhone, neither half stops for it: more would be recorded then, and not less. What was noted
     * of somebody who has gone isn't kept, nor half a frame. One that can't be read counts as on.
     */
    @Test fun privacyLockStopsNeitherHalfAndKeepsNothing() {
        for (locked in listOf({ true }, { error("unreadable") })) {
            lock = { false }
            listen()
            announce()
            hardware.see("gone")
            hardware.answer("gone", null)
            uptime += GhostWindow.SIGHTING_GRACE + 1
            hardware.see("here")
            hardware.reading.toList().forEach { hardware.answer(it, null) }
            hardware.ask("reader")
            radio.refresh()
            assertNotNull(hardware.ask("reader", 22))
            assertEquals(setOf("gone", "here"), hardware.kept)
            hardware.since()

            lock = locked
            radio.refresh()
            assertEquals(setOf("here"), hardware.kept)
            assertNull("half a frame that was still to be had", hardware.ask("reader", 22))
            assertNotNull(hardware.ask("reader"))
            assertFalse(hardware.since().any { it.startsWith("un") || it.startsWith("stop") })
            radio.listen(false)
            radio.announce(null)
        }
    }
}
