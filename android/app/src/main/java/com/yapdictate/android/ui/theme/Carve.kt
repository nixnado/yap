package com.yapdictate.android.ui.theme

import android.content.res.Resources
import androidx.compose.foundation.shape.CornerBasedShape
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/**
 * How far along the sides a corner reaches before it turns. 0 is an arc of a circle, which starts
 * all at once; here the side leans into it first, and out of it again, as if it had been carved.
 */
private const val EASE = 0.62f
/** In pixels: a corner so small has no room for a lean anyone could see. */
private val SMALL by lazy { 9f * Resources.getSystem().displayMetrics.density }

/** Corners cut the way alo's lettering bends: no point where straight stops and round begins. */
class Carved(topStart: CornerSize, topEnd: CornerSize, bottomEnd: CornerSize, bottomStart: CornerSize) : CornerBasedShape(topStart, topEnd, bottomEnd, bottomStart) {
    constructor(all: Dp) : this(CornerSize(all), CornerSize(all), CornerSize(all), CornerSize(all))
    constructor(topStart: Dp = 0.dp, topEnd: Dp = 0.dp, bottomEnd: Dp = 0.dp, bottomStart: Dp = 0.dp) : this(CornerSize(topStart), CornerSize(topEnd), CornerSize(bottomEnd), CornerSize(bottomStart))

    override fun copy(topStart: CornerSize, topEnd: CornerSize, bottomEnd: CornerSize, bottomStart: CornerSize) = Carved(topStart, topEnd, bottomEnd, bottomStart)

    override fun createOutline(size: Size, topStart: Float, topEnd: Float, bottomEnd: Float, bottomStart: Float, layoutDirection: LayoutDirection): Outline {
        if (size.isEmpty() || topStart + topEnd + bottomEnd + bottomStart == 0f) return Outline.Rectangle(Rect(0f, 0f, size.width, size.height))
        val ltr = layoutDirection == LayoutDirection.Ltr
        // Where nobody could tell, it's an arc after all: the screen draws those by itself, and has to be led round the others.
        val room = minOf(size.width, size.height) / 2f
        if (listOf(topStart, topEnd, bottomEnd, bottomStart).all { it <= SMALL || room / it - 1f < 0.2f }) {
            fun arc(r: Float) = CornerRadius(minOf(r, room))
            return Outline.Rounded(RoundRect(Rect(0f, 0f, size.width, size.height), arc(if (ltr) topStart else topEnd), arc(if (ltr) topEnd else topStart), arc(if (ltr) bottomEnd else bottomStart), arc(if (ltr) bottomStart else bottomEnd)))
        }
        return Outline.Generic(Path().carve(size, if (ltr) topStart else topEnd, if (ltr) topEnd else topStart, if (ltr) bottomEnd else bottomStart, if (ltr) bottomStart else bottomEnd))
    }

    override fun equals(other: Any?) = other is Carved && other.topStart == topStart && other.topEnd == topEnd && other.bottomEnd == bottomEnd && other.bottomStart == bottomStart
    override fun hashCode() = ((topStart.hashCode() * 31 + topEnd.hashCode()) * 31 + bottomEnd.hashCode()) * 31 + bottomStart.hashCode()
}

/** One corner, worked out as if it were the top right one. */
private class Corner(radius: Float, room: Float) {
    val r = radius.coerceIn(0f, room)
    /** Where there's no room to lean in, as at the end of a pill, it's a plain arc. */
    private val ease = if (r <= 0f) 0f else minOf(EASE, room / r - 1f).coerceAtLeast(0f)
    /** How much of the side it takes. */
    val p = (1f + ease) * r
    private val turn = (90f * (1f - ease)) * PI.toFloat() / 180f
    val arc = sin(turn / 2f) * r * sqrt(2f)
    private val lean = 45f * ease * PI.toFloat() / 180f
    val c = r * tan(lean / 2f) * cos(lean)
    val d = c * tan(lean)
    val b = (p - arc - c - d) / 3f
    val a = 2f * b
    /** Handles that make a cubic of the arc in the middle. */
    val k = 4f / 3f * tan(turn / 4f) * r
    val sinLean = sin(lean); val cosLean = cos(lean)
}

/** Adds a box of [size] with its corners carved by these radii, clockwise from the top left. */
internal fun Path.carve(size: Size, tl: Float, tr: Float, br: Float, bl: Float, x: Float = 0f, y: Float = 0f): Path {
    val w = size.width; val h = size.height
    val room = minOf(w, h) / 2f
    val corners = arrayOf(Corner(tr, room), Corner(br, room), Corner(bl, room), Corner(tl, room))
    // Each corner is drawn in its own turn of the box: along the side towards it, and down the next.
    fun at(turn: Int, along: Float, down: Float): Pair<Float, Float> = when (turn) {
        0 -> x + w - along to y + down
        1 -> x + w - down to y + h - along
        2 -> x + along to y + h - down
        else -> x + down to y + along
    }
    var first = true
    corners.forEachIndexed { turn, q ->
        fun to(along: Float, down: Float) = at(turn, along, down)
        val (sx, sy) = to(q.p, 0f)
        if (first) { moveTo(sx, sy); first = false } else lineTo(sx, sy)
        if (q.r <= 0f) return@forEachIndexed
        fun bend(a: Pair<Float, Float>, b: Pair<Float, Float>, c: Pair<Float, Float>) = cubicTo(a.first, a.second, b.first, b.second, c.first, c.second)
        val inAlong = q.p - q.a - q.b - q.c
        bend(to(q.p - q.a, 0f), to(q.p - q.a - q.b, 0f), to(inAlong, q.d))
        val outDown = q.d + q.arc
        bend(
            to(inAlong - q.k * q.cosLean, q.d + q.k * q.sinLean), to(q.d + q.k * q.sinLean, outDown - q.k * q.cosLean),
            to(q.d, outDown)
        )
        bend(to(0f, q.p - q.a - q.b), to(0f, q.p - q.a), to(0f, q.p))
    }
    close()
    return this
}

/** The only sizes a corner comes in, so that what's inside something fits what it's in. */
private fun Dp.step(): Dp = when {
    this <= 0.dp -> 0.dp
    this <= 7.dp -> 7.dp
    this <= 12.dp -> 13.dp
    this <= 16.dp -> 17.dp
    this <= 22.dp -> 22.dp
    this <= 30.dp -> 29.dp
    else -> 37.dp
}

/** Corners of about [radius]: arcs in Yap Tribute, carved in alo Originals. */
@Composable
@ReadOnlyComposable
fun carved(radius: Dp): CornerBasedShape = if (LocalFinish.current.isFlowing) Carved(radius.step()) else RoundedCornerShape(radius)

@Composable
@ReadOnlyComposable
fun carved(topStart: Dp = 0.dp, topEnd: Dp = 0.dp, bottomEnd: Dp = 0.dp, bottomStart: Dp = 0.dp): CornerBasedShape =
    if (LocalFinish.current.isFlowing) Carved(topStart.step(), topEnd.step(), bottomEnd.step(), bottomStart.step()) else RoundedCornerShape(topStart, topEnd, bottomEnd, bottomStart)

/** [radius] as it is, for one that's on its way from one size to another. */
@Composable
@ReadOnlyComposable
fun carvedAt(radius: Dp): CornerBasedShape = if (LocalFinish.current.isFlowing) Carved(radius) else RoundedCornerShape(radius)
