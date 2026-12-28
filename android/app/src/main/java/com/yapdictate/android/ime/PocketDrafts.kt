package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import java.io.File
import java.text.Normalizer
import java.util.UUID
import kotlin.math.abs

/** A message for later. [label] is who or what it's about, and all that a keyboard should show of it. */
@Serializable
data class PocketDraft(val id: String, val label: String, val text: String, val createdAtMillis: Long)

/**
 * Messages you've put by, to be dropped in later by typing two letters of who or what they're about.
 * You keep these yourself, so they're kept whatever is in them. A label
 * worked out here never has a number in it.
 */
internal class PocketDrafts(
    file: File,
    vault: Vault,
    locked: () -> Boolean,
    scope: CoroutineScope,
    disk: CoroutineDispatcher = Dispatchers.IO,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val own = SealedList(file, vault, PocketDraft.serializer(), locked, scope, disk, now) { all -> all.filterNot(::isOver) }

    init { refresh() }

    /** Newest first, and none while Yap is locked. Whoever is watching hears of a lock through [refresh]. */
    val drafts: StateFlow<List<PocketDraft>> get() { refresh(); return own.items }

    /** Privacy Lock went on or off, or the keyboard came up: lets go of them, or reads them again without those whose time is up. */
    fun refresh() {
        if (own.isOpen() && own.items.value.any(::isOver)) own.change { all -> all.filterNot(::isOver) }
    }

    /** Null when there's nothing in it, when Yap is locked, and when the pocket is full: none is thrown out to make room. */
    fun save(text: String, label: String? = null): PocketDraft? {
        refresh()
        val kept = text.trim().take(LONGEST).ifEmpty { return null }
        if (own.items.value.size >= MOST) return null
        val draft = PocketDraft(UUID.randomUUID().toString(), label?.let(PocketLabel::clean) ?: PocketLabel.of(kept), kept, now())
        return draft.takeIf { own.change { all -> listOf(draft) + all } }
    }

    /** The one that [typed], all there is of a message so far, is the beginning of: the first word of a label before the others, then the newest. */
    fun match(typed: String): PocketDraft? {
        val start = typed.trimStart()
        if (start.length !in FEWEST_LETTERS..PocketLabel.LONGEST || !start.all { it.isDigit() || Wording.isSpelling(it) }) return null
        val folded = PocketLabel.fold(start)
        return drafts.value.mapNotNull { draft ->
            // One with no name has nothing to be found by.
            val at = if (draft.label == PocketLabel.NONE) -1 else PocketLabel.wordsOf(draft.label).indexOfFirst { it.startsWith(folded) }
            if (at < 0) null else at.coerceAtMost(1) to draft
        }.minByOrNull { it.first }?.second
    }

    fun remove(id: String) { own.change { all -> all.filterNot { it.id == id } } }

    /** One from the future was kept before the clock was set back. */
    private fun isOver(draft: PocketDraft) = abs(now() - draft.createdAtMillis) >= KEEP_MS

    companion object {
        const val KEEP_MS = 7 * 24 * 60 * 60_000L
        const val MOST = 20
        private const val LONGEST = 4_000
        private const val FEWEST_LETTERS = 2
    }
}

/** Names a draft by one word of it: whom it's to, or what it's about. */
internal object PocketLabel {
    const val LONGEST = 24
    /** For one with no such word: nothing of it is shown then. */
    const val NONE = "Draft"

    private val greetings = setOf("hi", "hey", "hello", "dear", "morning", "thanks", "thank", "sorry", "ok", "okay")
    /** They begin sentences, or are in every message, and name nothing. */
    private val plain = Wording.words(
        """
        tell ask please today tomorrow tonight yesterday monday tuesday wednesday thursday friday saturday sunday what when
        where which who why how yes no not don't can't won't didn't isn't let let's going know need want think about because
        running good great back some more much here make come take send like get got see say said you're we're they're i've
        we've that's there's after before still maybe until again into over only than them could would should talk later soon
        everyone everybody something anything nothing with from this that these those it's your our their him his her she
        they we'll just very really also then there does did have has had will can may might been were the and but
        mr mrs ms dr prof
        """
    ).toSet()

    /** What you call it yourself, on one line and cut to what a chip shows. */
    fun clean(label: String): String? {
        val line = Wording.words(label.take(200)).joinToString(" ").ifEmpty { return null }
        return if (line.length > LONGEST) line.take(LONGEST - 1).trimEnd { it.isHighSurrogate() } + "…" else line
    }

    /** The name in a greeting, a name further on, or the longest word that says something. Never a number, and never all that it says. */
    fun of(text: String): String {
        val words = spelled(text)
        return if (words.size < 2) NONE else (name(words) ?: topic(words))?.let(::clean) ?: NONE
    }

    fun wordsOf(label: String): List<String> = fold(label).split(notWord).filter { it.isNotEmpty() }

    /** Without capitals and accents: "jos" finds José. */
    fun fold(text: String): String = accents.replace(Normalizer.normalize(text, Normalizer.Form.NFKD), "").lowercase()

    private val accents = Regex("""\p{Mn}+""")
    private val notWord = Regex("""[^\p{L}\p{M}\p{N}]+""")

    private class Spelled(val text: String, val beginsSentence: Boolean) {
        val key = fold(text).replace('’', '\'')
    }

    /** The words that are all letters, so no code, amount or address is ever among them. */
    private fun spelled(text: String): List<Spelled> {
        val found = ArrayList<Spelled>()
        var begins = true
        for (piece in Wording.words(text.take(1_000))) {
            val bare = piece.trim { !it.isDigit() && !Wording.isSpelling(it) }
            if (bare.isNotEmpty() && bare.all { Wording.isSpelling(it) || it in "'’-" }) found += Spelled(bare, begins)
            begins = piece.last() in ".!?…" && !Wording.isAbbreviation(piece)
        }
        return found
    }

    private fun name(words: List<Spelled>): String? =
        (words[1].takeIf { words[0].key in greetings && isName(it) } ?: words.firstOrNull { !it.beginsSentence && isName(it) })
            ?.text?.removeSuffix("'s")?.removeSuffix("’s")

    /** "I'll", "they'd" and "wasn't" are about nobody. */
    private fun says(word: Spelled) = word.key !in plain && word.key !in greetings && !shortened.containsMatchIn(word.key)
    private val shortened = Regex("""(?:n't|'(?:ll|re|ve|d|m))$""")

    private fun isName(word: Spelled) = word.text.first().isUpperCase() && word.text.drop(1).any { it.isLowerCase() } &&
        says(word)

    /** Long words say more, and the first of them is what it's about. */
    private fun topic(words: List<Spelled>): String? =
        words.filter { it.key.length >= 4 && says(it) }.maxByOrNull { it.text.length }?.text
}
