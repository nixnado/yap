package com.yapdictate.android.people

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Icon
import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import com.yapdictate.android.core.Face
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.of
import com.yapdictate.android.yap
import java.io.ByteArrayOutputStream
import java.util.WeakHashMap

/** Across. Twice what's drawn on the sharpest screens, and no more is kept of anybody. */
private const val FACE_PX = 128

/** Decoded once, for as long as anybody has the [Face]. Main thread only. */
private val decoded = WeakHashMap<Face, ImageBitmap>()
private fun Face.bitmap(): ImageBitmap? = decoded[this] ?: BitmapFactory.decodeByteArray(image, 0, image.size)?.asImageBitmap()?.also { decoded[this] = it }

/** [person]'s picture as [app] has it, cut to the shape that's theirs, or their badge if there's none. */
@Composable
internal fun PersonFace(person: YapPerson, look: YapLook, app: String, size: Dp, modifier: Modifier = Modifier) {
    val faces by LocalContext.current.yap.faces.all.collectAsState()
    val picture = faces.of(person, app)?.let { face -> remember(face) { face.bitmap() } } ?: return PersonBadge(person, look, size, modifier.semantics { contentDescription = person.name })
    val colour = personColors(person, look).primary
    val outline = remember(person.shape) { personOutline(person.shape) }
    Canvas(modifier.size(size).semantics { contentDescription = person.name }) {
        // Some pictures come cut round already: what's missing at the edges is in their colour.
        scale(this.size.width, this.size.height, Offset.Zero) { drawPath(outline, colour) }
        val cut = Path().apply { addPath(outline); transform(androidx.compose.ui.graphics.Matrix().apply { scale(this@Canvas.size.width, this@Canvas.size.height) }) }
        clipPath(cut) { drawImage(picture, dstSize = IntSize(this.size.width.toInt(), this.size.height.toInt()), filterQuality = FilterQuality.High) }
    }
}

/** What a notification has for a picture, made small, or null if there's nothing to be made of it. Takes a moment. */
internal fun faceFrom(context: Context, icon: Icon): ByteArray? = try {
    // An address may lead anywhere, and so into Yap's own files: only another app's, that it hands out itself.
    val isOurs = (icon.type == Icon.TYPE_URI || icon.type == Icon.TYPE_URI_ADAPTIVE_BITMAP) && (icon.uri.scheme != "content" || icon.uri.authority.orEmpty().startsWith(context.packageName))
    val drawable = if (isOurs) null else icon.loadDrawable(context)
    drawable?.let {
        val small = Bitmap.createBitmap(FACE_PX, FACE_PX, Bitmap.Config.ARGB_8888)
        val from = (it as? BitmapDrawable)?.bitmap
        val canvas = Canvas(small)
        if (from != null) {
            // The middle of it, if it isn't square. One that lives on the graphics chip can't be drawn from here.
            val plain = if (from.config == Bitmap.Config.HARDWARE) from.copy(Bitmap.Config.ARGB_8888, false) else from
            val side = minOf(plain.width, plain.height)
            val at = android.graphics.Rect((plain.width - side) / 2, (plain.height - side) / 2, (plain.width + side) / 2, (plain.height + side) / 2)
            canvas.drawBitmap(plain, at, android.graphics.Rect(0, 0, FACE_PX, FACE_PX), android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG or android.graphics.Paint.ANTI_ALIAS_FLAG))
        } else {
            it.setBounds(0, 0, FACE_PX, FACE_PX)
            it.draw(canvas)
        }
        ByteArrayOutputStream().also { out ->
            @Suppress("DEPRECATION")
            small.compress(if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY else Bitmap.CompressFormat.WEBP, 86, out)
        }.toByteArray()
    }
} catch (e: Exception) {
    null
} catch (e: OutOfMemoryError) {
    null
}
