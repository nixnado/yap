package com.yapdictate.android.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BuzzTest {
    @Test fun `it's what you tapped, from the first tap on`() {
        val b = Buzz.of(listOf(9_000L to 9_080L, 9_300L to 9_390L, 9_700L to 10_100L))!!
        assertEquals(listOf(Beat(0, 80), Beat(300, 90), Beat(700, 400)), b.beats)
        assertEquals(1_100, b.length)
    }

    @Test fun `two taps never run into one, and none is too short to feel or too long to bear`() {
        val b = Buzz.of(listOf(0L to 5L, 60L to 70L, 200L to 9_000L))!!
        assertEquals(Beat(0, 45), b.beats[0])
        assertEquals(Beat(100, 45), b.beats[1])
        assertEquals(Beat(200, 600), b.beats[2])
    }

    @Test fun `it ends in time`() {
        val b = Buzz.of((0L until 40L).map { it * 300 to it * 300 + 100 })!!
        assertTrue(b.length <= Buzz.SPAN)
        assertTrue(b.beats.size <= Buzz.MOST)
        assertNull(Buzz.of(emptyList()))
    }

    @Test fun `the phone gets as many times as strengths, off and on in turn`() {
        val (times, strong) = Buzz(listOf(Beat(0, 80), Beat(300, 400))).wave(1f)
        assertArrayEquals(longArrayOf(0, 80, 220, 400), times)
        assertArrayEquals(intArrayOf(0, 255, 0, 190), strong)
        assertTrue(Buzz(listOf(Beat(0, 80))).wave(0f).second[1] in 1..255)
    }
}
