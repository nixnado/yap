package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.DictationTone
import kotlin.math.abs

/** Slide the thumb, or tap where you want it. [onTick] for each notch it passes. */
@Composable
internal fun ToneDial(tone: DictationTone, onTone: (DictationTone) -> Unit, onTick: () -> Unit, modifier: Modifier = Modifier, height: Dp = 38.dp) {
    val colors = MaterialTheme.colorScheme
    val all = DictationTone.entries
    val now by rememberUpdatedState(tone)
    val pick by rememberUpdatedState(onTone)
    var held by remember { mutableStateOf<Float?>(null) }
    val at by animateFloatAsState(held ?: tone.ordinal.toFloat(), springy(dampingRatio = 0.66f, stiffness = if (held != null) 4_000f else 620f), label = "dial")
    val squash by animateFloatAsState(if (held != null) 1f else 0f, springy(dampingRatio = 0.6f, stiffness = 900f), label = "squash")
    Box(
        modifier.fillMaxWidth().height(height).clip(CircleShape).background(colors.surfaceContainerHighest)
            .pointerInput(Unit) {
                awaitEachGesture {
                    fun place(x: Float) = (x / (size.width / all.size.toFloat()) - 0.5f).coerceIn(0f, all.lastIndex.toFloat())
                    val down = awaitFirstDown()
                    var on = now
                    fun go(x: Float) {
                        held = place(x)
                        val next = all[Math.round(place(x))]
                        if (next != on) { on = next; onTick(); pick(next) }
                    }
                    down.consume()
                    go(down.position.x)
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                        go(change.position.x)
                    }
                    held = null
                }
            }
            .drawBehind {
                val slot = size.width / all.size
                val pad = 4.dp.toPx() - squash * 1.5.dp.toPx()
                val wide = slot * (1f + 0.08f * squash)
                val x = (slot * (at + 0.5f) - wide / 2).coerceIn(0f, size.width - wide)
                drawRoundRect(colors.primary, Offset(x + pad, pad), Size(wide - pad * 2, size.height - pad * 2), CornerRadius(size.height / 2 * (1f - 0.35f * squash)))
            }
    ) {
        Row(Modifier.fillMaxWidth().fillMaxHeight(), horizontalArrangement = Arrangement.Center) {
            all.forEachIndexed { i, t ->
                val near = (1f - abs(at - i)).coerceIn(0f, 1f)
                Box(
                    Modifier.weight(1f).fillMaxHeight().clearAndSetSemantics { contentDescription = "${t.label}. ${t.about}"; selected = t == tone; onClick { onTone(t); true } },
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        t.label, style = MaterialTheme.typography.labelLarge, fontWeight = if (near > 0.5f) FontWeight.Bold else FontWeight.Medium, maxLines = 1,
                        color = lerp(colors.onSurfaceVariant, colors.onPrimary, near), modifier = Modifier.padding(horizontal = 2.dp).graphicsLayer { val s = 0.95f + 0.07f * near; scaleX = s; scaleY = s }
                    )
                }
            }
        }
    }
}
