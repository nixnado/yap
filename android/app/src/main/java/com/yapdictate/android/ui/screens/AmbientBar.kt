package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.voice
import com.yapdictate.android.core.Reach
import com.yapdictate.android.core.Talk
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.OrbMode
import com.yapdictate.android.ui.components.YapOrb
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

internal val AmbientBarHeight = 96.dp

/**
 * Listen, with Catch-Up on one side and what goes with the moment on the other. Tap Catch-Up for the
 * last few minutes, or hold it: how far back rolls out along the row, and you slide to one and let go.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun AmbientBar(
    app: YapApplication,
    listening: Boolean,
    paused: Boolean,
    talk: Talk?,
    low: Boolean,
    onListen: () -> Unit,
    onMeeting: () -> Unit,
    onMark: () -> Unit,
    onCatchUp: (Reach?) -> Unit,
    /** Which length the finger is on, and null once it has gone. */
    onTry: (Reach?) -> Unit,
    onOrbAt: (Offset) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    var out by remember { mutableStateOf(false) }
    /** Which one the finger is on, or none until it has moved. */
    var over by remember { mutableIntStateOf(-1) }
    /** How wide the row is. The button is at its start, so a finger's place on one is its place on the other. */
    var across by remember { mutableFloatStateOf(1f) }
    val roll by animateFloatAsState(if (out) 1f else 0f, springy(dampingRatio = 0.74f, stiffness = 620f), label = "roll")
    val choose by rememberUpdatedState(onCatchUp)
    val has by rememberUpdatedState(talk != null)

    val hold = Modifier.pointerInput(low) {
        awaitEachGesture {
            val down = awaitFirstDown()
            down.consume()
            app.haptics.keyTick()
            fun open() {
                if (low || !has || out) return
                out = true
                app.haptics.play(YapHaptic.THOCK)
            }
            val holding = scope.launch { delay(230); open() }
            var up = false
            while (true) {
                val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                if (!change.pressed) { up = !change.isConsumed; change.consume(); break }
                val moved = change.position - down.position
                if (!out && moved.x > viewConfiguration.touchSlop * 1.5f) open()
                if (!out) continue
                change.consume()
                if (over < 0 && abs(moved.x) < 10.dp.toPx()) continue
                val off = change.position.y < -72.dp.toPx() || change.position.y > size.height + 72.dp.toPx()
                val now = if (off) -2 else (change.position.x / (across / Reach.entries.size)).toInt().coerceIn(0, Reach.entries.lastIndex)
                if (now != over) {
                    over = now
                    onTry(Reach.entries.getOrNull(now))
                    if (now >= 0) app.haptics.play(YapHaptic.DETENT)
                }
            }
            holding.cancel()
            val picked = over
            out = false
            over = -1
            onTry(null)
            // Well off the row is a change of mind.
            if (up && picked != -2) choose(Reach.entries.getOrNull(picked))
        }
    }

    Box(modifier.widthIn(max = BarWidth).then(if (low) Modifier.height(64.dp) else Modifier.fillMaxWidth().padding(horizontal = 14.dp).height(AmbientBarHeight)), contentAlignment = Alignment.Center) {
        val level by app.repository.ambientAudioLevel.collectAsState()
        val orb = if (low) 52.dp else 76.dp
        Box(
            Modifier.size(orb).onGloballyPositioned { onOrbAt(it.boundsInRoot().center) }.graphicsLayer { alpha = 1f - roll.coerceIn(0f, 1f); scaleX = 1f - 0.5f * roll; scaleY = scaleX },
            contentAlignment = Alignment.Center
        ) {
            YapOrb(
                if (!listening) OrbMode.Idle else OrbMode.Listening, if (listening && !paused) level else 0f, Modifier.requiredSize(orb * 1.5f), size = orb,
                icon = Icons.Rounded.Hearing, start = "Start listening", stop = "Stop listening", onClick = onListen
            )
        }
        Row(Modifier.onSizeChanged { across = it.width.toFloat() }.then(if (low) Modifier else Modifier.fillMaxWidth()), verticalAlignment = Alignment.CenterVertically) {
            val pill = if (low) Modifier.size(52.dp) else Modifier.weight(1f).height(56.dp)
            Pill(
                "Catch-Up", Icons.Rounded.AutoAwesome, low, faint = talk == null, modifier =
                pill.graphicsLayer { alpha = 1f - roll.coerceIn(0f, 1f); compositingStrategy = CompositingStrategy.ModulateAlpha }.then(hold).clearAndSetSemantics {
                    contentDescription = "Catch-Up"
                    role = Role.Button
                    onClick { choose(null); true }
                    customActions = Reach.entries.map { CustomAccessibilityAction(if (it == Reach.ALL) "Catch up on all of it" else "Catch up on the last ${it.label}") { choose(it); true } }
                }
            )
            Spacer(Modifier.width(orb + if (low) 20.dp else 24.dp))
            Pill(
                if (listening) "Mark" else "Meeting", if (listening) Icons.Rounded.BookmarkAdd else Icons.Rounded.Groups, low,
                pill.graphicsLayer { alpha = 1f - roll.coerceIn(0f, 1f); compositingStrategy = CompositingStrategy.ModulateAlpha; translationX = 40.dp.toPx() * roll }, onClick = if (listening) onMark else onMeeting
            )
        }
        if (roll > 0.01f && talk != null) Row(Modifier.fillMaxWidth().fillMaxHeight(), verticalAlignment = Alignment.CenterVertically) {
            Reach.entries.forEachIndexed { i, how -> Choice(i, how, roll, over == i) }
        }
        Reach.entries.getOrNull(over)?.let { how -> if (talk != null) Covers(talk, how, (over + 0.5f) / Reach.entries.size) }
    }
}

private val BarWidth = 420.dp

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Pill(label: String, icon: ImageVector, low: Boolean, modifier: Modifier, faint: Boolean = false, onClick: (() -> Unit)? = null) {
    val colors = MaterialTheme.colorScheme
    val inside: @Composable () -> Unit = {
        Row(Modifier.graphicsLayer { alpha = if (faint) 0.4f else 1f }.padding(horizontal = if (low) 0.dp else 12.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, if (low) label else null, Modifier.size(21.dp), tint = colors.primary)
            if (!low) Text(label, Modifier.padding(start = 8.dp), style = MaterialTheme.typography.titleSmallEmphasized, maxLines = 1)
        }
    }
    if (onClick == null) Surface(modifier, CircleShape, colors.surfaceContainerHigh, colors.onSurface, shadowElevation = if (LocalFinish.current.isFlowing) 2.dp else 8.dp, content = inside)
    else Surface(onClick, modifier, shape = CircleShape, color = colors.surfaceContainerHigh, contentColor = colors.onSurface, shadowElevation = if (LocalFinish.current.isFlowing) 2.dp else 8.dp, content = inside)
}

/** How much was said in that time, over the finger and never off the edge. [at] is how far along the row. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Covers(talk: Talk, how: Reach, at: Float) {
    val colors = MaterialTheme.colorScheme
    val said = remember(talk, how) { talk.last(how) }
    val voices = remember(said) { said.distinctBy { it.voice }.size }
    Box(Modifier.fillMaxWidth().layout { inside, limits ->
        val bubble = inside.measure(Constraints(maxWidth = limits.maxWidth))
        layout(limits.maxWidth, bubble.height) { bubble.place((limits.maxWidth * at - bubble.width / 2f).roundToInt().coerceIn(0, limits.maxWidth - bubble.width), -66.dp.roundToPx()) }
    }) {
        Text(
            "From ${clock(said.first().timestampMillis)} · $voices voice${if (voices == 1) "" else "s"}", maxLines = 1,
            style = MaterialTheme.typography.labelLargeEmphasized, color = colors.inverseOnSurface,
            modifier = Modifier.shadow(8.dp, CircleShape).background(colors.inverseSurface, CircleShape).padding(horizontal = 14.dp, vertical = 8.dp)
        )
    }
}

/** One length to go back. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun RowScope.Choice(i: Int, how: Reach, roll: Float, on: Boolean) {
    val colors = MaterialTheme.colorScheme
    val lift by animateFloatAsState(if (on) 1f else 0f, springy(dampingRatio = 0.6f, stiffness = 900f), label = "lift")
    Box(
        Modifier.weight(1f).fillMaxHeight().graphicsLayer {
            // Out of the button, one after another.
            val mine = ((roll - i * 0.08f) / (1f - i * 0.08f)).coerceIn(0f, 1.1f)
            alpha = mine.coerceIn(0f, 1f)
            translationX = -(1f - mine) * size.width * i
        },
        contentAlignment = Alignment.Center
    ) {
        Surface(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp).height(56.dp).graphicsLayer {
                transformOrigin = TransformOrigin(0.5f, 0.8f)
                scaleX = 1f + 0.14f * lift
                scaleY = 1f + 0.22f * lift
                translationY = -7.dp.toPx() * lift
            },
            CircleShape, if (on) colors.primary else colors.surfaceContainerHigh, if (on) colors.onPrimary else colors.onSurface, shadowElevation = if (LocalFinish.current.isFlowing) 2.dp else 8.dp
        ) { Box(contentAlignment = Alignment.Center) { Text(how.label, style = MaterialTheme.typography.titleSmallEmphasized, maxLines = 1) } }
    }
}
