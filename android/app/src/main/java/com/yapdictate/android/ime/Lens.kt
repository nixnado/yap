package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Line breaks are drawn as what they are, on one line. */
private fun oneLine(text: String) = text.replace('\n', '↵').replace('\t', ' ')
private const val AROUND = 44

/**
 * Your words either side of the cursor, big, over the keyboard, while you slide along the space bar.
 * The cursor stays in the middle and the words run past it. [top] is where the keyboard begins.
 */
@Composable
internal fun LensOver(lens: LensView?, top: Dp) {
    var last by remember { mutableStateOf(lens) }
    if (lens != null) last = lens
    AnimatedVisibility(
        lens != null, Modifier.fillMaxWidth().offset(y = top - 30.dp),
        enter = fadeIn() + scaleIn(springy(dampingRatio = 0.7f, stiffness = 700f), 0.86f), exit = fadeOut() + scaleOut(targetScale = 0.92f)
    ) { last?.let { LensCard(it) } }
}

@Composable
internal fun LensCard(lens: LensView, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val measure = rememberTextMeasurer()
    val style = TextStyle(fontSize = 27.sp, fontWeight = FontWeight.SemiBold, color = colors.onSurface, fontFamily = MaterialTheme.typography.titleLarge.fontFamily)
    val before = remember(lens.text, lens.at) { measure.measure(oneLine(lens.text.substring((lens.at - AROUND).coerceAtLeast(0), lens.at)), style, maxLines = 1, softWrap = false) }
    val after = remember(lens.text, lens.at) { measure.measure(oneLine(lens.text.substring(lens.at, (lens.at + AROUND).coerceAtMost(lens.text.length))), style, maxLines = 1, softWrap = false) }
    val slide = remember { Animatable(0f) }
    var from by remember { mutableStateOf(lens.at) }
    LaunchedEffect(lens.at) {
        // Where the words were a moment ago, run on to where they are.
        val gone = if (lens.at > from) lens.text.substring(from.coerceAtMost(lens.at), lens.at) else lens.text.substring(lens.at, from.coerceIn(lens.at, lens.text.length))
        val width = measure.measure(oneLine(gone.takeLast(AROUND)), style, maxLines = 1, softWrap = false).size.width.toFloat()
        slide.snapTo(slide.value + if (lens.at > from) width else -width)
        from = lens.at
        slide.animateTo(0f, springy(dampingRatio = 0.86f, stiffness = 1_400f))
    }
    val shape = carved(26.dp)
    Box(modifier.fillMaxWidth().padding(horizontal = 10.dp).height(72.dp).shadow(14.dp, shape).clip(shape).background(colors.surfaceContainerHighest)) {
        Canvas(
            Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
                drawContent()
                val edge = 42.dp.toPx()
                drawRect(Brush.horizontalGradient(0f to Color.Transparent, edge / size.width to Color.Black, 1f - edge / size.width to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
            }
        ) {
            val y = (size.height - before.size.height) / 2 - 4.dp.toPx()
            drawText(before, topLeft = Offset(center.x - before.size.width + slide.value, y))
            drawText(after, colors.onSurface.copy(alpha = 0.55f), topLeft = Offset(center.x + slide.value, y))
        }
        Canvas(Modifier.fillMaxSize()) {
            val tall = 34.dp.toPx()
            drawRoundRect(colors.primary, Offset(center.x - 1.5.dp.toPx(), center.y - 4.dp.toPx() - tall / 2), Size(3.dp.toPx(), tall), CornerRadius(2.dp.toPx()))
        }
        // The gear you're in, by how high your finger is.
        Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 5.dp).height(15.dp).clip(CircleShape).background(if (lens.gear == LensGear.LETTER) Color.Transparent else colors.primary).padding(horizontal = 9.dp), contentAlignment = Alignment.Center) {
            Text(
                if (lens.gear == LensGear.LETTER) "slide higher for words" else "by ${lens.gear.label.lowercase()}", fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold,
                color = if (lens.gear == LensGear.LETTER) colors.onSurfaceVariant.copy(alpha = 0.7f) else colors.onPrimary
            )
        }
    }
}
