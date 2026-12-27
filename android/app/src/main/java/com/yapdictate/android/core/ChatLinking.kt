package com.yapdictate.android.core

/**
 * What an app calls a chat, whatever name is on it: the [shortcut] its notifications go by, or the
 * thread their [tag] names. Null if it says neither, and all there is to know a chat by is a name,
 * which changes, and which two people can have.
 */
fun chatId(shortcut: String?, tag: String?): String? =
    shortcut?.takeIf { it.isNotBlank() } ?: tag?.let { thread.find(it)?.groupValues?.get(1) }

private val thread = Regex("(?:^|[|;&,])thread_id[:=]([\\w.-]+)")

/** Saying whose a chat is, from the keyboard. Yap only puts the likeliest first: it's you who says. */
object ChatLinking {
    /** As many as there's room to choose from. */
    private const val FEW = 6

    /** Who [chat] could be with, the likeliest first, and then whoever you wrote to last. Not whom you've said it isn't. */
    fun who(chat: ChatLink, people: List<YapPerson>, apart: Set<String>): List<YapPerson> =
        people.filter { ChatMatch.pair(it.id, chat.id) !in apart }.sortedWith(
            compareBy<YapPerson> { p -> likeness(chat, p)?.ordinal ?: Int.MAX_VALUE }
                // With one there already, another is more likely somebody else's.
                .thenBy { p -> p.chats.any { it.app == chat.app } }
                .thenByDescending { it.usedAtMillis }
        )

    /**
     * Which chats in [app] could be with [who]: the one you seem to be in first, then those that go
     * by a similar name, then the latest. None once one of theirs is linked there.
     */
    fun which(who: YapPerson, app: String, here: ChatLink?, people: List<YapPerson>, seen: List<SeenChat>, apart: Set<String>): List<ChatLink> {
        if (who.chats.any { it.app == app }) return emptyList()
        val taken = people.flatMap { p -> p.chats.map { it.id } }.toSet()
        return (listOfNotNull(here) + seen.map { it.link }).filter { it.app == app && it.id !in taken && ChatMatch.pair(who.id, it.id) !in apart }
            .distinctBy { it.id }.sortedWith(compareBy({ it.id != here?.id }, { likeness(it, who)?.ordinal ?: Int.MAX_VALUE })).take(FEW)
    }

    /** Whether [chat] looks like it's with [who]. */
    fun likeness(chat: ChatLink, who: YapPerson): Likeness? =
        (who.chats.mapNotNull { ChatMatch.like(chat, it) } + listOfNotNull(ChatMatch.likeName(chat.title, who.name))).minOrNull()
}
