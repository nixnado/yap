package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** What leaves the phone's memory for good, and how. */
class ExportAndDropTest {
    @get:Rule val folder = TemporaryFolder()
    private fun repository() = YapRepository(folder.root)
    private fun everyFile() = folder.root.walk().filter { it.isFile }.associate { it.name to it.readText() }

    @Test fun whatAGhostWasInIsGoneWithoutATrace() {
        val repo = repository()
        repo.addTurn("kept words", timestampMillis = 1_000_000)
        repo.flushTurns()
        val before = everyFile()
        val gone = listOf(2_000_000L, 2_010_000L).map { repo.addTurn("ghostly words", timestampMillis = it).id }.toSet()
        repo.addBookmark(now = 2_005_000)
        val marks = File(folder.root, "bookmarks.json").readText()
        repo.dropTurns(gone)
        assertEquals(listOf("kept words"), repo.turns.value.map { it.text })
        // Nothing says that anything was dropped, or when. A mark you made yourself stays.
        assertEquals(before + ("bookmarks.json" to marks), everyFile())
        assertEquals(listOf("kept words"), repository().turns.value.map { it.text })
    }

    @Test fun clearedDictationsDontComeBackWithASync() {
        val repo = repository()
        val item = repo.addDictation("one two three", "One two three", YapDictationSource.APP)
        assertEquals(3, repo.days.value.single().words)
        repo.clearHistory()
        repo.mergeSyncResponse(YapSyncResponse(dictations = listOf(YapSyncDictationWire(item.id, "One two three", "one two three", 1_000.0, "app", 3))))
        assertTrue(repo.history.value.isEmpty() && repo.days.value.isEmpty())
        assertFalse(everyFile().any { (name, text) -> name != "sync.json" && "two three" in text })
    }
}
