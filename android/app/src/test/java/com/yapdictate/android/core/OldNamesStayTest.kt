package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Yap became alo in everything a person reads. What devices say to each other, and what's on the
 * phone already, kept the old name: changing one of these loses pairings or data. They're written
 * out here on purpose, and not taken from the code. See "The Name" in CONTRIBUTING.md.
 */
class OldNamesStayTest {
    private fun source(path: String) = File("src/main/java/com/yapdictate/android/$path").readText()

    /** What `YapPhoneSyncE2EE.swift` on the Mac looks for, letter by letter. */
    @Test fun theMacStillKnowsWhatItsAsked() {
        val header = source("core/SealedSync.kt")
        for (word in listOf("\"Yap-E2EE\"", "\"x-yap-e2ee\"", "\"yap.phone-sync.e2ee.v2\"", "\"/v1/e2ee\"")) assertTrue(word, word in header)
        assertEquals(setOf("x-yap-peer", "x-yap-app-version", "x-yap-sync-version"), SYNC_VERSION_HEADERS.keys)
        assertEquals("_yap-sync._tcp.", YAP_SYNC_SERVICE_TYPE)
        assertTrue(YapSyncPing(app = "yap").isYap)
        val pairing = source("core/SealedPairing.kt")
        for (word in listOf("\"yap.phone-sync.pair.v2\"", "\"yap-pair-v2-mac\"", "\"yap-pair-v2-client\"", "\"yap-pair-v2-sas\"")) assertTrue(word, word in pairing)
        assertTrue("\"yap.ghost.v1\"" in source("ghost/GhostFrame.kt"))
        // An alo ID was a Yapper ID, and is one still to every iPhone and Mac.
        assertTrue("\"yap.yapper-id.v1\"" in source("yapper/YapperKeys.kt"))
        assertTrue("\"/v1/sync/yapper-id\"" in source("yapper/YapperHandoff.kt"))
        assertTrue("\"yap-recovery-1:\"" in source("yapper/YapperRecovery.kt"))
        assertTrue("\"yap.mesh.v1\"" in source("mesh/MeshWire.kt"))
        assertTrue("\"_yap-mesh._tcp\"" in source("mesh/MeshNearby.kt"))
    }

    @Test fun whatsOnThePhoneIsStillFound() {
        assertTrue("the key that opens everything sealed", "\"yap-people\"" in source("core/Vault.kt"))
        assertTrue("\"yap_store/people\"" in source("YapApplication.kt"))
        assertTrue("applicationId = \"com.yapdictate.android\"" in File("build.gradle.kts").readText())
    }

    /** No name in the code is a mix of the two: that's a rename gone too far. */
    @Test fun nothingBetweenDevicesIsCalledAlo() {
        val wire = Regex("\"(?:x-)?alo[-._:/][^\" ]*\"", RegexOption.IGNORE_CASE)
        // Raj's site has moved to the new name, and links to an alo ID lead there.
        val site = "\"alo.raj.how\""
        val found = File("src/main/java").walk().filter { it.extension == "kt" }.flatMap { f -> wire.findAll(f.readText()).filter { it.value != site }.map { "${f.name}: ${it.value}" } }.toList()
        assertEquals(emptyList<String>(), found)
    }
}
