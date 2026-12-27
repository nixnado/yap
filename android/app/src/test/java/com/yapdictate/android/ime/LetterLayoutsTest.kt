package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.random.Random

class LetterLayoutsTest {
    private val letters = 'a'..'z'

    @Test fun everyLetterIsThereOnce() {
        for (layout in LetterLayout.entries) {
            assertEquals(layout.title, letters.toList(), layout.rows.joinToString("").filter { it.isLetter() }.toList().sorted())
            assertEquals(layout.title, 10, layout.rows[0].length)
            assertEquals("no mark twice", layout.rows.joinToString("").length, layout.centers().size)
        }
        assertEquals(listOf("qwerty", "azerty", "qwertz", "dvorak", "colemakDH", "workman"), LetterLayout.entries.map { Json.encodeToString(it).trim('"') })
    }

    @Serializable private data class Kept(val layout: LetterLayout = LetterLayout.QWERTY)

    @Test fun keptInSettings() {
        for (layout in LetterLayout.entries) assertEquals(layout, Json.decodeFromString<Kept>(Json.encodeToString(Kept(layout))).layout)
        assertEquals("""{"layout":"colemakDH"}""", Json.encodeToString(Kept(LetterLayout.COLEMAK_DH)))
        assertEquals("one from a later Yap", LetterLayout.QWERTY, Json { coerceInputValues = true }.decodeFromString<Kept>("""{"layout":"ortholinear"}""").layout)
    }

    /** As it was when the keyboard had only these letters. */
    @Test fun qwertyIsAsItWas() {
        val q = LetterLayout.QWERTY
        val rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
        val offsets = floatArrayOf(0f, 0.5f, 1.5f)
        val was = buildMap { rows.forEachIndexed { r, row -> row.forEachIndexed { i, c -> put(c, Offset(i + offsets[r], r.toFloat())) } } }
        val flicks = rows.zip(listOf("1234567890", "@#$&*()'\"", "!?/:;-+")).flatMap { (keys, signs) -> keys.toList().zip(signs.toList()) }.toMap()
        val signs = "dfghjkxvbm".toList().zip("$&-+()*:;?".toList()).toMap()
        for (a in letters) {
            val one = was.getValue(a)
            assertEquals("Keys, $a", was.filter { (o, p) -> o != a && abs(p.y - one.y) <= 1f && abs(p.x - one.x) <= 1.1f }.keys, q.neighbors(a))
            assertEquals("isNeighbor, $a", was.filter { (_, p) -> (p - one).getDistanceSquared().let { it > 0.01f && it <= 2.35f } }.keys, q.neighbors(a))
            assertEquals(flicks.getValue(a).toString(), q.flick(a))
            assertEquals(flicks.getValue(a).toString().takeIf { a in rows[0] }, q.digit(a))
            for (upper in listOf(false, true)) {
                val accents = KeyAlternates.of(a, upper).filter { it[0].isLetter() }
                assertEquals("$a", listOfNotNull(q.digit(a)) + accents + listOfNotNull(signs[a]?.toString()), q.held(a, upper))
            }
        }
        for (other in "019-/$&\"'?!()+*%.,") assertEquals(KeyAlternates.of(other), q.held(other))
    }

    @Test fun neighborsFollowTheLayout() {
        val dvorak = LetterLayout.DVORAK
        assertTrue('u' in dvorak.neighbors('e') && 'r' !in dvorak.neighbors('e'))
        assertEquals(setOf('p', 'y', 'e', 'i', 'j', 'k', 'x'), dvorak.neighbors('u'))
        for (layout in LetterLayout.entries) for (a in letters) {
            assertTrue("${layout.title} $a", layout.neighbors(a).size in 1..8)
            for (b in layout.neighbors(a)) assertTrue("${layout.title} $a $b", b in letters && a in layout.neighbors(b))
        }
        assertEquals("a mark is nobody's neighbour", emptySet<Char>(), dvorak.neighbors(','))
    }

    @Test fun aKeyIsAsWideOnAny() {
        for (layout in LetterLayout.entries) {
            assertEquals(layout.title, 100f, layout.pitch(layout.centers().mapValues { it.value * 100f })!!, 0.01f)
            for ((c, at) in layout.centers()) assertTrue("${layout.title} $c", at.x in 0.4f..9.6f)
        }
        assertNull(LetterLayout.DVORAK.pitch(emptyMap()))
    }

    @Test fun digitsAndSignsKeepTheirPlaces() {
        assertEquals("1", LetterLayout.AZERTY.digit('a'))
        assertNull(LetterLayout.AZERTY.digit('q'))
        assertEquals("@", LetterLayout.AZERTY.flick('q'))
        assertEquals("%", LetterLayout.AZERTY.flick('m'))
        assertEquals("1", LetterLayout.DVORAK.digit('\''))
        assertEquals("_", LetterLayout.DVORAK.flick('z'))
        assertEquals("0", LetterLayout.COLEMAK_DH.digit('\''))
        assertEquals(listOf("1", "à"), LetterLayout.AZERTY.held('a').take(2))
        assertEquals(listOf("é", "è", "ê", "ë", "ē", "ė", "ę", "$"), LetterLayout.DVORAK.held('e'))
        assertEquals(listOf("1", "‘", "’", "`"), LetterLayout.DVORAK.held('\''))
        assertEquals("nothing of its own, nor of its place", listOf("!"), LetterLayout.DVORAK.held('q'))
        for (layout in LetterLayout.entries) for (c in layout.rows.joinToString("")) {
            val held = layout.held(c)
            assertNotNull("${layout.title} $c", layout.flick(c))
            assertTrue("${layout.title} $c", held.size in 1..9)
            assertEquals("${layout.title} $c", held.distinct(), held)
            assertFalse("${layout.title} $c offers itself", c.toString() in held)
        }
    }

    // ---------- swipes ----------

    private val lexicon = GlideLexicon.parse(File("src/main/assets/dict/en_glide.txt").readText())
    private val decoder = GlideDecoder(listOf(lexicon))
    private val pitch = 100f
    private fun spots(layout: LetterLayout) = layout.centers(down = 1.385f).mapValues { it.value * pitch }
    private fun keys(layout: LetterLayout, at: Map<Char, Offset>) =
        GlideKeys(DoubleArray(26) { at.getValue('a' + it).x.toDouble() }, DoubleArray(26) { at.getValue('a' + it).y.toDouble() }, layout.pitch(at)!!.toDouble())

    private fun stops(word: String, at: Map<Char, Offset>) = GlideLexicon.keyPath(word)!!.map { at.getValue('a' + it.toInt()) }
    private fun dense(points: List<Offset>, step: Float) = points.zipWithNext().flatMap { (a, b) ->
        val n = maxOf(1, (hypot(b.x - a.x, b.y - a.y) / step).toInt())
        List(n) { a + (b - a) * (it / n.toFloat()) }
    } + points.last()

    /** As the iPhone's tests draw one: begun and ended a little off, corners cut, and drifting all the way. */
    private fun byHand(word: String, at: Map<Char, Offset>, random: Random): List<Offset> {
        fun off(most: Float) = Offset(random.nextFloat() * 2 - 1, random.nextFloat() * 2 - 1) * (most * pitch)
        val stops = stops(word, at)
        var path = stops.mapIndexed { i, p -> p + off(if (i == 0 || i == stops.lastIndex) 0.22f else 0.13f) }
        for (reach in listOf(0.5f, 0.25f)) path = path.flatMapIndexed { i, p ->
            if (i == 0 || i == path.lastIndex) listOf(p) else listOf(path[i - 1], path[i + 1]).map { o ->
                val away = (o - p).getDistance()
                p + (o - p) * (minOf(reach * pitch, away / 3) / away.coerceAtLeast(1f))
            }
        }
        var drift = Offset.Zero
        return dense(path, 12f).map { p -> drift = drift * 0.82f + off(0.036f); p + drift }
    }

    @Test fun swipesReadOnEveryLayout() {
        for (layout in LetterLayout.entries) {
            val at = spots(layout)
            val keys = keys(layout, at)
            for (word in listOf("hello", "keyboard", "people", "morning", "tomorrow", "thanks", "I'm", "don't")) {
                assertEquals("${layout.title} $word", word, decoder.decode(dense(stops(word, at), 8f), keys).firstOrNull()?.word)
            }
        }
    }

    /** The 1,000 commonest words, drawn by an unsteady hand. */
    @Test fun aRealHandReadsAboutAsWellOnAny() {
        val words = lexicon.words.filter { it.length > 2 }.take(1_000)
        for (layout in LetterLayout.entries) {
            val at = spots(layout)
            val keys = keys(layout, at)
            val random = Random(7)
            var first = 0
            var offered = 0
            for (word in words) {
                val read = decoder.decode(byHand(word, at, random), keys).map { it.word }
                if (read.firstOrNull() == word) first++
                if (word in read) offered++
            }
            println("made-up swipes, ${layout.title}: first ${first / 10.0}%, offered ${offered / 10.0}%")
            assertTrue("${layout.title}: $first", first > 800)
            assertTrue("${layout.title}: $offered", offered > 900)
        }
    }
}
