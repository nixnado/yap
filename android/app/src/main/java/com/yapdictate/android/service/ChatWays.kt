package com.yapdictate.android.service

import com.yapdictate.android.core.ChatLink

/**
 * How to answer in each chat, and how to open it, as its last notification had it. [R] is a reply
 * button and [target] what it sets off, [O] opens the chat.
 *
 * A button outlives its notification, so a chat can be answered long after you've cleared that. But
 * an app may point the same button at another chat, and what you write to one person must never
 * reach somebody else: whatever a newer notification has taken over is no longer the first one's.
 */
internal class ChatWays<R : Any, O : Any>(private val target: (R) -> Any?) {
    /** Which chat each notification was last from, by its key, even once it's gone. */
    private val places = LinkedHashMap<String, ChatLink>()
    private class Way<R, O>(val reply: R?, val open: O?, val withdrawn: Boolean = false)
    private val ways = LinkedHashMap<Pair<String, String>, Way<R, O>>()
    private val ChatLink.at get() = app to key

    /**
     * A notification of [app] has these [replies], the best first, and opens with [open]. [chat] is
     * the private chat it's from, if it's from one.
     */
    fun learn(app: String, chat: ChatLink?, replies: List<R>, open: O?) {
        val taken = replies.map(target)
        for ((at, way) in ways.toList()) {
            if (at.first != app || at == chat?.at) continue
            val reply = way.reply?.takeIf { target(it) !in taken }
            val opens = way.open?.takeIf { it != open }
            if (reply !== way.reply || opens !== way.open) ways[at] = Way(reply, opens, way.withdrawn || reply == null && way.reply != null)
        }
        if (chat == null) return
        val before = ways.remove(chat.at)
        // Some apps leave the button off the next one, though the last one's still works.
        val reply = replies.firstOrNull() ?: before?.reply
        ways[chat.at] = Way(reply, open ?: before?.open, withdrawn = reply == null && before?.withdrawn == true)
        if (ways.size > MOST) ways.remove(ways.keys.first())
    }

    /** The notification [place] is from [chat] now, or from none that's private. */
    fun put(place: String, chat: ChatLink?) {
        places.remove(place)
        if (chat != null) places[place] = chat
        if (places.size > MOST) places.remove(places.keys.first())
    }

    /** [chat] is only known by its name, but the same notification had one by that name before, with an id. */
    fun before(place: String, chat: ChatLink): ChatLink = places[place]?.takeIf { it.app == chat.app && it.title == chat.title } ?: chat

    /**
     * Whose chat it is when all that's left in its notification is your own words, as after you've
     * answered one you had cleared. Its app's [id] for the chat says so. Without one, it's whoever
     * the same notification was last from, and only if it still has their button.
     */
    fun yours(place: String, app: String, id: String?, replies: List<R>): ChatLink? {
        val last = places[place]?.takeIf { it.app == app }
        if (id != null) return last?.takeIf { it.key == id } ?: places.values.firstOrNull { it.app == app && it.key == id }
        val button = last?.let(::reply) ?: return null
        return last.takeIf { replies.any { target(it) == target(button) } }
    }

    fun reply(chat: ChatLink): R? = ways[chat.at]?.reply
    fun open(chat: ChatLink): O? = ways[chat.at]?.open

    /** Its app won't take an answer this way any more. The chat itself may still open. */
    fun withdrawn(chat: ChatLink) {
        ways[chat.at]?.let { ways[chat.at] = Way(null, it.open, withdrawn = true) }
    }

    /** It has written, but with no button to answer by: there's no use waiting for one. */
    fun neverReplies(chat: ChatLink) = ways[chat.at].let { it != null && it.reply == null && !it.withdrawn }

    fun clear() {
        ways.clear()
        places.clear()
    }

    private companion object { const val MOST = 200 }
}
