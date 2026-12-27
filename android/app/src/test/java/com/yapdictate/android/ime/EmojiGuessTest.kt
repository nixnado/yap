package com.yapdictate.android.ime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class EmojiGuessTest {
    private fun first(text: String) = EmojiGuess.after(text).firstOrNull()

    @Test fun theTableIsWhole() {
        val known = EmojiCatalogFile.emoji
        for ((words, emoji) in EmojiGuess.always + EmojiGuess.whenAlone) {
            assertTrue(words, emoji.size in 1..3 && emoji.toSet().size == emoji.size)
            assertTrue(words, words == words.lowercase().trim() && words.split(' ').size <= 3)
            for (one in emoji) assertTrue("$words: $one", one in known)
        }
        assertTrue(EmojiGuess.always.size > 400)
        assertEquals(emptySet<String>(), EmojiGuess.always.keys intersect EmojiGuess.whenAlone.keys)
    }

    @Test fun whatPeopleMean() {
        val expected = mapOf(
            "haha" to "😂", "so LOL " to "😂", "Thanks" to "🙏", "congrats" to "🎉", "I love you" to "❤️", "need coffee" to "☕", "on fire" to "🔥",
            "so happy birthday " to "🎂", "you’re welcome" to "😊", "let's get pizza" to "🍕", "good night" to "😴", "ok" to "👍", "Yes " to "👍", "Oh, great" to "👍", "ok, see you" to "👋",
        )
        for ((text, emoji) in expected) assertEquals(text, emoji, first(text))
    }

    @Test fun mostWordsHaveNone() {
        for (text in listOf(
            "", "   ", "fire.", "#fire", "3fire", "x.love", "qwxz", "fire 4", "the", "I work", "come here", "a new", "the time", "I think", "never", "book",
            "please check", "wait", "that's a great", "a nice", "is it ok", "I have no", "I'd love", "are you sure", "pretty cool", "this morning", "it's late", "I'm done", "can't wait to see you",
        )) assertEquals(text, emptyList<String>(), EmojiGuess.after(text))
    }

    @Test fun notWhatIsSaidNotToBe() {
        for (text in listOf("not tired", "no coffee", "it isn't funny", "don't cry", "never scared")) assertEquals(text, emptyList<String>(), EmojiGuess.after(text))
    }

    @Test fun onlyTheLineYouAreOnCounts() {
        assertEquals(emptyList<String>(), EmojiGuess.after("happy\nbirthday\n"))
        assertEquals("👍", first("see you\nok"))
        assertEquals("🎂", first("x".repeat(5_000) + " happy birthday"))
    }

    private object EmojiCatalogFile {
        val emoji = File("src/main/assets/emoji/emoji.txt").readLines().filter { it.count { c -> c == '|' } >= 4 }.map { it.substringBefore('|') }.toSet()
    }
}
