package com.yapdictate.android.gestures

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.stream.IntStream

/** Many made-up goes at each thing a phone goes through. A false alarm is worse than a miss, so none is allowed. */
class KnockMovementTest {
    private fun heard(name: String, seconds: Double, times: Int = 300, make: Movement.() -> Unit): Int {
        val count = IntStream.range(0, times).parallel().filter { Movement(it, seconds).apply(make).heard().isNotEmpty() }.count().toInt()
        println("$name: $count of $times")
        return count
    }

    private val alarms = ArrayList<String>()
    private fun never(name: String, seconds: Double, make: Movement.() -> Unit) { heard(name, seconds, make = make).let { if (it > 0) alarms += "$name: $it" } }
    @After fun noFalseAlarms() = assertEquals(emptyList<String>(), alarms)

    private fun Movement.twoKnocks(g: Double) {
        val at = random.nextDouble(1.0, 1.1)
        hit(at, g, random.nextDouble(0.5))
        hit(at + random.nextDouble(0.16, 0.42), g * random.nextDouble(0.7, 1.4), random.nextDouble(0.5))
    }

    @Test fun twoKnocks() {
        heard("two knocks, 1 g", 2.8) { twoKnocks(1.0) }
        heard("two knocks, 1.5 g", 2.8) { twoKnocks(1.5) }
        assertTrue(heard("two knocks, 2.5 g", 2.8) { twoKnocks(2.5) } >= 270)
        assertTrue(heard("two knocks, 4 g", 2.8) { twoKnocks(4.0) } >= 270)
        heard("two knocks, lying on a table", 2.8) { trembles = { 0.0 }; tilt = { 0.0 }; twoKnocks(2.5) }
    }

    @Test fun oneOrThree() {
        never("one knock", 3.0) { hit(1.0, random.nextDouble(0.5, 4.0)) }
        never("three knocks", 3.5) { val gap = random.nextDouble(0.14, 0.45); val g = random.nextDouble(1.0, 4.0); repeat(3) { hit(1.0 + it * gap, g * random.nextDouble(0.8, 1.2)) } }
        never("four knocks", 4.0) { val gap = random.nextDouble(0.14, 0.45); val g = random.nextDouble(1.0, 4.0); repeat(4) { hit(1.0 + it * gap, g * random.nextDouble(0.8, 1.2)) } }
    }

    @Test fun fingersOnTheScreen() {
        never("two taps on the screen", 2.8) { twoKnocks(-random.nextDouble(0.1, 3.0)) }
        never("typing", 8.0) { var t = 1.0; while (t < 7) { hit(t, -random.nextDouble(0.1, 0.8), random.nextDouble(0.6)); t += random.nextDouble(0.09, 0.6) } }
        never("typing hard", 8.0) { var t = 1.0; while (t < 7) { hit(t, -random.nextDouble(0.5, 2.5), random.nextDouble(0.6)); t += random.nextDouble(0.09, 0.6) } }
    }

    @Test fun walking() = never("walking", 8.0) { walk(random.nextDouble(1.5, 2.4), random.nextDouble(0.1, 1.5)) }

    @Test fun puttingItDown() {
        never("put down flat", 4.0) { putDown(0.0) }
        never("put down edge first", 4.0) { putDown(random.nextDouble(0.02, 0.35)) }
    }

    @Test fun itsOwnVibration() {
        for (axis in 0..2) for ((name, ms) in listOf("clicks" to 8.0..60.0, "buzzes" to 60.0..250.0)) never("two $name along ${"xyz"[axis]}", 3.5) {
            val length = random.nextDouble(ms.start, ms.endInclusive)
            val hz = random.nextDouble(130.0, 230.0)
            val g = random.nextDouble(0.3, 2.5)
            buzz(1.0, length, g, axis, hz)
            buzz(1.0 + length / 1000 + random.nextDouble(0.05, 0.35), length, g, axis, hz)
        }
    }
}
