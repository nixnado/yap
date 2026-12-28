package com.yapdictate.android.ui.components

import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.google.zxing.qrcode.encoder.Encoder

/** The dark squares of a code, row by row. */
internal class QrCells(val side: Int, private val dark: BooleanArray) {
    operator fun get(x: Int, y: Int) = x in 0 until side && y in 0 until side && dark[y * side + x]
    /** One of the three large marks in the corners, by which a camera finds the code. */
    fun isMark(x: Int, y: Int) = (x < 7 || x >= side - 7) && y < 7 || x < 7 && y >= side - 7

    companion object {
        /** As much of it can be missing as in Raj's: 15 in 100. */
        fun of(text: String): QrCells = Encoder.encode(text, ErrorCorrectionLevel.M).matrix.let { m -> QrCells(m.width, BooleanArray(m.width * m.width) { m.get(it % m.width, it / m.width).toInt() == 1 }) }
    }
}

/**
 * [text] as a code, in strokes that run together instead of squares. It needs white around it, as wide
 * as four of its cells. [ink] has to be dark: a camera looks for dark on light.
 */
@Composable
internal fun QrCode(text: String, about: String, ink: Color, modifier: Modifier = Modifier) {
    val cells = remember(text) { QrCells.of(text) }
    androidx.compose.foundation.layout.Box(modifier.aspectRatio(1f).semantics { contentDescription = about }.drawWithCache {
        val cell = size.minDimension / cells.side
        val strokes = Path().apply {
            for (y in 0 until cells.side) for (x in 0 until cells.side) {
                if (!cells[x, y] || cells.isMark(x, y)) continue
                fun corner(dx: Int, dy: Int) = if (cells[x + dx, y] || cells[x, y + dy]) CornerRadius.Zero else CornerRadius(cell * 0.46f)
                // A hair wider than it is, so that no light gets in between two of them.
                addRoundRect(RoundRect(Rect(x * cell, y * cell, (x + 1) * cell + 0.4f, (y + 1) * cell + 0.4f), corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, 1)))
            }
        }
        val marks = Path().apply {
            fillType = PathFillType.EvenOdd
            for ((x, y) in listOf(0 to 0, cells.side - 7 to 0, 0 to cells.side - 7)) {
                fun ring(inset: Int, corner: Float) = addRoundRect(RoundRect(Rect((x + inset) * cell, (y + inset) * cell, (x + 7 - inset) * cell, (y + 7 - inset) * cell), CornerRadius(cell * corner)))
                ring(0, 2.1f); ring(1, 1.3f); ring(2, 1f)
            }
        }
        onDrawBehind { drawPath(strokes, ink); drawPath(marks, ink) }
    })
}
