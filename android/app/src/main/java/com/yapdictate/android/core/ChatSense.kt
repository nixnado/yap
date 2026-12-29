package com.yapdictate.android.core

/** Who the chat on screen is with, as far as Yap can tell. */
sealed interface Guess {
    data object Nobody : Guess
    /** Likely enough to ask, and no more. */
    data class Maybe(val person: YapPerson) : Guess
    data class Sure(val person: YapPerson) : Guess
    /** It's [chat], and nobody's yet. */
    data class Stranger(val chat: ChatLink) : Guess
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
    /**
     * [person] is whom it's with, or else [chat] is one that's nobody's. With neither, it's a group
     * or no chat at all, or several went at once, which says nothing about whom you're with.
     */
    private class Opened(val app: String, val person: String?, val chat: ChatLink?, val byYou: Boolean, val at: Long)
    private var opened: Opened? = null
    private val picked = HashMap<String, Pair<String, Long>>()
    /** Someone's chat has just been opened. */
    var onOpened: (() -> Unit)? = null

    /**
     * A notification is gone: [byYou] tapped it, or else [app] took it away. It was from a chat with
     * [person], or from [chat], which is nobody's.
     */
    fun opened(app: String, person: String?, byYou: Boolean, chat: ChatLink? = null) {
        // Tapping one also makes the app clear others.
        if (!byYou && opened?.let { it.app == app && it.byYou && now() - it.at < TAP_MS } == true) return
        val atOnce = !byYou && opened?.let { it.app == app && !it.byYou && (it.person != person || it.chat?.id != chat?.id) && now() - it.at < AT_ONCE_MS } == true
        opened = if (atOnce) Opened(app, null, null, false, now()) else Opened(app, person, chat, byYou, now())
        onOpened?.invoke()
    }

    /** You said who it is. */
    fun picked(app: String, person: String?) {
        if (person == null) picked.remove(app) else picked[app] = person to now()
        opened = null
    }

    /** A field in [app] has come up, with [hint] in it. [loose] are chats that are nobody's. */
    fun guess(app: String, hint: String?, people: List<YapPerson>, loose: List<ChatLink> = emptyList()): Guess {
        named(app, hint, people)?.let { return Guess.Sure(it) }
        // By the name alone, it can only be one that nobody you've added goes by there.
        loose.filter { it.app == app && isNamed(hint, it) }.singleOrNull()?.let { chat -> if (people.none { p -> p.chats.any { it.app == app && isNamed(hint, it) } }) return Guess.Stranger(chat) }
        val last = opened?.takeIf { it.app == app }
        if (last != null) {
            // Good for the one field it led to.
            opened = null
            // It may have become somebody's since.
            val person = people.firstOrNull { p -> p.id == last.person || last.chat != null && p.chats.any { it.id == last.chat.id } }
            val age = now() - last.at
            if (last.byYou && age < TAP_MS) return if (person != null) Guess.Sure(person) else if (last.chat != null) Guess.Stranger(last.chat) else Guess.Nobody
            if (age < CLEARED_MS) if (person != null) return Guess.Maybe(person) else if (last.chat != null) return Guess.Stranger(last.chat)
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
    private fun named(app: String, hint: String?, people: List<YapPerson>): YapPerson? =
        people.filter { p -> p.chats.any { it.app == app && isNamed(hint, it) } }.singleOrNull()

    private fun isNamed(hint: String?, chat: ChatLink): Boolean {
        val name = hint?.trim()?.takeIf { it.startsWith("Message ", ignoreCase = true) }?.drop(8)?.trim()?.removePrefix("@") ?: return false
        return chat.title.removePrefix("@").equals(name, ignoreCase = true)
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
 * wrote, unless only another one can be answered without opening its app. That's never alo by itself: what's
 * sent there waits until the two phones are near each other. Null if they have none.
 */
fun answerThrough(chats: List<ChatLink>, messages: List<YapMessage>, picked: ChatLink?, canReply: (ChatLink) -> Boolean): ChatLink? {
    if (picked != null && picked in chats) return picked
    val latest = messages.asReversed().firstNotNullOfOrNull { m -> chats.firstOrNull { it.app == m.app } } ?: chats.firstOrNull() ?: return null
    return latest.takeIf(canReply) ?: chats.firstOrNull { !it.isId && canReply(it) } ?: latest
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

    private var picked = false

    /** Whether some of it is selected now. Selected and then gone, it was cut or deleted, in whatever way, and not sent. */
    fun selected(some: Boolean) {
        if (picked && !some) deleting = true
        picked = some
    }

    /** The app started its field over, before saying anything of what's selected. */
    fun restarted() { if (picked) deleting = true }

    /** Another field, or another person. */
    fun reset() {
        draft = ""
        deleting = false
        picked = false
    }
}
