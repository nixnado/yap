package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TypingFixesTest {
    @Test fun marksGoUpAgainstTheWord() {
        for (mark in ".,!?;:)") assertTrue("$mark", TypingFixes.eatsSpace(mark))
        for (mark in "(-@#a1") assertFalse("$mark", TypingFixes.eatsSpace(mark))
    }

    @Test fun shiftLetGoTooLate() {
        assertEquals("The", TypingFixes.capitals("THe"))
        assertEquals("Hello", TypingFixes.capitals("HEllo"))
        assertEquals("Was", TypingFixes.capitals("WAs"))
        assertEquals("Don't", TypingFixes.capitals("DOn't"))
    }

    @Test fun capitalsThatAreMeantStay() {
        for (word in listOf("The", "the", "NASA", "TVs", "PCs", "MHz", "iPhone", "McDonalds", "PhD", "OK", "I", "A", "OAuth", "USA", "AI", "GitHub"))
            assertNull(word, TypingFixes.capitals(word))
        assertNull(TypingFixes.capitals("YAp") { it == "YAp" })
    }

    @Test fun capsLockTurnedRound() {
        assertEquals("The", TypingFixes.capitals("tHE", locked = true))
        assertNull("only a guess without the lock", TypingFixes.capitals("tHE"))
    }

    @Test fun casesGoRound() {
        assertEquals("Hello There", TypingFixes.nextCase("hello there"))
        assertEquals("HELLO THERE", TypingFixes.nextCase("Hello There"))
        assertEquals("hello there", TypingFixes.nextCase("HELLO THERE"))
        assertEquals("hello there", TypingFixes.nextCase("heLLo There"))
        assertEquals("123", TypingFixes.nextCase("123"))
    }

    @Test fun titlesLeaveSmallWordsSmall() {
        assertEquals("The Lord of the Rings", TypingFixes.titled("the lord of the rings"))
        assertEquals("What Are You Looking For", TypingFixes.titled("what are you looking for"))
        assertEquals("My iPhone Is Here", TypingFixes.titled("my iPhone is here"))
        assertEquals("(Hello) World", TypingFixes.titled("(hello) world"))
    }

    @Test fun wrappingGoesOnAndOff() {
        assertEquals(" *hi* ", TypingFixes.wrapped(" hi ", "*"))
        assertEquals("hi", TypingFixes.wrapped("*hi*", "*"))
        assertEquals("“hi”", TypingFixes.wrapped("hi", "“", "”"))
        assertEquals("  ", TypingFixes.wrapped("  ", "*"))
        assertEquals("*", TypingFixes.boldMark("com.whatsapp"))
        assertEquals("**", TypingFixes.boldMark("com.example.notes"))
    }

    @Test fun linesBecomePoints() {
        assertEquals("• milk\n• eggs", TypingFixes.bulleted("milk\neggs"))
        assertEquals("milk\neggs", TypingFixes.bulleted("• milk\n• eggs"))
        assertEquals("• milk\n\n• eggs", TypingFixes.bulleted("milk\n\neggs"))
    }

    @Test fun whatYouSaidAsAList() {
        assertEquals("• Call Ana\n• Book the table\n• Send Ben the photos", TypingFixes.asList("Call Ana, then book the table. And then send Ben the photos."))
        assertEquals("• Buy milk", TypingFixes.asList("Buy milk."))
        assertEquals("a comma alone isn't a new point", "• Milk, eggs and bread", TypingFixes.asList("Milk, eggs and bread."))
    }
}
