package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.Button
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.DictationTone
import kotlinx.coroutines.launch
import kotlin.math.abs

/** What was said, on a card: flick it up into the app, or off to the side to be rid of it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun ProofCard(
    text: String, working: Boolean, tone: DictationTone, onTone: (DictationTone) -> Unit, onTick: () -> Unit,
    onInsert: () -> Unit, onDrop: () -> Unit, onLater: () -> Unit, modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val at = remember { Animatable(Offset(0f, 90f), Offset.VectorConverter) }
    LaunchedEffect(Unit) { at.animateTo(Offset.Zero, springy(dampingRatio = 0.62f, stiffness = 420f)) }
    val insert by rememberUpdatedState(onInsert)
    val drop by rememberUpdatedState(onDrop)

    fun away(to: Offset, then: () -> Unit) { scope.launch { at.animateTo(to, tween(170)); then() } }

    Column(modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.weight(1f).fillMaxWidth()) {
            Surface(
                Modifier.fillMaxSize()
                    .graphicsLayer {
                        translationX = at.value.x
                        translationY = at.value.y
                        rotationZ = at.value.x / size.width * 14f
                        transformOrigin = TransformOrigin(0.5f, 1f)
                        val gone = maxOf(-at.value.y / size.height, abs(at.value.x) / size.width).coerceIn(0f, 1f)
                        alpha = 1f - gone * gone * 0.85f
                    }
                    .pointerInput(Unit) {
                        val tracker = androidx.compose.ui.input.pointer.util.VelocityTracker()
                        detectDragGestures(
                            onDragStart = { tracker.resetTracking() },
                            onDragCancel = { scope.launch { at.animateTo(Offset.Zero, springy(dampingRatio = 0.6f, stiffness = 500f)) } },
                            onDragEnd = {
                                val v = tracker.calculateVelocity()
                                val p = at.value
                                val up = p.y < -size.height * 0.3f || v.y < -900f && abs(v.y) > abs(v.x)
                                val aside = abs(p.x) > size.width * 0.34f || abs(v.x) > 1_300f && abs(v.x) > abs(v.y)
                                if (up) away(Offset(p.x, -size.height * 1.4f), insert)
                                else if (aside) away(Offset(if (p.x + v.x * 0.1f < 0) -size.width * 1.2f else size.width * 1.2f, p.y), drop)
                                else scope.launch { at.animateTo(Offset.Zero, springy(dampingRatio = 0.55f, stiffness = 500f)) }
                            }
                        ) { change, moved ->
                            change.consume()
                            tracker.addPosition(change.uptimeMillis, change.position + at.value)
                            // It can't go down: there's nowhere for it there.
                            scope.launch { at.snapTo(Offset(at.value.x + moved.x, (at.value.y + moved.y).coerceAtMost(12f))) }
                        }
                    },
                shape = carved(26.dp), color = lerp(colors.primaryContainer, colors.errorContainer, (abs(at.value.x) / 420f).coerceIn(0f, 1f)), contentColor = colors.onPrimaryContainer, shadowElevation = 6.dp
            ) {
                Box(Modifier.fillMaxSize().padding(horizontal = 18.dp, vertical = 12.dp)) {
                    AnimatedContent(text, transitionSpec = { (fadeIn(tween(160)) + slideInVertically(springy(dampingRatio = 0.75f, stiffness = 600f)) { it / 5 }) togetherWith fadeOut(tween(90)) }, label = "proof") {
                        Text(it, Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), style = MaterialTheme.typography.titleMedium)
                    }
                    if (working) LoadingIndicator(Modifier.align(Alignment.BottomEnd).size(30.dp), color = colors.primary)
                }
            }
        }
        ToneDial(tone, onTone, onTick)
        Row(Modifier.fillMaxWidth().height(44.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton({ away(Offset(-1_400f, 0f), drop) }, shapes = ButtonDefaults.shapes()) { Icon(Icons.Rounded.DeleteOutline, "Throw away", Modifier.size(19.dp)) }
            FilledTonalButton(onLater, shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1f)) {
                Icon(Icons.Rounded.Inventory2, null, Modifier.padding(end = 7.dp).size(18.dp))
                Text("Later")
            }
            Button({ away(Offset(0f, -900f), insert) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1.4f)) {
                Icon(Icons.Rounded.ArrowUpward, null, Modifier.padding(end = 7.dp).size(18.dp))
                Text("Insert")
            }
        }
    }
}
