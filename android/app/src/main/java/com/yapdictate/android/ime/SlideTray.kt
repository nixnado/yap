package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.roundToInt

private val TrayItem = 38.dp
/** As wide as is comfortable, or as narrow as it takes to get [count] of them on a screen [width] px wide. */
internal fun trayItem(count: Int, width: Float, density: Float): Float = minOf(TrayItem.value * density, (width - 24 * density) / count)
private val TrayHeight = 48.dp

/** What's over [key] while it's held. The first option is right over it, the others follow on, to the left if [leftward]. */
internal data class TrayState(val key: Rect, val options: List<String>, val selected: Int, val leftward: Boolean) {
    /** The option for a finger that has gone [dx] along, in items of [item]. */
    fun at(dx: Float, item: Float): Int = ((if (leftward) -dx else dx) / item).roundToInt().coerceIn(options.indices)

    companion object {
        /** Rolls out to whichever side there's room for all of it. */
        fun over(key: Rect, options: List<String>, item: Float, width: Float): TrayState {
            val reach = item * (options.size - 0.5f)
            val right = key.center.x + reach <= width
            val left = key.center.x - reach >= 0f
            return TrayState(key, options, 0, leftward = if (right) false else if (left) true else key.center.x > width / 2)
        }
    }
}

/** Accents, signs and marks: rolls out from the key, and whichever the finger is on swells. */
@Composable
internal fun SlideTray(tray: TrayState, origin: Offset, maxWidthPx: Int) {
    val colors = MaterialTheme.colorScheme
    val density = LocalDensity.current
    val item = trayItem(tray.options.size, maxWidthPx.toFloat(), density.density)
    val edge = with(density) { 6.dp.toPx() }
    val wide = item * tray.options.size
    val home = tray.key.center.x - origin.x
    val from = (if (tray.leftward) home - wide + item / 2 else home - item / 2).coerceIn(edge * 2, (maxWidthPx - wide - edge * 2).coerceAtLeast(edge * 2))
    val top = (tray.key.top - origin.y - with(density) { (TrayHeight + 8.dp).toPx() }).coerceAtLeast(with(density) { 4.dp.toPx() })
    val out = remember(tray.key, tray.options) { Animatable(0f) }
    LaunchedEffect(tray.key, tray.options) { out.animateTo(1f, springy(dampingRatio = 0.68f, stiffness = 700f)) }
    // It glides from one to the next instead of jumping.
    val on by animateFloatAsState(tray.selected.toFloat(), springy(dampingRatio = 0.62f, stiffness = 1_500f), label = "on")
    val shape = carved(18.dp)
    val grown = out.value.coerceIn(0f, 1f)
    val seen = item + (wide - item) * grown
    Box(
        Modifier
            .offset { IntOffset((from - edge + if (tray.leftward) wide - seen else 0f).roundToInt(), top.roundToInt()) }
            .width(with(density) { (seen + edge * 2).toDp() }).height(TrayHeight)
            .zIndex(12f)
            .shadow(10.dp, shape).clip(shape).background(colors.surfaceContainerHighest)
            .drawBehind {
                val slot = if (tray.leftward) tray.options.lastIndex - on else on
                val x = edge + slot * item - if (tray.leftward) wide - seen else 0f
                val pad = 2.dp.toPx()
                drawRoundRect(colors.primary, Offset(x + pad, 5.dp.toPx()), Size(item - pad * 2, size.height - 10.dp.toPx()), CornerRadius(13.dp.toPx()))
            }
    ) {
        tray.options.forEachIndexed { i, mark ->
            val slot = if (tray.leftward) tray.options.lastIndex - i else i
            val near = exp(-(i - on) * (i - on) * 1.4f)
            // One after another, out from the key.
            val p = overshoot(((out.value * 1.6f - i * 0.6f / tray.options.size)).coerceIn(0f, 1f))
            Box(
                Modifier
                    .offset { IntOffset((edge + slot * item - if (tray.leftward) wide - seen else 0f).roundToInt(), 0) }
                    .size(with(density) { item.toDp() }, TrayHeight)
                    .graphicsLayer { val s = (0.4f + 0.6f * p) * (1f + 0.22f * near); scaleX = s; scaleY = s; alpha = p.coerceIn(0f, 1f) },
                contentAlignment = Alignment.Center
            ) {
                Text(
                    mark, fontSize = if (mark.length > 2) 13.sp else 20.sp, maxLines = 1, softWrap = false,
                    fontWeight = if (abs(i - on) < 0.5f) FontWeight.Bold else FontWeight.Medium, color = lerp(colors.onSurface, colors.onPrimary, near)
                )
            }
        }
        Box(Modifier.fillMaxSize())
    }
}
