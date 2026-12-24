package com.yapdictate.android.core

/** Who the chat on screen is with, as far as Yap can tell. */
sealed interface Guess {
    data object Nobody : Guess
    /** Likely enough to ask, and no more. */
    data class Maybe(val person: YapPerson) : Guess
    data class Sure(val person: YapPerson) : Guess
}

/**
 * Works out who you're writing to. Android tells a keyboard which app it's in but not which chat, so
 * this goes by what led there: the notification you tapped, one that went away as its app came up, a
 * field that has their name in it, or whom you picked last. Only the first and third are sure.
 * Anything less is a question, since a keyboard in the wrong person's colours is worse than one in
 * nobody's.
 *
 * Main thread only.
 */
class ChatSense(private val now: () -> Long = System::currentTimeMillis) {
    /** [person] is null when several went at once, which says nothing about whom you're with. */
    private class Opened(val app: String, val person: String?, val byYou: Boolean, val at: Long)
    private var opened: Opened? = null
    private val picked = HashMap<String, Pair<String, Long>>()
    /** Someone's chat has just been opened. */
    var onOpened: (() -> Unit)? = null

    /** The notification of a chat with [person] is gone: [byYou] tapped it, or else [app] took it away. */
    fun opened(app: String, person: String, byYou: Boolean) {
        // Tapping one also makes the app clear others.
        if (!byYou && opened?.let { it.app == app && it.byYou && now() - it.at < TAP_MS } == true) return
        val atOnce = !byYou && opened?.let { it.app == app && !it.byYou && it.person != person && now() - it.at < AT_ONCE_MS } == true
        opened = Opened(app, if (atOnce) null else person, byYou, now())
        onOpened?.invoke()
    }

    /** You said who it is. */
    fun picked(app: String, person: String?) {
        if (person == null) picked.remove(app) else picked[app] = person to now()
        opened = null
    }

    /** A field in [app] has come up, with [hint] in it. */
    fun guess(app: String, hint: String?, people: List<YapPerson>): Guess {
        named(app, hint, people)?.let { return Guess.Sure(it) }
        val last = opened?.takeIf { it.app == app }
        if (last != null) {
            // Good for the one field it led to.
            opened = null
            val person = people.firstOrNull { it.id == last.person }
            val age = now() - last.at
            if (person != null && last.byYou && age < TAP_MS) return Guess.Sure(person)
            if (person != null && age < CLEARED_MS) return Guess.Maybe(person)
        }
        val (id, at) = picked[app] ?: return Guess.Nobody
        if (now() - at > PICK_MS) return Guess.Nobody
        return people.firstOrNull { it.id == id }?.let { Guess.Maybe(it) } ?: Guess.Nobody
    }

    fun forget() {
        opened = null
        picked.clear()
    }

    /** "Message @ana": some apps say so in the empty field. */
    private fun named(app: String, hint: String?, people: List<YapPerson>): YapPerson? {
        val name = hint?.trim()?.takeIf { it.startsWith("Message ", ignoreCase = true) }?.drop(8)?.trim()?.removePrefix("@") ?: return null
        return people.filter { p -> p.chats.any { it.app == app && it.title.removePrefix("@").equals(name, ignoreCase = true) } }.singleOrNull()
    }

    companion object {
        const val TAP_MS = 20_000L
        const val CLEARED_MS = 15_000L
        private const val AT_ONCE_MS = 1_000L
        const val PICK_MS = 30 * 60_000L
    }
}

/**
 * Which of someone's [chats] an answer goes through: the one you [picked], or else where they last
 * wrote, unless only another one can be answered without opening its app. Null if they have none.
 */
fun answerThrough(chats: List<ChatLink>, messages: List<YapMessage>, picked: ChatLink?, canReply: (ChatLink) -> Boolean): ChatLink? {
    if (picked != null && picked in chats) return picked
    val latest = messages.asReversed().firstNotNullOfOrNull { m -> chats.firstOrNull { it.app == m.app } } ?: chats.firstOrNull() ?: return null
    return latest.takeIf(canReply) ?: chats.firstOrNull(canReply) ?: latest
}

/**
 * Notices when what you typed was sent: the field was full and is suddenly empty, though you didn't
 * delete anything. Apps have a send button of their own, so this is all a keyboard gets to see.
 */
class SentWatch {
    private var draft = ""
    private var deleting = false

    /** What the field has in it. Returns the message, if that shows that one was just sent. */
    fun saw(text: String): String? {
        if (text.isNotBlank()) {
            draft = text
            deleting = false
            return null
        }
        val sent = draft.trim().takeIf { it.isNotEmpty() && !deleting }
        draft = ""
        deleting = false
        return sent
    }

    /** You deleted something, so an empty field means just that. */
    fun deleted() { deleting = true }

    /** Another field, or another person. */
    fun reset() {
        draft = ""
        deleting = false
    }
}
