package com.yapdictate.android.ime

import androidx.compose.ui.geometry.Offset
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlin.math.abs

/**
 * Where the letters are. Saved under the iPhone's names. The top row always has ten keys, with a mark
 * where a layout has fewer letters, and one row is letters from end to end.
 */
@Serializable
enum class LetterLayout(val title: String, vararg keys: String) {
    @SerialName("qwerty") QWERTY("QWERTY", "qwertyuiop", "asdfghjkl", "zxcvbnm"),
    @SerialName("azerty") AZERTY("AZERTY", "azertyuiop", "qsdfghjklm", "wxcvbn'"),
    @SerialName("qwertz") QWERTZ("QWERTZ", "qwertzuiop", "asdfghjkl", "yxcvbnm"),
    @SerialName("dvorak") DVORAK("Dvorak", "',.pyfgcrl", "aoeuidhtns", "qjkxbmwvz"),
    @SerialName("colemakDH") COLEMAK_DH("Colemak-DH", "qwfpbjluy'", "arstgmneio", "zxcdvkh"),
    @SerialName("workman") WORKMAN("Workman", "qdrwbjfup'", "ashtgyneoi", "zxmcvkl");

    val rows: List<String> = keys.toList()

    // ---------- where the keys are ----------

    /** The weight of what's at either end of a row, where a letter's is 1: nothing, a little air, or Shift and Delete. */
    fun edge(row: Int): Float = when {
        row == 2 -> 1.45f
        row == 1 && rows[1].length < 10 -> 0.45f
        else -> 0f
    }

    /** The middle of every key, marks too, in key widths from the left. [down] is from one row to the next. */
    fun centers(down: Float = 1f): Map<Char, Offset> = buildMap {
        rows.forEachIndexed { r, row ->
            val width = 10 / (row.length + 2 * edge(r))
            row.forEachIndexed { i, c -> put(c, Offset((edge(r) + i + 0.5f) * width, r * down)) }
        }
    }

    private val near: Map<Char, Set<Char>> by lazy {
        val letters = centers().filterKeys { it.isLetter() }
        letters.mapValues { (c, at) -> letters.filter { (o, p) -> o != c && abs(p.y - at.y) <= 1f && abs(p.x - at.x) <= 1.1f }.keys }
    }

    /** The letters a finger meant for [key] may slip to. Never a mark. */
    fun neighbors(key: Char): Set<Char> = near[key] ?: emptySet()

    /**
     * From the middle of one key to the middle of the next, by the [centers] on the screen. Across the
     * row that's all letters, so keys that have been resized still average out.
     */
    fun pitch(centers: Map<Char, Offset>): Float? {
        val row = rows.first { it.length == 10 && it.all(Char::isLetter) }
        val from = centers[row.first()] ?: return null
        val to = centers[row.last()] ?: return null
        return ((to.x - from.x) / (row.length - 1)).takeIf { it > 0f }
    }

    // ---------- what else is on them ----------

    private val places: Map<Char, Pair<Int, Int>> = buildMap { rows.forEachIndexed { r, row -> row.forEachIndexed { i, c -> put(c, r to i) } } }

    private fun sign(on: List<String>, key: Char): String? =
        places[key]?.let { (row, column) -> on[row].getOrNull(column) }?.takeIf { it != ' ' }?.toString()

    /** The digit over [key], by where it is. */
    fun digit(key: Char): String? = if (places[key]?.first == 0) flick(key) else null

    /** What flicking [key] down types. The signs stay where they are, whichever letters are on them. */
    fun flick(key: Char): String? = sign(FLICKS, key)

    /** [KeyAlternates.of] for this layout: accents go with the letter, digits and signs with the place. */
    fun held(key: Char, upper: Boolean = false): List<String> {
        val all = KeyAlternates.of(key, upper)
        if (key !in places) return all
        val own = if (key.isLetter()) all.filter { it[0].isLetter() } else all
        // Never nothing: a letter with none of these has the sign it's flicked for.
        return (listOfNotNull(digit(key)) + own + listOfNotNull(sign(HOLDS, key))).ifEmpty { listOfNotNull(flick(key)) }
    }
}

// Out here, as with a private companion the layouts would be saved under their Kotlin names.
private val FLICKS = listOf("1234567890", "@#$&*()'\"%", "!?/:;-+=_")
private val HOLDS = listOf("", "  $&-+()", " * :; ?")
