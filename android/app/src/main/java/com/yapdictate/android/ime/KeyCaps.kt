package com.yapdictate.android.ime

import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialShapes
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.graphics.shapes.RoundedPolygon
import com.yapdictate.android.core.EnterShape
import com.yapdictate.android.core.KeyCapStyle

internal val LocalKeyCaps = compositionLocalOf { KeyCapStyle.SOFT }

/** Nothing to speak of behind the letter, so it has to be read off the keyboard itself. */
internal val KeyCapStyle.isOpen: Boolean get() = this == KeyCapStyle.LINE || this == KeyCapStyle.BARE

/** Room between two keys, side by side and one over the other. */
internal val KeyCapStyle.across: Dp get() = when (this) { KeyCapStyle.TILE -> 2.dp; KeyCapStyle.DISH -> 3.5.dp; else -> 4.5.dp }
internal val KeyCapStyle.down: Dp get() = when (this) { KeyCapStyle.TILE -> 2.5.dp; KeyCapStyle.DISH -> 5.dp; else -> 8.dp }

/** How round a key's corners are, at rest and held down. */
internal fun KeyCapStyle.corner(pressed: Boolean, height: Dp): Dp = when (this) {
    KeyCapStyle.SOFT, KeyCapStyle.LINE -> if (pressed) 18.dp else 11.dp
    KeyCapStyle.PEBBLE -> if (pressed) 13.dp else height / 2
    KeyCapStyle.TILE -> if (pressed) 12.dp else 4.dp
    KeyCapStyle.DISH -> if (pressed) 10.dp else 8.dp
    KeyCapStyle.GLASS -> if (pressed) 20.dp else 14.dp
    KeyCapStyle.CLAY -> if (pressed) 15.dp else 19.dp
    KeyCapStyle.BARE -> 18.dp
}

/** How far down the letter goes with the key, in dp; the caps with a front to them stand up from it. */
internal fun KeyCapStyle.sink(press: Float): Float = if (this == KeyCapStyle.DISH) -2.5f + 3f * press else 0f

/** One key as big as the canvas. [press] is 0 at rest and 1 held down. */
internal fun DrawScope.keyCap(style: KeyCapStyle, colour: Color, corner: Float, press: Float) {
    val round = CornerRadius(minOf(corner, size.minDimension / 2))
    val dp = density
    when (style) {
        KeyCapStyle.SOFT, KeyCapStyle.PEBBLE, KeyCapStyle.TILE -> drawRoundRect(colour, cornerRadius = round)
        KeyCapStyle.DISH -> {
            val front = 5.5f * dp
            val low = front * 0.75f * press
            drawRoundRect(lerp(colour, Color.Black, 0.34f), cornerRadius = round)
            val at = Offset(2f * dp, low)
            val face = Size(size.width - 4f * dp, size.height - front)
            drawRoundRect(colour, at, face, round)
            // Hollow: the near side catches the light, the far one doesn't.
            drawRoundRect(
                Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.13f), Color.Transparent, Color.White.copy(alpha = 0.10f)), startY = at.y, endY = at.y + face.height),
                at, face, round
            )
        }
        KeyCapStyle.GLASS -> {
            drawRoundRect(colour.copy(alpha = colour.alpha * (0.46f + 0.4f * press)), cornerRadius = round)
            drawRoundRect(Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.24f), Color.Transparent), endY = size.height * 0.5f), cornerRadius = round)
            val line = 1f * dp
            drawRoundRect(
                Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.4f), Color.White.copy(alpha = 0.06f))),
                Offset(line / 2, line / 2), Size(size.width - line, size.height - line), round, style = Stroke(line)
            )
        }
        KeyCapStyle.CLAY -> {
            drawRoundRect(colour, cornerRadius = round)
            val puff = 1f - 0.7f * press
            drawRoundRect(
                Brush.verticalGradient(0f to Color.White.copy(alpha = 0.24f * puff), 0.42f to Color.Transparent, 0.62f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.24f * puff)),
                cornerRadius = round
            )
            drawRoundRect(Color.White.copy(alpha = 0.22f * puff), Offset(size.width * 0.2f, 4f * dp), Size(size.width * 0.34f, 3.5f * dp), CornerRadius(2f * dp))
        }
        KeyCapStyle.LINE -> {
            val line = 1.5f * dp
            drawRoundRect(colour.copy(alpha = 0.16f + 0.84f * press), cornerRadius = round)
            drawRoundRect(lerp(colour, Color.Gray, 0.35f), Offset(line / 2, line / 2), Size(size.width - line, size.height - line), round, Stroke(line))
        }
        KeyCapStyle.BARE -> if (press > 0f) drawRoundRect(colour.copy(alpha = press.coerceAtMost(1f)), cornerRadius = round)
    }
}

/** What Enter is cut to; null for a key like the others. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
internal val EnterShape.polygon: RoundedPolygon? get() = when (this) {
    EnterShape.KEY -> null
    EnterShape.COOKIE -> MaterialShapes.Cookie9Sided
    EnterShape.SUNNY -> MaterialShapes.Sunny
    EnterShape.CLOVER -> MaterialShapes.Clover4Leaf
    EnterShape.GEM -> MaterialShapes.Gem
    EnterShape.HEART -> MaterialShapes.Heart
    EnterShape.BURST -> MaterialShapes.SoftBurst
}
