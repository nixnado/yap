package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import com.yapdictate.android.ui.theme.carve
import kotlin.math.ceil

/**
 * Carved keys as they lie at rest, drawn once for each size and colour and put down like a stamp.
 * A keyboard is thirty-odd of them in every frame, and following each one round takes the screen
 * longer than all the rest together. Only the key under a finger is drawn afresh. Main thread only.
 */
internal object KeyStamps {
    private data class Kind(val wide: Int, val high: Int, val corner: Int, val face: Color, val lip: Color)

    /** A few sizes in two or three colours, for the style that's on and the person you're writing to. */
    private const val MOST = 48
    private val made = object : LinkedHashMap<Kind, ImageBitmap>(MOST, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Kind, ImageBitmap>?) = size > MOST
    }

    /** A key of [size] with its [lip] showing [down] below it. */
    fun of(size: Size, corner: Float, face: Color, lip: Color, down: Float): ImageBitmap = made.getOrPut(Kind(size.width.toInt(), size.height.toInt(), (corner * 4).toInt(), face, lip)) {
        ImageBitmap(size.width.toInt().coerceAtLeast(1), ceil(size.height + down).toInt().coerceAtLeast(1)).also { image ->
            val canvas = Canvas(image)
            val path = Path().carve(size, corner, corner, corner, corner)
            val paint = Paint().apply { isAntiAlias = true }
            if (lip.alpha > 0f) {
                canvas.translate(0f, down)
                canvas.drawPath(path, paint.apply { color = lip })
                canvas.translate(0f, -down)
            }
            canvas.drawPath(path, paint.apply { color = face })
        }
    }
}
