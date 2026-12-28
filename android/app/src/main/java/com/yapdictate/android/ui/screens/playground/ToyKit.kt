package com.yapdictate.android.ui.screens.playground

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.carvedAt
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.KeyCapStyle
import com.yapdictate.android.ime.corner
import com.yapdictate.android.ime.keyCap
import com.yapdictate.android.ime.sink
import kotlinx.coroutines.delay

/** 0 to 1 and round again, for as long as it's on screen. */
@Composable
internal fun looping(ms: Int, back: Boolean = false): State<Float> =
    rememberInfiniteTransition(label = "loop").animateFloat(0f, 1f, infiniteRepeatable(tween(ms, easing = LinearEasing), if (back) RepeatMode.Reverse else RepeatMode.Restart), label = "loop")

/** Counts up every [ms]. */
@Composable
internal fun beat(ms: Long): Int {
    var n by remember { mutableIntStateOf(0) }
    LaunchedEffect(ms) { while (true) { delay(ms); n++ } }
    return n
}

/** One thing in the middle of the stage and what you play it with under it. */
@Composable
internal fun ToyFrame(modifier: Modifier = Modifier, top: @Composable BoxScope.() -> Unit, bottom: @Composable ColumnScope.() -> Unit) = Column(
    modifier.fillMaxSize().padding(horizontal = 18.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally
) {
    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center, content = top)
    bottom()
}

/** Text that hops to whatever it says next. */
@Composable
internal fun Hop(text: String, style: TextStyle, modifier: Modifier = Modifier, color: Color = LocalContentColor.current, align: TextAlign = TextAlign.Center) = AnimatedContent(
    text, modifier, transitionSpec = { (fadeIn(tween(130)) + scaleIn(springy(dampingRatio = 0.5f, stiffness = 650f), 0.8f)) togetherWith fadeOut(tween(70)) using SizeTransform(clip = false) }, contentAlignment = Alignment.Center, label = "hop"
) { Text(it, style = style, color = color, textAlign = align) }

/** Something to choose, or to tap: rounder when it isn't the one, and it gives under the finger. */
@Composable
internal fun Pick(text: String, on: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, height: Dp = 46.dp) {
    val colors = MaterialTheme.colorScheme
    val touch = remember { MutableInteractionSource() }
    val down by touch.collectIsPressedAsState()
    val corner by animateDpAsState(if (down) 10.dp else if (on) 15.dp else height / 2, springy(dampingRatio = 0.5f, stiffness = 700f), label = "corner")
    val back by animateColorAsState(if (on) colors.primary else colors.surfaceContainerHighest, tween(140), label = "back")
    val grown by animateFloatAsState(if (down) 0.95f else 1f, springy(dampingRatio = 0.4f, stiffness = 900f), label = "grown")
    Box(
        modifier.graphicsLayer { scaleX = grown; scaleY = grown }.heightIn(min = height).clip(carvedAt(corner)).background(back)
            .clickable(touch, null, role = Role.Button, onClick = onClick).semantics { selected = on }.padding(horizontal = 17.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center
    ) { Text(text, style = MaterialTheme.typography.labelLargeEmphasized, color = if (on) colors.onPrimary else colors.onSurface, textAlign = TextAlign.Center) }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun Picks(modifier: Modifier = Modifier, most: Dp = 170.dp, content: @Composable () -> Unit) = Box(modifier.fillMaxWidth().heightIn(max = most).verticalScroll(rememberScrollState())) {
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(8.dp)) { content() }
}

/** More to choose from than there's room for, one after another. */
@Composable
internal fun Along(content: @Composable () -> Unit) = Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) { content() }

/** A key as the keyboard draws it, to press or only to look at. */
@Composable
internal fun ToyKey(label: String, style: KeyCapStyle, down: Boolean, modifier: Modifier = Modifier, back: Color = MaterialTheme.colorScheme.surfaceContainerHighest, ink: Color = MaterialTheme.colorScheme.onSurface, height: Dp = 54.dp, text: TextStyle = MaterialTheme.typography.titleLarge, hint: String? = null) {
    val colors = MaterialTheme.colorScheme
    val press by animateFloatAsState(if (down) 1f else 0f, springy(dampingRatio = 0.5f, stiffness = 1_400f), label = "press")
    val corner by animateDpAsState(style.corner(down, height), springy(dampingRatio = 0.6f, stiffness = 1_600f), label = "corner")
    val face by animateColorAsState(if (down) colors.primaryContainer else back, tween(90), label = "face")
    Box(
        modifier.height(height).graphicsLayer { val s = 1f + 0.05f * press; scaleX = s; scaleY = s }.drawBehind { keyCap(style, face, corner.toPx(), press.coerceIn(0f, 1f)) },
        contentAlignment = Alignment.Center
    ) {
        Text(label, Modifier.graphicsLayer { translationY = style.sink(press) * density }, style = text, fontWeight = FontWeight.Medium, color = if (down) colors.onPrimaryContainer else ink, maxLines = 1)
        if (hint != null) Text(hint, Modifier.align(Alignment.TopEnd).padding(top = 3.dp, end = 6.dp), style = MaterialTheme.typography.labelSmall, color = ink.copy(alpha = 0.6f))
    }
}

/** What you've written, as a field shows it, with a cursor going on and off. */
@Composable
internal fun ToyField(text: String, modifier: Modifier = Modifier, caret: Boolean = true) {
    val colors = MaterialTheme.colorScheme
    val on = beat(530) % 2 == 0
    Row(modifier.fillMaxWidth().heightIn(min = 62.dp).clip(carved(26.dp)).background(colors.surfaceContainerHigh).padding(horizontal = 20.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text + if (caret) (if (on) "|" else " ") else "", style = MaterialTheme.typography.titleLarge, color = colors.onSurface)
    }
}

/** A message, on its side of the chat. */
@Composable
internal fun ToyBubble(text: String, mine: Boolean, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.fillMaxWidth(), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
        Text(
            text, Modifier.clip(if (mine) carved(24.dp, 24.dp, 7.dp, 24.dp) else carved(24.dp, 24.dp, 24.dp, 7.dp)).background(if (mine) colors.primary else colors.surfaceContainerHighest).padding(horizontal = 18.dp, vertical = 11.dp),
            style = MaterialTheme.typography.titleMedium, color = if (mine) colors.onPrimary else colors.onSurface
        )
    }
}
