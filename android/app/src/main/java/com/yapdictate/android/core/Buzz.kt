package com.yapdictate.android.core

import kotlinx.serialization.Serializable

/** One touch of a rhythm: when it begins, in ms from the first, and how long it's held. */
@Serializable
data class Beat(val at: Int, val long: Int)

/** How somebody feels when they write: a rhythm you tapped for them. */
@Serializable
data class Buzz(val beats: List<Beat>) {
    val length: Int get() = beats.maxOfOrNull { it.at + it.long } ?: 0

    /** Off and on in turn, starting with off, and how strong each is, the way Android wants a rhythm. */
    fun wave(strength: Float): Pair<LongArray, IntArray> {
        val times = ArrayList<Long>()
        val strong = ArrayList<Int>()
        var at = 0
        for (b in beats) {
            times += (b.at - at).toLong().coerceAtLeast(0)
            strong += 0
            times += b.long.toLong()
            // A tap has no time to build up, so it's given all there is.
            strong += ((if (b.long <= TAP) 255 else 190) * strength.coerceIn(0.1f, 1f)).toInt().coerceIn(1, 255)
            at = b.at + b.long
        }
        return times.toLongArray() to strong.toIntArray()
    }

    companion object {
        /** No shorter, or it isn't felt; no longer, or it isn't a rhythm any more. */
        const val SHORTEST = 45
        const val LONGEST = 600
        private const val TAP = 120
        /** Between two of them, so that they're two. */
        private const val APART = 55
        const val MOST = 8
        /** Nobody wants to be buzzed at for longer. */
        const val SPAN = 2_400

        /** From when a finger came [down] and went up again. Null if there's nothing in it. */
        fun of(touches: List<Pair<Long, Long>>): Buzz? {
            val first = touches.firstOrNull()?.first ?: return null
            val beats = ArrayList<Beat>()
            for ((down, up) in touches.sortedBy { it.first }.take(MOST)) {
                val after = beats.lastOrNull()?.let { it.at + it.long + APART } ?: 0
                val at = maxOf((down - first).toInt(), after)
                val long = (up - down).toInt().coerceIn(SHORTEST, LONGEST)
                if (at + long > SPAN) break
                beats += Beat(at, long)
            }
            return if (beats.isEmpty()) null else Buzz(beats)
        }
    }
}
