package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RhythmTest {
    @Test fun wordsAddUpByDay() {
        var days = Rhythm.add(emptyList(), 100, 12)
        days = Rhythm.add(days, 100, 8)
        days = Rhythm.add(days, 99, 5)
        assertEquals(listOf(DayCount(99, 5, 1), DayCount(100, 20, 2)), days)
        assertEquals(listOf(0, 5, 20), Rhythm.last(days, 100, 3).map { it.words })
        assertEquals(Rhythm.DAYS_KEPT, (0L..600L).fold(emptyList<DayCount>()) { all, d -> Rhythm.add(all, d, 1) }.size)
    }

    @Test fun aStreakIsDaysInARowAndTodayMayStillCome() {
        val days = listOf(95L, 97L, 98L, 99L).map { DayCount(it, 10, 1) }
        assertEquals(3, Rhythm.streak(days, 100))
        assertEquals(4, Rhythm.streak(days + DayCount(100, 1, 1), 100))
        assertEquals(0, Rhythm.streak(days, 101))
        assertEquals(0, Rhythm.streak(emptyList(), 100))
    }

    @Test fun theScreenStaysOnWhenItsProppedUpOrCharging() {
        val awake = ScreenAwake()
        repeat(5) { awake.gravity(0f, 8f, 5f) }
        assertFalse(awake.stays(charging = false))
        awake.gravity(0f, 8f, 5f)
        assertTrue(awake.stays(charging = false))
        // Picked up.
        awake.gravity(0f, 5f, 8f)
        assertFalse(awake.stays(charging = false))
        assertTrue(awake.stays(charging = true))
        // Flat on its back, then on its face.
        repeat(9) { awake.gravity(0f, 0f, 9.8f) }
        assertFalse(awake.stays(charging = false))
        assertTrue(awake.stays(charging = true))
        repeat(9) { awake.gravity(0f, 0f, -9.8f) }
        assertFalse(awake.stays(charging = true))
    }
}
