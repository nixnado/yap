package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import kotlin.math.ln

/**
 * How likely each letter is to come next, 0 for the likeliest and down to [FLOOR]. A finger that
 * comes down between two keys is given the one that makes a word.
 */
internal class NextLetters(private val logs: FloatArray) {
    fun of(letter: Char): Float = logs.getOrElse(letter - 'a') { FLOOR }

    companion object {
        const val FLOOR = -6f

        /** [weights] by letter, any scale. Null if nothing is likelier than anything else. */
        fun from(weights: FloatArray): NextLetters? {
            val top = weights.max()
            if (top <= 0f) return null
            return NextLetters(FloatArray(26) { if (weights[it] <= 0f) FLOOR else ln(weights[it] / top).coerceIn(FLOOR, 0f) })
        }
    }
}

internal object TouchGuess {
    /** The middle half of a key is always that key, whatever would be likelier. */
    private const val CORE = 0.5f
    /** How far into its neighbour a likely key reaches, in dp. */
    private const val REACH = 4.5f
    private const val LANGUAGE = 0.25f

    private fun score(p: Offset, key: Rect, log: Float): Float {
        val dx = (p.x - key.center.x) / (0.55f * key.width)
        val dy = (p.y - key.center.y) / (0.5f * key.height)
        return -0.5f * (dx * dx + dy * dy) + LANGUAGE * log
    }

    fun inCore(p: Offset, key: Rect): Boolean =
        kotlin.math.abs(p.x - key.center.x) <= key.width * CORE / 2 && kotlin.math.abs(p.y - key.center.y) <= key.height * CORE / 2

    /**
     * The letter meant by a finger at [p] that is, as far as distance goes, on [base]. [keys] are
     * the letters and where they are, [gap] the space between two of them.
     */
    fun meant(p: Offset, base: Char, keys: Iterable<Pair<Char, Rect>>, next: NextLetters, dp: Float, gap: Float): Char {
        val home = keys.firstOrNull { it.first == base }?.second ?: return base
        if (inCore(p, home)) return base
        val reach = gap + REACH * dp
        var best = base
        var most = score(p, home, next.of(base))
        for ((letter, r) in keys) {
            if (letter == base) continue
            val ex = maxOf(r.left - p.x, 0f, p.x - r.right)
            val ey = maxOf(r.top - p.y, 0f, p.y - r.bottom)
            if (ex * ex + ey * ey > reach * reach) continue
            val s = score(p, r, next.of(letter))
            if (s > most) { most = s; best = letter }
        }
        return best
    }
}
