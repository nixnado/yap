package com.yapdictate.android.service

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan
import kotlin.math.tanh
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** What Yap answers with as it starts and stops listening. */
enum class SoundCue(val title: String, val about: String) {
    /** Any start but a hands-free one: held, raised to the ear, from a tile or widget, or a meeting. */
    PRESS("Press", "Recording starts"),
    RELEASE("Release", "Recording ends"),
    /** The microphone was tapped in Yap or on its keyboard, and stays on until it's tapped again. */
    LATCH("Latch", "Hands-free is on"),
}

/**
 * The same twelve packs, under the same ids and from the same formulas, as Yap on the Mac and iPhone.
 * Nothing is a recording: each sound is worked out when it's asked for, and always comes out the
 * same. That takes a few milliseconds, so not on the main thread.
 *
 * [id] is what's saved, [character] a word for its badge, and [accent] its colour as 0xAARRGGBB.
 */
enum class SoundPack(val id: String, val title: String, val subtitle: String, val character: String, val accent: Long) {
    CLASSIC("classic", "Classic", "A mechanical key switch", "Tactile", 0xFFFF5A1F),
    SHUTTER("shutter", "Shutter", "A film camera's shutter", "Mechanical", 0xFFD97706),
    WALNUT("walnut", "Walnut", "A fingertip on hardwood", "Wood", 0xFFA16236),
    DETENT("detent", "Detent", "A steel ball dropping into a notch", "Precision", 0xFF64748B),
    TRANSPORT("transport", "Transport", "The buttons of a tape machine", "Studio", 0xFF4F46E5),
    FROST_TAP("frost-tap", "Frost Tap", "A light tap on frosted glass", "Glass", 0xFF0EA5E9),
    FELT_HALO("felt-halo", "Felt Halo", "A soft felt hammer", "Warm", 0xFFB45309),
    CERAMIC("ceramic", "Ceramic", "A tap on glazed porcelain", "Crisp", 0xFF0D9488),
    BRASS("brass", "Brass", "The tick of a brass clock", "Clockwork", 0xFFCA8A04),
    RIBBON("ribbon", "Ribbon", "A warm synth chirp", "Analog", 0xFFE11D48),
    TYPEWRITER("typewriter", "Typewriter", "A crisp old typewriter", "Vintage", 0xFF475569),
    MARIMBA("marimba", "Marimba", "A rosewood marimba bar", "Musical", 0xFF16A34A);

    /** 44.1 kHz mono, between -0.94 and 0.94. */
    fun samples(cue: SoundCue): FloatArray {
        val sound = stroke(this, cue)
        return FloatArray(sound.size) { soften(sound[it]).toFloat() }
    }

    fun duration(cue: SoundCue): Duration = (samples(cue).size / SAMPLE_RATE.toDouble()).seconds

    /** The shape of the sound as [count] bars, the tallest of them 1. */
    fun bars(cue: SoundCue, count: Int = 28): FloatArray {
        val samples = samples(cue)
        val bars = FloatArray(max(4, count))
        val step = max(1, samples.size / bars.size)
        for (i in bars.indices) {
            val from = min(samples.size - 1, i * step)
            val to = if (i == bars.lastIndex) samples.size else min(samples.size, from + step)
            var peak = 0f
            var energy = 0f
            for (n in from until to) {
                peak = max(peak, abs(samples[n]))
                energy += samples[n] * samples[n]
            }
            // The peak shows the click, the energy the tail.
            bars[i] = peak * 0.62f + sqrt(energy / (to - from)) * 0.38f
        }
        val tallest = max(bars.max(), 0.0001f)
        // Quiet tails are lifted a little, or they couldn't be seen.
        for (i in bars.indices) bars[i] = (bars[i] / tallest).pow(0.72f)
        return bars
    }

    companion object {
        const val SAMPLE_RATE = 44_100

        /** The pack saved as [id], or Classic for one this version doesn't have. */
        fun of(id: String?): SoundPack = entries.firstOrNull { it.id == id } ?: CLASSIC
    }
}

// The sounds themselves: a port of SoundSynth in YapSoundPack.swift. The numbers are Raj's.

/** The last of the way to full scale is rounded off instead of clipped. */
private fun soften(v: Double): Double {
    val knee = 0.84
    val span = 0.94 - knee
    val a = abs(v)
    if (a <= knee) return v
    val soft = knee + span * tanh((a - knee) / span)
    return if (v < 0) -soft else soft
}

/** A cue before it's softened. The keyboard's clicks need other rates, and other [take]s of the noise: 0 is the pack's own. */
internal fun stroke(pack: SoundPack, cue: SoundCue, rate: Double = SoundPack.SAMPLE_RATE.toDouble(), take: Int = 0): DoubleArray {
    fun machine(ms: Double, make: Machine.() -> DoubleArray) = Machine(ms, rate, take).make()
    fun struck(ms: Double, seed: Long, make: Struck.() -> DoubleArray) = Struck(ms, seed, rate, take).make()
    return when (pack) {
        SoundPack.CLASSIC -> when (cue) {
            SoundCue.PRESS -> machine(58.0) {
                scrape(0.0, 0.72, decay = 0.85, centre = 3750.0, seed = 0xC1A50001)
                ring(0.0, 1.0, rise = 0.14, Mode(268.0, 0.88, 12.5, 0.22), Mode(560.0, 0.56, 8.5), Mode(1480.0, 0.42, 4.5), Mode(2580.0, 0.52, 3.4), Mode(4120.0, 0.24, 2.0))
                // The key bounces off the plate.
                scrape(5.5, 0.18, decay = 0.65, centre = 2600.0, seed = 0xC1A50002)
                ring(5.5, 0.28, rise = 0.18, Mode(340.0, 0.52, 7.5), Mode(1920.0, 0.36, 2.8))
                finish(peak = 0.82, drive = 1.75)
            }
            SoundCue.RELEASE -> machine(54.0) {
                scrape(0.0, 0.40, decay = 1.0, centre = 2350.0, seed = 0xC1A50003)
                ring(0.0, 1.0, rise = 0.26, Mode(208.0, 0.82, 12.0, 0.14), Mode(450.0, 0.54, 7.5), Mode(1180.0, 0.36, 4.2), Mode(1840.0, 0.30, 3.0))
                finish(peak = 0.58, drive = 1.45)
            }
            SoundCue.LATCH -> machine(112.0) {
                scrape(0.0, 0.54, decay = 0.80, centre = 3650.0, seed = 0xC1A50004)
                ring(0.0, 0.84, rise = 0.14, Mode(276.0, 0.78, 10.0, 0.20), Mode(590.0, 0.48, 7.0), Mode(2560.0, 0.48, 3.2))
                // Then it catches, a little brighter. Every latch is two sounds.
                scrape(46.0, 0.70, decay = 0.75, centre = 5150.0, seed = 0xC1A50005)
                ring(46.0, 1.0, rise = 0.12, Mode(348.0, 0.72, 11.5, 0.18), Mode(780.0, 0.52, 7.8), Mode(3380.0, 0.54, 4.4), Mode(5080.0, 0.24, 2.4))
                finish(peak = 0.80, drive = 1.70)
            }
        }

        SoundPack.SHUTTER -> when (cue) {
            SoundCue.PRESS -> struck(68.0, 0x534855540001) {
                strike(0.0, 1.0, attack = 0.12, Mode(3220.0, 0.44, 3.8), Mode(4860.0, 0.24, 2.4), Mode(1320.0, 0.42, 6.2), Mode(345.0, 0.82, 13.5))
                touch(0.0, 0.78, decay = 0.95, centre = 4350.0, sharpness = 0.75)
                // The clockwork whirrs while the shutter is open…
                touch(1.0, 0.16, decay = 4.6, centre = 5500.0, sharpness = 1.35)
                // …and the blades close.
                strike(12.5, 0.54, attack = 0.14, Mode(2620.0, 0.42, 3.0), Mode(960.0, 0.36, 5.5), Mode(280.0, 0.48, 9.5))
                touch(12.5, 0.54 * 0.64, decay = 1.0, centre = 3350.0, sharpness = 0.80)
                finish(level = 0.82, warmth = 2.0, trim = -1.2)
            }
            SoundCue.RELEASE -> struck(62.0, 0x534855540002) {
                strike(0.0, 1.0, attack = 0.28, Mode(1780.0, 0.28, 3.8), Mode(740.0, 0.48, 6.8), Mode(255.0, 0.64, 12.5))
                touch(0.0, 0.46, decay = 1.4, centre = 1850.0, sharpness = 0.72)
                strike(8.0, 0.28, attack = 0.20, Mode(1360.0, 0.42, 3.6))
                touch(8.0, 0.28 * 0.48, decay = 1.2, centre = 2450.0, sharpness = 0.90)
                finish(level = 0.58, warmth = 1.4, trim = -2.0)
            }
            SoundCue.LATCH -> struck(122.0, 0x534855540003) {
                strike(0.0, 0.90, attack = 0.12, Mode(3550.0, 0.42, 3.4), Mode(5200.0, 0.22, 2.0), Mode(1420.0, 0.38, 5.2), Mode(380.0, 0.68, 11.5))
                touch(0.0, 0.90 * 0.72, decay = 0.9, centre = 4800.0, sharpness = 0.75)
                strike(48.0, 0.84, attack = 0.10, Mode(4720.0, 0.46, 3.6), Mode(6840.0, 0.20, 2.0), Mode(1960.0, 0.36, 4.8), Mode(520.0, 0.52, 10.0))
                touch(48.0, 0.84 * 0.72, decay = 0.8, centre = 6100.0, sharpness = 0.82)
                finish(level = 0.80, warmth = 1.9, trim = -1.3)
            }
        }

        SoundPack.WALNUT -> when (cue) {
            SoundCue.PRESS -> struck(78.0, 0x57414C0001) {
                wood(0.0, 523.25, 1.0, bright = 1.05, table = 262.0)
                finish(level = 0.82, warmth = 1.85, trim = -2.2)
            }
            SoundCue.RELEASE -> struck(82.0, 0x57414C0002) {
                wood(0.0, 392.0, 1.0, bright = 0.62, table = 196.0, knock = 0.34, attack = 0.24)
                finish(level = 0.58, warmth = 1.35, trim = -2.1)
            }
            SoundCue.LATCH -> struck(136.0, 0x57414C0003) {
                wood(0.0, 783.99, 0.92, bright = 1.15, table = 262.0)
                wood(50.0, 1174.66, 0.82, bright = 1.25, table = 330.0)
                finish(level = 0.78, warmth = 1.80, trim = -3.3)
            }
        }

        SoundPack.DETENT -> when (cue) {
            SoundCue.PRESS -> machine(62.0) {
                scrape(0.0, 0.62, decay = 0.70, centre = 5350.0, seed = 0xD37E0001)
                ring(0.0, 1.0, rise = 0.11, Mode(285.0, 0.84, 13.5, 0.24), Mode(760.0, 0.44, 7.5), Mode(1860.0, 0.50, 4.2), Mode(3120.0, 0.44, 3.0), Mode(4900.0, 0.24, 1.8))
                scrape(6.5, 0.20, decay = 0.55, centre = 4350.0, seed = 0xD37E0002)
                ring(6.5, 0.34, rise = 0.14, Mode(760.0, 0.48, 6.2), Mode(2080.0, 0.50, 2.8), Mode(3360.0, 0.28, 1.7))
                finish(peak = 0.82, drive = 1.70, trim = -0.6)
            }
            SoundCue.RELEASE -> machine(56.0) {
                scrape(0.0, 0.32, decay = 0.85, centre = 3150.0, seed = 0xD37E0003)
                ring(0.0, 1.0, rise = 0.28, Mode(225.0, 0.84, 12.5, 0.18), Mode(610.0, 0.44, 6.8), Mode(1420.0, 0.44, 3.8), Mode(2340.0, 0.26, 2.4))
                finish(peak = 0.58, drive = 1.45, trim = 0.1)
            }
            SoundCue.LATCH -> machine(112.0) {
                scrape(0.0, 0.40, decay = 0.65, centre = 5100.0, seed = 0xD37E0004)
                ring(0.0, 0.72, rise = 0.12, Mode(310.0, 0.64, 8.5, 0.24), Mode(840.0, 0.48, 5.2), Mode(2140.0, 0.44, 2.8), Mode(3520.0, 0.28, 1.8))
                scrape(44.0, 0.64, decay = 0.72, centre = 6350.0, seed = 0xD37E0005)
                ring(44.0, 1.0, rise = 0.10, Mode(355.0, 0.68, 11.5, 0.20), Mode(1040.0, 0.52, 7.5), Mode(2680.0, 0.50, 4.8), Mode(4350.0, 0.34, 3.2), Mode(6400.0, 0.18, 1.8))
                finish(peak = 0.80, drive = 1.65, trim = 0.4)
            }
        }

        SoundPack.TRANSPORT -> when (cue) {
            SoundCue.PRESS -> machine(88.0) {
                scrape(0.0, 0.44, decay = 1.15, centre = 2450.0, seed = 0x7A9E0001)
                ring(0.0, 1.0, rise = 0.22, Mode(175.0, 0.94, 19.5, 0.65), Mode(350.0, 0.68, 12.5, 0.28), Mode(780.0, 0.54, 6.2), Mode(1560.0, 0.28, 3.0))
                // The rubber roller meets the tape.
                scrape(10.0, 0.18, decay = 2.4, centre = 1050.0, seed = 0x7A9E0002)
                ring(10.0, 0.34, rise = 0.75, Mode(260.0, 0.74, 12.5), Mode(540.0, 0.48, 6.5))
                finish(peak = 0.84, drive = 1.95, trim = -0.5)
            }
            SoundCue.RELEASE -> machine(80.0) {
                scrape(0.0, 0.26, decay = 1.5, centre = 1450.0, seed = 0x7A9E0003)
                ring(0.0, 1.0, rise = 0.42, Mode(145.0, 0.90, 17.5, 0.48), Mode(295.0, 0.64, 11.0, 0.20), Mode(640.0, 0.44, 5.4), Mode(1180.0, 0.18, 2.6))
                finish(peak = 0.62, drive = 1.65, trim = 0.2)
            }
            SoundCue.LATCH -> machine(134.0) {
                scrape(0.0, 0.34, decay = 1.05, centre = 2400.0, seed = 0x7A9E0004)
                ring(0.0, 0.92, rise = 0.22, Mode(185.0, 0.92, 14.0, 0.58), Mode(380.0, 0.62, 9.0, 0.24), Mode(840.0, 0.42, 4.8))
                scrape(54.0, 0.52, decay = 0.80, centre = 4550.0, seed = 0x7A9E0005)
                ring(54.0, 0.92, rise = 0.12, Mode(320.0, 0.64, 12.5, 0.20), Mode(1180.0, 0.56, 7.8), Mode(2120.0, 0.48, 5.2), Mode(3600.0, 0.32, 3.0))
                finish(peak = 0.82, drive = 1.75, trim = -1.6)
            }
        }

        SoundPack.FROST_TAP -> when (cue) {
            SoundCue.PRESS -> struck(72.0, 0xF2050001) {
                strike(0.0, 1.0, attack = 0.28, Mode(520.0, 0.32, 12.0), Mode(1760.0, 0.86, 16.0), Mode(2640.0, 0.44, 11.0, phase = 0.14), Mode(4280.0, 0.24, 7.0, phase = 0.28))
                touch(0.0, 0.52, decay = 1.0, centre = 4600.0, sharpness = 1.05)
                finish(level = 0.72, warmth = 1.35, trim = -4.3)
            }
            SoundCue.RELEASE -> struck(76.0, 0xF2050002) {
                strike(0.0, 1.0, attack = 0.45, Mode(440.0, 0.34, 14.0), Mode(1320.0, 0.86, 18.0, phase = 0.08), Mode(1980.0, 0.36, 12.0), Mode(3120.0, 0.16, 7.0))
                touch(0.0, 0.32, decay = 1.3, centre = 3500.0, sharpness = 1.0)
                finish(level = 0.52, warmth = 1.15, trim = -6.8)
            }
            SoundCue.LATCH -> struck(122.0, 0xF2050003) {
                strike(0.0, 0.86, attack = 0.25, Mode(587.0, 0.26, 10.0), Mode(1975.5, 0.82, 15.0), Mode(2960.0, 0.36, 10.0, phase = 0.10))
                touch(0.0, 0.86 * 0.44, decay = 0.9, centre = 4800.0, sharpness = 1.1)
                strike(46.0, 0.96, attack = 0.22, Mode(740.0, 0.24, 11.0), Mode(2960.0, 0.82, 18.0), Mode(4440.0, 0.34, 12.0, phase = 0.16))
                touch(46.0, 0.96 * 0.48, decay = 0.85, centre = 5600.0, sharpness = 1.15)
                finish(level = 0.72, warmth = 1.35, trim = -5.8)
            }
        }

        SoundPack.FELT_HALO -> when (cue) {
            SoundCue.PRESS -> struck(98.0, 0xFE170001) {
                strike(0.0, 1.0, attack = 0.75, Mode(392.0, 0.94, 34.0), Mode(784.0, 0.54, 24.0, phase = 0.08), Mode(1176.0, 0.26, 16.0), Mode(1568.0, 0.14, 9.0, phase = 0.20))
                touch(0.0, 0.24, decay = 2.2, centre = 1350.0, sharpness = 0.70)
                finish(level = 0.78, warmth = 1.65, trim = -5.5)
            }
            SoundCue.RELEASE -> struck(104.0, 0xFE170002) {
                strike(0.0, 1.0, attack = 1.05, Mode(293.66, 0.96, 39.0, phase = 0.06), Mode(587.33, 0.46, 27.0), Mode(881.0, 0.20, 18.0))
                touch(0.0, 0.16, decay = 2.8, centre = 1050.0, sharpness = 0.65)
                finish(level = 0.56, warmth = 1.40, trim = -4.7)
            }
            SoundCue.LATCH -> struck(148.0, 0xFE170003) {
                strike(0.0, 0.88, attack = 0.65, Mode(440.0, 0.90, 32.0), Mode(880.0, 0.44, 22.0, phase = 0.06), Mode(1320.0, 0.18, 14.0))
                touch(0.0, 0.88 * 0.20, decay = 2.0, centre = 1450.0, sharpness = 0.72)
                strike(52.0, 0.96, attack = 0.60, Mode(659.25, 0.92, 38.0), Mode(1318.5, 0.46, 24.0, phase = 0.10), Mode(1977.75, 0.20, 15.0))
                touch(52.0, 0.96 * 0.22, decay = 1.8, centre = 1850.0, sharpness = 0.78)
                finish(level = 0.78, warmth = 1.65, trim = -8.0)
            }
        }

        SoundPack.CERAMIC -> when (cue) {
            SoundCue.PRESS -> struck(82.0, 0xCE2A0001) {
                strike(0.0, 1.0, attack = 0.12, Mode(465.0, 0.34, 12.0), Mode(1480.0, 0.92, 18.0), Mode(2710.0, 0.52, 12.0, phase = 0.24), Mode(4580.0, 0.26, 7.0, phase = 0.42))
                touch(0.0, 0.62, decay = 0.7, centre = 5100.0, sharpness = 1.15)
                finish(level = 0.76, warmth = 1.55, trim = -6.7)
            }
            SoundCue.RELEASE -> struck(78.0, 0xCE2A0002) {
                strike(0.0, 1.0, attack = 0.24, Mode(345.0, 0.42, 14.0), Mode(1120.0, 0.88, 19.0, phase = 0.12), Mode(2060.0, 0.40, 12.0), Mode(3420.0, 0.14, 6.0))
                touch(0.0, 0.36, decay = 1.0, centre = 3200.0, sharpness = 0.90)
                finish(level = 0.56, warmth = 1.30, trim = -6.9)
            }
            SoundCue.LATCH -> struck(132.0, 0xCE2A0003) {
                strike(0.0, 0.88, attack = 0.12, Mode(510.0, 0.30, 11.0), Mode(1660.0, 0.88, 16.0), Mode(3040.0, 0.44, 10.0))
                touch(0.0, 0.88 * 0.54, decay = 0.7, centre = 5100.0, sharpness = 1.15)
                strike(46.0, 0.96, attack = 0.10, Mode(640.0, 0.28, 12.0), Mode(2490.0, 0.90, 22.0), Mode(4480.0, 0.44, 13.0, phase = 0.20), Mode(6720.0, 0.18, 7.0))
                touch(46.0, 0.96 * 0.58, decay = 0.65, centre = 6200.0, sharpness = 1.25)
                finish(level = 0.76, warmth = 1.50, trim = -5.5)
            }
        }

        SoundPack.BRASS -> when (cue) {
            SoundCue.PRESS -> machine(72.0) {
                scrape(0.0, 0.56, decay = 0.62, centre = 5800.0, seed = 0xB2A50001)
                ring(0.0, 1.0, rise = 0.10, Mode(410.0, 0.58, 13.0, 0.14), Mode(1620.0, 0.72, 14.0), Mode(3240.0, 0.44, 8.5), Mode(5180.0, 0.26, 4.5))
                scrape(8.0, 0.20, decay = 0.50, centre = 4900.0, seed = 0xB2A50002)
                ring(8.0, 0.34, rise = 0.12, Mode(1890.0, 0.48, 7.0), Mode(3780.0, 0.26, 3.8))
                finish(peak = 0.78, drive = 1.60, trim = -4.5)
            }
            SoundCue.RELEASE -> machine(68.0) {
                scrape(0.0, 0.30, decay = 0.85, centre = 3400.0, seed = 0xB2A50003)
                ring(0.0, 1.0, rise = 0.24, Mode(310.0, 0.66, 14.0, 0.12), Mode(1210.0, 0.68, 13.0), Mode(2380.0, 0.34, 7.5), Mode(3840.0, 0.16, 3.8))
                finish(peak = 0.56, drive = 1.40, trim = -4.2)
            }
            SoundCue.LATCH -> machine(128.0) {
                scrape(0.0, 0.48, decay = 0.60, centre = 5600.0, seed = 0xB2A50004)
                ring(0.0, 0.80, rise = 0.10, Mode(420.0, 0.52, 10.5, 0.12), Mode(1620.0, 0.66, 11.0), Mode(3240.0, 0.36, 6.5))
                scrape(48.0, 0.56, decay = 0.65, centre = 6500.0, seed = 0xB2A50005)
                ring(48.0, 1.0, rise = 0.10, Mode(510.0, 0.56, 15.0, 0.10), Mode(2040.0, 0.76, 18.0), Mode(4080.0, 0.46, 11.0), Mode(6120.0, 0.24, 5.5))
                finish(peak = 0.78, drive = 1.55, trim = -4.0)
            }
        }

        SoundPack.RIBBON -> when (cue) {
            SoundCue.PRESS -> struck(86.0, 0) {
                chirp(0.0, 1.0, from = 460.0, to = 659.25, glide = 11.0, decay = 26.0, attack = 1.1, bright = 1.0)
                finish(level = 0.76, warmth = 1.65, trim = -7.5)
            }
            SoundCue.RELEASE -> struck(84.0, 0) {
                chirp(0.0, 1.0, from = 523.25, to = 392.0, glide = 14.0, decay = 28.0, attack = 1.4, bright = 0.68)
                finish(level = 0.56, warmth = 1.40, trim = -7.5)
            }
            SoundCue.LATCH -> struck(142.0, 0) {
                chirp(0.0, 0.88, from = 523.25, to = 659.25, glide = 9.0, decay = 24.0, attack = 1.0, bright = 0.95)
                chirp(50.0, 1.0, from = 783.99, to = 987.77, glide = 10.0, decay = 32.0, attack = 0.9, bright = 1.15)
                finish(level = 0.76, warmth = 1.65, trim = -8.9)
            }
        }

        SoundPack.TYPEWRITER -> when (cue) {
            SoundCue.PRESS -> machine(76.0) {
                scrape(0.0, 0.74, decay = 0.95, centre = 3600.0, seed = 0x719E0001)
                ring(0.0, 1.0, rise = 0.11, Mode(295.0, 0.86, 11.5, 0.28), Mode(685.0, 0.58, 7.2), Mode(2840.0, 0.46, 4.0), Mode(4620.0, 0.28, 2.4))
                // The carriage moves on.
                scrape(14.0, 0.34, decay = 0.65, centre = 4850.0, seed = 0x719E0002)
                ring(14.0, 0.44, rise = 0.12, Mode(920.0, 0.46, 5.5), Mode(3380.0, 0.42, 3.0))
                finish(peak = 0.84, drive = 1.85)
            }
            SoundCue.RELEASE -> machine(64.0) {
                scrape(0.0, 0.36, decay = 1.25, centre = 1900.0, seed = 0x719E0003)
                ring(0.0, 1.0, rise = 0.30, Mode(215.0, 0.88, 13.0, 0.16), Mode(495.0, 0.50, 7.2), Mode(1450.0, 0.32, 3.8))
                finish(peak = 0.58, drive = 1.50, trim = 0.9)
            }
            SoundCue.LATCH -> struck(146.0, 0x719E0004) {
                strike(0.0, 0.88, attack = 0.12, Mode(300.0, 0.78, 11.0), Mode(710.0, 0.50, 7.0), Mode(2880.0, 0.40, 4.0))
                touch(0.0, 0.88 * 0.72, decay = 0.9, centre = 3700.0, sharpness = 0.80)
                // The bell at the end of the line.
                strike(52.0, 0.72, attack = 0.15, Mode(2637.0, 0.74, 19.0), Mode(5274.0, 0.30, 11.0, phase = 0.18), Mode(7280.0, 0.14, 6.0), Mode(660.0, 0.28, 10.0))
                touch(52.0, 0.72 * 0.46, decay = 0.7, centre = 5900.0, sharpness = 1.2)
                finish(level = 0.80, warmth = 1.70, trim = -3.4)
            }
        }

        SoundPack.MARIMBA -> when (cue) {
            SoundCue.PRESS -> struck(96.0, 0xAA410001) {
                bar(0.0, 349.23, 1.0, bright = 1.0)
                finish(level = 0.80, warmth = 1.60, trim = -5.3)
            }
            SoundCue.RELEASE -> struck(98.0, 0xAA410002) {
                bar(0.0, 261.63, 1.0, bright = 0.72)
                finish(level = 0.58, warmth = 1.35, trim = -4.5)
            }
            SoundCue.LATCH -> struck(150.0, 0xAA410003) {
                bar(0.0, 523.25, 0.88, bright = 1.05)
                bar(52.0, 783.99, 0.96, bright = 1.15)
                finish(level = 0.78, warmth = 1.60, trim = -7.7)
            }
        }
    }
}

/**
 * One resonance: its pitch in Hz, how loud, and the ms it takes to fall to 1/e. [glide] starts it
 * that fraction too high, as a heavy part does; [phase] is where in its wave it starts.
 */
private class Mode(val hz: Double, val gain: Double, val decay: Double, val glide: Double = 0.0, val phase: Double = 0.0)

/** SplitMix64: the same seed is the same noise on every phone. */
private class Noise(private var state: Long) {
    /** -1 to 1. */
    fun next(): Double {
        state += -0x61C8864680B583EBL
        var z = state
        z = (z xor (z ushr 30)) * -0x40A7B892E31B1A47L
        z = (z xor (z ushr 27)) * -0x6B2FB644ECCEEE15L
        z = z xor (z ushr 31)
        return (z ushr 11).toDouble() / (1L shl 53) * 2 - 1
    }
}

private fun retake(seed: Long, take: Int) = seed + take * 0x10_0000_0000L

/** Metal and springs: pitches that settle as they ring, and a filtered scrape where parts meet. Times in ms. */
private class Machine(ms: Double, private val rate: Double, private val take: Int) {
    private val buffer = DoubleArray((rate * ms / 1000).toInt())

    fun ring(at: Double, gain: Double, rise: Double, vararg modes: Mode) {
        val first = (rate * at / 1000).toInt()
        for (mode in modes) {
            var phase = 0.0
            for (n in first until buffer.size) {
                val t = (n - first) / rate * 1000
                val tail = exp(-t / mode.decay)
                if (tail < 1e-5) break
                buffer[n] += gain * mode.gain * (1 - exp(-t / rise)) * tail * sin(phase)
                phase += 2 * PI * mode.hz * (1 + mode.glide * exp(-t / GLIDE_MS)) / rate
            }
        }
    }

    fun scrape(at: Double, gain: Double, decay: Double, centre: Double, seed: Long) {
        val first = (rate * at / 1000).toInt()
        val noise = Noise(retake(seed, take))
        val g = tan(PI * centre / rate)
        val k = 1.25
        val a = 1 / (1 + g * (g + k))
        var low = 0.0
        var band = 0.0
        for (n in first until buffer.size) {
            val v3 = noise.next() - low
            val v1 = a * band + a * g * v3
            val v2 = low + g * v1
            band = 2 * v1 - band
            low = 2 * v2 - low
            buffer[n] += gain * k * v1 * exp(-(n - first) / rate * 1000 / decay)
        }
    }

    fun finish(peak: Double, drive: Double, trim: Double = 0.0) = master(buffer, rate, fadeMs = 9.0, drive, peak, trim)

    private companion object { const val GLIDE_MS = 4.5 }
}

/** Something struck: tuned parts ringing, and the burst of noise of the touch itself. Times in ms. */
private class Struck(ms: Double, seed: Long, private val rate: Double, take: Int) {
    private val buffer = DoubleArray((rate * ms / 1000).roundToInt())
    private val noise = Noise(retake(seed, take))

    fun strike(at: Double, gain: Double, attack: Double, vararg modes: Mode) {
        val first = (rate * at / 1000).roundToInt()
        for (mode in modes) {
            val step = 2 * PI * mode.hz / rate
            for (n in first until buffer.size) {
                val t = (n - first) / rate * 1000
                val tail = exp(-t / mode.decay)
                if (tail < 1e-5) break
                buffer[n] += gain * mode.gain * sin(step * (n - first) + mode.phase) * tail * (1 - exp(-t / attack))
            }
        }
    }

    fun touch(at: Double, gain: Double, decay: Double, centre: Double, sharpness: Double) {
        val first = (rate * at / 1000).roundToInt()
        val burst = DoubleArray(min(buffer.size - first, (decay * 12 * rate / 1000).toInt()))
        val w = 2 * PI * centre / rate
        val alpha = sin(w) / (2 * sharpness)
        val b0 = alpha / (1 + alpha)
        val a1 = -2 * cos(w) / (1 + alpha)
        val a2 = (1 - alpha) / (1 + alpha)
        var x1 = 0.0; var x2 = 0.0; var y1 = 0.0; var y2 = 0.0
        var loudest = 0.0
        for (n in burst.indices) {
            val x = noise.next()
            val y = b0 * (x - x2) - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            burst[n] = y * exp(-n / rate * 1000 / decay)
            loudest = max(loudest, abs(burst[n]))
        }
        if (loudest > 0) for (n in burst.indices) buffer[first + n] += burst[n] * gain / loudest
    }

    /** A small block of walnut, tapped: the overtones of a free bar, and the table under it. */
    fun wood(at: Double, note: Double, gain: Double, bright: Double, table: Double, knock: Double = 0.42, attack: Double = 0.14) {
        val size = sqrt(523.25 / note)
        fun part(hz: Double, gain: Double, decay: Double) = Mode(hz, gain, decay, phase = PI / 2 * (1 - hz / note))
        strike(
            at, gain, attack,
            part(note, 1.0, 19.5 * size), part(note * 2.756, 0.44 * bright, 6.2 * size), part(note * 5.404, 0.22 * bright, 2.8 * size),
            part(note * 8.933, 0.08 * bright, 1.4 * size), part(table, knock, 11.5),
        )
        touch(at, gain * 0.48 * bright, decay = 0.85, centre = 2900 * bright, sharpness = 0.65)
    }

    /** A marimba's bar is cut so that its overtone is two clean octaves up. */
    fun bar(at: Double, note: Double, gain: Double, bright: Double) {
        val size = sqrt(349.23 / note)
        strike(
            at, gain, attack = 0.55,
            Mode(note, 1.0, 32 * size), Mode(note * 2, 0.34 * bright, 20 * size, phase = 0.08),
            Mode(note * 4, 0.42 * bright, 11 * size, phase = 0.16), Mode(note * 9.2, 0.10 * bright, 4 * size),
        )
        touch(at, gain * 0.28 * bright, decay = 1.6, centre = 1900.0, sharpness = 0.75)
    }

    /** A synth's note that slides to its pitch and closes, the bright part first. */
    fun chirp(at: Double, gain: Double, from: Double, to: Double, glide: Double, decay: Double, attack: Double, bright: Double) {
        val first = (rate * at / 1000).roundToInt()
        var phase = 0.0
        for (n in first until buffer.size) {
            val t = (n - first) / rate * 1000
            val tail = exp(-t / decay)
            val gate = exp(-t / (decay * 0.52))
            phase += 2 * PI * (to + (from - to) * exp(-t / glide)) / rate
            buffer[n] += gain * (1 - exp(-t / attack)) * tail *
                (sin(phase) + 0.44 * bright * gate * sin(2 * phase + 0.15) + 0.18 * bright * gate * gate * sin(3 * phase + 0.30))
        }
    }

    fun finish(level: Double, warmth: Double, trim: Double) = master(buffer, rate, fadeMs = 8.0, warmth, level, trim)
}

/**
 * Takes the rumble out, warms it, and brings it to its level, ending in true silence. [trim] is in
 * decibels, and what makes the packs as loud as each other to the ear.
 */
private fun master(sound: DoubleArray, rate: Double, fadeMs: Double, warmth: Double, peak: Double, trim: Double): DoubleArray {
    val last = sound.size - 1
    val pole = 1 - 2 * PI * 35 / rate
    var before = 0.0
    var out = 0.0
    var loudest = 1e-9
    for (n in sound.indices) {
        out = sound[n] - before + pole * out
        before = sound[n]
        sound[n] = out
        loudest = max(loudest, abs(out))
    }
    val fade = (rate * fadeMs / 1000).toInt()
    var sum = 0.0
    for (n in sound.indices) {
        val left = (last - n).toDouble() / fade
        sound[n] = tanh(warmth * sound[n] / loudest) * if (left < 1) 0.5 - 0.5 * cos(PI * left) else 1.0
        sum += sound[n]
    }
    // What is left of an offset goes under a window that is nothing at both ends, or it would click.
    val offset = sum / (last / 2.0)
    loudest = 1e-9
    for (n in sound.indices) {
        sound[n] -= offset * (0.5 - 0.5 * cos(2 * PI * n / last))
        loudest = max(loudest, abs(sound[n]))
    }
    val gain = peak / loudest * 10.0.pow(trim / 20)
    for (n in sound.indices) sound[n] *= gain
    return sound
}

// What the phone is given to play.

/** Silence before every cue: a speaker that was off takes a moment to wake, and would swallow the click. */
internal const val LEAD_IN_MS = 30
/** Phones play this rate with the least delay. */
internal const val PLAY_RATE = 48_000

internal fun cueFile(pack: SoundPack, cue: SoundCue): ByteArray {
    val sound = resample(pack.samples(cue), SoundPack.SAMPLE_RATE, PLAY_RATE)
    return wav(FloatArray(PLAY_RATE * LEAD_IN_MS / 1000) + sound, PLAY_RATE)
}

/** The same sound at a higher rate. Working it out again at that rate would draw other noise, and be up to 1 dB off. */
internal fun resample(sound: FloatArray, from: Int, to: Int): FloatArray {
    val reach = 16
    return FloatArray((sound.size.toLong() * to / from).toInt()) { n ->
        val at = n.toDouble() * from / to
        var sum = 0.0
        for (k in max(0, at.toInt() - reach + 1)..min(sound.lastIndex, at.toInt() + reach)) {
            val d = PI * (at - k)
            sum += sound[k] * if (d == 0.0) 1.0 else sin(d) / d * (0.5 + 0.5 * cos(d / reach))
        }
        sum.toFloat()
    }
}

/** 16-bit mono in the plainest file there is. */
internal fun wav(samples: FloatArray, rate: Int): ByteArray {
    val bytes = samples.size * 2
    val out = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
    out.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
    out.putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
    out.put("data".toByteArray()).putInt(bytes)
    for (sample in samples) out.putShort((sample.coerceIn(-1f, 1f) * Short.MAX_VALUE).toInt().toShort())
    return out.array()
}
