package com.yapdictate.android.service

import com.yapdictate.android.core.YapRepository
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** Nothing that somebody wrote is put on the screen once Privacy Lock is on, however late the lock came. */
class NearNoticeTest {
    @get:Rule val folder = TemporaryFolder()
    private val repo by lazy { YapRepository(folder.root) { 1_800_000_000_000L } }
    private fun lock(on: Boolean) = repo.updateSettings { it.copy(privacyLockEnabled = on) }
    private var posted = 0

    @After fun end() { NearNotice.takeUp() }

    @Test fun itsPostedWhileTheLockIsOff() {
        assertTrue(NearNotice.post(repo.openCapture()!!, "ben") { posted++ })
        assertEquals(1 to setOf("ben"), posted to NearNotice.takeUp())
        assertEquals("each is taken down once", emptySet<String>(), NearNotice.takeUp())
    }

    @Test fun aLockThatCameSinceTheMessageDidEndsIt() {
        val pass = repo.openCapture()!!
        lock(true)
        assertFalse(NearNotice.post(pass, "ben") { posted++ })
        assertNull("and none is given out", repo.openCapture())
        lock(false)
        assertFalse("also when it's off again", NearNotice.post(pass, "ben") { posted++ })
        assertEquals(0 to emptySet<String>(), posted to NearNotice.takeUp())
        assertTrue("what comes after that is shown", NearNotice.post(repo.openCapture()!!, "ben") { posted++ })
    }

    @Test fun theLockIsAskedForAsItsOnTheDisk() {
        val pass = repo.openCapture()!!
        File(folder.root, "locked").createNewFile()
        assertFalse(repo.settings.value.privacyLockEnabled)
        assertFalse(NearNotice.post(pass, "ben") { posted++ })
        assertEquals(0, posted)
    }

    /** Either it's up before the lock is on, and then it's among those that are taken down, or it's never up. */
    @Test fun theLockCantComeOnHalfwayThrough() {
        val pass = repo.openCapture()!!; val isPosting = CountDownLatch(1); val goOn = CountDownLatch(1)
        val order = java.util.concurrent.CopyOnWriteArrayList<String>()
        val poster = thread { NearNotice.post(pass, "ben") { isPosting.countDown(); goOn.await(5, TimeUnit.SECONDS); order += "posted" } }
        assertTrue(isPosting.await(5, TimeUnit.SECONDS))
        val locker = thread { lock(true); order += "locked"; order += NearNotice.takeUp() }
        locker.join(200)
        assertEquals("the lock waits for it", emptyList<String>(), order)
        goOn.countDown(); poster.join(5_000); locker.join(5_000)
        assertEquals(listOf("posted", "locked", "ben"), order)
    }
}
