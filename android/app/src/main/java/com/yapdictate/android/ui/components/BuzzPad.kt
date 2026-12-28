package com.yapdictate.android.ui.components

import android.os.SystemClock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.Buzz
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** This long without a tap, and the rhythm is done. */
private const val DONE_MS = 1_100L

/**
 * Tap a rhythm and it's [name]'s: a tap is short, holding makes it long, and it buzzes along as you
 * do. [onPress] is a finger going down or up again, [play] says how long it takes.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun BuzzPad(name: String, buzz: Buzz?, onPress: (Boolean) -> Unit, play: (Buzz) -> Long, onBuzz: (Buzz?) -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val finish = LocalFinish.current
    val scope = rememberCoroutineScope()
    val touches = remember { mutableStateListOf<Pair<Long, Long>>() }
    var down by remember { mutableStateOf<Long?>(null) }
    var round by remember { mutableIntStateOf(0) }
    val shown = Buzz.of(touches.toList()) ?: buzz
    val press by rememberUpdatedState(onPress)
    val say by rememberUpdatedState(onBuzz)
    val feel by rememberUpdatedState(play)
    /** How far along it is while it plays. */
    val at = remember { Animatable(-1f) }
    var playing by remember { mutableStateOf<Job?>(null) }
    fun hear(b: Buzz) {
        playing?.cancel()
        playing = scope.launch {
            val long = feel(b)
            if (long > 0) { at.snapTo(0f); at.animateTo(b.length.toFloat(), tween(b.length, easing = androidx.compose.animation.core.LinearEasing)) }
            at.snapTo(-1f)
        }
    }
    LaunchedEffect(round, down) {
        if (down != null || touches.isEmpty()) return@LaunchedEffect
        delay(DONE_MS)
        val made = Buzz.of(touches.toList())
        touches.clear()
        if (made != null) { say(made); hear(made) }
    }
    Surface(modifier.fillMaxWidth(), carved(28.dp), colors.surfaceContainerHigh, colors.onSurface) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier.fillMaxWidth().height(112.dp).clip(carved(20.dp)).background(colors.surfaceContainerHighest)
                    .semantics { contentDescription = "Tap a rhythm for $name"; onClick("Feel it") { buzz?.let(::hear); buzz != null } }
                    .pointerInput(Unit) {
                        awaitEachGesture {
                            val first = awaitFirstDown()
                            first.consume()
                            playing?.cancel()
                            scope.launch { at.snapTo(-1f) }
                            val from = SystemClock.uptimeMillis()
                            down = from
                            press(true)
                            try {
                                while (true) {
                                    val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                                    change.consume()
                                    if (!change.pressed) break
                                }
                            } finally {
                                press(false)
                                down = null
                                if (touches.size < Buzz.MOST) touches += from to SystemClock.uptimeMillis()
                                round++
                            }
                        }
                    }
                    .drawBehind {
                        val b = shown ?: return@drawBehind
                        val tall = 26.dp.toPx()
                        val room = size.width - 40.dp.toPx()
                        val scale = room / maxOf(b.length, 1_100)
                        val left = (size.width - b.length * scale) / 2
                        val brush = if (finish.isFlowing) finish.ribbonOver(size) else SolidColor(colors.primary)
                        for (beat in b.beats) {
                            // It swells as it's felt.
                            val on = at.value in beat.at.toFloat()..(beat.at + beat.long).toFloat()
                            val high = if (on) tall * 1.5f else tall
                            val wide = maxOf(beat.long * scale, high)
                            drawRoundRect(brush, Offset(left + (beat.at + beat.long / 2f) * scale - wide / 2, size.height * 0.42f - high / 2), Size(wide, high), CornerRadius(high / 2))
                        }
                    },
                contentAlignment = if (shown == null) Alignment.Center else Alignment.BottomCenter
            ) {
                Text(
                    if (shown == null) "Tap a rhythm for $name" else if (touches.isNotEmpty() || down != null) "Go on, or stop when it's right" else "Tap a new one to change it",
                    Modifier.padding(bottom = if (shown == null) 0.dp else 12.dp), style = if (shown == null) MaterialTheme.typography.titleMedium else MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant
                )
            }
            if (buzz != null) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilledTonalButton({ hear(buzz) }, ButtonDefaults.shapes(), Modifier.weight(1f).heightIn(min = 48.dp)) { Text("Feel it") }
                FilledTonalButton({ touches.clear(); onBuzz(null) }, ButtonDefaults.shapes(), Modifier.weight(1f).heightIn(min = 48.dp)) { Text("Remove") }
            }
            Text("Your phone does this when $name writes, right after the chat app's own buzz, and again when you lift it to listen.", Modifier.padding(horizontal = 6.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        }
    }
}
