package com.yapdictate.android.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CodesTest {
    @Test fun `an address says where it really leads`() {
        assertEquals("Open example.com", Code.of("https://www.example.com/menu?table=4")!!.label)
        // What's before the @ isn't where it goes.
        assertEquals("evil.example", (Code.of("https://bank.example@evil.example/pay") as Code.Web).host)
        assertTrue(Code.of("http://nowhere") is Code.Words)
        assertTrue(Code.of("javascript:alert(1)") is Code.Words)
        assertTrue(Code.of("intent://x#Intent;scheme=http;end") is Code.Words)
    }

    @Test fun `a payment says who to`() {
        assertEquals("Pay Late Show", Code.of("upi://pay?pa=show@bank&pn=Late%20Show&am=20")!!.label)
        assertEquals("show@bank", (Code.of("upi://pay?pa=show%40bank") as Code.Pay).to)
        assertEquals("Pay", Code.of("upi://pay")!!.label)
    }

    @Test fun `a network's name and password, with what was escaped`() {
        assertEquals(Code.Wifi("WIFI:S:The \\;Late\\; Show;T:WPA;P:a\\:b\\\\c;;", "The ;Late; Show", "a:b\\c"), Code.of("WIFI:S:The \\;Late\\; Show;T:WPA;P:a\\:b\\\\c;;"))
        assertNull((Code.of("WIFI:T:nopass;S:Open;P:;;") as Code.Wifi).password)
        assertTrue(Code.of("WIFI:T:WPA;;") is Code.Words)
    }

    @Test fun `the rest is words`() {
        assertEquals("Copy “Table four”", Code.of(" Table\nfour ")!!.label)
        assertNull(Code.of("  "))
        assertNull(Code.of(null))
    }
}
