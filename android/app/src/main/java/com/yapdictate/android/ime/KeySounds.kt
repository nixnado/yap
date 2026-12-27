package com.yapdictate.android.ime

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import android.os.SystemClock
import android.util.Log
import kotlinx.serialization.Serializable
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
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
import kotlin.random.Random

/** What the keys sound like. The same twelve packs, from the same formulas, as Yap on the Mac and iPhone. */
@Serializable
enum class KeySoundPack(val label: String, val feel: String) {
    CLASSIC("Classic", "A mechanical key switch"),
    SHUTTER("Shutter", "A film camera's shutter"),
    WALNUT("Walnut", "A fingertip on hardwood"),
    DETENT("Detent", "A steel ball dropping into a notch"),
    TRANSPORT("Transport", "The buttons of a tape machine"),
    FROST_TAP("Frost Tap", "A light tap on frosted glass"),
    FELT_HALO("Felt Halo", "A soft felt hammer"),
    CERAMIC("Ceramic", "A tap on glazed porcelain"),
    BRASS("Brass", "The tick of a brass clock"),
    RIBBON("Ribbon", "A warm synth chirp"),
    TYPEWRITER("Typewriter", "A crisp old typewriter"),
    MARIMBA("Marimba", "A rosewood marimba bar"),
}

/** The keys that sound different. A long key is lower than a short one, as on a real keyboard. */
enum class KeyZone(internal val gain: Double, internal val pitch: Double) {
    LETTER(1.0, 1.0),
    SPACE(1.1, 0.8),
    ENTER(1.05, 0.88),
    DELETE(0.9, 1.08),
    OTHER(0.8, 0.94),
}

/**
 * Plays the keys. They sound as the phone's own key clicks do: over whatever is playing, without
 * asking for audio focus, at the ringer's volume, and not at all with the ringer off.
 *
 * Everything but the asking happens on one thread of its own, so a key press never waits for audio.
 */
class KeySounds(context: Context) {
    private val app = context.applicationContext
    private val audio = app.getSystemService(AudioManager::class.java)
    private val player = HandlerThread("yap-key-sounds", Process.THREAD_PRIORITY_AUDIO).apply { start() }
    private val handler = Handler(player.looper)

    @Volatile private var pack: KeySoundPack? = null

    /** 0 to 1, on top of the phone's own volume. */
    @Volatile var volume = 0.6f
        set(value) { field = if (value.isFinite()) value.coerceIn(0f, 1f) else field }

    // These are only changed on the thread.
    @Volatile private var pool: SoundPool? = null
    private val sounds = IntArray(SOUNDS)
    private var lastTake = 0

    /** The pack to play from now on; null for silence. It's made in the background, letters first. */
    fun use(pack: KeySoundPack?) {
        if (pack == this.pack) return
        this.pack = pack
        handler.post {
            drop()
            if (pack == null) return@post
            val made = attempt {
                SoundPool.Builder().setMaxStreams(STREAMS).setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                ).build()
            } ?: return@post
            pool = made
            // Made on a thread that's in no hurry, so a key pressed meanwhile doesn't wait.
            thread(name = "yap-key-sounds-maker", priority = Thread.MIN_PRIORITY) {
                for (i in 0 until SOUNDS) {
                    val sound = wav(renderKey(pack, KeyZone.entries[i % ZONES], i / (2 * ZONES), release = i / ZONES % 2 == 1))
                    if (made !== pool || !handler.post { load(made, i, sound) }) break
                }
            }
        }
    }

    /** A finger landed. [pan] is where the key is, from -1 at the left to 1 at the right. */
    fun press(zone: KeyZone, pan: Float) = play(zone, pan, release = false)

    /** It lifted: the same key coming back up, much quieter. */
    fun release(zone: KeyZone, pan: Float) = play(zone, pan, release = true)

    fun close() {
        pack = null
        handler.post { drop() }
        player.quitSafely()
    }

    private fun load(pool: SoundPool, i: Int, sound: ByteArray) {
        if (pool !== this.pool) return
        attempt {
            val file = File.createTempFile("key", ".wav", app.cacheDir)
            // The pool keeps the file open for as long as it needs it, so nothing is left behind.
            try {
                file.writeBytes(sound)
                sounds[i] = pool.load(file.path, 1)
            } finally {
                file.delete()
            }
        }
    }

    private fun drop() {
        attempt { pool?.release() }
        pool = null
        sounds.fill(0)
    }

    private fun play(zone: KeyZone, pan: Float, release: Boolean) {
        val volume = volume
        if (pack == null || volume <= 0f) return
        val asked = SystemClock.uptimeMillis()
        handler.post {
            val pool = pool ?: return@post
            // A click that comes late is worse than none.
            if (SystemClock.uptimeMillis() - asked > LATE_MS) return@post
            attempt {
                if (audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return@attempt
                // Never the same press twice running, nor quite as loud.
                if (!release) lastTake = (lastTake + 1 + Random.nextInt(VARIATIONS - 1)) % VARIATIONS
                val loud = volume * (1f - 0.08f * Random.nextFloat())
                // Equal power, and never hard over: the other ear still hears the key.
                val angle = ((if (pan.isFinite()) pan.coerceIn(-1f, 1f) else 0f) * PAN_WIDTH + 1.0) * PI / 4
                val left = (loud * cos(angle) * sqrt(2.0)).toFloat().coerceAtMost(1f)
                val right = (loud * sin(angle) * sqrt(2.0)).toFloat().coerceAtMost(1f)
                fun start(take: Int): Boolean {
                    val sound = sounds[(take * 2 + if (release) 1 else 0) * ZONES + zone.ordinal]
                    // The pool answers 0 for one that isn't loaded yet.
                    return sound != 0 && pool.play(sound, left, right, 1, 0, 1f) != 0
                }
                if (!start(lastTake)) start(0)
            }
        }
    }

    /** Audio can fail in ways of its own (no output, no room for the file): then the keys are just silent. */
    private inline fun <T> attempt(block: () -> T): T? = try {
        block()
    } catch (e: Exception) {
        Log.w("YapKeySounds", "no key sound: ${e.message}")
        null
    }

    private companion object {
        const val STREAMS = 8
        const val LATE_MS = 120L
        const val PAN_WIDTH = 0.7
        val ZONES = KeyZone.entries.size
        val SOUNDS = ZONES * 2 * VARIATIONS
    }
}

// The sounds themselves: a port of SoundSynth in YapSoundPack.swift (the numbers are Raj's), with
// the zones and pitches of YapKeySwitchAudioEngine.swift. Nothing below touches Android.

internal const val KEY_SAMPLE_RATE = 48_000
internal const val VARIATIONS = 3
/** How far each variation is off the pack's own pitch. Few would call it another note. */
private val CENTS = doubleArrayOf(0.0, -28.0, 28.0)
private const val RELEASE_GAIN = 0.45

/** One stroke of a key, 48 kHz mono. The same arguments always give the same samples. */
internal fun renderKey(pack: KeySoundPack, zone: KeyZone, variation: Int, release: Boolean): ShortArray {
    val take = variation.mod(VARIATIONS)
    // Worked out at another rate and played at 48 kHz, a sound is that much higher and shorter,
    // as when a recording is played faster, but with nothing lost in resampling.
    val pitch = zone.pitch * 2.0.pow(CENTS[take] / 1200)
    val sound = keyStroke(pack, release, KEY_SAMPLE_RATE / pitch, take)
    soften(sound, zone.gain * if (release) RELEASE_GAIN else 1.0)
    // The scrape of a key can begin anywhere: a sixth of a millisecond from silence keeps it a key, not a pop.
    for (n in 0 until min(RAMP, sound.size)) sound[n] *= 0.5 - 0.5 * cos(PI * n / RAMP)
    return ShortArray(sound.size) { (sound[it] * Short.MAX_VALUE).roundToInt().toShort() }
}

private const val RAMP = 8

/** Gain, with the last of the way to full scale rounded off instead of clipped. */
private fun soften(sound: DoubleArray, gain: Double) {
    val knee = 0.84
    val span = 0.94 - knee
    for (n in sound.indices) {
        val v = sound[n] * gain
        val a = abs(v)
        sound[n] = if (a <= knee) v else (knee + span * tanh((a - knee) / span)).let { if (v < 0) -it else it }
    }
}

/** [take] 0 is the pack exactly; the others scrape a little differently. */
internal fun keyStroke(pack: KeySoundPack, release: Boolean, rate: Double, take: Int = 0): DoubleArray {
    fun machine(ms: Double, make: Machine.() -> DoubleArray) = Machine(ms, rate, take).make()
    fun struck(ms: Double, seed: Long, make: Struck.() -> DoubleArray) = Struck(ms, seed, rate, take).make()
    return when (pack) {
        KeySoundPack.CLASSIC -> if (!release) machine(58.0) {
            scrape(0.0, 0.72, decay = 0.85, centre = 3750.0, seed = 0xC1A50001)
            ring(0.0, 1.0, rise = 0.14, Mode(268.0, 0.88, 12.5, 0.22), Mode(560.0, 0.56, 8.5), Mode(1480.0, 0.42, 4.5), Mode(2580.0, 0.52, 3.4), Mode(4120.0, 0.24, 2.0))
            // The key bounces off the plate.
            scrape(5.5, 0.18, decay = 0.65, centre = 2600.0, seed = 0xC1A50002)
            ring(5.5, 0.28, rise = 0.18, Mode(340.0, 0.52, 7.5), Mode(1920.0, 0.36, 2.8))
            finish(peak = 0.82, drive = 1.75)
        } else machine(54.0) {
            scrape(0.0, 0.40, decay = 1.0, centre = 2350.0, seed = 0xC1A50003)
            ring(0.0, 1.0, rise = 0.26, Mode(208.0, 0.82, 12.0, 0.14), Mode(450.0, 0.54, 7.5), Mode(1180.0, 0.36, 4.2), Mode(1840.0, 0.30, 3.0))
            finish(peak = 0.58, drive = 1.45)
        }

        KeySoundPack.SHUTTER -> if (!release) struck(68.0, 0x534855540001) {
            strike(0.0, 1.0, attack = 0.12, Mode(3220.0, 0.44, 3.8), Mode(4860.0, 0.24, 2.4), Mode(1320.0, 0.42, 6.2), Mode(345.0, 0.82, 13.5))
            touch(0.0, 0.78, decay = 0.95, centre = 4350.0, sharpness = 0.75)
            // The clockwork whirrs while the shutter is open…
            touch(1.0, 0.16, decay = 4.6, centre = 5500.0, sharpness = 1.35)
            // …and the blades close.
            strike(12.5, 0.54, attack = 0.14, Mode(2620.0, 0.42, 3.0), Mode(960.0, 0.36, 5.5), Mode(280.0, 0.48, 9.5))
            touch(12.5, 0.54 * 0.64, decay = 1.0, centre = 3350.0, sharpness = 0.80)
            finish(level = 0.82, warmth = 2.0, trim = -1.2)
        } else struck(62.0, 0x534855540002) {
            strike(0.0, 1.0, attack = 0.28, Mode(1780.0, 0.28, 3.8), Mode(740.0, 0.48, 6.8), Mode(255.0, 0.64, 12.5))
            touch(0.0, 0.46, decay = 1.4, centre = 1850.0, sharpness = 0.72)
            strike(8.0, 0.28, attack = 0.20, Mode(1360.0, 0.42, 3.6))
            touch(8.0, 0.28 * 0.48, decay = 1.2, centre = 2450.0, sharpness = 0.90)
            finish(level = 0.58, warmth = 1.4, trim = -2.0)
        }

        KeySoundPack.WALNUT -> if (!release) struck(78.0, 0x57414C0001) {
            wood(523.25, bright = 1.05, table = 262.0, knock = 0.42, attack = 0.14)
            finish(level = 0.82, warmth = 1.85, trim = -2.2)
        } else struck(82.0, 0x57414C0002) {
            wood(392.0, bright = 0.62, table = 196.0, knock = 0.34, attack = 0.24)
            finish(level = 0.58, warmth = 1.35, trim = -2.1)
        }

        KeySoundPack.DETENT -> if (!release) machine(62.0) {
            scrape(0.0, 0.62, decay = 0.70, centre = 5350.0, seed = 0xD37E0001)
            ring(0.0, 1.0, rise = 0.11, Mode(285.0, 0.84, 13.5, 0.24), Mode(760.0, 0.44, 7.5), Mode(1860.0, 0.50, 4.2), Mode(3120.0, 0.44, 3.0), Mode(4900.0, 0.24, 1.8))
            scrape(6.5, 0.20, decay = 0.55, centre = 4350.0, seed = 0xD37E0002)
            ring(6.5, 0.34, rise = 0.14, Mode(760.0, 0.48, 6.2), Mode(2080.0, 0.50, 2.8), Mode(3360.0, 0.28, 1.7))
            finish(peak = 0.82, drive = 1.70, trim = -0.6)
        } else machine(56.0) {
            scrape(0.0, 0.32, decay = 0.85, centre = 3150.0, seed = 0xD37E0003)
            ring(0.0, 1.0, rise = 0.28, Mode(225.0, 0.84, 12.5, 0.18), Mode(610.0, 0.44, 6.8), Mode(1420.0, 0.44, 3.8), Mode(2340.0, 0.26, 2.4))
            finish(peak = 0.58, drive = 1.45, trim = 0.1)
        }

        KeySoundPack.TRANSPORT -> if (!release) machine(88.0) {
            scrape(0.0, 0.44, decay = 1.15, centre = 2450.0, seed = 0x7A9E0001)
            ring(0.0, 1.0, rise = 0.22, Mode(175.0, 0.94, 19.5, 0.65), Mode(350.0, 0.68, 12.5, 0.28), Mode(780.0, 0.54, 6.2), Mode(1560.0, 0.28, 3.0))
            // The rubber roller meets the tape.
            scrape(10.0, 0.18, decay = 2.4, centre = 1050.0, seed = 0x7A9E0002)
            ring(10.0, 0.34, rise = 0.75, Mode(260.0, 0.74, 12.5), Mode(540.0, 0.48, 6.5))
            finish(peak = 0.84, drive = 1.95, trim = -0.5)
        } else machine(80.0) {
            scrape(0.0, 0.26, decay = 1.5, centre = 1450.0, seed = 0x7A9E0003)
            ring(0.0, 1.0, rise = 0.42, Mode(145.0, 0.90, 17.5, 0.48), Mode(295.0, 0.64, 11.0, 0.20), Mode(640.0, 0.44, 5.4), Mode(1180.0, 0.18, 2.6))
            finish(peak = 0.62, drive = 1.65, trim = 0.2)
        }

        KeySoundPack.FROST_TAP -> if (!release) struck(72.0, 0xF2050001) {
            strike(0.0, 1.0, attack = 0.28, Mode(520.0, 0.32, 12.0), Mode(1760.0, 0.86, 16.0), Mode(2640.0, 0.44, 11.0, phase = 0.14), Mode(4280.0, 0.24, 7.0, phase = 0.28))
            touch(0.0, 0.52, decay = 1.0, centre = 4600.0, sharpness = 1.05)
            finish(level = 0.72, warmth = 1.35, trim = -4.3)
        } else struck(76.0, 0xF2050002) {
            strike(0.0, 1.0, attack = 0.45, Mode(440.0, 0.34, 14.0), Mode(1320.0, 0.86, 18.0, phase = 0.08), Mode(1980.0, 0.36, 12.0), Mode(3120.0, 0.16, 7.0))
            touch(0.0, 0.32, decay = 1.3, centre = 3500.0, sharpness = 1.0)
            finish(level = 0.52, warmth = 1.15, trim = -6.8)
        }

        KeySoundPack.FELT_HALO -> if (!release) struck(98.0, 0xFE170001) {
            strike(0.0, 1.0, attack = 0.75, Mode(392.0, 0.94, 34.0), Mode(784.0, 0.54, 24.0, phase = 0.08), Mode(1176.0, 0.26, 16.0), Mode(1568.0, 0.14, 9.0, phase = 0.20))
            touch(0.0, 0.24, decay = 2.2, centre = 1350.0, sharpness = 0.70)
            finish(level = 0.78, warmth = 1.65, trim = -5.5)
        } else struck(104.0, 0xFE170002) {
            strike(0.0, 1.0, attack = 1.05, Mode(293.66, 0.96, 39.0, phase = 0.06), Mode(587.33, 0.46, 27.0), Mode(881.0, 0.20, 18.0))
            touch(0.0, 0.16, decay = 2.8, centre = 1050.0, sharpness = 0.65)
            finish(level = 0.56, warmth = 1.40, trim = -4.7)
        }

        KeySoundPack.CERAMIC -> if (!release) struck(82.0, 0xCE2A0001) {
            strike(0.0, 1.0, attack = 0.12, Mode(465.0, 0.34, 12.0), Mode(1480.0, 0.92, 18.0), Mode(2710.0, 0.52, 12.0, phase = 0.24), Mode(4580.0, 0.26, 7.0, phase = 0.42))
            touch(0.0, 0.62, decay = 0.7, centre = 5100.0, sharpness = 1.15)
            finish(level = 0.76, warmth = 1.55, trim = -6.7)
        } else struck(78.0, 0xCE2A0002) {
            strike(0.0, 1.0, attack = 0.24, Mode(345.0, 0.42, 14.0), Mode(1120.0, 0.88, 19.0, phase = 0.12), Mode(2060.0, 0.40, 12.0), Mode(3420.0, 0.14, 6.0))
            touch(0.0, 0.36, decay = 1.0, centre = 3200.0, sharpness = 0.90)
            finish(level = 0.56, warmth = 1.30, trim = -6.9)
        }

        KeySoundPack.BRASS -> if (!release) machine(72.0) {
            scrape(0.0, 0.56, decay = 0.62, centre = 5800.0, seed = 0xB2A50001)
            ring(0.0, 1.0, rise = 0.10, Mode(410.0, 0.58, 13.0, 0.14), Mode(1620.0, 0.72, 14.0), Mode(3240.0, 0.44, 8.5), Mode(5180.0, 0.26, 4.5))
            scrape(8.0, 0.20, decay = 0.50, centre = 4900.0, seed = 0xB2A50002)
            ring(8.0, 0.34, rise = 0.12, Mode(1890.0, 0.48, 7.0), Mode(3780.0, 0.26, 3.8))
            finish(peak = 0.78, drive = 1.60, trim = -4.5)
        } else machine(68.0) {
            scrape(0.0, 0.30, decay = 0.85, centre = 3400.0, seed = 0xB2A50003)
            ring(0.0, 1.0, rise = 0.24, Mode(310.0, 0.66, 14.0, 0.12), Mode(1210.0, 0.68, 13.0), Mode(2380.0, 0.34, 7.5), Mode(3840.0, 0.16, 3.8))
            finish(peak = 0.56, drive = 1.40, trim = -4.2)
        }

        KeySoundPack.RIBBON -> if (!release) struck(86.0, 0) {
            chirp(from = 460.0, to = 659.25, glide = 11.0, decay = 26.0, attack = 1.1, bright = 1.0)
            finish(level = 0.76, warmth = 1.65, trim = -7.5)
        } else struck(84.0, 0) {
            chirp(from = 523.25, to = 392.0, glide = 14.0, decay = 28.0, attack = 1.4, bright = 0.68)
            finish(level = 0.56, warmth = 1.40, trim = -7.5)
        }

        KeySoundPack.TYPEWRITER -> if (!release) machine(76.0) {
            scrape(0.0, 0.74, decay = 0.95, centre = 3600.0, seed = 0x719E0001)
            ring(0.0, 1.0, rise = 0.11, Mode(295.0, 0.86, 11.5, 0.28), Mode(685.0, 0.58, 7.2), Mode(2840.0, 0.46, 4.0), Mode(4620.0, 0.28, 2.4))
            // The carriage moves on.
            scrape(14.0, 0.34, decay = 0.65, centre = 4850.0, seed = 0x719E0002)
            ring(14.0, 0.44, rise = 0.12, Mode(920.0, 0.46, 5.5), Mode(3380.0, 0.42, 3.0))
            finish(peak = 0.84, drive = 1.85)
        } else machine(64.0) {
            scrape(0.0, 0.36, decay = 1.25, centre = 1900.0, seed = 0x719E0003)
            ring(0.0, 1.0, rise = 0.30, Mode(215.0, 0.88, 13.0, 0.16), Mode(495.0, 0.50, 7.2), Mode(1450.0, 0.32, 3.8))
            finish(peak = 0.58, drive = 1.50, trim = 0.9)
        }

        KeySoundPack.MARIMBA -> if (!release) struck(96.0, 0xAA410001) {
            bar(349.23, bright = 1.0)
            finish(level = 0.80, warmth = 1.60, trim = -5.3)
        } else struck(98.0, 0xAA410002) {
            bar(261.63, bright = 0.72)
            finish(level = 0.58, warmth = 1.35, trim = -4.5)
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

/** Another take of the same noise, for the variations; 0 is the pack's own. */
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
        val w = 2 * PI * min(centre, rate * 0.45) / rate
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
    fun wood(note: Double, bright: Double, table: Double, knock: Double, attack: Double) {
        val size = sqrt(523.25 / note)
        fun part(hz: Double, gain: Double, decay: Double) = Mode(hz, gain, decay, phase = PI / 2 * (1 - hz / note))
        strike(
            0.0, 1.0, attack,
            part(note, 1.0, 19.5 * size), part(note * 2.756, 0.44 * bright, 6.2 * size), part(note * 5.404, 0.22 * bright, 2.8 * size),
            part(note * 8.933, 0.08 * bright, 1.4 * size), part(table, knock, 11.5),
        )
        touch(0.0, 0.48 * bright, decay = 0.85, centre = 2900 * bright, sharpness = 0.65)
    }

    /** A marimba's bar is cut so that its overtone is two clean octaves up. */
    fun bar(note: Double, bright: Double) {
        val size = sqrt(349.23 / note)
        strike(
            0.0, 1.0, attack = 0.55,
            Mode(note, 1.0, 32 * size), Mode(note * 2, 0.34 * bright, 20 * size, phase = 0.08),
            Mode(note * 4, 0.42 * bright, 11 * size, phase = 0.16), Mode(note * 9.2, 0.10 * bright, 4 * size),
        )
        touch(0.0, 0.28 * bright, decay = 1.6, centre = 1900.0, sharpness = 0.75)
    }

    /** A synth's note that slides to its pitch and closes, the bright part first. */
    fun chirp(from: Double, to: Double, glide: Double, decay: Double, attack: Double, bright: Double) {
        var phase = 0.0
        for (n in buffer.indices) {
            val t = n / rate * 1000
            val tail = exp(-t / decay)
            val gate = exp(-t / (decay * 0.52))
            phase += 2 * PI * (to + (from - to) * exp(-t / glide)) / rate
            buffer[n] += (1 - exp(-t / attack)) * tail *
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

/** 16-bit mono in the plainest file there is. */
internal fun wav(samples: ShortArray): ByteArray {
    val bytes = samples.size * 2
    val out = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
    out.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
    out.putShort(1).putShort(1).putInt(KEY_SAMPLE_RATE).putInt(KEY_SAMPLE_RATE * 2).putShort(2).putShort(16)
    out.put("data".toByteArray()).putInt(bytes)
    for (sample in samples) out.putShort(sample)
    return out.array()
}
