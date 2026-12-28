package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Test

class FreshTest {
    private var now = 1_000L
    private val fresh = Fresh { now }
    private fun they(text: String, at: Long) = YapMessage("chat", text, at)
    private fun you(text: String, at: Long) = YapMessage("chat", text, at, mine = true)
    private fun ana(waiting: Int) = YapPerson(id = "ana", name = "Ana", unseen = if (waiting == 0) emptyMap() else mapOf("chat" to waiting))
    private fun List<YapMessage>.now() = fresh.of("ana", this).map { it.text }

    @Test fun `what you hadn't seen as you opened it is new, and what you had isn't`() {
        val said = listOf(they("a", 1), they("b", 2), they("c", 3))
        fresh.opened(ana(2), said)
        assertEquals(listOf("b", "c"), said.now())
        // It counts as seen now, and is no less new for that.
        fresh.opened(ana(0), said)
        assertEquals(listOf("b", "c"), said.now())
    }

    @Test fun `what comes in while it's open is new too`() {
        val said = listOf(they("a", 1))
        fresh.opened(ana(0), said)
        assertEquals(emptyList<String>(), said.now())
        assertEquals(listOf("b"), (said + they("b", 1_001)).now())
    }

    @Test fun `answered, or read to you, it's not new any more`() {
        val said = listOf(they("a", 1), they("b", 2))
        fresh.opened(ana(2), said)
        assertEquals(emptyList<String>(), (said + you("c", 3)).now())
        fresh.heard("ana", said.take(1))
        assertEquals(listOf("b"), said.now())
        fresh.heard("ana", said)
        assertEquals(emptyList<String>(), said.now())
    }

    @Test fun `opened another time, it starts over`() {
        val said = listOf(they("a", 1))
        fresh.opened(ana(1), said); fresh.closed("ana")
        assertEquals(emptyList<String>(), said.now())
        now = 5_000; fresh.opened(ana(0), said)
        assertEquals(emptyList<String>(), said.now())
    }

    @Test fun `after a long silence only the last few are read`() {
        val said = (1L..20L).map { they("$it", it) }
        fresh.opened(ana(20), said)
        assertEquals((15..20).map { "$it" }, said.now())
    }
}
