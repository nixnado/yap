package com.yapdictate.android.ime

import android.graphics.Canvas
import android.graphics.Paint
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** What a swiping finger leaves behind it. Raj's eighteen shapes. */
@Serializable
enum class TrailStyle(val label: String, val about: String) {
    RIBBON("Ribbon", "Smooth, and widest under your finger"),
    INK("Ink", "Pools where you slow down, then soaks in"),
    LASER("Laser", "A thin bright beam that switches off"),
    BEAD("Bead", "A string of beads that pop one by one"),
    SPARK("Spark", "Dashes that race you, then scatter"),
    HAIRLINE("Hairline", "One fine thread, reeled in when you lift"),
    MIST("Mist", "Breath on glass, drifting off"),
    WHISPER_DOTS("Whisper Dots", "Tiny dots that go out in turn"),
    KEY_WAKE("Key Wake", "Just a soft light under your finger"),
    GRAPHITE("Graphite", "A grainy pencil line, rubbed out after"),
    NIB("Nib", "A broad pen: thick one way, fine the other"),
    STITCH("Stitch", "Two threads sewn along your path"),
    COMET("Comet", "A bright head shedding sparks"),
    MERCURY("Mercury", "Liquid metal that breaks into drops"),
    NEON("Neon", "A glowing tube that flickers out"),
    PIXEL("Pixel", "Little squares that dissolve"),
    CHALK("Chalk", "Dry and dusty, and it crumbles"),
    PULSE("Pulse", "A wave that runs to your finger, then goes flat"),
}

/** Where the finger was, and when, on the same clock as the painter's `nowMs`. */
class TrailPoint(val x: Float, val y: Float, val timeMs: Long)

/** The theme's own colours. [ground] is the keys the trail is drawn over. */
data class TrailColors(val main: Color, val second: Color, val third: Color, val ground: Color)

/**
 * Draws the trail. Keep one for as long as the keyboard is up: it reuses its buffers, and a frame is
 * a single mesh however long the trail is, with its soft edges and glows in the mesh, not blurred.
 *
 * Draw every frame from the first point until `fade` is 0, also while the finger rests: tails catch
 * up and waves run by `nowMs`. Give it all the points of the swipe each time: marks are placed by how
 * far they are from its start, which is what keeps them still.
 */
class TrailPainter {
    private val shape = TrailShape()
    private val inks = TrailInks()
    // White: the mesh brings its own colours, and they're multiplied by this one.
    private val paint = Paint().apply { color = android.graphics.Color.WHITE }

    fun DrawScope.draw(style: TrailStyle, points: List<TrailPoint>, colors: TrailColors, fade: Float, nowMs: Long, keyWidth: Float) {
        inks.use(colors)
        // About a dp on a phone, and more on a tablet's bigger keys.
        val unit = if (keyWidth > 0f) (keyWidth / 36f).coerceIn(density * 0.7f, density * 1.7f) else density
        val mesh = shape.build(style, points, inks, fade, nowMs, unit)
        if (mesh.indexCount == 0) return
        drawIntoCanvas {
            it.nativeCanvas.drawVertices(
                Canvas.VertexMode.TRIANGLES, mesh.vertexCount * 2, mesh.xy, 0, null, 0,
                mesh.colors, 0, mesh.indices, 0, mesh.indexCount, paint,
            )
        }
    }
}

/** The theme's colours made ready to draw with: seen against the keys, and mixed ahead of time. */
internal class TrailInks {
    private var from: TrailColors? = null
    var main = 0; private set
    var second = 0; private set
    var third = 0; private set
    /** White-hot, or as near as shows on these keys. */
    var hot = 0; private set
    /** Pencil: hardly any colour. */
    var lead = 0; private set
    var chalk = 0; private set
    var steel = 0; private set
    var shade = 0; private set
    var isDark = true; private set
    private val round = IntArray(ROUND)

    fun use(colors: TrailColors) {
        if (colors == from) return
        from = colors
        val ground = colors.ground.copy(alpha = 1f)
        isDark = ground.luminance() < 0.3f
        val a = legible(colors.main, ground)
        val b = legible(colors.second, ground)
        val c = legible(colors.third, ground)
        val far = if (isDark) Color.White else Color.Black
        main = a.toArgb(); second = b.toArgb(); third = c.toArgb()
        hot = lerp(a, Color.White, if (isDark) 0.82f else 0.9f).toArgb()
        lead = lerp(a, lerp(ground, far, 0.72f), 0.68f).toArgb()
        chalk = lerp(a, far, if (isDark) 0.3f else 0.1f).toArgb()
        steel = lerp(a, Color(0xFFD5DAE3), 0.35f).toArgb()
        shade = lerp(a, Color.Black, 0.45f).toArgb()
        for (i in 0 until ROUND) {
            val t = i * 3f / ROUND
            round[i] = when {
                t < 1f -> blend(a, b, t)
                t < 2f -> blend(b, c, t - 1f)
                else -> blend(c, a, t - 2f)
            }.toArgb()
        }
    }

    /** Main to second to third and round again, once for every whole [turn]. */
    fun around(turn: Float): Int = round[((turn - floor(turn)) * ROUND).toInt().coerceIn(0, ROUND - 1)]

    /** From the main colour at 0 to the second at 1. */
    fun toSecond(t: Float): Int = around(t.coerceIn(0f, 1f) / 3f)

    /** From the second colour at 0 to the third at 1. */
    fun toThird(t: Float): Int = around((1f + t.coerceIn(0f, 1f)) / 3f)

    fun one(i: Int): Int = when (i.mod(3)) { 0 -> main; 1 -> second; else -> third }

    companion object {
        private const val ROUND = 192
        private const val CONTRAST = 2.4f

        /** Goes round the colour wheel the short way. Straight across, pink to lime is mud. */
        fun blend(from: Color, to: Color, t: Float): Color {
            val a = from.convert(ColorSpaces.Oklab)
            val b = to.convert(ColorSpaces.Oklab)
            val chromaA = hypot(a.green, a.blue)
            val chromaB = hypot(b.green, b.blue)
            var hueA = atan2(a.blue, a.green)
            var hueB = atan2(b.blue, b.green)
            // Grey has no hue of its own.
            if (chromaA < 0.02f) hueA = hueB
            if (chromaB < 0.02f) hueB = hueA
            var turn = hueB - hueA
            if (turn > PI) turn -= 2 * PI.toFloat()
            if (turn < -PI) turn += 2 * PI.toFloat()
            val hue = hueA + turn * t
            val chroma = chromaA + (chromaB - chromaA) * t
            return Color(a.red + (b.red - a.red) * t, chroma * cos(hue), chroma * sin(hue), 1f, ColorSpaces.Oklab).convert(ColorSpaces.Srgb)
        }

        fun contrast(a: Color, b: Color): Float {
            val x = a.luminance() + 0.05f
            val y = b.luminance() + 0.05f
            return max(x, y) / min(x, y)
        }

        /** [color], moved toward white or black only as far as it takes to be seen on [ground]. */
        fun legible(color: Color, ground: Color): Color {
            val solid = color.copy(alpha = 1f)
            val far = if (ground.luminance() < 0.3f) Color.White else Color.Black
            for (step in 0..10) {
                val tried = lerp(solid, far, step / 10f)
                if (contrast(tried, ground) >= CONTRAST) return tried
            }
            return far
        }
    }
}

/** Triangles with a colour at each corner. Fixed storage: what doesn't fit is left out. */
internal class TrailMesh {
    val xy = FloatArray(MAX_VERTICES * 2)
    val colors = IntArray(MAX_VERTICES)
    val indices = ShortArray(MAX_INDICES)
    var vertexCount = 0; private set
    var indexCount = 0; private set

    fun clear() { vertexCount = 0; indexCount = 0 }

    fun hasRoom(vertices: Int, corners: Int) = vertexCount + vertices <= MAX_VERTICES && indexCount + corners <= MAX_INDICES

    fun vertex(x: Float, y: Float, color: Int): Int {
        xy[vertexCount * 2] = x
        xy[vertexCount * 2 + 1] = y
        colors[vertexCount] = color
        return vertexCount++
    }

    fun triangle(a: Int, b: Int, c: Int) {
        indices[indexCount++] = a.toShort()
        indices[indexCount++] = b.toShort()
        indices[indexCount++] = c.toShort()
    }

    /** Joins a row of [n] vertices starting at [a] to the row starting at [b]. */
    fun join(a: Int, b: Int, n: Int) {
        for (k in 0 until n - 1) {
            triangle(a + k, a + k + 1, b + k)
            triangle(a + k + 1, b + k + 1, b + k)
        }
    }

    /**
     * A line with round ends, or a dot when both ends are one place. [soft] is how far its edge takes
     * to go to nothing: a pixel for a crisp one.
     */
    fun pill(x0: Float, y0: Float, x1: Float, y1: Float, half: Float, color: Int, soft: Float) {
        if (half <= 0.05f || color ushr 24 == 0) return
        val sides = if (half + soft < 4f) 8 else if (half + soft < 24f) 16 else 28
        if (!hasRoom(sides * 2 + 1, sides * 9)) return
        val along = atan2(y1 - y0, x1 - x0)
        val clear = color and 0xFFFFFF
        // Thinner than a pixel is a pixel, fainter.
        val inner = max(half - soft / 2, 0f)
        val middle = vertex((x0 + x1) / 2, (y0 + y1) / 2, color)
        for (k in 0 until sides) {
            // Half a step on, so the straight sides are straight.
            val turn = 2 * PI.toFloat() * (k + 0.5f) / sides
            val c = cos(along + turn)
            val s = sin(along + turn)
            val front = cos(turn) > 0
            val x = if (front) x1 else x0
            val y = if (front) y1 else y0
            vertex(x + c * inner, y + s * inner, color)
            vertex(x + c * (inner + soft), y + s * (inner + soft), clear)
        }
        for (k in 0 until sides) {
            val a = middle + 1 + 2 * k
            val b = middle + 1 + 2 * ((k + 1) % sides)
            triangle(middle, a, b)
            triangle(a, a + 1, b)
            triangle(a + 1, b + 1, b)
        }
    }

    fun dot(x: Float, y: Float, half: Float, color: Int, soft: Float) = pill(x, y, x, y, half, color, soft)

    /** A light: brightest in the middle, and gone at [reach] with no edge to be seen. */
    fun glow(x: Float, y: Float, reach: Float, color: Int) {
        if (reach <= 0f || color ushr 24 == 0 || !hasRoom(GLOW_SIDES * 3 + 1, GLOW_SIDES * 15)) return
        val middle = vertex(x, y, color)
        for (ring in 1..3) for (k in 0 until GLOW_SIDES) {
            val turn = 2 * PI.toFloat() * k / GLOW_SIDES
            vertex(x + cos(turn) * reach * ring / 3, y + sin(turn) * reach * ring / 3, color.faded(FALL[ring]))
        }
        for (k in 0 until GLOW_SIDES) {
            val next = (k + 1) % GLOW_SIDES
            triangle(middle, middle + 1 + k, middle + 1 + next)
            for (ring in 0..1) {
                val a = middle + 1 + ring * GLOW_SIDES
                triangle(a + k, a + k + GLOW_SIDES, a + next)
                triangle(a + next, a + k + GLOW_SIDES, a + next + GLOW_SIDES)
            }
        }
    }

    /** A soft ring, [reach] across from its middle. */
    fun ring(x: Float, y: Float, reach: Float, width: Float, color: Int) {
        if (reach <= 0f || color ushr 24 == 0 || !hasRoom(GLOW_SIDES * 3, GLOW_SIDES * 12)) return
        val first = vertexCount
        for (k in 0 until GLOW_SIDES) {
            val turn = 2 * PI.toFloat() * k / GLOW_SIDES
            for (edge in -1..1) {
                val r = max(reach + edge * width, 0f)
                vertex(x + cos(turn) * r, y + sin(turn) * r, if (edge == 0) color else color and 0xFFFFFF)
            }
        }
        for (k in 0 until GLOW_SIDES) join(first + 3 * k, first + 3 * ((k + 1) % GLOW_SIDES), 3)
    }

    fun square(x: Float, y: Float, half: Float, color: Int) {
        if (half <= 0f || color ushr 24 == 0 || !hasRoom(4, 6)) return
        val a = vertex(x - half, y - half, color)
        vertex(x + half, y - half, color)
        vertex(x - half, y + half, color)
        vertex(x + half, y + half, color)
        join(a, a + 2, 2)
    }

    companion object {
        const val MAX_VERTICES = 16_000
        const val MAX_INDICES = 84_000
        private const val GLOW_SIDES = 28
        /** How bright a glow is at each third of the way out. */
        val FALL = floatArrayOf(1f, 0.52f, 0.14f, 0f)
    }
}

/** The finger's path as even steps along a smooth curve through its points. */
internal class TrailPath {
    var count = 0; private set
    val x = FloatArray(MAX_NODES)
    val y = FloatArray(MAX_NODES)
    /** Which way the finger was going, one pixel long. */
    val dx = FloatArray(MAX_NODES)
    val dy = FloatArray(MAX_NODES)
    /** 1 under the finger, 0 where the trail is about to go out. */
    val youth = FloatArray(MAX_NODES)
    /** 0 at rest, 1 for a fast finger. */
    val speed = FloatArray(MAX_NODES)
    /** Pixels from where the finger came down. */
    val far = FloatArray(MAX_NODES)
    /** The same, for the oldest place still in the trail and for the finger. */
    var tail = 0f; private set
    var head = 0f; private set

    // The points themselves. These grow when a swipe has more than any before it.
    private var px = FloatArray(256)
    private var py = FloatArray(256)
    private var pd = FloatArray(256)
    private var pv = FloatArray(256)
    private var age = FloatArray(256)
    private var size = 0
    private var from = 0

    /**
     * @param life ms a place stays in the trail
     * @param step pixels between two nodes; more on a path too long for that
     * @param fast pixels a second that count as fast
     */
    fun follow(points: List<TrailPoint>, now: Long, life: Float, step: Float, fast: Float) {
        count = 0
        read(points, now, life, fast)
        if (size == 0) return
        head = pd[size - 1]
        tail = pd[from]
        if (size - from < 2) {
            add(px[size - 1], py[size - 1], 1f, 0f, 1f, 0f, head)
            tail = head
            return
        }
        var pace = max(step, 0.5f)
        while ((head - tail) / pace > MAX_NODES - 3) pace *= 2
        var segment = from
        var at = tail
        // Counted from where the finger came down, not from the tail: they lie still as it moves up.
        var next = floor(tail / pace) + 1
        while (true) {
            while (segment < size - 2 && pd[segment + 1] < at) segment++
            curve(segment, at, life)
            if (at >= head) { youth[count - 1] = 1f; return }
            val there = next++ * pace
            at = if (there < head - pace * 0.25f) max(there, at) else head
        }
    }

    private fun read(points: List<TrailPoint>, now: Long, life: Float, fast: Float) {
        size = 0
        from = 0
        if (points.isEmpty()) return
        if (points.size > px.size) grow(points.size * 2)
        val current = max(now, points[points.size - 1].timeMs)
        var lastMs = 0L
        for (i in points.indices) {
            val p = points[i]
            if (!p.x.isFinite() || !p.y.isFinite()) continue
            val n = size
            if (n > 0) {
                val moved = length(p.x - px[n - 1], p.y - py[n - 1])
                // A finger that hasn't moved adds nothing.
                if (moved < 0.5f) continue
                val v = (moved * 1000f / max(p.timeMs - lastMs, 4L) / fast).coerceAtMost(3f)
                pd[n] = pd[n - 1] + moved
                pv[n] = if (n == 1) v else pv[n - 1] + (v - pv[n - 1]) * 0.35f
                if (n == 1) pv[0] = v
            } else {
                pd[0] = 0f
                pv[0] = 0f
            }
            px[n] = p.x
            py[n] = p.y
            age[n] = (current - p.timeMs).toFloat()
            lastMs = p.timeMs
            // One that's just too old is kept, so the trail goes out along the way to the next.
            if (n > 0 && age[n] >= life) from = n
            size = n + 1
        }
        // A finger trembles a pixel or so, and a line this fine would show it.
        var beforeX = if (size > 0) px[0] else 0f
        var beforeY = if (size > 0) py[0] else 0f
        for (i in 1 until size - 1) {
            val x = px[i]
            val y = py[i]
            px[i] = (beforeX + 2 * x + px[i + 1]) / 4
            py[i] = (beforeY + 2 * y + py[i + 1]) / 4
            beforeX = x
            beforeY = y
        }
    }

    private fun grow(to: Int) {
        px = FloatArray(to); py = FloatArray(to); pd = FloatArray(to); pv = FloatArray(to); age = FloatArray(to)
    }

    /** The place [at] along the path, between point [i] and the next. */
    private fun curve(i: Int, at: Float, life: Float) {
        val j = i + 1
        val span = max(pd[j] - pd[i], 0.001f)
        val t = ((at - pd[i]) / span).coerceIn(0f, 1f)
        // Through a point the curve goes the way from the one before to the one after, counted by how
        // far apart they are, so uneven points make no loops.
        val before = if (i > 0) i - 1 else i
        val after = if (j + 1 < size) j + 1 else j
        val inSpan = span / max(pd[j] - pd[before], 0.001f)
        val outSpan = span / max(pd[after] - pd[i], 0.001f)
        val ax = (px[j] - px[before]) * inSpan
        val ay = (py[j] - py[before]) * inSpan
        val bx = (px[after] - px[i]) * outSpan
        val by = (py[after] - py[i]) * outSpan
        val t2 = t * t
        val t3 = t2 * t
        val h0 = 2 * t3 - 3 * t2 + 1
        val h1 = t3 - 2 * t2 + t
        val h2 = 3 * t2 - 2 * t3
        val h3 = t3 - t2
        val d0 = 6 * t2 - 6 * t
        val d1 = 3 * t2 - 4 * t + 1
        val d3 = 3 * t2 - 2 * t
        var wayX = d0 * (px[i] - px[j]) + d1 * ax + d3 * bx
        var wayY = d0 * (py[i] - py[j]) + d1 * ay + d3 * by
        if (length(wayX, wayY) < 0.001f) {
            // The finger turned right round here.
            wayX = px[j] - px[i]
            wayY = py[j] - py[i]
        }
        val long = max(length(wayX, wayY), 0.001f)
        add(
            h0 * px[i] + h1 * ax + h2 * px[j] + h3 * bx, h0 * py[i] + h1 * ay + h2 * py[j] + h3 * by,
            wayX / long, wayY / long,
            (1f - (age[i] + (age[j] - age[i]) * t) / life).coerceIn(0f, 1f),
            (pv[i] + (pv[j] - pv[i]) * t).coerceIn(0f, 1f), at,
        )
    }

    private fun add(x: Float, y: Float, dx: Float, dy: Float, youth: Float, speed: Float, far: Float) {
        val n = count++
        this.x[n] = x; this.y[n] = y; this.dx[n] = dx; this.dy[n] = dy
        this.youth[n] = youth; this.speed[n] = speed; this.far[n] = far
    }

    /** 0 at the tail to 1 at the finger. */
    fun progress(i: Int) = if (head > tail) (far[i] - tail) / (head - tail) else 1f

    /** The last node at or before [distance], looking from node [i] on. */
    fun nodeAt(distance: Float, i: Int): Int {
        var n = i
        while (n < count - 2 && far[n + 1] <= distance) n++
        return n
    }

    companion object { const val MAX_NODES = 640 }
}

private const val WHOLE_SWIPE = 1e9f
/** How long a place stays in the trail, in ms. The lights are quick; what is written stays a while. */
private fun lifeOf(style: TrailStyle): Float = when (style) {
    TrailStyle.RIBBON -> WHOLE_SWIPE
    TrailStyle.INK, TrailStyle.NIB, TrailStyle.GRAPHITE, TrailStyle.HAIRLINE -> 900f
    TrailStyle.CHALK, TrailStyle.STITCH, TrailStyle.BEAD -> 800f
    TrailStyle.WHISPER_DOTS, TrailStyle.PIXEL, TrailStyle.NEON -> 650f
    TrailStyle.SPARK, TrailStyle.PULSE, TrailStyle.MERCURY -> 600f
    TrailStyle.LASER, TrailStyle.MIST -> 450f
    TrailStyle.COMET -> 460f
    TrailStyle.KEY_WAKE -> 220f
}

/** Dp between two nodes: closer for what changes quickly along its way. */
private fun stepOf(style: TrailStyle): Float = when (style) {
    TrailStyle.MERCURY, TrailStyle.PULSE -> 1.6f
    TrailStyle.CHALK, TrailStyle.GRAPHITE -> 2f
    else -> 3f
}

/** Works out what each style looks like at one moment, as a mesh. No Android in here, so it can be tested. */
internal class TrailShape {
    val path = TrailPath()
    val mesh = TrailMesh()
    private val half = FloatArray(TrailPath.MAX_NODES)
    /** The colour at each node, on the left of the finger's way and on the right. */
    private val left = IntArray(TrailPath.MAX_NODES)
    private val right = IntArray(TrailPath.MAX_NODES)
    /** Pixels the line is moved off the path at each node. */
    private val offX = FloatArray(TrailPath.MAX_NODES)
    private val offY = FloatArray(TrailPath.MAX_NODES)
    private val cells = IntArray(2 * MAX_CELLS)
    private val lit = FloatArray(MAX_CELLS)

    // One moment.
    private lateinit var ink: TrailInks
    private var u = 1f
    private var gone = 0f
    private var fade = 1f
    private var now = 0L
    private var life = 1f

    /** [unit] is about a dp in pixels. */
    fun build(style: TrailStyle, points: List<TrailPoint>, inks: TrailInks, fade: Float, now: Long, unit: Float): TrailMesh {
        mesh.clear()
        val f = if (fade.isFinite()) fade.coerceIn(0f, 1f) else 1f
        if (points.isEmpty() || f <= 0f) return mesh
        ink = inks
        u = unit
        this.fade = f
        gone = 1f - f
        this.now = now
        life = lifeOf(style)
        path.follow(points, now, life, step = stepOf(style) * u, fast = 1_600f * u)
        if (path.count == 0) return mesh
        if (points.size < 2) {
            mesh.dot(path.x[0], path.y[0], 3.5f * u * f, ink.main.faded(0.8f * f), 1f)
            return mesh
        }
        when (style) {
            TrailStyle.RIBBON -> ribbon()
            TrailStyle.INK -> wetInk()
            TrailStyle.LASER -> laser()
            TrailStyle.BEAD -> bead()
            TrailStyle.SPARK -> spark()
            TrailStyle.HAIRLINE -> hairline()
            TrailStyle.MIST -> mist()
            TrailStyle.WHISPER_DOTS -> whisperDots()
            TrailStyle.KEY_WAKE -> keyWake()
            TrailStyle.GRAPHITE -> graphite()
            TrailStyle.NIB -> nib()
            TrailStyle.STITCH -> stitch()
            TrailStyle.COMET -> comet()
            TrailStyle.MERCURY -> mercury()
            TrailStyle.NEON -> neon()
            TrailStyle.PIXEL -> pixel()
            TrailStyle.CHALK -> chalk()
            TrailStyle.PULSE -> pulse()
        }
        return mesh
    }

    // The styles

    /** The whole swipe, as it always was here. Its tail runs in as it goes. */
    private fun ribbon() {
        each { i ->
            val p = path.progress(i)
            val q = pulled(p, gone * 0.8f)
            half[i] = (1.5f + 2.75f * p) * u * min(1f, q * 6f)
            paint(i, ink.toSecond(1f - ease(p, 0.05f, 0.75f)).faded((0.25f + 0.4f * q) * fade))
        }
        band()
    }

    /** Broad where the finger is slow. It dries toward the second colour, and in the end soaks into the key. */
    private fun wetInk() {
        each { i ->
            val y = path.youth[i]
            half[i] = 4.2f * u * sqrt(y) * (1.35f - 1.05f * path.speed[i]) * (1f + 0.7f * gone)
            paint(i, ink.toSecond(1f - ease(y, 0.25f, 0.8f)).faded(0.56f * ease(y, 0f, 0.3f) * fade * fade))
        }
        band(soft = 1f + 5f * u * gone)
    }

    /** A hot line in its own light. Lifting cuts it off: the light goes first, and the line thins to nothing. */
    private fun laser() {
        each { i ->
            val y = pulled(path.youth[i], gone * 0.7f)
            half[i] = 8f * u * (0.4f + 0.6f * y)
            paint(i, ink.toSecond(1f - y).faded(0.55f * y * fade * fade))
        }
        glowBand()
        each { i ->
            val y = pulled(path.youth[i], gone * 0.7f)
            half[i] = 1.35f * u * sqrt(y) * fade
            paint(i, (if (ink.isDark) ink.hot else ink.main).faded(ease(y, 0f, 0.25f)))
        }
        band()
        val x = path.x[path.count - 1]
        val y = path.y[path.count - 1]
        mesh.glow(x, y, 13f * u * fade, ink.main.faded(0.5f))
        mesh.dot(x, y, 2.6f * u * fade, (if (ink.isDark) ink.hot else ink.main), 1f)
    }

    /** Beads in the theme's three colours. Each pops up as the finger passes; they burst from the tail on. */
    private fun bead() {
        under(3.7f * u, ink.main.faded(0.9f))
        marks(14f * u) { n, i, k ->
            val y = path.youth[i]
            val born = ((1f - y) * life / 130f).coerceIn(0f, 1f)
            // A little too big, and back.
            val pop = born * (1f + 1.6f * (1f - born))
            val leave = turn(path.progress(i))
            val size = 3.7f * u * (0.45f + 0.55f * sqrt(y)) * pop * (1f + 0.7f * leave)
            val color = ink.one(k).faded(0.9f * ease(y, 0f, 0.15f) * (1f - leave))
            if (leave < 0.02f) mesh.dot(at(path.x, path.dx, i, n), at(path.y, path.dy, i, n), size, color, 1f)
            else mesh.ring(at(path.x, path.dx, i, n), at(path.y, path.dy, i, n), size, 1.6f * u * (1f - leave) + 0.5f, color)
        }
    }

    /** Dashes with a light running along them to the finger. They fly apart when it lifts. */
    private fun spark() {
        under(2.4f * u, ink.main)
        marks(17f * u) { n, i, k ->
            val y = path.youth[i]
            val beat = 0.5f + 0.5f * cos(2 * PI.toFloat() * ((now % 400) / 400f - n / (90f * u)))
            val a = chance(k, 1)
            val b = chance(k, 2)
            val out = 1f - fade * fade
            val side = if (k % 2 == 0) 1f else -1f
            val fly = out * (10f + 26f * a) * u
            val cx = at(path.x, path.dx, i, n) + (path.dx[i] * (b - 0.2f) - path.dy[i] * side) * fly
            val cy = at(path.y, path.dy, i, n) + (path.dy[i] * (b - 0.2f) + path.dx[i] * side) * fly + 16f * u * out * out
            val spin = out * side * (1f + 2f * b)
            val c = cos(spin)
            val s = sin(spin)
            val wayX = path.dx[i] * c - path.dy[i] * s
            val wayY = path.dx[i] * s + path.dy[i] * c
            val reach = 4.6f * u * (0.6f + 0.4f * beat) * (0.3f + 0.7f * fade)
            val color = (if (beat > 0.5f) ink.main else ink.one(k + 1)).faded((0.5f + 0.5f * beat) * ease(y, 0f, 0.35f) * min(1f, fade * 1.6f))
            mesh.pill(cx - wayX * reach, cy - wayY * reach, cx + wayX * reach, cy + wayY * reach, (1.2f + 0.9f * y) * u * (0.4f + 0.6f * fade), color, 1f)
        }
    }

    private fun hairline() {
        each { i ->
            val y = path.youth[i]
            val p = pulled(path.progress(i), ease(gone, 0f, 0.95f))
            half[i] = 0.75f * u * (0.5f + 0.5f * y)
            paint(i, ink.toSecond(1f - y).faded(0.8f * ease(y, 0f, 0.4f) * ease(p, 0f, 0.05f)))
        }
        band()
    }

    /** Puffs that run together. Each widens, rises and sways as it ages, more so once the finger is gone. */
    private fun mist() {
        marks(9f * u) { n, i, k ->
            val y = path.youth[i]
            val old = 1f - y * (1f - 0.6f * gone)
            val sway = 4f * u * old * sin(k * 0.9f + now / 260f)
            mesh.glow(
                at(path.x, path.dx, i, n) + sway, at(path.y, path.dy, i, n) - 10f * u * old * old, (12f + 13f * old) * u,
                ink.around(n / (330f * u)).faded(0.17f * ease(y, 0f, 0.9f) * fade * fade),
            )
        }
        val last = path.count - 1
        mesh.glow(path.x[last], path.y[last] - 6f * u * gone, (14f + 14f * gone) * u, ink.around(path.head / (330f * u)).faded(0.28f * fade * fade))
    }

    private fun whisperDots() {
        under(1.9f * u, ink.main.faded(0.7f))
        marks(10.5f * u) { n, i, k ->
            val y = path.youth[i]
            val leave = turn(path.progress(i))
            // Off in a blink, not dimmed for long: that's what makes them go one after the other.
            val on = ease(y, 0.02f + 0.12f * chance(k, 3), 0.22f) * (1f - leave)
            mesh.dot(at(path.x, path.dx, i, n), at(path.y, path.dy, i, n), 1.55f * u * (0.5f + 0.5f * on), (if (k % 4 == 3) ink.second else ink.main).faded(0.7f * on), 1f)
        }
    }

    /** No line at all. The light opens into a ring where the finger left. */
    private fun keyWake() {
        each { i ->
            val y = path.youth[i]
            half[i] = 15f * u * y
            paint(i, ink.second.faded(0.26f * y * y * fade))
        }
        glowBand()
        val x = path.x[path.count - 1]
        val y = path.y[path.count - 1]
        mesh.glow(x, y, 25f * u * (1f + 0.3f * gone), ink.main.faded(0.42f * fade * fade))
        if (gone > 0f) mesh.ring(x, y, (10f + 26f * (1f - fade * fade)) * u, 5f * u, ink.main.faded(0.5f * fade))
    }

    /** Three grainy strands. An eraser takes them away in patches. */
    private fun graphite() {
        for (strand in -1..1) {
            each { i ->
                val y = path.youth[i]
                val place = path.far[i] / (2f * u)
                val grain = chance(place.roundToInt(), 5 + strand)
                val wide = 1.05f * u * sqrt(y) * (1.15f - 0.4f * path.speed[i])
                half[i] = wide * (0.75f + 0.12f * grain)
                aside(i, strand * wide * 1.05f)
                val rubbed = ease(chance((place / 7f).toInt(), 9), gone * 1.3f - 0.3f, gone * 1.3f)
                paint(i, ink.lead.faded((0.22f + 0.6f * grain) * ease(y, 0f, 0.3f) * rubbed * min(1f, fade * 2f)))
            }
            band(soft = 0.8f * u)
        }
    }

    /** A flat pen held at 40 degrees. The fine strokes are in the second colour. It runs dry to a hair. */
    private fun nib() {
        var turn = -1f
        each { i ->
            val y = path.youth[i]
            val across = abs(path.dx[i] * NIB_Y - path.dy[i] * NIB_X)
            // Eased along the path, so a corner swells and doesn't jump.
            turn = if (turn < 0f) across else turn + (across - turn) * 0.5f
            half[i] = max(5.6f * u * sqrt(y) * (0.12f + 0.88f * turn) * (1.08f - 0.18f * path.speed[i]) * fade * fade, 0.55f * u * sqrt(y))
            paint(i, ink.toSecond(1f - ease(turn, 0.15f, 0.7f)).faded((0.85f - 0.2f * turn) * ease(y, 0f, 0.25f) * min(1f, fade * 1.8f)))
        }
        band()
    }

    /** Slanted stitches, two threads by turns. Each is drawn tight as it's sewn, and unpicked from the start. */
    private fun stitch() {
        under(1.7f * u, ink.main.faded(0.92f))
        marks(11.5f * u) { n, i, k ->
            val y = path.youth[i]
            val tight = ((1f - y) * life / 110f).coerceIn(0f, 1f)
            val leave = turn(path.progress(i))
            val cx = at(path.x, path.dx, i, n)
            val cy = at(path.y, path.dy, i, n)
            // Across the path as well as along it.
            val wayX = (path.dx[i] * 4.2f + path.dy[i] * 2.1f) * u
            val wayY = (path.dy[i] * 4.2f - path.dx[i] * 2.1f) * u
            val start = -1f + 2f * leave
            val end = -1f + 2f * max(tight, leave)
            val color = (if (k % 2 == 0) ink.main else ink.second).faded(0.92f * ease(y, 0f, 0.15f))
            if (end > start + 0.02f) mesh.pill(cx + wayX * start, cy + wayY * start - 5f * u * leave, cx + wayX * end, cy + wayY * end - 5f * u * leave, 1.35f * u, color, 1f)
            // The hole the thread went through.
            if (leave in 0.02f..0.98f) mesh.dot(cx + wayX, cy + wayY, 0.8f * u, color.faded(1f - leave), 1f)
        }
    }

    /** The tail goes through all three colours. When the finger lifts it catches up with the head, which goes last. */
    private fun comet() {
        val last = path.count - 1
        val caught = ease(gone, 0f, 0.7f)
        each { i ->
            val y = pulled(path.youth[i], caught)
            half[i] = 5.4f * u * y.pow(1.7f)
            val color = if (y > 0.55f) ink.toSecond(1f - ease(y, 0.55f, 0.95f)) else ink.toThird(1f - ease(y, 0.1f, 0.55f))
            paint(i, color.faded(0.72f * ease(y, 0f, 0.35f)))
        }
        band()
        marks(6f * u) { n, i, k ->
            val y = path.youth[i]
            if (y > 0.05f && y < 0.92f) {
                val old = 1f - y
                val side = (if (k % 2 == 0) 1f else -1f) * (3f + (12f + 10f * gone) * old) * (0.35f + 0.65f * chance(k, 1)) * u
                mesh.dot(
                    at(path.x, path.dx, i, n) - path.dy[i] * side, at(path.y, path.dy, i, n) + path.dx[i] * side + 9f * u * old * old,
                    (0.8f + 1.3f * chance(k, 2)) * u * sqrt(y), (if (k % 3 == 0) ink.hot else ink.one(k)).faded(y * min(1f, fade * 1.5f)), 1f,
                )
            }
        }
        val left = 1f - ease(gone, 0.55f, 1f)
        mesh.glow(path.x[last], path.y[last], 15f * u * left, ink.main.faded(0.5f))
        mesh.dot(path.x[last], path.y[last], 5.4f * u * left, ink.main, 1f)
        mesh.dot(path.x[last], path.y[last], 2.6f * u * left, ink.hot, 2f * u)
    }

    /** Round beads lit from above on the left. The necks between them give way as it goes, and the drops draw in. */
    private fun mercury() {
        val thin = 1f - ease(gone, 0f, 0.4f)
        val drawn = 1f - 0.7f * ease(gone, 0.35f, 1f)
        val gap = 15f * u
        each { i ->
            val y = path.youth[i]
            // How far this is from the middle of its bead. One sits under the finger, and they roll along with it.
            val turns = (path.head - path.far[i]) / gap
            val from = abs(turns - turns.roundToInt()) * gap
            val r = 5.6f * u * (0.45f + 0.55f * sqrt(y)) * drawn
            val bead = sqrt(max(r * r - from * from, 0f))
            half[i] = max(bead, (0.6f + 1.9f * ease(y, 0.05f, 0.8f)) * u * thin)
            val light = path.dy[i] * LIGHT_X - path.dx[i] * LIGHT_Y
            val a = 0.7f * ease(y, 0f, 0.2f) * min(1f, fade * 2.5f)
            left[i] = mix(ink.steel, if (light < 0f) ink.hot else ink.shade, abs(light) * 0.8f).faded(a)
            right[i] = mix(ink.steel, if (light < 0f) ink.shade else ink.hot, abs(light) * 0.8f).faded(a)
        }
        band()
        // A spot of light on each bead.
        val beads = min(((path.head - path.tail) / gap).toInt(), MAX_MARKS)
        var i = path.count - 1
        for (k in 0..beads) {
            val distance = path.head - k * gap
            while (i > 0 && path.far[i] > distance) i--
            val r = 5.6f * u * (0.45f + 0.55f * sqrt(path.youth[i])) * drawn
            mesh.dot(
                at(path.x, path.dx, i, distance) + LIGHT_X * r * 0.45f, at(path.y, path.dy, i, distance) + LIGHT_Y * r * 0.45f,
                r * 0.24f, WHITE.faded(0.9f * ease(path.youth[i], 0f, 0.3f) * min(1f, fade * 2f)), 0.8f * u,
            )
        }
    }

    /** One tube that changes colour along its way. It flickers twice, and there's an afterglow. */
    private fun neon() {
        val power = flicker(gone)
        val bend = 260f * u
        each { i ->
            val on = ease(path.youth[i], 0f, 0.2f)
            half[i] = 13f * u
            paint(i, ink.around(path.far[i] / bend).faded(0.42f * on * power))
        }
        glowBand()
        each { i ->
            val on = ease(path.youth[i], 0f, 0.2f)
            half[i] = 3.1f * u * on
            paint(i, ink.around(path.far[i] / bend).faded(on * (0.25f * min(1f, fade * 2f) + 0.45f * power)))
        }
        band()
        each { i ->
            half[i] *= 0.36f
            paint(i, ink.hot.faded(0.85f * ease(path.youth[i], 0f, 0.2f) * power))
        }
        band(soft = 1.2f * u)
    }

    /** On a grid that stays with the keys. They go down in four steps, and dissolve in no order. */
    private fun pixel() {
        val grid = 8f * u
        var used = 0
        for (i in 0 until path.count) {
            val cx = (path.x[i] / grid).roundToInt()
            val cy = (path.y[i] / grid).roundToInt()
            var cell = used - 1
            while (cell >= 0 && (cells[2 * cell] != cx || cells[2 * cell + 1] != cy)) cell--
            if (cell < 0) {
                if (used == MAX_CELLS) continue
                cell = used++
                cells[2 * cell] = cx
                cells[2 * cell + 1] = cy
            }
            // Crossed twice, it's as young as the last time.
            lit[cell] = path.youth[i]
        }
        for (cell in 0 until used) {
            val luck = chance(cells[2 * cell] * 31 + cells[2 * cell + 1], 4)
            val level = ceil(min(lit[cell], 1.25f * fade + luck * 0.5f - 0.25f) * 4f).toInt()
            if (level <= 0 || luck < gone * 1.1f - 0.1f) continue
            val color = when (level) { 4 -> ink.main; 3 -> ink.toSecond(0.5f); 2 -> ink.second; else -> ink.third }
            mesh.square(cells[2 * cell] * grid, cells[2 * cell + 1] * grid, (grid - max(1f, 0.8f * u)) / 2 * (0.5f + 0.125f * level), color.faded(0.3f + 0.08f * level))
        }
    }

    /** Five dry strands that skip on the board, with dust beside them. It falls off in crumbs. */
    private fun chalk() {
        for (strand in 0..4) {
            each { i ->
                val y = path.youth[i]
                val place = (path.far[i] / (2f * u)).roundToInt()
                val grain = chance(place, 11 + strand)
                val wide = 1.25f * u * y.pow(0.25f)
                half[i] = wide * (0.5f + 0.7f * chance(place, 21 + strand))
                aside(i, (strand - 2) * wide * 1.6f + (chance(place, 41 + strand) - 0.5f) * 0.9f * u)
                offY[i] += 7f * u * gone * gone
                // The outer strands miss the board more often than the middle ones.
                val misses = if (strand == 0 || strand == 4) 0.5f else 0.28f
                val left = ease(chance(place / 4, 31 + strand), gone * 1.4f - 0.4f, gone * 1.4f)
                paint(i, ink.chalk.faded((if (grain < misses) 0.08f else 0.4f + 0.4f * grain) * ease(y, 0f, 0.25f) * left))
            }
            band(soft = 0.6f * u)
        }
        marks(6f * u) { n, i, k ->
            val y = path.youth[i]
            val a = chance(k, 1)
            val b = chance(k, 2)
            // Dust to either side at first. Lifted, it comes loose from the whole stroke and drops.
            val side = (if (k % 2 == 0) 1f else -1f) * (6.5f + 4f * a) * u * (1f - gone * b)
            val fall = gone * gone * (16f + 34f * b) * u
            mesh.dot(
                at(path.x, path.dx, i, n) - path.dy[i] * side, at(path.y, path.dy, i, n) + path.dx[i] * side + fall,
                (0.45f + 0.5f * b + 0.9f * a * min(1f, gone * 4f)) * u,
                (if (k % 5 == 0) ink.second else ink.chalk).faded(0.65f * ease(y, 0f, 0.4f) * min(1f, fade * 1.5f)), 1f,
            )
        }
    }

    /** Taller for a faster finger, and still at both ends. The peaks are in the second colour. */
    private fun pulse() {
        val run = (now % 420) / 420f
        val alive = fade * fade * fade
        each { i ->
            val y = path.youth[i]
            val swell = ease(y, 0f, 0.3f) * (1f - ease(path.far[i], path.head - 26f * u, path.head))
            val wave = sin(2 * PI.toFloat() * (path.far[i] / (24f * u) - run))
            aside(i, (3.5f + 5f * path.speed[i]) * u * swell * wave * alive)
            half[i] = 1.35f * u * (0.5f + 0.5f * y)
            paint(i, ink.toSecond(abs(wave) * alive).faded(0.95f * ease(y, 0f, 0.3f) * ease(fade, 0f, 0.4f)))
        }
        // It's the waving line that's drawn, so its sides have to go by that.
        band(along = true)
        val last = path.count - 1
        mesh.dot(path.x[last], path.y[last], 2.7f * u * min(1f, fade * 2f), ink.second, 1f)
    }

    // What they're made with

    private inline fun each(node: (Int) -> Unit) {
        for (i in 0 until path.count) {
            offX[i] = 0f
            offY[i] = 0f
            node(i)
        }
    }

    /** A finger at rest still shows where it is, and it's the last to go. */
    private fun under(half: Float, color: Int) {
        val last = path.count - 1
        mesh.dot(path.x[last], path.y[last], half * ease(fade, 0f, 0.5f), color, 1f)
    }

    private fun paint(i: Int, color: Int) { left[i] = color; right[i] = color }

    private fun aside(i: Int, by: Float) {
        offX[i] = -path.dy[i] * by
        offY[i] = path.dx[i] * by
    }

    /**
     * Something every [pitch] pixels, counted from where the finger came down, so that it lies still.
     * [mark] gets its distance, the node just before it and its number.
     */
    private inline fun marks(pitch: Float, mark: (Float, Int, Int) -> Unit) {
        var every = 1
        while ((path.head - path.tail) / (pitch * every) > MAX_MARKS) every *= 2
        var k = ceil(path.tail / (pitch * every)).toInt() * every
        var i = 0
        while (k * pitch <= path.head) {
            val distance = k * pitch
            i = path.nodeAt(distance, i)
            mark(distance, i, k)
            k += every
        }
    }

    /** One coordinate of the place [distance] along the path, just past node [i]. */
    private fun at(from: FloatArray, way: FloatArray, i: Int, distance: Float) = from[i] + way[i] * (distance - path.far[i])

    /** How far a mark [p] of the way along has gone, when they leave one after the other from the tail. */
    private fun turn(p: Float) = if (gone <= 0f) 0f else ease(gone, 0.62f * p, 0.62f * p + 0.38f)

    /** The line through the nodes, [half] to either side, with a round end under the finger and at the tail. */
    private fun band(soft: Float = 1f, along: Boolean = false) = sweep(4, soft, along)

    /** The same with no edge at all: brightest in the middle. */
    private fun glowBand() = sweep(7, 0f, false)

    private fun sweep(across: Int, soft: Float, along: Boolean) {
        val last = path.count - 1
        var before = -1
        var wayX = path.dx[0]
        var wayY = path.dy[0]
        for (i in 0..last) {
            var nextX = path.dx[i]
            var nextY = path.dy[i]
            if (along && last > 0) {
                val a = max(i - 1, 0)
                val b = min(i + 1, last)
                val x = path.x[b] + offX[b] - path.x[a] - offX[a]
                val y = path.y[b] + offY[b] - path.y[a] - offY[a]
                val long = length(x, y)
                if (long > 0.001f) { nextX = x / long; nextY = y / long }
            }
            // Round a sharp turn in a few steps, or its corner would be cut off.
            val turn = if (i == 0) 0f else angle(wayX, wayY, nextX, nextY)
            val steps = if (half[i] < 1f) 1 else (abs(turn) / 0.35f).toInt() + 1
            for (step in 1..steps) {
                val c = cos(turn * step / steps)
                val s = sin(turn * step / steps)
                if (!mesh.hasRoom(across, 6 * across)) return
                val row = row(i, wayX * c - wayY * s, wayX * s + wayY * c, across, soft)
                if (before >= 0) mesh.join(before, row, across)
                before = row
            }
            wayX = nextX
            wayY = nextY
            if (i == 0) cap(0, -path.dx[0], -path.dy[0], across, soft)
        }
        cap(last, wayX, wayY, across, soft)
    }

    /** One line of vertices across the band. */
    private fun row(i: Int, wayX: Float, wayY: Float, across: Int, soft: Float): Int {
        val x = path.x[i] + offX[i]
        val y = path.y[i] + offY[i]
        val first = mesh.vertexCount
        for (k in 0 until across) {
            val color = if (2 * k < across) left[i] else right[i]
            val reach: Float
            val strength: Float
            if (across == 4) {
                val inner = max(half[i] - soft / 2, 0f)
                val side = if (k < 2) -1f else 1f
                val edge = k == 0 || k == 3
                reach = side * (if (edge) inner + soft else inner)
                strength = if (edge) 0f else min(1f, half[i] * 2f / soft)
            } else {
                reach = half[i] * (k - 3) / 3f
                strength = TrailMesh.FALL[abs(k - 3)]
            }
            mesh.vertex(x - wayY * reach, y + wayX * reach, color.faded(strength))
        }
        return first
    }

    /** Half a round end, on the side [wayX], [wayY] points to. */
    private fun cap(i: Int, wayX: Float, wayY: Float, across: Int, soft: Float) {
        if (half[i] < 0.6f) return
        val x = path.x[i] + offX[i]
        val y = path.y[i] + offY[i]
        val rings = if (across == 4) 2 else 3
        if (!mesh.hasRoom(1 + rings * (CAP + 1), 6 * rings * CAP)) return
        val color = mix(left[i], right[i], 0.5f)
        val solid = if (across == 4) min(1f, half[i] * 2f / soft) else 1f
        val inner = max(half[i] - soft / 2, 0f)
        val middle = mesh.vertex(x, y, color.faded(solid))
        for (step in 0..CAP) {
            val turn = PI.toFloat() * (step.toFloat() / CAP - 0.5f)
            val c = cos(turn)
            val s = sin(turn)
            val outX = wayX * c - wayY * s
            val outY = wayX * s + wayY * c
            for (ring in 1..rings) {
                val reach = if (across == 4) (if (ring == 1) inner else inner + soft) else half[i] * ring / 3f
                val strength = if (across == 4) (if (ring == 1) solid else 0f) else TrailMesh.FALL[ring]
                mesh.vertex(x + outX * reach, y + outY * reach, color.faded(strength))
            }
        }
        for (step in 0 until CAP) {
            val a = middle + 1 + step * rings
            mesh.triangle(middle, a, a + rings)
            mesh.join(a, a + rings, rings)
        }
    }

    private companion object {
        const val MAX_MARKS = 110
        const val MAX_CELLS = 220
        const val CAP = 8
        const val WHITE = -1
        /** The edge of the pen, 40 degrees up from level. */
        const val NIB_X = 0.766f
        const val NIB_Y = -0.643f
        /** Where the light on metal comes from. */
        const val LIGHT_X = -0.5f
        const val LIGHT_Y = -0.866f
    }
}

/** What is left of [p] when everything below [by] has been taken away: a tail that catches up. */
private fun pulled(p: Float, by: Float): Float = if (by >= 1f) 0f else ((p - by) / (1f - by)).coerceIn(0f, 1f)

private fun ease(value: Float, from: Float, to: Float): Float {
    if (to <= from) return if (value >= to) 1f else 0f
    val t = ((value - from) / (to - from)).coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}

/** A tube going out: two dips, then an afterglow. Never fully off and on again, which would be a strobe. */
internal fun flicker(gone: Float): Float = when {
    gone <= 0f -> 1f
    gone < 0.14f -> 0.35f
    gone < 0.32f -> 0.95f
    gone < 0.44f -> 0.25f
    gone < 0.56f -> 0.7f
    else -> 0.45f * (1f - gone) / 0.44f
}

/** 0 to 1, as if by chance, but the same every time for one place: what is scattered by it lies still. */
internal fun chance(place: Int, kind: Int): Float {
    var z = place * -0x61c88647 + kind * 0x5bd1e995
    z = (z xor (z ushr 15)) * -0x7a143589
    z = (z xor (z ushr 13)) * -0x3d4d51cb
    return ((z xor (z ushr 16)) ushr 8) / 16_777_216f
}

private fun Int.faded(by: Float): Int {
    val a = ((this ushr 24) * by.coerceIn(0f, 1f)).roundToInt()
    return (a shl 24) or (this and 0xFFFFFF)
}

private fun mix(a: Int, b: Int, t: Float): Int {
    if (t <= 0f) return a
    if (t >= 1f) return b
    val s = (t * 256).toInt()
    fun part(shift: Int) = ((a ushr shift and 0xFF) * (256 - s) + (b ushr shift and 0xFF) * s shr 8) shl shift
    return part(24) or part(16) or part(8) or part(0)
}

private fun length(x: Float, y: Float) = sqrt(x * x + y * y)

/** The turn from one way to another, -pi to pi. */
private fun angle(ax: Float, ay: Float, bx: Float, by: Float) = atan2(ax * by - ay * bx, ax * bx + ay * by)
