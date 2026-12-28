package com.yapdictate.android.ghost

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Printed by scripts/ghost-vectors.mjs, which the iPhone and the Mac are held to as well. */
private val vectors = GhostFrameTest::class.java.getResource("/ghost_vectors.txt")!!.readText().lines()
    .filter { it.isNotBlank() }.associate { it.substringBefore(' ') to it.substringAfter(' ').trim() }

private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

class GhostFrameTest {
    @Test fun matchesTheIphoneAndTheMacByteForByte() {
        val keyring = GhostKeyring(vectors.getValue("tokens").split(' '))
        for ((name, isActive) in listOf("active" to true, "ending" to false)) {
            val frame = keyring.frame(isActive, ByteArray(16) { it.toByte() }) { ByteArray(8) { 0xEE.toByte() } }
            assertEquals(vectors.getValue(name), hex(frame.bytes))
            val golden = vectors.getValue(name).chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            val read = GhostFrame.parse(golden)!!
            assertEquals(isActive, read.isActive)
            assertTrue(GhostKeyring(listOf("ghost-token-b")).recognises(read))
        }
    }

    @Test fun aFrameIsReadBackAndNothingElseIs() {
        val bytes = GhostKeyring(listOf("a")).frame(true).bytes
        assertEquals(50, bytes.size)
        assertArrayEquals(bytes, GhostFrame.parse(bytes)!!.bytes)
        for (other in listOf(ByteArray(0), bytes.copyOf(49), bytes + 0, bytes.copyOf().also { it[0] = 2 })) assertNull(GhostFrame.parse(other))
    }

    @Test fun onlyAPairedDeviceIsYourOwn() {
        val phone = GhostKeyring(listOf("one", "one", "two", "three", "four", "five"))
        for (token in listOf("one", "two", "three", "four")) assertTrue(token, GhostKeyring(listOf("other", token)).recognises(phone.frame(true)))
        assertFalse("there are four slots", GhostKeyring(listOf("five")).recognises(phone.frame(true)))
        for (stranger in listOf(GhostKeyring(listOf("six")), GhostKeyring(emptyList()))) assertFalse(stranger.recognises(phone.frame(true)))
        repeat(200) { assertFalse(phone.recognises(GhostKeyring(emptyList()).frame(true))) }
        assertEquals("GhostKeyring(redacted)", "$phone")
    }

    @Test fun framesHaveNothingInCommon() {
        for (tokens in listOf(emptyList(), listOf("one"), listOf("one", "two", "three", "four", "five"))) {
            val keyring = GhostKeyring(tokens)
            val frames = List(2_000) { keyring.frame(true) }
            assertEquals(2_000, frames.map { hex(it.nonce) }.toSet().size)
            assertEquals(8_000, frames.flatMap { it.tags }.map(::hex).toSet().size)
        }
    }
}
