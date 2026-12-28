package com.yapdictate.android.camera

import org.junit.Assert.assertEquals
import org.junit.Test

class ReadWordsTest {
    @Test fun `lines that only end where the paper did are one again`() = assertEquals(
        "The late show begins at seven, and the doors are open from half past six on.\n\nBring a coat",
        ReadWords.tidy(listOf(listOf("The late show begins at seven, and", "the doors are open from half past", "six on."), listOf("Bring a coat")))
    )
    @Test fun `long lines that each say something of their own stay apart`() = assertEquals(
        "Friday, doors open at half past six\nTwo tickets for the price of one if you come before seven. And I'll be there",
        ReadWords.tidy(listOf(listOf("Friday, doors open at half past six", "Two tickets for the price of one if", "you come before seven. And", "I'll be there")))
    )
    @Test fun `a list stays a list`() = assertEquals("Milk\nEggs\nBread", ReadWords.tidy(listOf(listOf("Milk", " Eggs", "", "Bread"))))
    @Test fun `a word cut in two is whole again`() = assertEquals("We are looking forward to the performance of the late show", ReadWords.tidy(listOf(listOf("We are looking forward to the perform-", "ance of the late show"))))
    @Test fun `nothing is nothing`() = assertEquals("", ReadWords.tidy(listOf(listOf(" "), emptyList())))
}
