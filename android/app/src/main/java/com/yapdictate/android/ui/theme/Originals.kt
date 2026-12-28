package com.yapdictate.android.ui.theme

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.layer.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.geometry.Rect
import androidx.compose.runtime.remember
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.foundation.background
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.unit.Dp
import android.content.Context
import android.os.Build
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapStyle
import com.yapdictate.android.core.YapThemeMode
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.hypot

/**
 * alo Originals, after the lettering of alo itself: one ribbon that runs from one colour into the
 * next, a flick of another at the end of it, and paper all around. The ribbon is for the one thing
 * you're there to do, the flick for what's waiting for you, and the rest keeps quiet.
 *
 * [from] and [to] are the hues the ribbon runs between, [strength] how vivid it is, [flick] the
 * hue of its tail and [paper] what the ground is tinted with.
 */
internal class Ribbon(val from: Double, val to: Double, val strength: Double, val flick: Double, val paper: Double = from, val flickStrength: Double = 0.18) {
    val hue: Double get() = (from + to) / 2
}

private val ribbons = mapOf(
    // As on the icon.
    YapThemeMode.PEARL to Ribbon(257.0, 277.0, 0.23, flick = 20.0, paper = 292.0),
    YapThemeMode.DUSK to Ribbon(300.0, 338.0, 0.20, flick = 58.0, paper = 330.0),
    YapThemeMode.MOSS to Ribbon(158.0, 192.0, 0.13, flick = 38.0, paper = 140.0),
    YapThemeMode.CLAY to Ribbon(44.0, 14.0, 0.18, flick = 245.0, paper = 55.0, flickStrength = 0.15),
    YapThemeMode.INK to Ribbon(265.0, 285.0, 0.022, flick = 20.0, paper = 275.0),
)

/** [mode]'s ribbon. One of Yap Tribute's themes, as somebody in People may have, lends it its colour. */
internal fun ribbonOf(mode: YapThemeMode): Ribbon = ribbons[mode] ?: run {
    val (hue, chroma) = mainTint(mode)
    ribbonFrom(hue, chroma)
}

/** Yellow and lime turn to mud as they're darkened. They go by way of gold and leaf green, as in [Tint.deep]. */
private val muddy = 62.0..124.0

internal fun ribbonFrom(hue: Double, chroma: Double) = if (hue in muddy) (if (hue < 106) Ribbon(72.0, 44.0, 0.16, flick = 250.0, paper = hue) else Ribbon(134.0, 156.0, 0.15, flick = 24.0, paper = hue)) else Ribbon(hue - 8, hue + 14, chroma.coerceIn(0.0, 0.2), flick = if (hue in 340.0..360.0 || hue in 0.0..70.0) 250.0 else 24.0, paper = hue)

private fun ribbonOf(context: Context, mode: YapThemeMode): Ribbon {
    if (mode != YapThemeMode.DYNAMIC) return ribbonOf(mode)
    if (Build.VERSION.SDK_INT < 31) return ribbons.getValue(YapThemeMode.PEARL)
    val lab = dynamicLightColorScheme(context).primary.convert(ColorSpaces.Oklab)
    return ribbonFrom((atan2(lab.blue, lab.green) * 180.0 / PI + 360.0) % 360.0, hypot(lab.blue, lab.green).toDouble() * 1.25)
}

/** What a theme has besides its colours: how it's cut, and where its ribbon and its paper go. */
@Immutable
class Finish internal constructor(
    /** alo Originals. Everything else here is only looked at if so. */
    val isFlowing: Boolean,
    /** From one end to the other. */
    val ribbon: List<Color> = listOf(Color.Unspecified, Color.Unspecified),
    val onRibbon: Color = Color.White,
    /** The ribbon as thin as a pen's line, on the page itself. */
    val pen: List<Color> = ribbon,
    val flick: Color = Color.Unspecified,
    val onFlick: Color = Color(0xFF2B0A0C),
    /** What shows through the o. */
    val hollow: Color = Color.White,
    /** What the keys lie on, the keys you write with, and the rest of them. */
    val board: Color = Color.Unspecified,
    val key: Color = Color.Unspecified,
    val quietKey: Color = Color.Unspecified,
    /** The shade under a key, and the light along the keyboard's edge. */
    val lip: Color = Color.Transparent,
    val gleam: Color = Color.Transparent,
    /** The two lights that fall on a page, from below on the left and from above on the right. */
    private val low: Color = Color.Transparent,
    private val high: Color = Color.Transparent,
) {
    /** There's light on its pages at all: not where they're truly black. */
    internal val isLit: Boolean get() = isFlowing && low != Color.Transparent

    /** The ribbon across something of [size], a little downhill as it's written. */
    fun ribbonOver(size: Size): Brush = Brush.linearGradient(ribbon, Offset(size.width * 0.12f, 0f), Offset(size.width * 0.88f, size.height))

    /** Paper with the light on it, over the ground that's there already. */
    fun DrawScope.wash(size: Size = this.size) {
        if (!isLit) return
        val far = maxOf(size.width, size.height)
        drawRect(Brush.radialGradient(0f to low, 0.45f to low.copy(alpha = low.alpha * 0.5f), 1f to low.copy(alpha = 0f), center = Offset(-far * 0.04f, size.height * 1.0f), radius = far * 0.72f), size = size)
        drawRect(Brush.radialGradient(0f to high, 0.45f to high.copy(alpha = high.alpha * 0.5f), 1f to high.copy(alpha = 0f), center = Offset(size.width * 1.05f, size.height * 0.03f), radius = far * 0.6f), size = size)
    }

    /** On the keyboard, what you touch is lighter than what it lies on, by day as well. */
    internal fun keyboard(c: ColorScheme): ColorScheme = c.copy(
        surfaceContainer = board, surfaceContainerHighest = key, surfaceContainerHigh = lerp(board, key, 0.72f), secondaryContainer = quietKey, surfaceContainerLow = lerp(board, key, 0.45f)
    )

    internal companion object { val Plain = Finish(isFlowing = false) }
}

val LocalFinish = staticCompositionLocalOf { Finish.Plain }

internal fun finishOf(context: Context, look: YapLook, dark: Boolean): Finish =
    if (look.style != YapStyle.ORIGINALS) Finish.Plain else finish(ribbonOf(context, look.mode), dark, black = dark && look.trueBlack)

internal fun finish(r: Ribbon, dark: Boolean, black: Boolean): Finish {
    val soft = minOf(r.strength, 0.03)
    val tint = r.strength.coerceAtMost(0.2) / 0.2
    fun dim(c: Color) = if (black) lerp(Color.Black, c, 0.88f) else c
    val ribbon = listOf(oklch(0.62, r.strength * 0.95, r.from), oklch(0.55, r.strength * 1.05, r.hue), oklch(0.46, r.strength * 1.05, r.to))
    return if (dark) Finish(
        isFlowing = true, hollow = if (black) Color.Black else oklch(0.215, soft, r.hue), ribbon = ribbon, pen = listOf(oklch(0.76, r.strength * 0.72, r.from), oklch(0.68, r.strength * 0.85, r.to)), flick = oklch(0.74, r.flickStrength, r.flick),
        board = if (black) Color.Black else oklch(0.195, soft * 0.8, r.hue), key = dim(oklch(0.315, soft, r.hue)), quietKey = dim(oklch(0.25, soft * 0.95, r.hue)),
        gleam = Color.White.copy(alpha = if (black) 0.10f else 0.09f),
        low = if (black) Color.Transparent else oklch(0.42, 0.13 * tint, r.to).copy(alpha = 0.34f), high = if (black) Color.Transparent else oklch(0.45, 0.10, r.flick).copy(alpha = 0.16f),
    ) else Finish(
        isFlowing = true, ribbon = ribbon, flick = oklch(0.70, r.flickStrength, r.flick),
        board = oklch(0.925, soft * 0.55, r.hue), key = oklch(0.995, 0.002, r.hue), quietKey = oklch(0.872, soft * 0.9, r.hue),
        lip = oklch(0.80, soft, r.hue).copy(alpha = 0.7f), gleam = Color.White.copy(alpha = 0.85f),
        low = oklch(0.86, 0.075 * tint, r.to).copy(alpha = 0.62f), high = oklch(0.915, 0.046, r.flick).copy(alpha = 0.64f),
    )
}

private val schemes = java.util.concurrent.ConcurrentHashMap<Pair<YapThemeMode, Boolean>, ColorScheme>()

internal fun originalScheme(context: Context, mode: YapThemeMode, dark: Boolean): ColorScheme =
    if (mode == YapThemeMode.DYNAMIC) ribbonOf(context, mode).scheme(dark) else originalScheme(mode, dark)

internal fun originalScheme(mode: YapThemeMode, dark: Boolean): ColorScheme = schemes.computeIfAbsent(mode to dark) { ribbonOf(mode).scheme(dark) }

/** The lightest it can be at this hue, up to [from], and still be read against [on]. */
private fun readable(from: Double, chroma: Double, hue: Double, on: Color, contrast: Float = 4.9f): Color {
    var l = from
    while (l > 0.2) {
        val c = oklch(l, chroma, hue)
        val a = c.luminance() + 0.05f; val b = on.luminance() + 0.05f
        if (maxOf(a, b) / minOf(a, b) >= contrast) return c
        l -= 0.01
    }
    return oklch(l, chroma, hue)
}

internal fun Ribbon.scheme(dark: Boolean): ColorScheme {
    val soft = minOf(strength, 0.03)
    val paperTint = if (strength < 0.05) 0.004 else 0.008
    fun main(l: Double, part: Double) = oklch(l, strength * part, hue)
    /** Where it ends. The flick isn't among these: it's [Finish.flick], and has to be asked for. */
    fun far(l: Double, part: Double) = oklch(l, strength * part, to)
    if (dark) {
        fun ground(l: Double) = oklch(l, soft * 0.75, hue)
        val words = oklch(0.95, 0.008, hue)
        return darkColorScheme(
            primary = main(0.79, 0.52), onPrimary = main(0.20, 0.4), primaryContainer = main(0.33, 0.42), onPrimaryContainer = main(0.93, 0.16),
            inversePrimary = main(0.5, 1.0),
            secondary = main(0.82, 0.2), onSecondary = main(0.24, 0.2), secondaryContainer = oklch(0.295, soft * 1.1, hue), onSecondaryContainer = main(0.91, 0.12),
            tertiary = far(0.80, 0.5), onTertiary = far(0.22, 0.4), tertiaryContainer = far(0.305, 0.34), onTertiaryContainer = far(0.93, 0.16),
            background = ground(0.165), onBackground = words, surface = ground(0.165), onSurface = words,
            surfaceVariant = ground(0.33), onSurfaceVariant = oklch(0.80, soft * 0.8, hue), surfaceTint = main(0.79, 0.52),
            inverseSurface = oklch(0.93, 0.008, hue), inverseOnSurface = oklch(0.24, soft, hue),
            surfaceDim = ground(0.165), surfaceBright = ground(0.34), surfaceContainerLowest = ground(0.135),
            surfaceContainerLow = ground(0.208), surfaceContainer = ground(0.195), surfaceContainerHigh = ground(0.245), surfaceContainerHighest = ground(0.29),
            outline = oklch(0.62, soft, hue), outlineVariant = ground(0.355),
            error = Color(0xFFFFB4AB), onError = Color(0xFF690005), errorContainer = Color(0xFF6B1F1C), onErrorContainer = Color(0xFFFFDAD6), scrim = Color.Black,
        )
    }
    fun paper(l: Double, more: Double = 1.0) = oklch(l, paperTint * more, paper)
    val words = oklch(0.25, minOf(0.035, soft * 1.2), hue)
    return lightColorScheme(
        primary = readable(0.56, strength, hue, Color.White), onPrimary = Color.White, primaryContainer = main(0.915, 0.22), onPrimaryContainer = main(0.34, 0.75),
        inversePrimary = main(0.8, 0.5),
        secondary = oklch(0.47, soft * 1.8, hue), onSecondary = Color.White, secondaryContainer = oklch(0.905, soft * 0.95, hue), onSecondaryContainer = oklch(0.33, soft * 1.8, hue),
        tertiary = readable(0.52, strength * 0.9, to, Color.White), onTertiary = Color.White, tertiaryContainer = far(0.918, 0.2), onTertiaryContainer = far(0.36, 0.7),
        background = paper(0.972), onBackground = words, surface = paper(0.972), onSurface = words,
        surfaceVariant = paper(0.90, 2.0), onSurfaceVariant = oklch(0.47, soft, hue), surfaceTint = main(0.55, 1.0),
        inverseSurface = oklch(0.30, soft, hue), inverseOnSurface = paper(0.97),
        // Cards lie on the paper, so they're lighter than it; what's pressed into them is darker.
        surfaceDim = paper(0.89, 2.0), surfaceBright = oklch(0.922, soft * 0.6, hue), surfaceContainerLowest = Color.White,
        surfaceContainerLow = oklch(0.994, 0.002, paper), surfaceContainer = oklch(0.925, soft * 0.55, hue), surfaceContainerHigh = oklch(0.988, 0.003, paper), surfaceContainerHighest = oklch(0.922, soft * 0.6, hue),
        outline = oklch(0.60, soft, hue), outlineVariant = oklch(0.865, soft * 0.6, hue),
        error = Color(0xFFB3261E), onError = Color.White, errorContainer = Color(0xFFFBDAD7), onErrorContainer = Color(0xFF5C1410), scrim = Color.Black,
    )
}

/**
 * A page's paper, with the light on it. Nothing in Yap Tribute, whose pages are one colour. The light
 * is painted once and kept, or it would be half of the work in every frame that scrolls.
 */
@Composable
internal fun Modifier.paper(): Modifier {
    val finish = LocalFinish.current
    if (!finish.isLit) return this
    val light = rememberGraphicsLayer()
    return drawWithCache {
        light.compositingStrategy = CompositingStrategy.Offscreen
        light.record { with(finish) { wash() } }
        onDrawBehind { drawLayer(light) }
    }
}

/** The bar at the top of a page: the page's own colour, or none where there's light on the paper behind it. */
@Composable
internal fun pageBar(): Color = if (LocalFinish.current.isFlowing) Color.Transparent else MaterialTheme.colorScheme.surface
@Composable
internal fun pageBarScrolled(): Color = if (LocalFinish.current.isFlowing) MaterialTheme.colorScheme.surface.copy(alpha = 0.93f) else MaterialTheme.colorScheme.surfaceContainer

/** The ribbon behind something, cut to [shape], or [otherwise] in Yap Tribute. */
@Composable
internal fun Modifier.ribbon(shape: Shape, otherwise: Color, forWords: Boolean = false): Modifier {
    val finish = LocalFinish.current
    return if (!finish.isFlowing) background(otherwise, shape) else drawWithCache {
        val outline = shape.createOutline(size, layoutDirection, this)
        val brush = finish.ribbonOver(size)
        onDrawBehind {
            drawOutline(outline, brush)
            // Small words need it darker than a sign does.
            if (forWords) drawOutline(outline, Color.Black.copy(alpha = 0.16f))
        }
    }
}

/** Lifts something off the page. In alo Originals its shadow has the ribbon's colour, and is softer. */
@Composable
internal fun Modifier.lift(height: Dp, shape: Shape): Modifier {
    val finish = LocalFinish.current
    if (!finish.isFlowing) return shadow(height, shape)
    val shade = finish.ribbon.last()
    return shadow(height * 1.35f, shape, ambientColor = shade.copy(alpha = 0.45f), spotColor = shade.copy(alpha = 0.6f))
}

/**
 * Lets what scrolls thin out into the paper at the top and bottom, however the light falls there.
 * It's gone up to [topFrom] and all there from [topTo], and the same at the bottom. For something as
 * big as the page. Nothing in Yap Tribute, where the page's colour is painted over it instead.
 *
 * The paper is laid over the two edges once more. Fading the page itself would look the same, but
 * all of it would have to be drawn twice for every frame.
 */
@Composable
internal fun Modifier.thinOut(on: Boolean, topFrom: Dp, topTo: Dp, bottomTo: Dp, bottomFrom: Dp): Modifier {
    val finish = LocalFinish.current
    if (!on || !finish.isFlowing) return this
    val ground = MaterialTheme.colorScheme.surface
    val layer = remember { Paint() }
    return drawWithContent {
        drawContent()
        fun edge(from: Float, to: Float, mask: Brush) {
            if (to - from < 1f) return
            val band = Rect(0f, from, size.width, to)
            drawContext.canvas.saveLayer(band, layer)
            clipRect(band.left, band.top, band.right, band.bottom) {
                drawRect(ground)
                with(finish) { wash() }
                drawRect(mask, blendMode = BlendMode.DstIn)
            }
            drawContext.canvas.restore()
        }
        val a = topFrom.toPx(); val b = topTo.toPx()
        edge(0f, b, Brush.verticalGradient(0f to Color.Black, 0.5f to Color.Black.copy(alpha = 0.45f), 1f to Color.Transparent, startY = a, endY = b))
        val c = size.height - bottomTo.toPx(); val d = size.height - bottomFrom.toPx()
        edge(c, size.height, Brush.verticalGradient(0f to Color.Transparent, 0.5f to Color.Black.copy(alpha = 0.45f), 1f to Color.Black, startY = c, endY = d))
    }
}

/** The page's own paper over the top [high] of something that begins further down on it, thinning out. */
@Composable
internal fun Modifier.paperEdge(high: Dp): Modifier {
    val finish = LocalFinish.current
    if (!finish.isFlowing) return this
    val ground = MaterialTheme.colorScheme.surface
    val layer = remember { Paint() }
    var above by remember { mutableFloatStateOf(0f) }
    var page by remember { mutableStateOf(Size.Zero) }
    return onPlaced { above = it.positionInRoot().y; page = it.findRootCoordinates().size.toSize() }.drawWithContent {
        drawContent()
        val band = Rect(0f, 0f, size.width, high.toPx())
        drawContext.canvas.saveLayer(band, layer)
        clipRect(band.left, band.top, band.right, band.bottom) {
            drawRect(ground)
            translate(top = -above) { with(finish) { wash(page) } }
            drawRect(Brush.verticalGradient(listOf(Color.Black, Color.Transparent), endY = band.bottom), blendMode = BlendMode.DstIn)
        }
        drawContext.canvas.restore()
    }
}

/** Whether a theme of Yap Tribute's and a ribbon of alo Originals' are about the same colour. */
internal fun looksLike(theme: YapThemeMode, ribbon: YapThemeMode): Boolean {
    val mine = ribbons[ribbon]?.takeIf { it.strength > 0.05 } ?: return false
    return kotlin.math.abs(mainTint(theme).first - mine.hue).let { minOf(it, 360 - it) } < 20
}
