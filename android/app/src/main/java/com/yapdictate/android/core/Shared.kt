package com.yapdictate.android.core

import java.net.URI

/** Words or a link that came from another app, as a note would have them: a title, and the rest. */
data class Shared(val title: String, val body: String) {
    /** The whole of a new note. */
    fun note(line: String): String = listOf(title, listOf(line.trim(), body).filter { it.isNotEmpty() }.joinToString("\n\n")).joinToString("\n")

    /** As part of a note that's already there. */
    fun added(line: String): String = listOf(line.trim(), title, body).filter { it.isNotEmpty() }.joinToString("\n")

    companion object {
        private const val LONGEST = 50_000
        private const val TITLE = 80

        /** Null if there's nothing in it. [subject] is what the other app calls it. */
        fun of(text: String?, subject: String?, clean: (String) -> String = { it }): Shared? {
            val all = clean(text.orEmpty().trim().take(LONGEST))
            val name = subject?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()?.take(TITLE)
            if (all.isEmpty()) return name?.let { Shared(it, "") }
            // Often the subject is the first words of the text over again.
            if (name != null && !all.startsWith(name.trimEnd('…', '.'))) return Shared(name, all)
            val first = all.lineSequence().first().trim()
            if (first.length <= TITLE && !isLink(first)) return Shared(first, all.substring(all.indexOf(first) + first.length).trim())
            if (isLink(all)) return Shared(runCatching { URI(all).host.removePrefix("www.") }.getOrNull() ?: "Link", all)
            // A long run of words: as much of it as makes a title, and then all of it.
            return Shared(first.take(TITLE / 2).substringBeforeLast(' ') + "…", all)
        }

        private fun isLink(text: String) = Regex("https?://\\S+").matches(text)
    }
}
