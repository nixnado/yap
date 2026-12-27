package com.yapdictate.android.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import kotlinx.coroutines.flow.first
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import com.yapdictate.android.ui.theme.LocalFinish

// ---------- the lettering ----------

/** alo as Raj drew it (`brand/svg/lettering.svg` and `accent.svg`): the pen's own path, stroke by stroke, and the flick at the end. */
private object Lettering {
    val strokes: List<Path> by lazy {
        listOf(
            "M 346.0,598.7 C 338.8,623.6 309.4,655.2 274.2,663.0 C 231.5,672.3 186.9,646.0 186.1,594.5 C 185.4,542.9 229.9,504.1 280.2,504.7 C 345.3,505.5 354.5,569.4 346.0,598.7 Z",
            "M 360.9,505.6 C 361.4,512.4 351.3,534.8 351.3,583.5 C 351.3,633.6 368.2,642.7 380.4,644.7 C 414.5,650.3 458.9,607.4 472.0,567.7 C 483.0,534.2 531.8,483.3 555.2,392.2 " +
                "C 567.5,344.3 550.2,306.6 517.7,311.4 C 465.2,319.1 439.1,423.3 461.1,517.1 C 472.1,564.2 471.6,614.1 514.3,641.0 C 564.0,672.4 570.5,616.5 572.2,584.5",
            "M 743.6,579.8 C 744.9,620.5 707.6,663.9 654.5,664.7 C 602.2,665.5 570.1,624.9 572.2,584.5 C 574.4,543.4 611.4,505.5 660.9,504.7 C 714.0,503.9 742.5,545.2 743.6,579.8 Z",
        ).map { PathParser().parsePathString(it).toPath() }
    }
    val flick: Path by lazy { PathParser().parsePathString("M 743.1,601.2 C 832.8,580.3 851.4,523.5 859.7,501.2").toPath() }
    const val LEFT = 160f
    const val TOP = 284f
    const val WIDTH = 726f
    const val HEIGHT = 407f
    const val PEN = 45.1f
    val lengths by lazy { strokes.map { p -> PathMeasure().run { setPath(p, false); length } } }
}

/** Draws alo across the canvas: [written] of it, from 0 to 1, and then it lies still. */
internal fun DrawScope.lettering(ink: Brush, flick: Brush, written: Float = 1f) {
    val s = minOf(size.width / Lettering.WIDTH, size.height / Lettering.HEIGHT)
    translate((size.width - Lettering.WIDTH * s) / 2, (size.height - Lettering.HEIGHT * s) / 2) {
        scale(s, s, Offset.Zero) {
            translate(-Lettering.LEFT, -Lettering.TOP) {
                val stroke = Stroke(Lettering.PEN, cap = StrokeCap.Round, join = StrokeJoin.Round)
                val total = Lettering.lengths.sum()
                // The flick is what the pen does last, and the o covers where it starts.
                val end = ((written - 0.86f) / 0.14f).coerceIn(0f, 1f)
                if (end > 0f) drawPath(if (end < 1f) part(Lettering.flick, end) else Lettering.flick, flick, style = Stroke(Lettering.PEN * 0.95f, cap = StrokeCap.Round))
                var left = (written / 0.86f).coerceIn(0f, 1f) * total
                Lettering.strokes.forEachIndexed { i, p ->
                    val long = Lettering.lengths[i]
                    if (left > 0f) drawPath(if (left < long) part(p, left / long) else p, ink, style = stroke)
                    left -= long
                }
            }
        }
    }
}

private fun part(path: Path, share: Float): Path = Path().also { to -> PathMeasure().run { setPath(path, false); getSegment(0f, length * share, to, true) } }

/** alo, written out as the page first opens. */
@Composable
internal fun AloLettering(tall: Dp, modifier: Modifier = Modifier) {
    val finish = LocalFinish.current
    var seen by rememberSaveable { mutableStateOf(false) }
    val written = remember { Animatable(if (seen) 1f else 0f) }
    LaunchedEffect(Unit) { if (!seen) { seen = true; written.animateTo(1f, tween(900, easing = CubicBezierEasing(0.45f, 0.05f, 0.25f, 1f))) } }
    Canvas(modifier.height(tall).aspectRatio(Lettering.WIDTH / Lettering.HEIGHT).semantics { contentDescription = "alo" }) {
        lettering(Brush.linearGradient(finish.pen, Offset(388f, 350f), Offset(517f, 705f)), SolidColor(finish.flick), written.value)
    }
}
