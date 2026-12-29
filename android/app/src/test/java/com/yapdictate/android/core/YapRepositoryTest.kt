package com.yapdictate.android.core

import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingCommand
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.cancel
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CoroutineScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import javax.crypto.KeyGenerator
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

class YapRepositoryTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private fun repository() = YapRepository(folder.root) { now }
    private val clipboardFile get() = File(folder.root, "clipboard.json")
    private fun YapRepository.clips() = clipboardHistory.value.map { it.text }

    // ---------- clipboard ----------

    @Test fun secretsNeverReachTheDisk() {
        val repo = repository()
        for (clip in listOf("482913", "Your code is 482913", "4111 1111 1111 1111", "Tr0ub4dor&3")) assertNull(clip, repo.recordClipboard(clip))
        assertNotNull(repo.recordClipboard("see you at seven"))
        assertEquals(listOf("see you at seven"), repo.clips())
        val written = clipboardFile.readText()
        for (clip in listOf("482913", "4111", "Tr0ub4dor")) assertFalse(clip, clip in written)
    }

    @Test fun clipsGoWhenTheirTimeIsUp() {
        val repo = repository()
        repo.recordClipboard("old")
        now += ClipboardKeep.DAY.millis - 1
        repo.recordClipboard("new")
        assertEquals(listOf("new", "old"), repo.clips())
        now += 1
        repo.purgeClipboard()
        assertEquals(listOf("new"), repo.clips())
        assertFalse("old" in clipboardFile.readText())
    }

    @Test fun startingAgainPurgesWhatRanOutMeanwhile() {
        repository().recordClipboard("old")
        now += ClipboardKeep.DAY.millis
        assertTrue("old" in clipboardFile.readText())
        assertEquals(emptyList<String>(), repository().clips())
        assertFalse("old" in clipboardFile.readText())
    }

    @Test fun startingAgainPurgesSecretsAnOlderYapKept() {
        clipboardFile.writeText("""[{"id":"A","text":"482913","createdAtMillis":$now},{"id":"B","text":"lunch at one","createdAtMillis":$now}]""")
        assertEquals(listOf("lunch at one"), repository().clips())
        assertFalse("482913" in clipboardFile.readText())
    }

    /** The clip still on the system clipboard looks new to every new process. */
    @Test fun seeingACopyAgainDoesntMakeItYounger() {
        val copiedAt = now
        repository().recordClipboard("still there", copiedAt)
        now += ClipboardKeep.DAY.millis - 1
        assertNotNull(repository().recordClipboard("still there", copiedAt))
        now += 1
        val repo = repository()
        assertNull(repo.recordClipboard("still there", copiedAt))
        assertEquals(emptyList<String>(), repo.clips())
    }

    @Test fun pinnedClipsStayUnlessToldToExpire() {
        val repo = repository()
        val id = repo.recordClipboard("my address")!!.id
        repo.togglePinClipboard(id)
        now += 30 * ClipboardKeep.DAY.millis
        repo.purgeClipboard()
        assertEquals(listOf("my address"), repo.clips())
        repo.updateSettings { it.copy(clipboardPinsExpire = true) }
        assertEquals(emptyList<String>(), repo.clips())
    }

    @Test fun takingThePinOutOfAnOldClipDropsIt() {
        val repo = repository()
        val id = repo.recordClipboard("my address")!!.id
        repo.togglePinClipboard(id)
        now += ClipboardKeep.DAY.millis
        repo.togglePinClipboard(id)
        assertEquals(emptyList<String>(), repo.clips())
        assertFalse("my address" in clipboardFile.readText())
    }

    /** It gets what's left of its day, not a new one. */
    @Test fun takingThePinOutDoesntRenewAClip() {
        val repo = repository()
        val id = repo.recordClipboard("my address")!!.id
        repo.togglePinClipboard(id)
        now += ClipboardKeep.DAY.millis - 1
        repo.togglePinClipboard(id)
        assertEquals(listOf("my address"), repo.clips())
        now += 1
        repo.purgeClipboard()
        assertEquals(emptyList<String>(), repo.clips())
    }

    @Test fun takingThePinOutOfASecretAnOlderYapKeptDropsIt() {
        clipboardFile.writeText(
            """[{"id":"A","text":"Tr0ub4dor&3","createdAtMillis":$now,"pinned":true},{"id":"B","text":"Account number: 000123456789","createdAtMillis":$now,"pinned":true},{"id":"C","text":"lunch at one","createdAtMillis":$now,"pinned":true}]"""
        )
        val repo = repository()
        assertEquals(3, repo.clips().size)
        for (id in listOf("A", "B", "C")) repo.togglePinClipboard(id)
        assertEquals(listOf("lunch at one"), repo.clips())
        val written = clipboardFile.readText()
        assertFalse("Tr0ub4dor" in written || "000123456789" in written)
    }

    @Test fun aShorterTimeOrNoneAtAllAppliesAtOnce() {
        val repo = repository()
        repo.recordClipboard("two hours ago")
        now += 2 * ClipboardKeep.HOUR.millis
        repo.recordClipboard("just now")
        repo.updateSettings { it.copy(clipboardKeep = ClipboardKeep.HOUR) }
        assertEquals(listOf("just now"), repo.clips())
        repo.updateSettings { it.copy(clipboardKeep = ClipboardKeep.NOTHING) }
        assertEquals(emptyList<String>(), repo.clips())
        assertNull(repo.recordClipboard("not kept"))
        assertFalse("not kept" in clipboardFile.readText())
    }

    @Test fun clearingEverythingTakesPinsToo() {
        val repo = repository()
        repo.togglePinClipboard(repo.recordClipboard("pinned")!!.id)
        repo.recordClipboard("loose")
        repo.clearUnpinnedClipboard()
        assertEquals(listOf("pinned"), repo.clips())
        repo.clearClipboard()
        assertEquals("[]", clipboardFile.readText())
    }

    // ---------- settings ----------

    @Test fun settingsFromBeforeKeepSpeechOnThePhone() {
        File(folder.root, "settings.json").writeText("""{"preferOnDeviceRecognition":false,"trueBlack":true}""")
        val settings = repository().settings.value
        assertTrue(settings.trueBlack)
        assertFalse(settings.allowCloudRecognition)
        assertEquals(ClipboardKeep.DAY, settings.clipboardKeep)
    }

    // ---------- many at once ----------

    /** A sync merging on one thread, and the app and keyboard writing on others: nothing may go missing. */
    @Test fun changesMadeAtTheSameMomentAreAllKept() {
        val repo = repository()
        val rounds = 40
        fun remote(i: Int) = YapSyncResponse(
            dictations = listOf(YapSyncDictationWire("REMOTE-$i", "remote $i", "remote $i", (now + i) / 1000.0, "mac", 2)),
            vocabulary = listOf(YapSyncVocabularyWire("RV-$i", "spoken $i", "Written $i", 1.0)),
            ambientTurns = listOf(YapSyncAmbientTurnWire("RT-$i", "Sam", "remote turn $i", (now + i) / 1000.0, "ambient")),
            serverTime = 5.0,
        )
        val work = listOf<(Int) -> Unit>(
            { repo.mergeSyncResponse(remote(it)) },
            { repo.addDictation("local $it", "local $it", YapDictationSource.KEYBOARD) },
            { i -> repo.updateSettings { it.copy(vocabulary = it.vocabulary + YapVocabularyEntry(id = "LV-$i", spokenForm = "a", replacement = "b")) } },
            { repo.addTurn("local turn $it", timestampMillis = now + it) },
            { i -> repo.updateSyncState { it.copy(deletedDictationIds = it.deletedDictationIds + "GONE-$i") } },
            { repo.togglePinClipboard(repo.recordClipboard("clip number $it of these")!!.id) },
        )
        val start = CyclicBarrier(work.size)
        val broke = AtomicReference<Throwable>()
        work.map { step ->
            thread {
                runCatching {
                    repeat(rounds) {
                        start.await()
                        step(it)
                    }
                }.onFailure { broke.set(it); start.reset() }
            }
        }.forEach { it.join() }
        broke.get()?.let { throw it }

        repo.flushTurns()
        // In memory, and read back from the disk by the next Yap to start.
        for (seen in listOf(repo, repository())) {
            seen.flushTurns()
            val dictations = seen.history.value.map { it.formattedText }.toSet()
            val words = seen.settings.value.vocabulary.map { it.id }.toSet()
            val turns = seen.turns.value.map { it.text }.toSet()
            for (i in 0 until rounds) {
                assertTrue("remote $i", "remote $i" in dictations)
                assertTrue("local $i", "local $i" in dictations)
                assertTrue("RV-$i", "RV-$i" in words)
                assertTrue("LV-$i", "LV-$i" in words)
                assertTrue("remote turn $i", "remote turn $i" in turns)
                assertTrue("local turn $i", "local turn $i" in turns)
                assertTrue("GONE-$i", "GONE-$i" in seen.syncState.value.deletedDictationIds)
                assertTrue("clip $i", "clip number $i of these" in seen.clips())
            }
        }
    }

    @Test fun aDeletedDictationDoesntComeBackWithTheNextSync() {
        val repo = repository()
        val item = repo.addDictation("gone", "gone", YapDictationSource.APP)
        repo.deleteDictation(item.id)
        repo.mergeSyncResponse(YapSyncResponse(dictations = listOf(YapSyncDictationWire(item.id, "gone", "gone", now / 1000.0, "app", 1))))
        assertEquals(emptyList<YapDictationItem>(), repo.history.value)
    }

    // ---------- what was heard ----------

    private fun YapRepository.heard() = turns.value.map { it.text }
    private fun fromMac(vararg at: Long) = YapSyncResponse(ambientTurns = at.map { YapSyncAmbientTurnWire("MAC-$it", "Sam", "mac $it", it / 1000.0, "ambient") })

    @Test fun aForgottenTalkIsGoneFromTheDiskAndStaysGone() {
        val repo = repository()
        repo.addTurn("before", timestampMillis = now)
        repo.addTurn("private", timestampMillis = now + 1_000)
        repo.mergeSyncResponse(fromMac(now + 2_000))
        repo.addTurn("after", timestampMillis = now + 9_000)
        repo.forgetTalk(now + 1_000, now + 2_000)
        assertEquals(listOf("before", "after"), repo.heard())
        assertFalse("private" in File(folder.root, "turns.json").readText())
        // The Mac still has its line, and sends it again to a Yap that has been restarted since.
        val later = repository()
        later.mergeSyncResponse(fromMac(now + 2_000, now + 3_000))
        assertEquals(listOf("before", "mac ${now + 3_000}", "after"), later.heard())
    }

    private fun remote(id: String, at: Long, text: String = "mac $id", who: String = "Sam") = YapSyncAmbientTurnWire(id, who, text, at / 1000.0, "ambient")

    @Test fun whatAMacHeardIsKeptApartAndComesBack() {
        val repo = repository()
        repo.addTurn("mine", timestampMillis = now)
        repo.mergeSyncResponse(fromMac(now + 1_000, now + 2_000))
        repo.flushTurns()
        assertFalse("Sam" in File(folder.root, "turns.json").readText())
        val again = repository().also { it.flushTurns() }
        assertEquals(listOf("mine", "mac ${now + 1_000}", "mac ${now + 2_000}"), again.heard())
        assertEquals(listOf(false, true, true), again.turns.value.map { it.mac })
        again.forgetTalk(AmbientTalk.talks(again.turns.value).single { it.ears == Ears.PHONE })
        assertEquals("said somewhere else meanwhile", 2, again.heard().size)
        assertEquals(2, repository().also { it.flushTurns() }.heard().size)
    }

    /** From before it was written down who heard a line. */
    @Test fun olderLinesOfAMacAreKnownByTheirId() {
        File(folder.root, "turns.json").writeText("""[{"id":"0B0E1C52-8C1B-5D0E-9E1B-2F3A4B5C6D7E","speaker":"Speaker 2","text":"from the mac","timestampMillis":$now},{"id":"0B0E1C52-8C1B-4D0E-9E1B-2F3A4B5C6D7E","speaker":"Speaker 2","text":"from here","timestampMillis":$now}]""")
        val repo = repository()
        assertEquals(mapOf("from the mac" to "Speaker 2 · Mac", "from here" to "Speaker 2"), repo.turns.value.associate { it.text to it.speaker })
        repo.addTurn("another", timestampMillis = now + 1)
        repo.flushTurns()
        val again = repository().also { it.flushTurns() }
        assertEquals(listOf("from the mac", "from here", "another").toSet(), again.heard().toSet())
        assertEquals("moved, not doubled", 3, again.turns.value.size)
    }

    @Test fun aMacThatHearsALotDoesntPushOutWhatThisPhoneHeard() {
        val repo = repository()
        repo.addTurn("mine", timestampMillis = now - 1_000_000)
        val many = YapRepository.MAC_TURNS_KEPT + 5
        repo.mergeSyncResponse(YapSyncResponse(ambientTurns = (0 until many).map { remote("M$it", now + it) }))
        assertEquals(YapRepository.MAC_TURNS_KEPT, repo.turns.value.count { it.mac })
        assertEquals("mine", repo.turns.value.first().text)
        assertTrue(repo.turns.value.none { it.id == "M0" })
    }

    @Test fun aMacMayThinkBetterOfALine() {
        val repo = repository()
        repo.mergeSyncResponse(YapSyncResponse(ambientTurns = listOf(remote("A", now, "I think", "Speaker 1"), remote("B", now + 1, "Two", "Speaker 2"))))
        repo.renameLines(setOf("B"), "Ana")
        repo.mergeSyncResponse(YapSyncResponse(ambientTurns = listOf(remote("A", now, "I think we should go", "Sam"), remote("B", now + 1, "Two", "Ben"))))
        assertEquals(listOf("Sam" to "I think we should go", "Ana" to "Two"), repo.turns.value.map { it.speaker to it.text })
    }

    @Test fun nothingAMacHeardIsKeptUnderPrivacyLock() {
        val repo = repository()
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        repo.mergeSyncResponse(fromMac(now))
        assertTrue(repo.turns.value.isEmpty())
    }

    @Test fun aRoomIsForgottenWithBothVersionsOfIt() {
        val repo = repository()
        repo.addTurn("the gallery on the hill closes early because of the storm", timestampMillis = now + 4_500)
        repo.mergeSyncResponse(YapSyncResponse(ambientTurns = listOf(remote("A", now, "The gallery on the hill closes early because of the storm."))))
        val talk = AmbientTalk.talks(OneRoom.of(repo.turns.value)).single()
        assertEquals(Ears.BOTH, talk.ears)
        repo.forgetTalk(talk)
        assertTrue(repo.turns.value.isEmpty())
        repo.mergeSyncResponse(YapSyncResponse(ambientTurns = listOf(remote("A", now, "The gallery"))))
        assertTrue("and neither comes back", repo.turns.value.isEmpty() && repository().also { it.flushTurns() }.turns.value.isEmpty())
    }

    @Test fun forgettingEverythingTakesMarksToo() {
        val repo = repository()
        // One from a clock that was fast.
        repo.addTurn("said", timestampMillis = now + 5_000)
        repo.addBookmark()
        repo.clearTimeline()
        assertEquals("[]", File(folder.root, "turns.json").readText())
        assertEquals("[]", File(folder.root, "bookmarks.json").readText())
        repo.mergeSyncResponse(fromMac(now + 5_000, now + 6_000))
        assertEquals(1, repo.heard().size)
    }

    @Test fun aDaysTalkIsKeptAndTheOldestGoesFirst() {
        val repo = repository()
        repeat(YapRepository.TURNS_KEPT + 3) { repo.addTurn("$it", timestampMillis = now + it) }
        repo.flushTurns()
        assertEquals("3", repo.heard().first())
        assertEquals(YapRepository.TURNS_KEPT, repository().turns.value.size)
    }

    /** Notifications stay up while it's locked, and are all still there when it comes off. */
    @Test fun whatWasSaidWhileLockedIsNeverCaughtUpOn() {
        val repo = repository()
        assertEquals(0, repo.settings.value.peopleSinceMillis)
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        now += 60_000
        repo.updateSettings { it.copy(hapticStrength = 0.5f) }
        assertEquals("still locked", 0, repo.settings.value.peopleSinceMillis)
        repo.updateSettings { it.copy(privacyLockEnabled = false) }
        assertEquals(now, repository().settings.value.peopleSinceMillis)
    }

    // ---------- pairing ----------

    @Test fun aPairingIsHeldToEncryptionInTheSameWrite() {
        assertTrue(repository().savePairing { it.copy(host = "mac.local", token = "t", sealedKey = "k", identityKey = "i") })
        val kept = repository().syncState.value
        assertTrue(kept.isSealed)
        assertEquals("i", kept.identityKey)
    }

    @Test fun aPairingThatCantBeWrittenDownIsntMade() {
        val repo = repository()
        repo.updateSyncState { it.copy(identityKey = "i") }
        File(folder.root, "sync.json.tmp").mkdir()
        assertFalse(repo.savePairing { it.copy(host = "mac.local", token = "t", sealedKey = "k") })
        assertFalse(repo.syncState.value.isPaired)
        assertEquals("i", repo.syncState.value.identityKey)
    }

    // ---------- Privacy Lock ----------

    private val settingsFile get() = File(folder.root, "settings.json")

    @Test fun aNewYapIsntLocked() {
        val repo = repository()
        assertFalse(repo.settings.value.privacyLockEnabled)
        assertFalse(repo.lockedItself.value)
    }

    @Test fun settingsThatCantBeReadCountAsLockedUntilYouSayOtherwise() {
        repository().updateSettings { it.copy(ownerName = "Kim") }
        repository()
        settingsFile.writeText("{\"privacyLockEnabled\":fal")
        val repo = repository()
        assertTrue(repo.settings.value.privacyLockEnabled)
        assertTrue(repo.lockedItself.value)
        assertNull(repo.openCapture())
        // Everything else is as it was last read.
        assertEquals("Kim", repo.settings.value.ownerName)
        // Saved again meanwhile, by a sync say, it's still locked and still says why.
        repo.updateSettings { it.copy(ownerName = "Kim B") }
        assertTrue(repository().run { settings.value.privacyLockEnabled && lockedItself.value })
        repository().updateSettings { it.copy(privacyLockEnabled = false) }
        assertFalse(repository().run { settings.value.privacyLockEnabled || lockedItself.value })
    }

    @Test fun settingsThatAreGoneCountAsLocked() {
        repository().updateSettings { it.copy(ownerName = "Kim") }
        repository()
        settingsFile.delete()
        assertTrue(repository().settings.value.privacyLockEnabled)
    }

    /** The phone is full, or something else is where the file should be. */
    @Test fun aLockThatCouldntBeSavedStillHolds() {
        val repo = repository()
        repo.updateSettings { it.copy(ownerName = "Kim") }
        val inTheWay = File(folder.root, "settings.json.tmp").apply { mkdirs() }
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        assertFalse("true" in Regex("\"privacyLockEnabled\":(\\w+)").find(settingsFile.readText())!!.groupValues[1])
        assertTrue(repository().settings.value.privacyLockEnabled)
        // Nor does it come off by halves.
        repo.updateSettings { it.copy(privacyLockEnabled = false) }
        assertTrue(repository().settings.value.privacyLockEnabled)
        inTheWay.delete()
        assertTrue(repo.settings.value.privacyLockEnabled)
        repo.updateSettings { it.copy(ownerName = "Kim B") }
        assertTrue(repository().settings.value.privacyLockEnabled)
        repo.updateSettings { it.copy(privacyLockEnabled = false) }
        assertFalse(repository().settings.value.privacyLockEnabled)
    }

    @Test fun startupAndLockHideDataAndUnlockRestoresIt() {
        val repo = repository()
        val item = repo.addDictation("before", "before", YapDictationSource.APP)
        repo.recordClipboard("kept clip")
        repo.addBookmark("kept mark")
        repo.addTurn("phone", timestampMillis = now)
        repo.mergeSyncResponse(fromMac(now + 1000))
        val sync = repo.syncState.value
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        repo.flushTurns()
        val later = repository()
        for (r in listOf(repo, later)) {
            assertTrue(r.isPrivacyLocked())
            assertTrue(r.history.value.isEmpty() && r.days.value.isEmpty())
            assertTrue(r.clips().isEmpty() && r.turns.value.isEmpty() && r.bookmarks.value.isEmpty())
            assertNull(r.syncState.value.macName)
            assertNull(r.recordClipboard("forbidden"))
            r.clearClipboard()
            r.clearHistory()
            r.addTurn("forbidden")
            r.addBookmark("forbidden")
            val settings = r.settings.value
            r.mergeSyncResponse(YapSyncResponse(
                dictations = listOf(YapSyncDictationWire("new", "new", "new", 1.0, "mac", 1)),
                vocabulary = listOf(YapSyncVocabularyWire("new", "a", "b", 1.0)),
                snippets = listOf(YapSyncSnippetWire("new", "c", "d", 1.0)),
                macName = "another", serverTime = 500.0,
            ))
            assertEquals(settings, r.settings.value)
            assertNull(r.syncState.value.lastSyncedAtSeconds)
        }
        later.updateSettings { it.copy(privacyLockEnabled = false) }
        later.flushTurns()
        assertEquals(listOf(item), later.history.value)
        assertEquals(listOf("kept clip"), later.clips())
        assertEquals("kept mark", later.bookmarks.value.single().note)
        assertEquals(listOf("phone", "mac ${now + 1000}"), later.heard())
        assertEquals(sync, later.syncState.value)
    }

    @Test fun couldntRemoveMarkerSoNothingOpens() {
        val repo = repository()
        repo.recordClipboard("before")
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        val mark = File(folder.root, "locked")
        assertTrue(mark.delete() && mark.mkdir())
        File(mark, "block").createNewFile()
        repo.updateSettings { it.copy(privacyLockEnabled = false) }
        assertTrue(repo.settings.value.privacyLockEnabled && repository().isPrivacyLocked())
        assertTrue(repo.clips().isEmpty())
    }

    @Test fun failedClipboardWriteIsNotPublished() {
        val repo = repository()
        File(folder.root, "clipboard.json.tmp").mkdir()
        assertNull(repo.recordClipboard("never saved"))
        assertTrue(repo.clips().isEmpty())
    }

    private fun vault(): Vault {
        val key = KeyGenerator.getInstance("AES").generateKey()
        return Vault { key }
    }

    @Test fun migratingPairingAndFailedReplacementKeepTheOriginal() {
        val vault = vault()
        val legacy = repository()
        legacy.updateSyncState { it.copy(token = "fixture-token", identityKey = "fixture-identity", host = "mac.local") }
        val repo = YapRepository(folder.root, vault)
        val index = File(folder.root, "sync.json").readText()
        assertTrue("mac.local" in index && "fixture-" !in index)
        assertEquals(legacy.syncState.value, repo.syncState.value)
        File(folder.root, "sync.json.tmp").mkdir()
        assertFalse(repo.savePairing { it.copy(token = "different") })
        assertEquals(legacy.syncState.value, YapRepository(folder.root, vault).syncState.value)
    }

    @Test fun lockedNotesAndStickersStayHiddenAndUnchanged() = runBlocking {
        var locked = true
        val vault = vault()
        val legacy = File(folder.root, "notes.json").apply { writeText("""[{"id":"a","text":"old note"}]""") }
        val png = File(folder.root, "old.png").apply { createNewFile() }
        val notes = YapNotes(folder.root, this, vault) { locked }
        val stickers = StickerBox(folder.root, this) { locked }
        assertTrue(notes.notes.value.isEmpty() && stickers.all.value.isEmpty())
        notes.put(YapNote(text = "forbidden"))
        assertNull(notes.find("a"))
        assertTrue(legacy.exists())
        assertNull(stickers.store({ true }) { error("should not encode") })
        stickers.remove(png)
        locked = false
        notes.lockChanged()
        stickers.lockChanged()
        assertEquals("old note", notes.find("a")?.text)
        assertFalse(legacy.exists())
        withTimeout(5000) { stickers.all.first { it == listOf(png) } }
        assertNull(stickers.store({ true }) { tmp ->
            tmp.writeText("interrupted")
            locked = true
            stickers.lockChanged()
            true
        })
        notes.lockChanged()
        assertTrue(notes.notes.value.isEmpty() && stickers.all.value.isEmpty())
        assertNull(notes.remove("a"))
        assertTrue(folder.root.listFiles()!!.none { it.extension == "tmp" })
        locked = false
        notes.lockChanged()
        assertEquals("old note", notes.find("a")?.text)
        assertTrue(png.exists())
    }

    @Test fun whatWasHeardStaysAtHandUntilItsLocked() = runBlocking {
        val locked = MutableStateFlow(false)
        val home = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val heard = MutableStateFlow("the kettle is on").map { it }.stateIn(home, YapRepository.untilLocked(locked, 0), "")
        withTimeout(5_000) { heard.first { it.isNotEmpty() } }
        delay(200)
        assertEquals("the kettle is on", heard.value)
        locked.value = true
        withTimeout(5_000) { while (heard.value.isNotEmpty()) delay(5) }
        home.cancel()
    }

    private suspend fun eventually(isSo: () -> Boolean) = withTimeout(5_000) { while (!isSo()) delay(5) }

    @Test fun nothingIsStartedForWhoeverLooksUnderTheLock() = runBlocking {
        val home = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val locked = MutableStateFlow(true); val looking = MutableStateFlow(0)
        val told = CopyOnWriteArrayList<SharingCommand>()
        home.launch { YapRepository.untilLocked(locked, 0).command(looking).collect { told += it } }
        for (count in listOf(1, 0, 2, 0, 1)) { looking.value = count; delay(50) }
        assertEquals(listOf(SharingCommand.STOP_AND_RESET_REPLAY_CACHE), told.distinct())
        // Somebody is still looking when it's unlocked, and when it's locked again.
        locked.value = false
        eventually { told.last() == SharingCommand.START }
        locked.value = true
        eventually { told.last() == SharingCommand.STOP_AND_RESET_REPLAY_CACHE }
        assertEquals(1, told.count { it == SharingCommand.START })
        home.cancel()
    }

    @Test fun theLockTakesWhatWasHeardFromWhoeverIsLooking() = runBlocking {
        val home = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val locked = MutableStateFlow(true); val said = MutableStateFlow("the kettle is on"); val started = AtomicInteger()
        val heard = said.onStart { started.incrementAndGet() }.stateIn(home, YapRepository.untilLocked(locked), "")
        val seen = CopyOnWriteArrayList<String>()
        home.launch { heard.collect { seen += it } }
        delay(200)
        assertEquals(0 to listOf(""), started.get() to seen.toList())
        locked.value = false
        eventually { seen.last() == "the kettle is on" }
        locked.value = true
        eventually { seen.last() == "" && heard.value == "" }
        said.value = "said under the lock"
        delay(200)
        assertEquals(1 to listOf("", "the kettle is on", ""), started.get() to seen.toList())
        home.cancel()
    }

    @Test fun nobodyWaitsUnderTheLockForWhatWasHeard() = runBlocking {
        val repo = repository()
        repo.addTurn("the kettle is on", timestampMillis = now)
        assertEquals("the kettle is on", withTimeout(5_000) { repo.heardUnlessLocked() }!!.shown.single().text)
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        assertNull(withTimeout(5_000) { repo.heardUnlessLocked() })
        eventually { repo.heard.value === Overheard.NOT_YET }
        // Only the mark is there, as when the settings couldn't be written: locked all the same.
        repo.updateSettings { it.copy(privacyLockEnabled = false) }
        assertNotNull(withTimeout(5_000) { repo.heardUnlessLocked() })
        File(folder.root, "locked").createNewFile()
        assertNull(withTimeout(5_000) { repo.heardUnlessLocked() })
    }

    @Test fun whoeverWaitsIsLetGoWhenTheLockComesOn() = runBlocking {
        // Nothing here is ever worked out: only the lock can end this.
        val waiting = MutableStateFlow(Overheard.NOT_YET); val locked = MutableStateFlow(false)
        val answer = async(Dispatchers.Default) { YapRepository.unlessLocked(waiting, locked) { locked.value } }
        delay(200)
        assertFalse(answer.isCompleted)
        locked.value = true
        assertNull(withTimeout(5_000) { answer.await() })
    }

    @Test fun nothingHeardIsntTheSameAsNotYet() = runBlocking {
        val repo = repository()
        assertTrue(repo.heard.value === Overheard.NOT_YET)
        val worked = withTimeout(5_000) { repo.heard.first { it !== Overheard.NOT_YET } }
        assertTrue(worked.all.isEmpty())
        repo.addTurn("the kettle is on", timestampMillis = now)
        assertEquals("the kettle is on", withTimeout(5_000) { repo.heard.first { it.shown.isNotEmpty() } }.shown.single().text)
        repo.updateSettings { it.copy(privacyLockEnabled = true) }
        assertTrue(withTimeout(5_000) { repo.heard.first { it.all.isEmpty() } }.all.isEmpty())
    }

    // ---------- whose voice ----------

    @Test fun linesGivenToSomebodyKeepWhatTheyWereCalled() {
        val repo = repository()
        val line = repo.addTurn("words", speaker = "Speaker 2")
        repo.renameLines(setOf(line.id), "Ana", person = "a")
        assertEquals("Speaker 2" to "a", repo.turns.value.single().let { it.speaker to it.person })
        repo.movePerson("a", "b")
        assertEquals("b", repo.turns.value.single().person)
        repo.renameLines(setOf(line.id), "Ana")
        assertEquals("Ana" to null, repo.turns.value.single().let { it.speaker to it.person })
    }
}
