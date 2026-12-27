package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class PocketDraftsTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1_800_000_000_000L
    private var locked = false
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private val file get() = File(folder.root, "pocket.sealed")
    private fun pocket() = PocketDrafts(file, vault, { locked }, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined) { now }
    private fun PocketDrafts.labels() = drafts.value.map { it.label }

    @Test fun aLabelIsAWordAndNeverTheDraft() {
        val expected = mapOf(
            "Hi Mia, I can't make it tonight." to "Mia", "Please tell Ben's team we are late" to "Ben", "I spoke to Ana today" to "Ana", "Dear Ms. Mia, thank you for the offer" to "Mia",
            "the landlord wants the deposit back" to "landlord", "Hey, the boiler is broken" to "boiler", "Tomorrow I'll be out" to PocketLabel.NONE,
            "Divorce" to PocketLabel.NONE, "on my way" to PocketLabel.NONE, "555 0100" to PocketLabel.NONE, "Yes" to PocketLabel.NONE,
        )
        for ((text, label) in expected) assertEquals(text, label, PocketLabel.of(text))
        for (text in listOf("Password1234 is it", "the code is 4821")) assertFalse(text, PocketLabel.of(text).any { it.isDigit() })
    }

    @Test fun yourOwnLabelIsKeptOnOneLine() {
        val pocket = pocket()
        assertEquals("two lines", pocket.save("Hi Mia", "  two\nlines ")!!.label)
        assertEquals("with nothing in it, it's worked out", "Mia", pocket.save("Hi Mia", " \n")!!.label)
        assertTrue(pocket.save("Hi Mia", "x".repeat(90))!!.label.length <= PocketLabel.LONGEST)
        assertNull(pocket.save(" \n "))
    }

    @Test fun twoLettersFindADraft() {
        val pocket = pocket()
        pocket.save("Hi Mia, running late.")
        now += 1_000
        pocket.save("Hi José, the invoice is on its way.")
        now += 1_000
        pocket.save("See you there", "Dinner with Ben")
        now += 1_000
        pocket.save("on my way")
        assertEquals("Mia", pocket.match("mi")?.label)
        assertEquals("Mia", pocket.match(" MIA")?.label)
        assertEquals("José", pocket.match("jos")?.label)
        assertEquals("any word of a label", "Dinner with Ben", pocket.match("be")?.label)
        for (typed in listOf("", "m", "mi ", "ok mi", "mix", "a@mi", "m1", "a".repeat(60), "dr")) assertNull(typed, pocket.match(typed))
    }

    @Test fun theFirstWordOfALabelAndTheNewestComeFirst() {
        val pocket = pocket()
        val old = pocket.save("one two", "Ben")!!
        now += 1_000
        val new = pocket.save("three four", "Ben at work")!!
        now += 1_000
        pocket.save("five six", "Dinner with Ben")
        assertEquals(new.id, pocket.match("ben")?.id)
        pocket.remove(new.id)
        assertEquals(old.id, pocket.match("ben")?.id)
        pocket.remove(old.id)
        assertEquals("Dinner with Ben", pocket.match("ben")?.label)
    }

    @Test fun theyAreThereNextTimeNewestFirstAndSealed() {
        pocket().save("Hi Mia, see you")
        now += 1_000
        pocket().save("Hi Ben, see you")
        assertEquals(listOf("Ben", "Mia"), pocket().labels())
        assertFalse("Mia" in file.readText(Charsets.ISO_8859_1))
    }

    @Test fun afterAWeekTheyGo() {
        val pocket = pocket()
        pocket.save("Hi Mia, see you")
        now += PocketDrafts.KEEP_MS - 1
        pocket.save("Hi Ben, see you")
        assertEquals(listOf("Ben", "Mia"), pocket.labels())
        now += 1
        assertNull(pocket.match("mi"))
        assertEquals(listOf("Ben"), pocket.labels())
        assertFalse("off the disk as well", "Mia" in String(vault.read(file)!!))
        now += PocketDrafts.KEEP_MS
        assertEquals("also when it's only read then", emptyList<String>(), pocket().labels())
        assertEquals("[]", String(vault.read(file)!!))
    }

    @Test fun aFullPocketThrowsNothingOut() {
        val pocket = pocket()
        repeat(PocketDrafts.MOST) { assertNotNull(pocket.save("Hi Mia, number $it")) }
        assertNull(pocket.save("one too many"))
        assertEquals(PocketDrafts.MOST, pocket.drafts.value.size)
    }

    @Test fun underPrivacyLockThePocketIsShut() {
        val pocket = pocket()
        pocket.save("Hi Mia, see you")
        val watched = pocket.drafts
        val saved = file.readBytes()
        locked = true
        pocket.refresh()
        assertEquals("whoever was watching sees them go", 0, watched.value.size)
        assertNull(pocket.match("mi"))
        assertNull(pocket.save("Hi Ben, see you"))
        assertEquals(0, pocket().drafts.value.size)
        assertTrue(saved.contentEquals(file.readBytes()))
        locked = false
        assertEquals(listOf("Mia"), pocket.labels())
    }

    @Test fun aFileThatCantBeReadIsSetAside() {
        file.writeBytes(ByteArray(64) { 7 })
        val pocket = pocket()
        pocket.save("Hi Mia, see you")
        assertTrue(ByteArray(64) { 7 }.contentEquals(folder.root.listFiles()!!.single { "unreadable" in it.name }.readBytes()))
        assertEquals(listOf("Mia"), pocket().labels())
    }
}
