package com.yapdictate.android.service

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.DataInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.time.DurationUnit

class SoundPacksTest {
    private fun each(check: (String, SoundPack, SoundCue) -> Unit) {
        for (pack in SoundPack.entries) for (cue in SoundCue.entries) check("$pack $cue", pack, cue)
    }

    /** `fixture/main.swift` wrote the file with Raj's own synth. */
    @Test fun matchesTheIPhoneSampleForSample() {
        DataInputStream(javaClass.getResourceAsStream("/sound-packs.bin")!!.buffered()).use { swift ->
            fun next() = swift.readShort() / 32_767f
            each { name, pack, cue ->
                val samples = pack.samples(cue)
                assertEquals(name, swift.readInt(), samples.size)
                for (i in samples.indices step 5) assertEquals("$name at $i", next(), samples[i], 1e-4f)
                for (bar in pack.bars(cue)) assertEquals("$name bars", next(), bar, 1e-4f)
            }
            assertEquals(-1, swift.read())
        }
    }

    /** The other platforms' tests expect the same. */
    @Test fun everyCueHasTheLengthAndPeakItHasOnTheOtherPlatforms() {
        val expected = mapOf(
            SoundPack.CLASSIC to (listOf(2557, 2381, 4939) to listOf(0.8200f, 0.5800f, 0.8000f)),
            SoundPack.SHUTTER to (listOf(2999, 2734, 5380) to listOf(0.7142f, 0.4607f, 0.6888f)),
            SoundPack.WALNUT to (listOf(3440, 3616, 5998) to listOf(0.6365f, 0.4554f, 0.5335f)),
            SoundPack.DETENT to (listOf(2734, 2469, 4939) to listOf(0.7653f, 0.5867f, 0.8377f)),
            SoundPack.TRANSPORT to (listOf(3880, 3528, 5909) to listOf(0.7930f, 0.6344f, 0.6820f)),
            SoundPack.FROST_TAP to (listOf(3175, 3352, 5380) to listOf(0.4389f, 0.2377f, 0.3693f)),
            SoundPack.FELT_HALO to (listOf(4322, 4586, 6527) to listOf(0.4141f, 0.3260f, 0.3105f)),
            SoundPack.CERAMIC to (listOf(3616, 3440, 5821) to listOf(0.3514f, 0.2530f, 0.4035f)),
            SoundPack.BRASS to (listOf(3175, 2998, 5644) to listOf(0.4646f, 0.3453f, 0.4921f)),
            SoundPack.RIBBON to (listOf(3793, 3704, 6262) to listOf(0.3205f, 0.2362f, 0.2728f)),
            SoundPack.TYPEWRITER to (listOf(3351, 2822, 6439) to listOf(0.8400f, 0.6433f, 0.5409f)),
            SoundPack.MARIMBA to (listOf(4234, 4322, 6615) to listOf(0.4346f, 0.3455f, 0.3214f)),
        )
        each { name, pack, cue ->
            val (counts, peaks) = expected.getValue(pack)
            val samples = pack.samples(cue)
            assertEquals(name, counts[cue.ordinal], samples.size)
            assertEquals(name, peaks[cue.ordinal], samples.maxOf { abs(it) }, 0.0005f)
            assertEquals(name, samples.size / 44.1, pack.duration(cue).toDouble(DurationUnit.MILLISECONDS), 0.001)
        }
    }

    @Test fun everyCueIsCleanAndTheSameEveryTime() = each { name, pack, cue ->
        val samples = pack.samples(cue)
        assertTrue(name, samples.all { it.isFinite() })
        assertTrue(name, samples.maxOf { abs(it) } in 0.2f..0.95f)
        assertEquals("$name offset", 0.0, samples.average(), 0.0001)
        assertEquals("$name ends in silence", 0f, samples.last(), 0.00001f)
        assertTrue("$name ends in a pop", samples.takeLast(20).all { abs(it) < 0.002f })
        assertArrayEquals(name, samples, pack.samples(cue), 0f)
    }

    /** Changing packs never changes how loud Yap is. */
    @Test fun everyCueIsAsLoudAsItIsInClassic() {
        for (cue in SoundCue.entries) {
            val classic = loudness(SoundPack.CLASSIC.samples(cue), SoundPack.SAMPLE_RATE)
            for (pack in SoundPack.entries) assertEquals("$pack $cue", classic, loudness(pack.samples(cue), SoundPack.SAMPLE_RATE), 0.25)
        }
    }

    @Test fun startStopAndHandsFreeSoundDifferent() {
        for (pack in SoundPack.entries) {
            val (press, release, latch) = SoundCue.entries.map { pack.samples(it) }
            assertFalse("$pack", press.contentEquals(release))
            assertTrue("$pack: hands-free is two sounds", latch.size > press.size + 1_200)
        }
    }

    @Test fun barsFillTheirHeight() = each { name, pack, cue ->
        for (count in listOf(4, 28, 36)) {
            val bars = pack.bars(cue, count)
            assertEquals(name, count, bars.size)
            assertTrue(name, bars.all { it in 0f..1f })
            assertEquals(name, 1f, bars.max(), 0.001f)
        }
        assertEquals("never fewer than 4", 4, pack.bars(cue, 0).size)
        assertTrue("more bars than samples", pack.bars(cue, 10_000).all { it in 0f..1f })
    }

    @Test fun savedPacksAreFoundAgainAndUnknownOnesAreClassic() {
        assertEquals(
            listOf("classic", "shutter", "walnut", "detent", "transport", "frost-tap", "felt-halo", "ceramic", "brass", "ribbon", "typewriter", "marimba"),
            SoundPack.entries.map { it.id },
        )
        for (pack in SoundPack.entries) assertEquals(pack, SoundPack.of(pack.id))
        for (other in listOf("obsidian-future-pack", "", "CLASSIC", null)) assertEquals(SoundPack.CLASSIC, SoundPack.of(other))
    }

    @Test fun everyPackHasWordsAndAColourOfItsOwn() {
        for (own in listOf<(SoundPack) -> Any>({ it.title }, { it.subtitle }, { it.character }, { it.accent })) {
            assertEquals(12, SoundPack.entries.map(own).toSet().size)
        }
        assertTrue(SoundPack.entries.all { it.title.isNotBlank() && it.subtitle.isNotBlank() && it.accent ushr 24 == 0xFFL })
    }

    @Test fun anotherTakeOfTheNoiseIsAnotherSound() {
        val own = stroke(SoundPack.WALNUT, SoundCue.PRESS)
        assertFalse(own.contentEquals(stroke(SoundPack.WALNUT, SoundCue.PRESS, take = 1)))
    }

    @Test fun whatThePhonePlaysIsSilenceAndThenTheSameSound() = each { name, pack, cue ->
        val file = ByteBuffer.wrap(cueFile(pack, cue)).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(name, PLAY_RATE, file.getInt(24))
        val played = FloatArray((file.capacity() - 44) / 2) { file.getShort(44 + it * 2) / 32_767f }
        val quiet = PLAY_RATE * LEAD_IN_MS / 1000
        assertTrue(name, played.take(quiet).all { it == 0f })
        val sound = played.drop(quiet).toFloatArray()
        val samples = pack.samples(cue)
        assertEquals("$name lasts as long", samples.size / 44.1, sound.size / 48.0, 0.05)
        assertTrue("$name clips", sound.all { abs(it) < 0.99f })
        assertEquals("$name is as loud", loudness(samples, SoundPack.SAMPLE_RATE), loudness(sound, PLAY_RATE), 0.1)
    }

    @Test fun anotherRateIsTheSameWave() {
        for (hz in listOf(200, 3_000, 12_000)) {
            fun tone(rate: Int) = FloatArray(rate / 20) { sin(2 * PI * hz * it / rate).toFloat() }
            val made = resample(tone(44_100), 44_100, 48_000)
            val real = tone(48_000)
            assertEquals(real.size, made.size)
            for (n in 40 until real.size - 40) assertEquals("$hz Hz at $n", real[n], made[n], 0.003f)
        }
    }

    @Test fun theFileIsPlainWav() {
        val file = ByteBuffer.wrap(wav(floatArrayOf(0f, 1f, -0.5f), 48_000)).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(50, file.capacity())
        assertEquals("RIFF", String(file.array(), 0, 4))
        assertEquals(42, file.getInt(4))
        assertEquals("WAVEfmt ", String(file.array(), 8, 8))
        assertEquals(48_000, file.getInt(24))
        assertEquals(96_000, file.getInt(28))
        assertEquals("data", String(file.array(), 36, 4))
        assertEquals(6, file.getInt(40))
        assertEquals(listOf(0, 32_767, -16_383), listOf(44, 46, 48).map { file.getShort(it).toInt() })
    }

    /**
     * A-weighted energy of the whole cue, in decibels. The ear adds up sounds this short, so it's
     * the energy that counts and not the level.
     */
    private fun loudness(samples: FloatArray, rate: Int): Double {
        val size = 16_384
        val re = DoubleArray(size) { samples.getOrElse(it) { 0f }.toDouble() }
        val im = DoubleArray(size)
        transform(re, im)
        var energy = 0.0
        for (bin in 1 until size / 2) {
            val f2 = (bin.toDouble() * rate / size).pow(2)
            val c2 = 12_194.0 * 12_194
            val weight = 1.2589 * c2 * f2 * f2 / ((f2 + 20.6 * 20.6) * sqrt((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)) * (f2 + c2))
            energy += 2 * (re[bin] * re[bin] + im[bin] * im[bin]) * weight * weight
        }
        // Per second, so that the two rates compare.
        return 10 * log10(energy / size / rate)
    }

    /** A radix-2 Fourier transform, in place. */
    private fun transform(re: DoubleArray, im: DoubleArray) {
        val size = re.size
        var j = 0
        for (i in 1 until size) {
            var bit = size shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j or bit
            if (i < j) { re[i] = re[j].also { re[j] = re[i] }; im[i] = im[j].also { im[j] = im[i] } }
        }
        var length = 2
        while (length <= size) {
            for (k in 0 until length / 2) {
                val c = cos(-2 * PI * k / length)
                val s = sin(-2 * PI * k / length)
                for (a in k until size step length) {
                    val b = a + length / 2
                    val x = re[b] * c - im[b] * s
                    val y = re[b] * s + im[b] * c
                    re[b] = re[a] - x; im[b] = im[a] - y
                    re[a] += x; im[a] += y
                }
            }
            length *= 2
        }
    }
}
