package com.yapdictate.android.ime

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

class SwipeTrailsTest {
    private val unit = 2.8f
    private val neon = TrailColors(Color(0xFFFF6EB4), Color(0xFFB4F000), Color(0xFF00E5FF), Color(0xFF332A40))
    private val inks = TrailInks().apply { use(neon) }
    private val shape = TrailShape()

    /** Across the keys, back over itself at a sharp corner, and down. 120 points a second. */
    private val swipe = List(60) { i ->
        val x = if (i < 30) 100f + 25f * i else 850f - 22f * (i - 30)
        TrailPoint(x, 200f + if (i < 30) 0f else 4f * (i - 30), 1_000L + i * 8)
    }
    private val end = swipe.last().timeMs

    private fun build(style: TrailStyle, points: List<TrailPoint> = swipe, fade: Float = 1f, now: Long = end) =
        shape.build(style, points, inks, fade, now, unit)

    private fun TrailMesh.look() = List(vertexCount) { Triple(xy[2 * it], xy[2 * it + 1], colors[it]) }

    /** The box round everything that can be seen: left, top, right, bottom. */
    private fun TrailMesh.box(): List<Float> {
        val seen = (0 until vertexCount).filter { colors[it] ushr 24 > 8 }
        return listOf(seen.minOf { xy[2 * it] }, seen.minOf { xy[2 * it + 1] }, seen.maxOf { xy[2 * it] }, seen.maxOf { xy[2 * it + 1] })
    }

    private fun check(name: String, mesh: TrailMesh, points: List<TrailPoint>) {
        assertEquals(name, 0, mesh.indexCount % 3)
        for (i in 0 until mesh.indexCount) assertTrue(name, mesh.indices[i] in 0 until mesh.vertexCount)
        for (i in 0 until mesh.vertexCount) {
            val x = mesh.xy[2 * i]
            val y = mesh.xy[2 * i + 1]
            assertTrue("$name: $x, $y", x.isFinite() && y.isFinite())
            assertTrue("$name strays to $x, $y", points.any { hypot(it.x - x, it.y - y) < 60 * unit })
        }
    }

    @Test fun everyStyleDrawsAllTheWayOut() {
        for (style in TrailStyle.entries) for (step in 0..20) {
            val fade = 1f - step / 20f
            val mesh = build(style, fade = fade, now = end + step * 11)
            check("$style at $fade", mesh, swipe)
            if (step < 10) assertTrue("$style is gone at $fade", mesh.indexCount > 0)
        }
        for (style in TrailStyle.entries) assertEquals("$style", 0, build(style, fade = 0f).indexCount)
    }

    @Test fun noTwoStylesLookAlikeAndEachLeavesInItsOwnWay() {
        val moving = TrailStyle.entries.map { build(it).look() }
        val leaving = TrailStyle.entries.map { build(it, fade = 0.6f).look() }
        assertEquals(18, moving.toSet().size)
        assertEquals(18, leaving.toSet().size)
        for (style in TrailStyle.entries) assertNotEquals("$style", moving[style.ordinal], leaving[style.ordinal])
    }

    @Test fun drawsSomethingSimpleBeforeThereIsALine() {
        for (style in TrailStyle.entries) {
            assertEquals(0, build(style, emptyList()).indexCount)
            val dot = build(style, swipe.take(1), now = 1_000)
            check("$style", dot, swipe)
            assertTrue("$style", dot.indexCount > 0)
            // Two points in one place are no line either.
            check("$style", build(style, listOf(swipe[0], swipe[0])), swipe)
        }
    }

    @Test fun aFingerAtRestStillShows() {
        for (style in TrailStyle.entries) {
            val mesh = build(style, now = end + 5_000)
            assertTrue("$style", mesh.indexCount > 0)
            val (left, _, right, _) = mesh.box()
            assertTrue("$style isn't under the finger", swipe.last().x in left - 1..right + 1)
            // Only the ribbon keeps the whole swipe. The others have caught up.
            assertEquals("$style", style == TrailStyle.RIBBON, right > swipe.last().x + 60 * unit)
        }
    }

    @Test fun aLongFastScribbleFits() {
        val scribble = List(700) { TrailPoint(540 + 500 * sin(it / 9f), 240 + 200 * cos(it / 7f), 1_000L + it * 8) }
        for (style in TrailStyle.entries) for (fade in listOf(1f, 0.5f)) {
            val mesh = build(style, scribble, fade, scribble.last().timeMs)
            check("$style", mesh, scribble)
            assertTrue("$style leaves no room: ${mesh.vertexCount}, ${mesh.indexCount}", mesh.hasRoom(500, 3_000))
        }
    }

    @Test fun oddInputIsHarmless() {
        val odd = listOf(
            swipe[0], TrailPoint(Float.NaN, 3f, 1_001), swipe[5], TrailPoint(300f, Float.POSITIVE_INFINITY, 1_045),
            swipe[9], swipe[2], swipe[9], TrailPoint(400f, 220f, 900),
        )
        for (style in TrailStyle.entries) {
            check("$style", build(style, odd, now = 0), swipe)
            check("$style", build(style, fade = Float.NaN), swipe)
        }
    }

    @Test fun whatIsDrawnLiesStillWhileTheFingerMovesOn() {
        val path = TrailPath()
        fun places(n: Int): Map<Float, Pair<Float, Float>> {
            path.follow(swipe.take(n), swipe[n - 1].timeMs, life = 200f, step = 8f, fast = 4_000f)
            // Not the last bit, which is still being drawn.
            return (0 until path.count).filter { path.far[it] % 8f == 0f && path.far[it] < path.head - 60 }.associate { path.far[it] to (path.x[it] to path.y[it]) }
        }
        val before = places(40)
        val after = places(45)
        val both = before.keys intersect after.keys
        assertTrue("${both.size}", both.size > 10)
        for (at in both) {
            assertEquals(before.getValue(at).first, after.getValue(at).first, 0.01f)
            assertEquals(before.getValue(at).second, after.getValue(at).second, 0.01f)
        }
        // And the tail has moved up.
        assertTrue(after.keys.min() > before.keys.min())
    }

    @Test fun thePathGoesThroughThePointsAndAgesTowardTheTail() {
        val path = TrailPath()
        path.follow(swipe, end, life = 300f, step = 8f, fast = 4_000f)
        assertEquals(swipe.last().x, path.x[path.count - 1], 0.01f)
        assertEquals(1f, path.youth[path.count - 1], 0f)
        assertEquals(0f, path.youth[0], 0.05f)
        for (i in 1 until path.count) {
            assertTrue(path.youth[i] >= path.youth[i - 1])
            assertTrue(path.far[i] > path.far[i - 1])
            assertEquals(1f, hypot(path.dx[i], path.dy[i]), 0.01f)
        }
        for (i in 0 until path.count) assertTrue(swipe.any { hypot(it.x - path.x[i], it.y - path.y[i]) < 16f })
    }

    @Test fun leavingIsMoreThanFading() {
        val still = build(TrailStyle.SPARK).box()
        val scattered = build(TrailStyle.SPARK, fade = 0.5f).box()
        assertTrue("sparks scatter", scattered[3] - scattered[1] > still[3] - still[1] + 10 * unit)
        assertTrue("dust falls", build(TrailStyle.CHALK, fade = 0.4f).box()[3] > build(TrailStyle.CHALK).box()[3] + 3 * unit)
        // Straight to the right, so the tail is on the left. It's drawn from there on, before any sparks.
        val line = swipe.take(30)
        fun tail(style: TrailStyle, fade: Float) = build(style, line, fade, line.last().timeMs).look().first { it.third ushr 24 > 8 }.first
        for (style in listOf(TrailStyle.RIBBON, TrailStyle.COMET, TrailStyle.LASER, TrailStyle.HAIRLINE)) {
            assertTrue("$style doesn't catch up", tail(style, 0.4f) > tail(style, 1f) + 40 * unit)
        }
        // Ink soaks in where it is.
        assertEquals(tail(TrailStyle.INK, 1f), tail(TrailStyle.INK, 0.6f), 12 * unit)
    }

    @Test fun neonDimsButNeverStrobes() {
        val levels = List(200) { flicker(it / 200f) }
        assertTrue(levels.all { it in 0f..1f })
        assertTrue("never dark before the end", levels.take(140).all { it > 0.2f })
        // No more than three flashes in a second is the rule for what is safe to look at.
        assertTrue(levels.zipWithNext().count { (a, b) -> b - a > 0.1f } <= 2)
    }

    @Test fun coloursAreSeenOnAnyKeysAndLeftAloneWhereTheyAre() {
        val pale = Color(0xFFF2D43A)
        for (ground in listOf(Color.Black, Color.White, pale, Color(0xFF332A40), Color(0xFF7A7A7A))) {
            for (color in listOf(neon.main, neon.second, neon.third, ground)) {
                assertTrue("$color on $ground", TrailInks.contrast(TrailInks.legible(color, ground), ground) >= 2.4f)
            }
        }
        assertEquals(neon.main, TrailInks.legible(neon.main, neon.ground))
        assertNotEquals(neon.second, TrailInks.legible(neon.second, pale))
    }

    @Test fun coloursRunFromOneToTheNextAndRound() {
        fun near(a: Int, b: Int) = (0..16 step 8).all { abs((a ushr it and 0xFF) - (b ushr it and 0xFF)) <= 12 }
        assertTrue(near(inks.main, inks.toSecond(0f)))
        assertTrue(near(inks.second, inks.toSecond(1f)))
        assertTrue(near(inks.third, inks.toThird(1f)))
        assertTrue(near(inks.around(0.25f), inks.around(3.25f)))
        assertFalse(near(inks.main, inks.second))
        // A colour of its own half way, not mud.
        val c = inks.toSecond(0.5f)
        val parts = listOf(c ushr 16 and 0xFF, c ushr 8 and 0xFF, c and 0xFF)
        assertTrue("$parts", parts.max() - parts.min() > 100)
        // New theme, new colours.
        val other = TrailInks().apply { use(neon); use(neon.copy(main = Color.Red)) }
        assertNotEquals(inks.main, other.main)
    }

    @Test fun chanceIsEvenAndAlwaysTheSame() {
        val all = List(2_000) { chance(it - 1_000, 3) }
        assertTrue(all.all { it in 0f..1f })
        assertEquals(0.5, all.average(), 0.03)
        assertEquals(all, List(2_000) { chance(it - 1_000, 3) })
        assertNotEquals(chance(7, 1), chance(7, 2))
    }
}
