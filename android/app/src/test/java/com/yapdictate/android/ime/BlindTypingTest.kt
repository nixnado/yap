package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Random
import kotlin.math.cos
import kotlin.math.sin

class BlindTypingTest {

    private companion object {
        val dict = File("src/main/assets/dict")
        val lexicon = GlideLexicon.parse(File(dict, "en_glide.txt").readText())
        val pairs = GlidePairs(File(dict, "en_pairs.txt").readText())
        val blind = BlindTyping(lexicon, pairs)

        const val PITCH = 100f
        const val ROW = 138.5f
        val centers: Map<Char, Offset> = buildMap {
            val offsets = floatArrayOf(0f, 0.5f, 1.5f)
            listOf("qwertyuiop", "asdfghjkl", "zxcvbnm").forEachIndexed { r, row ->
                row.forEachIndexed { i, c -> put(c, Offset((i + offsets[r]) * PITCH, r * ROW)) }
            }
        }

        /** Written before the engine was, and none of its costs were chosen by them. */
        val SENTENCES = """
            i will be home around seven
            can you pick up some bread on the way
            the meeting has moved to the big room
            sorry i missed your call
            do you want to get lunch tomorrow
            my train is running late again
            thanks for helping me move the sofa
            what time does the film start
            i think we should leave before the rain
            she said the house was beautiful
            please send me the photos from last night
            we are out of coffee and milk
            is there a pharmacy near your office
            let me know when you get there
            he forgot his keys on the kitchen table
            the kids are already asleep
            how was your first day at work
            i can't find my other shoe
            don't worry about the dishes
            that was the best pizza i have ever had
            are you still at the airport
            we need to talk about the rent
            it is too hot to sleep
            could you water the plants while i am away
            the doctor said it's nothing serious
            see you at the station in ten minutes
            i didn't know you played the guitar
            let's go for a walk after dinner
            the car is making a strange noise
            did anyone feed the cat this morning
            my phone is about to die
            happy birthday and have a great day
            where did you put the scissors
            the new teacher is very kind
            i am stuck in traffic near the bridge
            would you mind closing the window
            they cancelled the concert because of the storm
            i'll bring the salad and some drinks
            nobody told me about the party
            turn left after the second light
            her flight lands at midnight
            we could watch a movie at my place
            the soup needs a little more salt
            i have a dentist appointment on monday
            you should see the view from up here
            the shop closes early on sunday
            can i borrow your jacket for the weekend
            he never answers my messages
            give me five minutes to get ready
            the baby finally stopped crying
            what do you think about the green one
            i left my umbrella on the bus
            we are going camping next week
            that sounds like a good plan
            the printer is broken again
            have you heard from your brother
            i was going to ask you the same thing
            the test was easier than i expected
            tell her i said hello
            there is a package for you downstairs
            i'm almost done with the report
            it was nice to finally meet you
            my back hurts from sitting all day
            please don't tell anyone yet
            how long does it take to get there
            the wedding is in september
            i need a haircut
            you were right about the restaurant
            the lake was frozen this morning
            we ran out of toilet paper
            who is driving tonight
            the dog ate my sandwich
            i will pay you back on friday
            do we have any eggs left
            take the umbrella just in case
            the neighbors are being loud again
            she got the job
            i can hear you but i can't see you
            our team won the final
            this song reminds me of you
            keep the receipt for the lamp
            the password is on the fridge
            he is allergic to peanuts
            maybe we should try a different road
            i forgot to charge my laptop
            the exam results come out tomorrow
            could you speak a bit slower
            are the shops open today
            it snowed all night
            we have been waiting for an hour
            my sister is having a baby
            i would rather stay home tonight
            the elevator is not working
            what is the name of that song
            put the chicken in the oven at six
            the hotel has a swimming pool
            i already told him twice
            did you remember to lock the door
            my grandmother makes the best cookies
            we should visit them more often
            the meeting was a waste of time
            i lost my wallet yesterday
            can you read this without your glasses
            breakfast is ready
            the plumber is coming between nine and twelve
            i feel much better today
            the garden looks lovely in spring
            who wants ice cream
            there were too many people on the beach
            he works at the hospital across the street
            the battery lasts about two days
            i am proud of you
            what are you doing this weekend
            the bank was closed when i arrived
            send me the address and i will come over
            good luck with the interview
            the coffee here is terrible
            i just finished reading that book
            we missed the last bus home
            it depends on the weather
        """.trimIndent().lines()

        /** [text] tapped by a hand that has slid by [dx], [dy], with every tap off by some more. All in key widths. */
        fun tapped(text: String, random: Random, spread: Double, dx: Double, dy: Double): List<BlindTap> {
            fun off(drift: Double) = ((drift + random.nextGaussian() * spread) * PITCH).toFloat()
            return text.filter { it in 'a'..'z' || it == ' ' }.map { letter ->
                val key = centers[letter] ?: Offset(4.5f * PITCH, 3 * ROW)
                BlindTap(key.x + off(dx), key.y + off(dy), space = letter == ' ')
            }
        }

        fun keysHit(taps: List<BlindTap>): List<String> = taps.joinToString("") { tap ->
            if (tap.space) " " else centers.minBy { (_, key) ->
                (key.x - tap.x) * (key.x - tap.x) + (key.y - tap.y) * (key.y - tap.y)
            }.key.toString()
        }.split(' ')
    }

    /** How many of the words that were meant are there, in their order: the engine may divide the taps in another way. */
    private fun <T> inOrder(meant: List<String>, got: List<T>, matches: (String, T) -> Boolean): Int {
        var row = IntArray(got.size + 1)
        for (word in meant) {
            val next = IntArray(got.size + 1)
            for (i in got.indices) next[i + 1] = if (matches(word, got[i])) row[i] + 1 else maxOf(row[i + 1], next[i])
            row = next
        }
        return row.last()
    }

    private fun read(taps: List<BlindTap>) = blind.read(taps, centers, PITCH)
    private fun text(taps: List<BlindTap>) = read(taps).joinToString(" ") { it.text }

    /** The share of words right. [drift] is how far the hand has slid, the same way for a whole sentence. */
    private fun accuracy(name: String, spread: Double, drift: (Random) -> Double): Double {
        val random = Random(2026)
        var words = 0
        var right = 0
        var offered = 0
        var hit = 0
        var whole = 0
        for (sentence in SENTENCES) {
            val angle = random.nextDouble() * 2 * Math.PI
            val slid = drift(random)
            val taps = tapped(sentence, random, spread, cos(angle) * slid, sin(angle) * slid)
            val got = read(taps)
            val meant = sentence.split(' ')
            val asHit = keysHit(taps)
            words += meant.size
            val rights = inOrder(meant, got) { word, read -> read.text.equals(word, ignoreCase = true) }
            right += rights
            offered += inOrder(meant, got) { word, read -> (read.others + read.text).any { it.equals(word, ignoreCase = true) } }
            hit += meant.indices.count { asHit[it] == meant[it].filter(Char::isLetter) }
            if (rights == meant.size && got.size == meant.size) whole++ else if (got.size != meant.size) println("  divided wrongly: $sentence -> ${got.joinToString(" ") { it.text }}")
        }
        println(
            "blind, %s: %.1f%% of %d words right (%.1f%% as the keys were hit), %.1f%% right or offered, %d of %d sentences whole".format(
                name, 100.0 * right / words, words, 100.0 * hit / words, 100.0 * offered / words, whole, SENTENCES.size,
            ),
        )
        return right.toDouble() / words
    }

    @Test
    fun blindSentencesComeOutRight() {
        assertTrue(accuracy("spread 0.35, slid up to 0.4", 0.35) { it.nextDouble() * 0.4 } > 0.96)
        assertTrue(accuracy("spread 0.35, slid by 0.4", 0.35) { 0.4 } > 0.94)
        assertTrue(accuracy("spread 0.45, slid by 0.4", 0.45) { 0.4 } > 0.85)
    }

    /** On a real keyboard a tap is a space when it lands on the bar, whatever it was meant for. */
    @Test
    fun lettersOnTheSpaceBarAndSpacesOffItArePutRight() {
        val random = Random(2026)
        var words = 0
        var right = 0
        var astray = 0
        for (sentence in SENTENCES) {
            val angle = random.nextDouble() * 2 * Math.PI
            val slid = random.nextDouble() * 0.4
            val meant = tapped(sentence, random, 0.35, cos(angle) * slid, sin(angle) * slid)
            val hit = meant.map { it.copy(space = it.y > 2.5f * ROW && it.x in 1.5f * PITCH..7.5f * PITCH) }
            astray += meant.zip(hit).count { (a, b) -> a.space != b.space }
            val got = read(hit).map { it.text.lowercase() }
            val wanted = sentence.split(' ')
            words += wanted.size
            right += inOrder(wanted, got) { word, read -> word == read }
        }
        println("blind, with a real space bar: %.1f%% of %d words right, %d taps on the wrong side of its edge".format(100.0 * right / words, words, astray))
        assertTrue("$right of $words", right > words * 0.95)
    }

    @Test
    fun aSpaceMadeSomeOtherWayIsASpace() {
        val taps = tapped("see you there", Random(1), 0.0, 0.0, 0.0).map { if (it.space) BlindTap(Float.NaN, 0f, space = true) else it }
        assertEquals("see you there", text(taps))
        assertEquals("see you there", text(taps.map { if (it.space) it.copy(x = 0f) else it }))
    }

    @Test
    fun carefulTapsAreReadAsTheyAre() {
        for (sentence in SENTENCES) assertEquals(sentence, text(tapped(sentence, Random(1), 0.0, 0.0, 0.0)).lowercase())
        assertEquals("I am at the kubernetes talk", text(tapped("i am at the kubernetes talk", Random(1), 0.1, 0.3, 0.1)))
    }

    @Test
    fun aLetterTooManyOrTooFewIsPutRight() {
        for ((typed, meant) in listOf("see you tomorow" to "see you tomorrow", "becuase of that" to "because of that", "whatt is this" to "what is this")) {
            assertEquals(meant, text(tapped(typed, Random(1), 0.0, 0.0, 0.0)))
        }
        // "Help" is one key away, so this one stays a close call.
        val helo = read(tapped("helo there", Random(1), 0.0, 0.0, 0.0))[0]
        assertTrue("$helo", "hello" in helo.others + helo.text && helo.sure < 0.9f)
    }

    @Test
    fun aCloseCallSaysSo() {
        // Right between "on" and "in".
        val between = (centers.getValue('o') + centers.getValue('i')) / 2f
        val n = centers.getValue('n')
        val word = read(listOf(BlindTap(between.x, between.y), BlindTap(n.x, n.y))).single()
        assertTrue(word.text in listOf("on", "in") && word.others.any { it == "on" || it == "in" })
        assertTrue("sure ${word.sure}", word.sure in 0f..0.95f)
        assertTrue(read(tapped("see you tomorrow", Random(1), 0.0, 0.0, 0.0)).all { it.sure > 0.9f })
    }

    @Test
    fun wordsTheUserWritesCountForMore() {
        val between = (centers.getValue('o') + centers.getValue('i')) / 2f
        val taps = listOf(BlindTap(between.x, between.y), centers.getValue('n').let { BlindTap(it.x, it.y) })
        val (likely, other) = read(taps).single().let { it.text to it.others.first() }
        val own = BlindTyping(lexicon, pairs) { if (it == other) 500 else 0 }.read(taps, centers, PITCH).single()
        val plain = read(taps).single()
        assertTrue(own.text == other || own.text == likely && own.sure < plain.sure)
    }

    @Test
    fun nothingToReadIsNothing() {
        assertEquals(emptyList<BlindWord>(), read(emptyList()))
        assertEquals(emptyList<BlindWord>(), read(listOf(BlindTap(0f, 0f, space = true))))
        assertEquals(emptyList<BlindWord>(), read(listOf(BlindTap(Float.NaN, 0f))))
        assertEquals(emptyList<BlindWord>(), blind.read(listOf(BlindTap(0f, 0f)), centers - 'q', PITCH))
        assertEquals(emptyList<BlindWord>(), blind.read(listOf(BlindTap(0f, 0f)), centers, 0f))
        // Longer than any word there is.
        assertEquals(60, read(List(60) { BlindTap(0f, 0f) }).single().text.length)
    }

    /** Every tap may be a space or a letter: the ways to read that must not run away. */
    @Test
    fun tapsOnTheEdgeOfTheBarDoNotTakeForever() {
        val edge = List(160) { BlindTap(450f + it % 3 * 40, 2.62f * ROW, space = it % 4 == 0) }
        val began = System.nanoTime()
        read(edge)
        val took = (System.nanoTime() - began) / 1e6
        assertTrue("$took ms", took < 2_000)
    }

    @Test
    fun itIsQuick() {
        val taps = tapped("can you send me the address again so i can find it", Random(3), 0.35, 0.3, 0.2)
        val fresh = BlindTyping(lexicon, pairs)
        val began = System.nanoTime()
        fresh.read(taps, centers, PITCH)
        val first = (System.nanoTime() - began) / 1e6
        repeat(200) { fresh.read(taps, centers, PITCH) }
        val times = List(101) { System.nanoTime().let { from -> fresh.read(taps, centers, PITCH); (System.nanoTime() - from) / 1e6 } }.sorted()
        println("blind: first sentence with its list %.0f ms, then %.1f ms, slowest %.1f ms".format(first, times[50], times.last()))
        assertTrue("the list took $first ms", first < 300)
        assertTrue("a sentence took ${times[50]} ms", times[50] < 30)
    }
}
