package com.yapdictate.android.gestures

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/**
 * Made-up movements, for [KnockMovementTest]: what the phone feels, in m/s² along x, y and z by the
 * second. None of them was recorded on a phone.
 */
internal class Movement(val seed: Int, val seconds: Double, val tremor: Double = 0.08) {
    val random = Random(seed)
    private val parts = ArrayList<(Double, DoubleArray) -> Unit>()
    /** How far the phone is tilted back from flat, in radians, by the second. */
    var tilt: (Double) -> Double = { 0.6 }
    var trembles: (Double) -> Double = { tremor }

    fun add(part: (Double, DoubleArray) -> Unit) { parts += part }

    fun feel(t: Double, a: DoubleArray) { for (part in parts) part(t, a) }

    /** A push of a few ms, and the phone ringing after it. Positive [g] comes from behind. */
    fun hit(at: Double, g: Double, sideways: Double = 0.25, ms: Double = 4.0, ring: Double = 0.35) {
        val angle = random.nextDouble(2 * PI)
        val hz = random.nextDouble(60.0, 120.0)
        add { t, a ->
            val s = t - at
            if (s in 0.0..0.12) {
                val push = if (s < ms / 1000) sin(PI * s / (ms / 1000)) else -ring * exp(-(s - ms / 1000) / 0.008) * sin(2 * PI * hz * (s - ms / 1000))
                // The accelerometer's own filter takes the top off anything this short.
                val force = push * g * 9.81 * 1.6
                a[2] += force
                a[0] += force * sideways * cos(angle)
                a[1] += force * sideways * sin(angle)
            }
        }
    }

    fun buzz(from: Double, ms: Double, g: Double, axis: Int, hz: Double = 155.0) = add { t, a ->
        val s = t - from
        // A motor takes a few ms to get going, and to stop.
        val swell = if (s < 0) 0.0 else (1 - exp(-s / 0.006)) * if (s * 1000 < ms) 1.0 else exp(-(s - ms / 1000) / 0.006)
        a[axis] += swell * g * 9.81 * sin(2 * PI * hz * s)
    }

    fun walk(steps: Double, g: Double) = add { t, a ->
        if (t > 1) {
            val s = (t - 1) * steps % 1 / steps
            a[2] += 9.81 * (0.12 * sin(2 * PI * steps * t) + g * exp(-s / 0.03) * sin(2 * PI * 12 * s))
            a[1] += 9.81 * (0.15 * sin(2 * PI * steps * t + 1) + 0.6 * g * exp(-s / 0.03) * sin(2 * PI * 15 * s))
        }
    }

    /** Lowered gently, one edge touching first when it's [tilted], a bounce, and then quite still. */
    fun putDown(tilted: Double) {
        val lands = 1.5
        val flat = lands + if (tilted > 0) random.nextDouble(0.1, 0.3) else 0.0
        tilt = { t -> if (t < flat) tilted else 0.0 }
        trembles = { t -> if (t < flat) tremor else 0.0 }
        val g = random.nextDouble(0.5, 3.0)
        hit(lands, g, random.nextDouble(0.5))
        if (tilted > 0) hit(flat, g * random.nextDouble(0.5, 1.6), random.nextDouble(0.3))
        else hit(lands + random.nextDouble(0.03, 0.2), g * random.nextDouble(0.35, 0.7))
    }

    /** When the first knock was, in seconds, for each time two were heard by an accelerometer read 200 times a second. */
    fun heard(detector: KnockDetector = KnockDetector()): List<Double> {
        val found = ArrayList<Double>()
        val fine = 4_000
        val every = fine / 200.0
        var next = random.nextDouble(every)
        val phases = List(3) { random.nextDouble(2 * PI) }
        val hz = List(3) { random.nextDouble(6.0, 11.0) }
        // Two poles at 90 Hz, about what a sensor lets through at 200 a second.
        val k = 1 - exp(-2 * PI * 90 / fine)
        val one = DoubleArray(3)
        val two = DoubleArray(3)
        val a = DoubleArray(3)
        for (n in 0 until (seconds * fine).roundToInt()) {
            val t = n.toDouble() / fine
            a.fill(0.0)
            feel(t, a)
            for (i in 0..2) a[i] += trembles(t) * sin(2 * PI * hz[i] * t + phases[i])
            a[1] += 9.81 * sin(tilt(t))
            a[2] += 9.81 * cos(tilt(t))
            for (i in 0..2) {
                if (n == 0) { one[i] = a[i]; two[i] = a[i] }
                one[i] += (a[i] - one[i]) * k
                two[i] += (one[i] - two[i]) * k
            }
            if (n < next) continue
            next += every
            fun read(i: Int) = (two[i] + 0.02 * (random.nextDouble() + random.nextDouble() - 1)).toFloat()
            detector.sample(read(0), read(1), read(2), (t * 1e9).toLong(), locked = false)?.let { found += it / 1e9 }
        }
        return found
    }
}
