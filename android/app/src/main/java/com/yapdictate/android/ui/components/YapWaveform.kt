package com.yapdictate.android.ui.components

import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.withFrameNanos
import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.sin

/**
 * Scrolling voice waveform: each bar is a sample of the mic level, newest on the right,
 * with a gentle idle shimmer so it never looks dead while waiting for speech.
 */
@Composable
fun YapWaveform(
    level: Float,
    active: Boolean,
    color: Color,
    modifier: Modifier = Modifier,
    bars: Int = 36,
) {
    if (LocalFinish.current.isFlowing) return VoiceBars(level, active, color, modifier)
    val currentLevel by rememberUpdatedState(level)
    val currentActive by rememberUpdatedState(active)
    val samples = remember(bars) { FloatArray(bars) }
    var tick by remember { mutableIntStateOf(0) }

    LaunchedEffect(bars) {
        var last = 0L
        while (true) {
            withFrameMillis { now ->
                if (now - last >= 45) {
                    last = now
                    System.arraycopy(samples, 1, samples, 0, bars - 1)
                    val shimmer = (sin(now / 180.0) * 0.5 + 0.5).toFloat() * 0.08f
                    samples[bars - 1] = if (currentActive) (currentLevel + shimmer).coerceIn(0.04f, 1f) else 0f
                    tick++
                }
            }
        }
    }

    Canvas(modifier) {
        if (tick < 0) return@Canvas // reading tick subscribes this draw pass to new samples
        val gap = 3.dp.toPx()
        val barW = ((size.width - gap * (bars - 1)) / bars).coerceAtLeast(1f)
        val minH = barW
        for (i in 0 until bars) {
            val fade = 0.35f + 0.65f * (i.toFloat() / bars)
            val envelope = sin(PI * (i + 0.5) / bars).toFloat().coerceAtLeast(0.25f)
            val h = (minH + (size.height - minH) * samples[i] * envelope).coerceAtMost(size.height)
            val x = i * (barW + gap)
            drawRoundRect(
                color = color.copy(alpha = color.alpha * fade),
                topLeft = Offset(x, (size.height - h) / 2f),
                size = Size(barW, h),
                cornerRadius = CornerRadius(barW / 2f, barW / 2f)
            )
        }
    }
}

/**
 * Your voice as it comes in, from the right. It glides instead of stepping from one bar to the next,
 * fades at both ends, and there's nothing there at all while nobody's listening.
 */
@Composable
internal fun VoiceBars(level: Float, active: Boolean, colour: Color, modifier: Modifier = Modifier) {
    val loud by rememberUpdatedState(level)
    val shown by animateFloatAsState(if (active) 1f else 0f, spring(1f, 300f), label = "shown")
    if (!active && shown < 0.01f) return Spacer(modifier)
    val bars = remember { FloatArray(BARS) }
    val at = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(active) {
        if (!active) return@LaunchedEffect
        var last = 0L
        var heard = 0f
        while (true) withFrameNanos { now ->
            if (last != 0L) {
                heard += (loud - heard) * 0.35f
                var next = at.floatValue + ((now - last) / 1e6f / BAR_MS).coerceAtMost(3f)
                while (next >= 1f) {
                    System.arraycopy(bars, 1, bars, 0, BARS - 1)
                    bars[BARS - 1] = heard.coerceIn(0f, 1f)
                    next -= 1f
                }
                at.floatValue = next
            }
            last = now
        }
    }
    Canvas(modifier) {
        val step = 6.dp.toPx()
        val wide = 3.dp.toPx()
        val slide = at.floatValue
        val fit = (size.width / step).toInt() + 2
        for (i in 0 until minOf(fit, BARS)) {
            val x = size.width - (i + slide) * step
            if (x < -wide) break
            val along = (x / size.width).coerceIn(0f, 1f)
            val edge = minOf(along, 1f - along, 0.16f) / 0.16f
            // The newest grows in as it arrives.
            val high = wide + (size.height - wide) * bars[BARS - 1 - i] * if (i == 0) slide else 1f
            drawRoundRect(colour, Offset(x - wide / 2, (size.height - high) / 2), Size(wide, high), CornerRadius(wide / 2), alpha = colour.alpha * edge * shown)
        }
    }
}

private const val BARS = 72
/** One bar for so long. */
private const val BAR_MS = 62f
