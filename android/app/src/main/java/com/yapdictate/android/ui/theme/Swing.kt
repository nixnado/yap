package com.yapdictate.android.ui.theme

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring

/**
 * How far things swing past where they're going. Kept outside of the screens, because most springs
 * are let go of from a finger or a coroutine, where no theme can be asked.
 */
object Swing {
    /** alo Originals is on: what's wound up lets go smoothly. [com.yapdictate.android.YapApplication] keeps it up to date. */
    @Volatile var isCalm = false

    /** As bouncy as asked for in Yap Tribute. Calm, there's under half of the bounce left, and the same speed. */
    internal fun of(dampingRatio: Float): Float = if (isCalm && dampingRatio < 1f) 1f - (1f - dampingRatio) * 0.42f else dampingRatio
}

/** [spring], as the style that's on would have it. */
fun <T> springy(dampingRatio: Float = Spring.DampingRatioNoBouncy, stiffness: Float = Spring.StiffnessMedium, visibilityThreshold: T? = null): SpringSpec<T> =
    spring(Swing.of(dampingRatio), stiffness, visibilityThreshold)
