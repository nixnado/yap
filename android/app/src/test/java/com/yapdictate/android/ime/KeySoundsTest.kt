package com.yapdictate.android.ime

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

class KeySoundsTest {
    private fun each(check: (String, ShortArray) -> Unit) {
        for (pack in KeySoundPack.entries) for (zone in KeyZone.entries) for (release in listOf(false, true)) for (take in 0 until VARIATIONS) {
            check("$pack $zone $take ${if (release) "up" else "down"}", renderKey(pack, zone, take, release))
        }
    }

    private fun loudness(s: ShortArray) = sqrt(s.sumOf { it.toDouble() * it } / s.size)

    /** 0 for the same sound, about 1.4 for two that have nothing to do with each other, whatever their volume. */
    private fun apart(a: ShortArray, b: ShortArray): Double {
        val la = sqrt(a.sumOf { it.toDouble() * it })
        val lb = sqrt(b.sumOf { it.toDouble() * it })
        return sqrt((0 until max(a.size, b.size)).sumOf { i ->
            val d = (a.getOrNull(i) ?: 0) / la - (b.getOrNull(i) ?: 0) / lb
            d * d
        })
    }

    @Test fun everyKeyOfEveryPackSoundsAndNoneClips() = each { name, s ->
        val peak = s.maxOf { abs(it.toInt()) }
        assertTrue("$name is silent", peak > 1_500)
        assertTrue("$name clips at $peak", peak <= 0.945 * Short.MAX_VALUE)
    }

    @Test fun startsAndEndsInSilence() = each { name, s ->
        assertEquals(name, 0, s.first().toInt())
        assertTrue("$name jumps in", abs(s[1].toInt()) < 1_000)
        assertTrue("$name is cut off", s.takeLast(12).all { abs(it.toInt()) < 40 })
    }

    @Test fun isShortEnoughForFastTyping() = each { name, s ->
        val ms = s.size * 1000 / KEY_SAMPLE_RATE
        assertTrue("$name lasts $ms ms", ms in 40..140)
    }

    @Test fun isTheSameEveryTime() = each { name, s ->
        val (pack, zone, take, way) = name.split(" ")
        assertArrayEquals(name, s, renderKey(KeySoundPack.valueOf(pack), KeyZone.valueOf(zone), take.toInt(), way == "up"))
    }

    @Test fun noTwoPacksSoundAlike() {
        val letters = KeySoundPack.entries.map { it to renderKey(it, KeyZone.LETTER, 0, false) }
        for ((a, x) in letters) for ((b, y) in letters) if (a < b) assertTrue("$a and $b: ${apart(x, y)}", apart(x, y) > 0.5)
    }

    @Test fun noTwoPressesAreAlikeNorFarApart() {
        for (pack in KeySoundPack.entries) {
            val takes = List(VARIATIONS) { renderKey(pack, KeyZone.LETTER, it, false) }
            assertTrue("$pack", apart(takes[0], takes[1]) > 0.05 && apart(takes[1], takes[2]) > 0.05)
            assertTrue("$pack", takes.all { loudness(it) / loudness(takes[0]) in 0.8..1.25 })
        }
        assertArrayEquals(renderKey(KeySoundPack.BRASS, KeyZone.SPACE, 0, false), renderKey(KeySoundPack.BRASS, KeyZone.SPACE, VARIATIONS, false))
    }

    @Test fun longKeysAreLowerAndKeysComeUpQuieter() {
        for (pack in KeySoundPack.entries) {
            val letter = renderKey(pack, KeyZone.LETTER, 0, false)
            // Lower is slower, so longer too.
            assertTrue("$pack", renderKey(pack, KeyZone.SPACE, 0, false).size > letter.size)
            assertTrue("$pack", renderKey(pack, KeyZone.DELETE, 0, false).size < letter.size)
            for (zone in KeyZone.entries) assertTrue("$pack $zone", loudness(renderKey(pack, zone, 0, true)) < 0.6 * loudness(renderKey(pack, zone, 0, false)))
        }
    }

    /** Samples 60 and 600 of what Raj's Swift gives at its own 44.1 kHz, down and up, and how many there are. */
    private class Raj(val pack: KeySoundPack, val downs: Int, val down60: Double, val down600: Double, val ups: Int, val up60: Double, val up600: Double)

    @Test fun matchesTheSwiftItWasPortedFrom() {
        for (raj in listOf(
            Raj(KeySoundPack.CLASSIC, 2557, -0.33135, -0.26025, 2381, -0.00233, 0.03401),
            Raj(KeySoundPack.SHUTTER, 2999, -0.40295, -0.11764, 2734, 0.30887, 0.02522),
            Raj(KeySoundPack.WALNUT, 3440, -0.49526, 0.16106, 3616, -0.13164, 0.16426),
            Raj(KeySoundPack.DETENT, 2734, 0.1851, 0.32598, 2469, 0.15278, 0.28172),
            Raj(KeySoundPack.TRANSPORT, 3880, 0.38536, -0.20887, 3528, 0.37585, 0.4715),
            Raj(KeySoundPack.FROST_TAP, 3175, -0.12988, -0.03499, 3352, -0.23769, -0.02908),
            Raj(KeySoundPack.FELT_HALO, 4322, -0.06918, 0.14059, 4586, 0.0688, 0.04157),
            Raj(KeySoundPack.CERAMIC, 3616, -0.18527, 0.1494, 3440, -0.1707, 0.08524),
            Raj(KeySoundPack.BRASS, 3175, 0.24782, -0.05172, 2998, -0.03064, 0.10558),
            Raj(KeySoundPack.RIBBON, 3793, -0.17729, 0.1016, 3704, -0.17263, 0.00169),
            Raj(KeySoundPack.TYPEWRITER, 3351, -0.35876, 0.21782, 2822, 0.10961, 0.0868),
            Raj(KeySoundPack.MARIMBA, 4234, -0.0539, -0.33556, 4322, 0.26656, -0.0665),
        )) {
            val down = keyStroke(raj.pack, release = false, rate = 44_100.0)
            val up = keyStroke(raj.pack, release = true, rate = 44_100.0)
            assertEquals("${raj.pack}", raj.downs to raj.ups, down.size to up.size)
            assertArrayEquals("${raj.pack}", doubleArrayOf(raj.down60, raj.down600, raj.up60, raj.up600), doubleArrayOf(down[60], down[600], up[60], up[600]), 2e-5)
        }
    }

    @Test fun theFileIsPlainWav() {
        val file = ByteBuffer.wrap(wav(shortArrayOf(0, 1, -2))).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(50, file.capacity())
        assertEquals("RIFF", String(file.array(), 0, 4))
        assertEquals(42, file.getInt(4))
        assertEquals(KEY_SAMPLE_RATE, file.getInt(24))
        assertEquals(6, file.getInt(40))
        assertEquals(-2, file.getShort(48).toInt())
    }

    @Test fun everyPackHasWordsOfItsOwn() {
        assertEquals(12, KeySoundPack.entries.map { it.label }.toSet().size)
        assertEquals(12, KeySoundPack.entries.map { it.feel }.toSet().size)
        assertFalse(KeySoundPack.entries.any { it.feel.isBlank() })
    }
}
