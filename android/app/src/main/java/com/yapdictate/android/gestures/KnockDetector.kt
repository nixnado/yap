package com.yapdictate.android.gestures

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Hears two knocks on the back of the phone in its accelerometer. Pure logic, and all it remembers
 * is two knocks and a few numbers.
 *
 * It waits for quiet, a short sharp knock, quiet, another like it, and quiet again. The quiet at
 * both ends is what tells it from typing, walking and handling, which don't stop after two. A knock
 * also has to go through the phone and not along it, and from behind: a finger on the screen pushes
 * the other way.
 */
class KnockDetector {
    private class Knock(val began: Long) {
        var lastLoud = began
        var sharp = false
        var peak = 0.0
        var sideways = 0.0
        /** Which way it went first; null until it has gone either way. */
        var fromBehind: Boolean? = null
        var out = 0.0
        var back = 0.0
        /** A push from behind goes further out than it comes back. A motor swings both ways alike, and mostly along the phone. */
        val isKnock get() = sharp && fromBehind == true && out > back * ONE_WAY && sideways <= out * SIDEWAYS
    }

    private var last = NEVER
    // Where down is, and how much the phone moves anyway.
    private var gx = 0.0
    private var gy = 0.0
    private var gz = 0.0
    private var background = 0.0
    // How much it trembles while it's quiet, around where it is just then. A hand always does.
    private var hx = 0.0
    private var hy = 0.0
    private var hz = 0.0
    private var tremor = 0.0
    private var tremorBefore = 0.0
    private var loudAt = 0L

    private var quietSince = NEVER
    private var current: Knock? = null
    private var first: Knock? = null
    private var second: Knock? = null
    private var deafUntil = NEVER

    /**
     * One reading of the accelerometer in m/s², gravity and all, with its own timestamp. Gives the
     * time of the first knock, the moment to mark, once it has been quiet for a while after the
     * second. [locked] is Privacy Lock right now: on, or null for not known, nothing is heard and
     * what was is forgotten.
     */
    @Synchronized
    fun sample(x: Float, y: Float, z: Float, atNs: Long, locked: Boolean?): Long? {
        if (locked != false || !x.isFinite() || !y.isFinite() || !z.isFinite()) {
            reset()
            return null
        }
        if (last == NEVER) {
            last = atNs
            loudAt = atNs
            gx = x.toDouble(); gy = y.toDouble(); gz = z.toDouble()
            return null
        }
        val elapsed = atNs - last
        if (elapsed <= 0) {
            // A little late, it's left out. By more, the clock has started over.
            if (elapsed < -SECOND) reset()
            return null
        }
        last = atNs
        // Whatever is missing could have been anything.
        if (elapsed > LONGEST_GAP) abandon()

        val dx = x - gx
        val dy = y - gy
        val dz = z - gz
        val sideways = hypot(dx, dy)
        val strength = min(hypot(sideways, dz), STRONGEST)
        val quiet = max(QUIET, background * QUIET_OVER_BACKGROUND)
        val isQuiet = strength < quiet
        background += (strength - background) * share(elapsed, if (strength > background) BACKGROUND_RISE else BACKGROUND_FALL)

        var found: Long? = null
        if (atNs >= deafUntil) {
            if (isQuiet) {
                rest(x.toDouble(), y.toDouble(), z.toDouble(), atNs, elapsed)
                found = settle(atNs)
            } else {
                loudAt = atNs
                hear(strength, sideways, dz, atNs, strength >= max(KNOCK, background * KNOCK_OVER_BACKGROUND))
            }
        }
        // Not during a knock: if the phone lies another way after it, that was no knock, and it shows.
        if (current == null) {
            val k = share(elapsed, GRAVITY)
            gx += dx * k; gy += dy * k; gz += dz * k
        }
        return found
    }

    /**
     * For what Yap knows is no knock: a finger on its screen, its own vibration or sound. Nothing
     * counts until [untilNs], by the clock of the samples, nor does anything that was going on.
     */
    @Synchronized
    fun ignoreUntil(untilNs: Long) {
        deafUntil = max(deafUntil, untilNs)
        abandon()
    }

    @Synchronized
    fun reset() {
        last = NEVER
        background = 0.0
        deafUntil = NEVER
        abandon()
    }

    private fun hear(strength: Double, sideways: Double, dz: Double, at: Long, isStrong: Boolean) {
        val knock = current ?: begin(at) ?: return abandon()
        knock.lastLoud = at
        knock.peak = max(knock.peak, strength)
        knock.out = max(knock.out, dz)
        knock.back = max(knock.back, -dz)
        knock.sideways = max(knock.sideways, sideways)
        if (knock.fromBehind == null && abs(dz) >= QUIET) knock.fromBehind = dz > 0
        val age = at - knock.began
        if (isStrong && !knock.sharp) {
            // Slower than this is a push.
            if (age > RISE) return abandon()
            knock.sharp = true
        }
        if (age > LONGEST_KNOCK) abandon()
    }

    /** The beginning of a knock, or null if there can't be one now. */
    private fun begin(at: Long): Knock? {
        val before = first
        when {
            // A third is somebody typing, or hammering.
            second != null -> return null
            before != null -> if (at - before.began !in SHORTEST_APART..LONGEST_APART) return null
            quietSince == NEVER || at - quietSince < QUIET_BEFORE -> return null
            else -> tremorBefore = tremor
        }
        quietSince = NEVER
        return Knock(at).also { current = it }
    }

    /** Measures the trembling, from scratch once the phone has stopped ringing after anything loud. */
    private fun rest(x: Double, y: Double, z: Double, at: Long, elapsed: Long) {
        if (at - loudAt < RINGING) {
            hx = x; hy = y; hz = z
            tremor = 0.0
        }
        val k = share(elapsed, TREMOR)
        hx += (x - hx) * k; hy += (y - hy) * k; hz += (z - hz) * k
        tremor += (hypot(hypot(x - hx, y - hy), z - hz) - tremor) * k
    }

    private fun settle(at: Long): Long? {
        current?.let { knock ->
            if (at - knock.lastLoud < RELEASE) return null
            current = null
            val before = first
            when {
                !knock.isKnock -> abandon()
                before == null -> first = knock
                min(before.peak, knock.peak) < max(before.peak, knock.peak) * EVENNESS -> abandon()
                else -> second = knock
            }
        }
        if (quietSince == NEVER) quietSince = at
        val one = first ?: return null
        val two = second
        if (two == null) {
            // One and no other: a bump. The quiet since still counts for the next.
            if (at - one.began > LONGEST_APART) first = null
            return null
        }
        // A third would keep the beat.
        if (at - two.lastLoud < QUIET_AFTER || at - two.began < (two.began - one.began) * ONE_MORE) return null
        // Out of a hand and suddenly quite still: it was put down.
        val putDown = tremor < tremorBefore * PUT_DOWN
        abandon()
        if (putDown) return null
        deafUntil = at + COOLDOWN
        return one.began
    }

    /** That was no double knock. It has to be quiet again first. */
    private fun abandon() {
        current = null
        first = null
        second = null
        quietSince = NEVER
    }

    private fun share(elapsed: Long, time: Double) = 1 - exp(-elapsed / 1e9 / time)

    companion object {
        /** 200 a second: the most Android gives without a permission. */
        const val SAMPLE_PERIOD_US = 5_000

        /**
         * When to listen at all. Only while something is being recorded: a paused one has no moment
         * to mark. And only with Yap [inFront], or the sensor would run for as long as Ambient does.
         * [locked] is null when it isn't known, and that counts as locked.
         */
        fun mayListen(on: Boolean, recording: Boolean, paused: Boolean, inFront: Boolean, locked: Boolean?): Boolean =
            on && recording && !paused && inFront && locked == false

        private const val NEVER = Long.MIN_VALUE
        private const val MS = 1_000_000L
        private const val SECOND = 1_000 * MS

        // m/s²
        private const val KNOCK = 4.4
        private const val QUIET = 1.5
        private const val STRONGEST = 157.0

        private const val RISE = 25 * MS
        private const val LONGEST_KNOCK = 80 * MS
        /** Quiet for this long, a knock is over. Until then it's the same one ringing. */
        private const val RELEASE = 30 * MS
        /** From the beginning of one to the beginning of the next. */
        private const val SHORTEST_APART = 130 * MS
        private const val LONGEST_APART = 500 * MS
        /** As long as two knocks may be apart, so the end of a longer row is never taken for two. */
        private const val QUIET_BEFORE = LONGEST_APART
        private const val QUIET_AFTER = 300 * MS
        private const val RINGING = 100 * MS
        private const val COOLDOWN = SECOND
        private const val LONGEST_GAP = 50 * MS

        /** The weaker is at least this much of the stronger. */
        private const val EVENNESS = 0.35
        /** Along the phone, for what goes through it. */
        private const val SIDEWAYS = 0.9
        /** Out, for what comes back. */
        private const val ONE_WAY = 1.25
        /** A hand trembles at least three times as much as a table. */
        private const val PUT_DOWN = 0.33
        /** The next of a row comes this much of a gap later at most. */
        private const val ONE_MORE = 1.3

        // On a bus everything has to be stronger.
        private const val QUIET_OVER_BACKGROUND = 3.0
        private const val KNOCK_OVER_BACKGROUND = 8.0

        // Seconds.
        private const val BACKGROUND_RISE = 2.0
        private const val BACKGROUND_FALL = 0.3
        private const val GRAVITY = 0.3
        private const val TREMOR = 0.1
    }
}
