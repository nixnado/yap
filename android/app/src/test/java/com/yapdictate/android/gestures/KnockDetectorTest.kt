package com.yapdictate.android.gestures

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin

/** The iPhone's tests, with square knocks of 30 ms on a phone lying flat. [KnockMovementTest] has livelier ones. */
class KnockDetectorTest {
    private val d = KnockDetector()

    private fun ns(seconds: Double) = (seconds * 1e9).toLong()
    private fun feel(push: Double, at: Double, locked: Boolean? = false) = d.sample(0f, 0f, (9.81 + push).toFloat(), ns(at), locked)

    /** 200 samples a second from [from] to [to]. Gives the first knock of each two that were heard. */
    private fun knocks(vararg at: Double, to: Double, from: Double = 0.0, strength: List<Double> = emptyList()): List<Double> =
        (0 until ((to - from) * 200).roundToInt()).mapNotNull { n ->
            val t = from + n / 200.0
            val i = at.indexOfFirst { t >= it - 0.001 && t < it + 0.029 }
            feel(if (i < 0) 0.0 else strength.getOrElse(i) { 10.0 }, t)
        }.map { it / 1e9 }

    @Test fun twoKnocksMarkTheFirstOnce() {
        val heard = knocks(1.0, 1.25, to = 5.0)
        assertEquals(1, heard.size)
        assertEquals(1.0, heard[0], 0.006)
    }

    @Test fun tooCloseTooFarAndTooManyMarkNothing() {
        for (at in listOf(listOf(1.0), listOf(1.0, 1.08), listOf(1.0, 1.7), listOf(1.0, 1.25, 1.5), listOf(1.0, 1.4, 1.8), listOf(1.0, 1.25, 1.5, 1.75))) {
            d.reset()
            assertEquals("$at", emptyList<Double>(), knocks(*at.toDoubleArray(), to = 5.0))
        }
    }

    @Test fun aSteadyRowMarksNothing() {
        for (gap in listOf(0.09, 0.14, 0.2, 0.28, 0.45)) {
            d.reset()
            assertEquals("$gap", emptyList<Double>(), knocks(*DoubleArray(60) { 1 + it * gap }, to = 30.0))
        }
    }

    @Test fun fromTheFrontMarksNothing() = assertEquals(emptyList<Double>(), knocks(1.0, 1.25, to = 4.0, strength = listOf(-10.0, -10.0)))

    @Test fun aLightTouchAfterAHardKnockIsNotTheSecond() = assertEquals(emptyList<Double>(), knocks(1.0, 1.25, to = 4.0, strength = listOf(40.0, 6.0)))

    @Test fun pickingItUpMarksNothing() {
        for (n in 0 until 1_000) {
            val t = n / 200.0
            assertNull(feel(if (t > 1 && t < 1.8) abs(sin((t - 1) * PI / 0.4)) * 15 else 0.0, t))
        }
    }

    @Test fun itRestsAfterAMark() {
        assertEquals(1, knocks(1.0, 1.25, 2.0, 2.25, to = 4.0).size)
        assertEquals(1, knocks(5.0, 5.25, from = 4.0, to = 7.0).size)
    }

    @Test fun lockedOrNotKnownForgetsWhatItHeard() {
        for (locked in listOf(true, null)) {
            d.reset()
            knocks(1.0, to = 1.2)
            assertNull(feel(0.0, 1.2, locked))
            assertEquals(emptyList<Double>(), knocks(1.25, from = 1.205, to = 3.0))
            for (n in 0 until 1_000) assertNull(feel(if (n in 200..205 || n in 250..255) 10.0 else 0.0, 3 + n / 200.0, locked))
        }
    }

    @Test fun whatYapDidItselfIsNoKnock() {
        knocks(1.0, to = 1.2)
        d.ignoreUntil(ns(1.22))
        assertEquals(emptyList<Double>(), knocks(1.25, from = 1.2, to = 3.0))
        assertEquals("and it hears again", 1, knocks(4.0, 4.25, from = 3.0, to = 6.0).size)
    }

    @Test fun brokenSamplesDoNotCount() {
        knocks(1.0, to = 1.15)
        for (odd in listOf(Float.NaN, Float.POSITIVE_INFINITY)) for (i in 0..2) {
            assertNull(d.sample(if (i == 0) odd else 0f, if (i == 1) odd else 0f, if (i == 2) odd else 9.81f, ns(1.15), false))
        }
        assertEquals(emptyList<Double>(), knocks(1.25, from = 1.16, to = 3.0))
        assertNull(d.sample(Float.MAX_VALUE, -Float.MAX_VALUE, Float.MAX_VALUE, ns(3.0), false))
        d.reset()
        assertEquals(1, knocks(4.0, 4.25, from = 3.0, to = 6.0).size)
    }

    @Test fun lateSamplesAreLeftOutAndARestartedClockIsFollowed() {
        knocks(1.0, to = 1.15)
        assertNull(feel(90.0, 1.1))
        assertNull(feel(90.0, 1.14))
        assertEquals(1, knocks(1.25, from = 1.15, to = 3.0).size)
        assertEquals(1, knocks(1.0, 1.25, to = 3.0).size)
    }

    @Test fun missingSamplesEndIt() {
        knocks(1.0, to = 1.05)
        assertEquals(emptyList<Double>(), knocks(1.25, from = 1.2, to = 3.0))
    }

    @Test fun listensOnlyInFrontToARecordingThatIsRunningAndKnownToBeUnlocked() {
        fun may(on: Boolean = true, recording: Boolean = true, paused: Boolean = false, inFront: Boolean = true, locked: Boolean? = false) =
            KnockDetector.mayListen(on, recording, paused, inFront, locked)
        assertTrue(may())
        assertFalse(may(on = false) || may(recording = false) || may(paused = true) || may(inFront = false) || may(locked = true) || may(locked = null))
    }
}
