package com.yapdictate.android.core

/**
 * What's new from somebody while their conversation is up: what you hadn't seen as you opened it, and
 * whatever has come since. Seeing it doesn't make it old, or there'd be nothing left to be read to you
 * by the time the phone is at your ear. Answering does, and so does having heard it.
 */
class Fresh(private val now: () -> Long = System::currentTimeMillis) {
    /** From when on, for whoever's conversation is up. */
    private val since = HashMap<String, Long>()

    /** Their conversation is up. To be told before it counts as seen. */
    fun opened(who: YapPerson, messages: List<YapMessage>) {
        if (who.id in since) return
        // There's only ever one of them in front of you.
        since.clear()
        val theirs = messages.filter { !it.mine }
        since[who.id] = if (who.waiting > 0) theirs.takeLast(who.waiting).firstOrNull()?.atMillis ?: now() else now()
    }

    fun closed(id: String) { since.remove(id) }

    /** It has been read to you, all of [heard]. */
    fun heard(id: String, heard: List<YapMessage>) {
        val last = heard.maxOfOrNull { it.atMillis } ?: return
        if (id in since) since[id] = maxOf(since.getValue(id), last + 1)
    }

    /** The last few of them, oldest first. */
    fun of(id: String, messages: List<YapMessage>): List<YapMessage> {
        val from = since[id] ?: return emptyList()
        return messages.takeLastWhile { !it.mine }.filter { it.atMillis >= from }.takeLast(MOST)
    }

    private companion object { const val MOST = 6 }
}
