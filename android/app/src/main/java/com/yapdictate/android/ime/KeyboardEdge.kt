package com.yapdictate.android.ime

import androidx.compose.foundation.shape.CornerBasedShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.yapdictate.android.ui.theme.Carved
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carve

/** How big the corners along the keyboard's top edge are, rounded off or curved up. */
internal val EdgeRadius = 24.dp
/** In alo Originals the sides sweep further in than they go up, so there's no telling where the edge ends and the sweep begins. */
private const val SWEEP = 1.9f

/** The keyboard's top corners, rounded off by [curve], from 0 to a little over 1. */
@Composable
internal fun boardShape(curve: Float): CornerBasedShape {
    val radius = EdgeRadius * curve.coerceIn(0f, 1.25f)
    return if (LocalFinish.current.isFlowing) Carved(topStart = radius * 1.15f, topEnd = radius * 1.15f) else RoundedCornerShape(topStart = radius, topEnd = radius)
}

/**
 * The outward curve: the keyboard's sides sweep up from its top edge at [y] to meet the app, as if
 * the app were a rounded card resting in it. [flows] has them ease into it, as alo Originals does.
 */
internal fun DrawScope.outwardCurve(colour: Color, radius: Float, y: Float = 0f, flows: Boolean = false) {
    if (radius <= 0f) return
    val right = size.width
    val seam = y + 1f
    if (flows) {
        val far = radius * SWEEP
        for (left in listOf(true, false)) drawPath(sweep(radius, far, y, left).apply { lineTo(if (left) far else right - far, seam); lineTo(if (left) 0f else right, seam); close() }, colour)
        return
    }
    drawPath(Path().apply {
        moveTo(0f, y - radius)
        arcTo(Rect(0f, y - 2 * radius, 2 * radius, y), 180f, -90f, false)
        lineTo(radius, seam)
        lineTo(0f, seam)
        close()
        moveTo(right, y - radius)
        arcTo(Rect(right - 2 * radius, y - 2 * radius, right, y), 0f, 90f, false)
        lineTo(right - radius, seam)
        lineTo(right, seam)
        close()
    }, colour)
}

private fun DrawScope.sweep(radius: Float, far: Float, y: Float, left: Boolean) = Path().apply {
    fun x(v: Float) = if (left) v else size.width - v
    moveTo(x(0f), y - radius)
    cubicTo(x(radius * 0.06f), y - radius * 0.30f, x(far * 0.30f), y, x(far), y)
}

/** Light along the keyboard's edge, in alo Originals: a hair's breadth, that follows it round. */
@Composable
internal fun Modifier.gleam(curve: Float): Modifier {
    val finish = LocalFinish.current
    if (!finish.isFlowing) return this
    val edge = Path()
    return drawWithContent {
        drawContent()
        val line = 1.dp.toPx()
        edge.rewind()
        if (curve >= 0f) {
            val r = EdgeRadius.toPx() * 1.15f * curve.coerceAtMost(1.25f)
            // Only the top of it is in sight.
            edge.carve(Size(size.width, size.height + r * 4), r, r, 0f, 0f)
            drawPath(edge, finish.gleam, style = Stroke(line * 2))
        } else {
            val up = EdgeRadius.toPx() * (-curve).coerceAtMost(1f)
            val far = up * SWEEP
            drawLine(finish.gleam, androidx.compose.ui.geometry.Offset(far, line / 2), androidx.compose.ui.geometry.Offset(size.width - far, line / 2), line)
            for (left in listOf(true, false)) drawPath(sweep(up, far, line / 2, left), finish.gleam, style = Stroke(line))
        }
    }
}
