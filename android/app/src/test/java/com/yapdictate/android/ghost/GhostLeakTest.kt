package com.yapdictate.android.ghost

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Where Ghost Mode may reach, read from the sources. */
class GhostLeakTest {
    private val sources = listOf("src/main/java", "src/android").map { File(it, "com/yapdictate/android/ghost") }
        .flatMap { it.listFiles().orEmpty().toList() }.associate { it.name to it.readText() }

    @Test fun nothingAboutItIsLogged() {
        assertTrue("${sources.keys}", sources.size >= 8)
        for ((name, source) in sources) for (call in listOf("Log.", "println(", "printStackTrace")) assertFalse("$name: $call", call in source)
    }

    @Test fun oneFileKnowsOfBluetooth() {
        assertEquals(setOf("GhostBluetooth.kt"), sources.filterValues { "import android." in it }.keys)
    }

    /** One service that is everybody's is all there is in an advertisement. */
    @Test fun nothingOnTheAirIsAboutThisPhone() {
        val bluetooth = sources.getValue("GhostBluetooth.kt")
        assertEquals(2, bluetooth.split("AdvertiseData.Builder()").size)
        assertTrue("AdvertiseData.Builder().addServiceUuid(SERVICE).setIncludeDeviceName(false).setIncludeTxPowerLevel(false).build()" in bluetooth)
        for (word in listOf(".name", "addServiceData", "addManufacturerData", "Build.MODEL", "ANDROID_ID", ".alias")) assertFalse(word, word in bluetooth)
    }
}
