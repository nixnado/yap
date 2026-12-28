package com.yapdictate.android.core

import com.yapdictate.android.ui.screens.SettingsPage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneOffset

class SettingsIndexTest {
    private fun titles(query: String) = SettingsIndex.find(query).map { it.title }

    @Test fun everyEntryLeadsSomewhere() {
        for (e in SettingsIndex.entries) assertTrue(e.title, e.trick != null || SettingsPage.entries.any { it.name == e.page })
        for (news in WhatsNew.editions.flatMap { it.news }) news.page?.let { page -> assertTrue(news.title, SettingsPage.entries.any { it.name == page }) }
    }

    @Test fun itFindsThingsByWhatPeopleCallThem() {
        assertEquals("Privacy Lock", titles("privacy").first())
        assertTrue("Haptics" in titles("vibration"))
        assertTrue("Letter layout" in titles("azer"))
        assertTrue("Glide typing" in titles("swipe"))
        assertTrue("Delete dictations" in titles("clear history"))
        assertEquals(emptyList<String>(), titles("zebra"))
        assertEquals(emptyList<String>(), titles(" "))
    }

    @Test fun theExportHasEverythingInOrder() {
        val text = Export.history(
            listOf(YapDictationItem(formattedText = "second", createdAtMillis = 2_000), YapDictationItem(formattedText = "first\nof two lines", createdAtMillis = 1_000)),
            listOf(YapTranscriptTurn(speaker = "Kim", text = "hello", timestampMillis = 5_000)), ZoneOffset.UTC
        )
        assertTrue(text.indexOf("second") < text.indexOf("first\n  of two lines"))
        assertTrue("Kim: hello" in text)
        assertTrue("None." in Export.history(emptyList(), emptyList()))
    }
}
