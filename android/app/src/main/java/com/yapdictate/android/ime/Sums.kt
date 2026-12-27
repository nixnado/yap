package com.yapdictate.android.ime

import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.round

/**
 * Works out a sum you've just typed: `245*18=`, `(1400+320)/4=`, `15% of 240=`. It only answers to
 * the `=` at the end, so a date, a phone number or a version is left alone, and it says nothing where
 * it can't be sure: a division by zero, half a sum, an answer too long to be shown exactly.
 */
internal object Sums {
    /** How much of the text before the cursor [answer] needs, to tell a long sum from the end of a longer one. */
    const val WINDOW = 160
    private const val LONGEST = 120
    /** How deep brackets and signs may go. */
    private const val DEEPEST = 24
    private const val TOO_MUCH = 1e15
    private const val SIGNS = "+-−*×/÷%"

    /** The answer to the sum [before] ends in, to go in right behind its `=`. */
    fun answer(before: String): String? {
        val text = before.trimEnd(' ')
        if (!text.endsWith('=')) return null
        return sumAtEnd(text.dropLast(1))?.let(::workOut)?.let(::written)
    }

    private fun sumAtEnd(text: String): String? {
        var start = text.length
        while (start > 0 && text.length - start <= LONGEST) {
            val c = text[start - 1]
            start -= when {
                c in '0'..'9' || c in SIGNS || c in "(). ," -> 1
                text.startsWith(" of ", start - 3, ignoreCase = true) -> 2
                else -> break
            }
        }
        if (text.length - start > LONGEST) return null
        var sum = text.substring(start)
        // Words may lead up to it, a space apart. The "5*3" in "x5*3" is part of something else.
        if (start > 0 && !sum.startsWith(' ') && text[start - 1].let { it.category.code[0] in "LNM" || it in "_=.@#$" }) return null
        sum = sum.trimStart(' ')
        // "- 2*3" is an item in a list. "-2*3" is minus six.
        if (sum.length > 1 && sum[0] in "-*+" && sum[1] == ' ') sum = sum.drop(2)
        return sum.takeIf { it.drop(1).any { c -> c in SIGNS } }
    }

    internal fun workOut(sum: String): Double? = if (sum.length > LONGEST) null else Reader(sum).all()

    /** As you'd type it: no exponent, nothing between the thousands, and no trace of binary rounding. */
    internal fun written(value: Double): String? {
        // Never true of what isn't a number, either.
        if (!(abs(value) < TOO_MUCH)) return null
        if (value == round(value)) return value.toLong().toString()
        // Twelve digits in all, those before the point first.
        val whole = log10(abs(value).coerceAtLeast(1.0)).toInt() + 1
        val shown = BigDecimal(value).setScale((12 - whole).coerceIn(0, 10), RoundingMode.HALF_EVEN).stripTrailingZeros()
        // Too small to show: "0" would be wrong.
        return if (shown.signum() == 0) null else shown.toPlainString()
    }

    /** Reads a sum from left to right, times before plus. Null for whatever isn't one. */
    private class Reader(private val text: String) {
        private var at = 0
        private var depth = 0

        fun all(): Double? = sum()?.takeIf { next() == null }

        private fun next(): Char? {
            while (at < text.length && text[at].isWhitespace()) at++
            return text.getOrNull(at)
        }

        private fun sum(): Double? {
            var value = product() ?: return null
            while (true) {
                val sign = next()?.takeIf { it in "+-−" } ?: return value
                at++
                val more = product() ?: return null
                if (sign == '+') value += more else value -= more
            }
        }

        private fun product(): Double? {
            var value = factor() ?: return null
            while (true) {
                val sign = next()?.takeIf { it in "*×/÷" } ?: return value
                at++
                val by = factor() ?: return null
                if (sign in "*×") value *= by else if (by == 0.0) return null else value /= by
            }
        }

        private fun factor(): Double? {
            if (++depth > DEEPEST) return null
            val value = when (next()) {
                '-', '−' -> { at++; factor()?.let { -it } }
                '+' -> { at++; factor() }
                '(' -> { at++; sum()?.takeIf { next() == ')' }?.also { at++ } }
                else -> number()?.let { if (next() == '%') share(it) else it }
            }
            depth--
            return value
        }

        /** "200 + 10%" is one thing to one calculator and another to the next. "10% of 200" isn't. */
        private fun share(percent: Double): Double? {
            at++
            next()
            if (!text.startsWith("of", at, ignoreCase = true)) return null
            at += 2
            return factor()?.let { percent * it / 100 }
        }

        /** Digits, and a point at most. A comma only where thousands have one: `1,400`, never `1,40`. */
        private fun number(): Double? {
            val digits = StringBuilder()
            var point = false
            /** Digits since the last comma, -1 where there is none. */
            var group = -1
            while (at < text.length) {
                val c = text[at]
                when {
                    c in '0'..'9' -> { digits.append(c); if (group >= 0) group++ }
                    c == '.' && !point && (group < 0 || group == 3) -> { digits.append(c); point = true; group = -1 }
                    c == ',' && !point && (group == 3 || group < 0 && digits.length in 1..3) -> group = 0
                    else -> break
                }
                at++
            }
            return if (group < 0 || group == 3) digits.toString().toDoubleOrNull() else null
        }
    }
}
