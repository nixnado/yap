package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.toPath
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.graphics.shapes.Morph
import kotlinx.coroutines.launch

/**
 * One finger says where you stand: across from No to Yes, and up from Brief to Warm. The words
 * change as you go. [across] and [up] are 0, 1 or 2.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun ReplyPad(
    text: String, written: Boolean, across: Int, up: Int, onStance: (Int, Int) -> Unit, onSettle: () -> Unit, onUse: () -> Unit, modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val move by rememberUpdatedState(onStance)
    val settle by rememberUpdatedState(onSettle)
    // 0 to 1 either way, the way the finger goes: down is 1.
    val at = remember { Animatable(Offset(across / 2f, 1f - up / 2f), Offset.VectorConverter) }
    val grip = remember { Animatable(0f) }
    var down by remember { mutableStateOf(false) }
    var area by remember { mutableStateOf(IntSize.Zero) }
    // Moved by somebody else, or let go of: it comes to rest in the middle of its place.
    LaunchedEffect(across, up, down) { if (!down) at.animateTo(Offset(across / 2f, 1f - up / 2f), springy(dampingRatio = 0.55f, stiffness = 480f)) }
    val yes = at.value.x
    val warm = 1f - at.value.y
    val hue = lerp(lerp(colors.error, colors.secondary, (yes * 2f).coerceAtMost(1f)), colors.primary, (yes * 2f - 1f).coerceAtLeast(0f))
    val ink by animateColorAsState(if (across == 0) colors.onError else if (across == 1) colors.onSecondary else colors.onPrimary, tween(140), label = "ink")
    // Hard-edged for No, a cookie for Maybe, all petals for Yes.
    val low = remember { Morph(MaterialShapes.Square, MaterialShapes.Cookie6Sided) }
    val high = remember { Morph(MaterialShapes.Cookie6Sided, MaterialShapes.SoftBurst) }
    val path = remember { Path() }

    Column(modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 4.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 58.dp), verticalAlignment = Alignment.CenterVertically) {
            AnimatedContent(
                text, Modifier.weight(1f).padding(start = 10.dp, end = 8.dp),
                transitionSpec = { (fadeIn(tween(120)) + slideInVertically(springy(dampingRatio = 0.7f, stiffness = 900f)) { it / 3 }) togetherWith fadeOut(tween(60)) }, label = "reply"
            ) { Text(it, style = MaterialTheme.typography.titleLarge, color = colors.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            if (written) Icon(Icons.Rounded.AutoAwesome, "Worded by Gemini Nano", Modifier.padding(end = 6.dp).size(17.dp), tint = colors.tertiary)
            FilledIconButton(onUse, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(48.dp)) { Icon(Icons.Rounded.ArrowUpward, "Use this reply") }
        }
        Box(
            Modifier.weight(1f).fillMaxWidth().padding(top = 4.dp, bottom = 6.dp).clip(carved(28.dp))
                .background(Brush.horizontalGradient(listOf(colors.errorContainer.copy(alpha = 0.75f), colors.secondaryContainer, colors.primaryContainer)))
                .onSizeChanged { area = it }
                .semantics { contentDescription = "Reply pad: ${StanceReplies.name(across, up)}" }
                .pointerInput(Unit) {
                    val side = 40.dp.toPx()
                    fun place(p: Offset) = Offset(((p.x - side) / (size.width - side * 2)).coerceIn(0f, 1f), ((p.y - side * 0.7f) / (size.height - side * 1.4f)).coerceIn(0f, 1f))
                    awaitEachGesture {
                        val first = awaitFirstDown()
                        first.consume()
                        down = true
                        scope.launch { grip.animateTo(1f, springy(dampingRatio = 0.5f, stiffness = 900f)) }
                        fun go(p: Offset) {
                            val to = place(p)
                            scope.launch { at.animateTo(to, springy(dampingRatio = 0.75f, stiffness = 2_600f)) }
                            move(Math.round(to.x * 2), Math.round((1f - to.y) * 2))
                        }
                        go(first.position)
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                            change.consume()
                            if (!change.pressed) break
                            go(change.position)
                        }
                        down = false
                        scope.launch { grip.animateTo(0f, springy(dampingRatio = 0.5f, stiffness = 500f)) }
                        settle()
                    }
                }
        ) {
            Canvas(Modifier.fillMaxSize()) {
                val side = 40.dp.toPx()
                fun spot(x: Float, y: Float) = Offset(side + x * (size.width - side * 2), side * 0.7f + y * (size.height - side * 1.4f))
                for (x in 0..2) for (y in 0..2) drawCircle(colors.onSurface.copy(alpha = 0.16f), 3.dp.toPx(), spot(x / 2f, y / 2f))
                val here = spot(at.value.x, at.value.y)
                val big = (50.dp.toPx() + warm * 12.dp.toPx()) * (1f + 0.16f * grip.value)
                drawCircle(Brush.radialGradient(listOf(hue.copy(alpha = 0.45f), hue.copy(alpha = 0f)), here, big * 1.15f), big * 1.15f, here)
                path.rewind()
                (if (yes < 0.5f) low else high).toPath((if (yes < 0.5f) yes * 2f else yes * 2f - 1f).coerceIn(0f, 1f), path)
                path.transform(Matrix().apply { translate(here.x, here.y); rotateZ(yes * 60f + warm * 25f); scale(big, big); translate(-0.5f, -0.5f) })
                drawPath(path, hue)
            }
            // What the edges mean, for as long as there's no finger on them.
            for ((word, where) in listOf("No" to Alignment.CenterStart, "Yes" to Alignment.CenterEnd, "Warm" to Alignment.TopCenter, "Brief" to Alignment.BottomCenter)) {
                val on = word == "No" && across == 0 || word == "Yes" && across == 2 || word == "Warm" && up == 2 || word == "Brief" && up == 0
                val glow by androidx.compose.animation.core.animateFloatAsState(if (on) 1f else 0f, springy(dampingRatio = 0.5f, stiffness = 700f), label = word)
                Text(
                    word, Modifier.align(where).padding(horizontal = 14.dp, vertical = 5.dp).graphicsLayer { val s = 1f + 0.2f * glow; scaleX = s; scaleY = s; alpha = 0.65f * (1f - glow).coerceIn(0f, 1f) },
                    style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium, color = colors.onSurface
                )
            }
            // Its face: whatever it's saying, in a word.
            Text(
                when (across) { 0 -> "no"; 1 -> "hmm"; else -> "yes" }, Modifier.graphicsLayer {
                    val side = 40.dp.toPx()
                    translationX = side + at.value.x * (area.width - side * 2) - size.width / 2
                    translationY = side * 0.7f + at.value.y * (area.height - side * 1.4f) - size.height / 2
                }, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold, color = ink
            )
        }
    }
}
