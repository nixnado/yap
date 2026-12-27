package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class FacesTest {
    @get:Rule val folder = TemporaryFolder()
    private val vault = Vault { SecretKeySpec(ByteArray(32) { it.toByte() }, "AES") }
    private fun faces() = Faces(folder.root, vault, CoroutineScope(Dispatchers.Unconfined), Dispatchers.Unconfined)
    private val file get() = File(folder.root, "faces.sealed")
    private val green = ChatLink("green", "1", "Ana")
    private val photo = ChatLink("photo", "2", "ana.b")
    private val ana = YapPerson(id = "a", name = "Ana", chats = listOf(green, photo))
    private val image = "a picture of someone".toByteArray()

    @Test fun aPictureIsThereNextTimeAndCantBeRead() {
        faces().put(green, image) { true }
        assertArrayEquals(image, faces().all.value.of(ana, "green")!!.image)
        val raw = file.readBytes().toString(Charsets.ISO_8859_1)
        assertFalse("picture" in raw || "green" in raw || java.util.Base64.getEncoder().encodeToString(image) in raw)
    }

    @Test fun nobodysPictureIsKept() {
        val faces = faces()
        faces.put(green, image) { false }
        assertTrue(faces.all.value.isEmpty())
        assertFalse(file.exists())
    }

    @Test fun eachAppHasItsOwnAndStandsInForTheOther() {
        val faces = faces()
        faces.put(green, image) { true }
        assertArrayEquals("the only one there is", image, faces.all.value.of(ana, "photo")!!.image)
        faces.put(photo, byteArrayOf(1, 2)) { true }
        assertArrayEquals(byteArrayOf(1, 2), faces.all.value.of(ana, "photo")!!.image)
        assertArrayEquals(image, faces.all.value.of(ana, "green")!!.image)
        assertNull(faces.all.value.of(YapPerson(id = "b", name = "Ben"), "green"))
    }

    @Test fun itGoesWithTheChatOrThePerson() {
        val faces = faces()
        faces.put(green, image) { true }
        faces.put(photo, image) { true }
        faces.keepOnly(listOf(ana.copy(chats = listOf(photo))))
        assertEquals(setOf(photo.id), faces().all.value.keys)
        faces.keepOnly(emptyList())
        assertFalse(file.exists())
        assertTrue(faces().all.value.isEmpty())
    }

    @Test fun theSamePictureIsntWrittenAgain() {
        val faces = faces()
        faces.put(green, image) { true }
        val before = file.readBytes()
        faces.put(green, image.copyOf()) { true }
        assertArrayEquals(before, file.readBytes())
        faces.put(green, ByteArray(300_000)) { true }
        assertArrayEquals("too big to be one", before, file.readBytes())
    }

    @Test fun aDamagedFileIsJustNoPictures() {
        faces().put(green, image) { true }
        file.writeBytes(ByteArray(80))
        val again = faces()
        assertTrue(again.all.value.isEmpty())
        again.put(green, image) { true }
        assertEquals(1, faces().all.value.size)
    }
}
