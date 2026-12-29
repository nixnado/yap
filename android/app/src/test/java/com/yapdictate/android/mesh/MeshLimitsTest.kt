package com.yapdictate.android.mesh

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What others can have this phone do or hold, and what a link still opens once the lock comes on. */
class MeshLimitsTest {
    private fun why(what: () -> Unit): MeshFailure.Why? = try { what(); null } catch (e: MeshFailure) { e.why }

    // ---------- the lock, and one message of a link ----------

    private val key = ByteArray(32) { it.toByte() }
    private val theirs = LinkCipher(NoiseCipher(key), NoiseCipher(key), 0)
    private val into = NoiseCipher(key)
    private val mine = LinkCipher(NoiseCipher(key), into, 0)

    @Test fun nothingIsOpenedUnderTheLock() {
        val sealed = theirs.seal("hello".toByteArray(), 0).single()
        assertEquals(MeshFailure.Why.LOCKED, why { mine.open(sealed) { true } })
        assertEquals("the key wasn't even used", 0L, into.count)
        assertArrayEquals("hello".toByteArray(), mine.open(sealed) { false })
    }

    @Test fun whatWasOpenedAsTheLockCameOnIsGivenToNobody() {
        val sealed = theirs.seal("hello".toByteArray(), 0).single()
        var asked = 0; var given: ByteArray? = null
        assertEquals(MeshFailure.Why.LOCKED, why { given = mine.open(sealed) { ++asked == 2 } })
        assertEquals("it was opened in between", 1L, into.count)
        assertNull(given)
    }

    @Test fun halfAFrameIsForgottenWithTheRest() {
        val whole = ByteArray(LinkCipher.CHUNK * 2 + 5) { (it * 7).toByte() }
        val parts = theirs.seal(whole, 0)
        assertEquals(listOf(null, null), parts.take(2).map { mine.open(it) { false } })
        assertArrayEquals(whole, mine.open(parts[2]) { false })
        val again = theirs.seal(whole, 0)
        assertNull(mine.open(again[0]) { false })
        assertEquals(MeshFailure.Why.LOCKED, why { mine.open(again[1]) { true } })
        assertNull(mine.open(again[1]) { false })
        assertEquals("the first part is gone", LinkCipher.CHUNK + 5, mine.open(again[2]) { false }!!.size)
    }

    // ---------- what waits to be sent ----------

    @Test fun noLinkMayHaveTooMuchWaiting() {
        val waiting = MeshWaiting<String>(each = 100, total = 1_000)
        waiting.begin("a"); waiting.begin("b")
        assertEquals(emptyList<String>(), waiting.add("a", 100) + waiting.add("b", 40))
        assertEquals(listOf("a"), waiting.add("a", 1))
        assertEquals("what it had doesn't count any more", 40, waiting.all)
        waiting.sent("a", 100)
        assertEquals("nor what it says it has sent", 40, waiting.all)
        assertEquals("it isn't taken up again", listOf("a"), waiting.add("a", 5))
        assertEquals(40, waiting.all)
    }

    @Test fun allOfThemTogetherMayNotEither() {
        val waiting = MeshWaiting<Int>()
        val mib = 1 shl 20
        repeat(5) { waiting.begin(it) }
        assertEquals(emptyList<Int>(), listOf(10, 20, 15, 18).flatMapIndexed { i, size -> waiting.add(i, size * mib) })
        assertEquals("the one with the most goes, not the one that asked", listOf(1), waiting.add(4, 2 * mib))
        assertEquals(45 * mib, waiting.all)
        waiting.sent(3, 18 * mib)
        assertEquals(emptyList<Int>(), waiting.add(4, 22 * mib))
        repeat(5) { waiting.drop(it) }
        assertEquals(0, waiting.all)
    }

    @Test fun howeverManyThereAreItNeverGrowsPastTheLimit() {
        val waiting = MeshWaiting<Int>(each = 50, total = 200)
        val r = kotlin.random.Random(1); val here = HashSet<Int>()
        repeat(20_000) {
            val link = r.nextInt(40)
            if (link !in here) { waiting.begin(link); here += link }
            if (r.nextInt(3) == 0) { waiting.drop(link); here -= link } else here -= waiting.add(link, r.nextInt(1, 30)).toSet()
            assertTrue("${waiting.all}", waiting.all in 0..200)
        }
    }

    // ---------- whom to ask where they are ----------

    @Test fun aRoomFullOfNamesFillsNothing() {
        val asking = MeshAsking<Int>(200)
        repeat(10_000) { asking.add("n$it", it) }
        assertEquals(200, asking.count)
        assertEquals("the oldest gave way", "n9800" to 9_800, asking.next())
        val found = MeshFew<Int>(200)
        repeat(10_000) { found["n$it"] = it }
        assertEquals((9_800 until 10_000).toList(), found.values.toList())
    }

    @Test fun everybodyIsAskedOnce() {
        val asking = MeshAsking<Int>(200)
        repeat(1_000) { asking.add("ben", it); asking.add("cat", it) }
        assertEquals(2, asking.count)
        assertEquals("with what was said last", "ben" to 999, asking.next())
        assertNull("one at a time", asking.next())
        assertTrue(asking.done())
        assertEquals("cat" to 999, asking.next())
        assertTrue(asking.done())
        assertNull(asking.next())
    }

    @Test fun whoeverLeftIsntAskedAndTheirAnswerIsOfNoUse() {
        val asking = MeshAsking<Int>(200)
        for ((i, name) in listOf("ben", "cat", "dan").withIndex()) asking.add(name, i)
        asking.next(); asking.lost("ben"); asking.lost("cat")
        assertFalse("ben left while being asked", asking.done())
        assertEquals("dan" to 2, asking.next())
        asking.clear()
        assertEquals(0, asking.count)
        asking.add("ben", 7)
        assertEquals("ben" to 7, asking.next())
        assertTrue(asking.done())
    }
}
