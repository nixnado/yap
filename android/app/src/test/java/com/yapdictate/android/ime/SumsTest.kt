package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import kotlin.random.Random

class SumsTest {
    @Test fun sums() {
        val sums = mapOf(
            "245*18=" to "4410", "(1400+320)/4=" to "430", "15% of 240=" to "36", "2+3*4=" to "14", "(2+3)*4=" to "20",
            "10/4=" to "2.5", "7×6=" to "42", "9÷3=" to "3", "-5+2=" to "-3", "2*-3=" to "-6", "0.1+0.2=" to "0.3",
            "1,400+320=" to "1720", "1,234,567*2=" to "2469134", "10-4-3=" to "3", "100/10/5=" to "2", "1/3=" to "0.3333333333",
            ".5*4=" to "2", "12.50 * 3 =" to "37.5", "10% OF (100+50)=" to "15", "5−8=" to "-3", "50% of 10% of 200=" to "10",
            "100+15% of 240=" to "136", "1.1*1.1=" to "1.21", "4.35*100=" to "435", "-5*0=" to "0",
        )
        for ((sum, answer) in sums) assertEquals(sum, answer, Sums.answer(sum))
    }

    @Test fun atTheEndOfASentence() {
        val texts = mapOf(
            "Total is 245*18=" to "4410", "that makes (12+8)*2 = " to "40", "tip: 15% of 240=" to "36",
            "I paid $5, so 3*4=" to "12", "line one\n6*7=" to "42", "- 2*3=" to "6", "👍3*2=" to "6",
        )
        for ((text, answer) in texts) assertEquals(text, answer, Sums.answer(text))
    }

    @Test fun whatIsNoSum() {
        for (text in listOf(
            "", "=", "5=", "x=", "a=5", "x5*3=", "1+=", "245*18", "hello=", "+=", "5==", "a==", "(3=", "of 5=",
            "3*4=5", "url?q=1*2=", "v1.2.3=", "1 2*3=", "½3*2=", "half of 5*2=x",
            // A date, a phone number, a version, a range: nobody asked.
            "12/25/2026", "2026-12-25", "555-0100", "+1 (555) 010-0100", "1.2.3", "10-12", "9-5 ", "5*3", "1.2.3=", "5=5",
        )) assertNull(text, Sums.answer(text))
    }

    @Test fun nothingTypedCanBreakIt() {
        for (text in listOf(
            "1/0", "0/0", "1/(2-2)", "5% of", "%", "5%", "200+10%", "()", "((", "1..2", "1.2.3", ".", ",", "1,40+1",
            "9999999999999999*2", "999999999999*999999999999", "1,,000", "2**3", "*3", "3*", "NaN", "inf+1", "1e999",
            "9".repeat(110), "(".repeat(60) + "1" + ")".repeat(59), "(".repeat(5_000) + "1" + ")".repeat(5_000),
            "-".repeat(5_000) + "1", "1+".repeat(5_000) + "1", "٣*٣", "½*2",
        )) {
            assertNull(text.take(40), Sums.workOut(text)?.let(Sums::written))
            assertNull(text.take(40), Sums.answer("$text="))
        }
        assertNull("too small to show", Sums.answer("0.00001*0.0000001="))
        assertEquals(7.0, Sums.workOut("(".repeat(20) + "7" + ")".repeat(20))!!, 0.0)
        assertNotNull("as long as it gets", Sums.answer("1+".repeat(59) + "1="))
        assertNull("its beginning is out of sight", Sums.answer(("1+".repeat(200) + "1=").takeLast(Sums.WINDOW)))
        val random = Random(11)
        val keys = "0123456789+-*/×÷%(). ,of="
        repeat(4_000) {
            val text = String(CharArray(24) { keys[random.nextInt(keys.length)] })
            Sums.answer("$text=")?.let { assertNotNull(text, it.toDoubleOrNull()) }
        }
    }
}
