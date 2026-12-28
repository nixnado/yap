package com.yapdictate.android.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sqrt

/**
 * Whether the screen should stay on while a meeting is written down and you're reading along: on
 * power, or propped up somewhere. In a hand it follows your own setting, and lying flat nobody's reading.
 */
class ScreenAwake {
    private var x = 0f
    private var y = 0f
    private var z = 0f
    private var still = 0

    /** The next reading of gravity, about two a second. */
    fun gravity(gx: Float, gy: Float, gz: Float) {
        val length = sqrt(gx * gx + gy * gy + gz * gz)
        if (!(length > 1f)) { still = 0; return }
        val (nx, ny, nz) = Triple(gx / length, gy / length, gz / length)
        if (still > 0 && x * nx + y * ny + z * nz >= SAME) { still = minOf(still + 1, READINGS); return }
        x = nx; y = ny; z = nz
        still = 1
    }

    fun stays(charging: Boolean): Boolean {
        if (still > 0 && z < -FACE_DOWN) return false
        return charging || still >= READINGS && abs(z) < FLAT
    }

    private companion object {
        /** Three seconds without turning by more than three degrees. */
        const val READINGS = 6
        val SAME = cos(3 * PI / 180).toFloat()
        const val FLAT = 0.85f
        const val FACE_DOWN = 0.9f
    }
}
