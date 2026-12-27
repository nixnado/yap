package com.yapdictate.android.ime

import java.net.URLDecoder

/**
 * Takes out of a link what only says where you got it. It's cut as text and never put together
 * again, so all that stays, the order and the odd escapes too, is just as it was.
 */
internal object LinkCleaner {
    private val trackers = setOf("fbclid", "gclid", "igsh", "si", "mc_cid", "mc_eid", "ref_src")
    private const val CAMPAIGN = "utm_"

    /** [link] without its trackers, or as it is if there are none, or if it's no web address. */
    fun cleanLink(link: String): String {
        if (!link.startsWith("http://", ignoreCase = true) && !link.startsWith("https://", ignoreCase = true)) return link
        // From the first "#" on it's a place in the page, whatever is in it.
        val end = link.indexOf('#').let { if (it < 0) link.length else it }
        val start = link.indexOf('?')
        if (start < 0 || start > end) return link
        val all = link.substring(start + 1, end).split('&')
        val kept = all.filterNot(::tracks)
        if (kept.size == all.size) return link
        val query = kept.joinToString("&")
        return link.take(start) + (if (query.isEmpty()) "" else "?$query") + link.substring(end)
    }

    private val address = Regex("https?://[^\\s\\u00A0<>\"“”`]*", RegexOption.IGNORE_CASE)

    /** Every link in [text] cleaned, and the rest left alone. */
    fun clean(text: String): String = address.replace(text) { found ->
        var link = found.value
        // What ends the sentence, or closes the bracket the link is in, is no part of it.
        while (link.last() in ".,!?;:'’*" || link.last() == ')' && !closes(link, '(', ')') || link.last() == ']' && !closes(link, '[', ']')) link = link.dropLast(1)
        cleanLink(link) + found.value.substring(link.length)
    }

    private fun tracks(parameter: String): Boolean {
        val raw = parameter.substringBefore('=')
        val name = (if ('%' in raw) runCatching { URLDecoder.decode(raw, "UTF-8") }.getOrDefault(raw) else raw).lowercase()
        return name.startsWith(CAMPAIGN) || name in trackers
    }

    private fun closes(link: String, open: Char, close: Char) = link.count { it == open } >= link.count { it == close }
}
