package com.yapdictate.android.service

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import android.util.Log
import androidx.core.app.NotificationCompat
import com.yapdictate.android.core.ChatBook
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.ChatMatch
import com.yapdictate.android.core.id
import com.yapdictate.android.core.isId
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.people.NearChats
import com.yapdictate.android.core.chatId
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.core.SeenChat
import com.yapdictate.android.core.ChatSense
import com.yapdictate.android.core.Faces
import com.yapdictate.android.people.faceFrom
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPeople
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapRepository
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** One line of a chat's notification. [from] is null when it's yours. */
internal data class ChatLine(val from: String?, val text: String, val atMillis: Long)

/** What a chat's notification has in it, whoever the chat is with. */
internal class Said(val title: String?, val isGroup: Boolean, val lines: List<ChatLine>, val face: Icon? = null) {
    /** You answered, and nothing they wrote is left in it. In a group it says nothing of who's there. */
    val isOnlyYours get() = !isGroup && lines.isNotEmpty() && lines.all { it.from == null }
}

/** A notification from a chat, taken apart. */
internal class ChatNote(val link: ChatLink, val lines: List<ChatLine>, val sender: String = link.title) {
    val messages get() = lines.map { YapMessage(link.app, it.text, it.atMillis, mine = it.from == null) }

    companion object {
        /**
         * The chat a notification is from, if it's a private one. A group isn't with anybody, and an
         * answer would go to all of them. Some apps call every chat a group: one that has a single
         * other person in it, and is named after them, isn't.
         */
        fun of(app: String, id: String?, title: String?, isGroup: Boolean, lines: List<ChatLine>): ChatNote? {
            val others = lines.mapNotNull { it.from?.trim() }.filter { it.isNotEmpty() }.distinct()
            val name = others.lastOrNull() ?: return null
            if (isGroup && (others.size != 1 || !title.isNullOrBlank() && title.trim() != name)) return null
            // A few put only a first name on what's written, and the whole one on the chat.
            val whole = title?.trim()?.takeIf { it.length > name.length && ChatMatch.likeName(name, it) != null } ?: name
            return ChatNote(ChatLink(app, id?.takeIf { it.isNotBlank() } ?: name, if (id.isNullOrBlank()) name else whole), lines.filter { it.text.isNotBlank() }, name)
        }
    }
}

/**
 * What chat apps' notifications say, for the people you've added. Off until you turn it on, twice:
 * in Yap and in Android's settings. A chat you haven't linked is known by its name, for you to link,
 * and [book] remembers that, sealed. What's said in it isn't looked at again.
 *
 * Main thread only.
 */
class YapChats(private val context: Context, private val repository: YapRepository, private val people: YapPeople, private val faces: Faces, private val scope: CoroutineScope, val sense: ChatSense, private val book: ChatBook) {
    /** Every private chat that has had a notification, the latest first. */
    val seen: StateFlow<List<SeenChat>> = book.seen
    /** What you've said isn't one person. */
    val apart: StateFlow<Set<String>> = book.apart
    private val _connected = MutableStateFlow(false)
    /** Android lets Yap read notifications. */
    val connected: StateFlow<Boolean> = _connected.asStateFlow()

    /** For as long as Yap runs: Android doesn't let these be written down. */
    private val ways = ChatWays<Notification.Action, PendingIntent> { it.actionIntent }
    /** Which chat a notification is from, by its key: once it's gone, Android only says that much. */
    private val showing = HashMap<String, ChatLink>()
    private val _news = MutableStateFlow(0)
    /** Counts up whenever [canReply] may have changed. */
    val news: StateFlow<Int> = _news.asStateFlow()

    private val settings get() = repository.settings.value
    private val mayListen get() = settings.peopleChats && !settings.privacyLockEnabled

    val isAllowed: Boolean
        get() = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners").orEmpty()
            .split(':').any { ComponentName.unflattenFromString(it)?.packageName == context.packageName }

    /** Android's page for letting Yap read notifications. */
    fun askAndroid(): Intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
        .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, ComponentName(context, YapChatListener::class.java).flattenToString())

    internal fun connection(listener: YapChatListener?) {
        _connected.value = listener != null
        this.listener = listener
        // While it's away an app could point a button at another chat, unnoticed.
        if (listener == null) return forget()
        // Missed calls used to be taken for chats.
        val phone = context.getSystemService(TelecomManager::class.java)?.defaultDialerPackage
        book.drop(seen.value.map { it.link }.filter { it.app == phone && people.whose(it.app, it.key) == null })
        catchUp()
    }
    private var listener: YapChatListener? = null

    /** Somebody you've added has just written, and their app made it known as well. */
    var onWrote: ((YapPerson) -> Unit)? = null

    /** Takes in what's on screen already, as when you've just turned this on or linked a chat. */
    fun catchUp() {
        if (!mayListen) return
        val now = runCatching { listener?.activeNotifications }.getOrNull() ?: return
        now.sortedBy { it.postTime }.forEach { arrived(it) }
        // What was cleared while Yap wasn't running isn't waiting for you either.
        val on = now.mapNotNull { showing[it.key] }
        for (p in people.people.value) p.unseen.keys.filter { app -> app != YAPPER_ID && on.none { it.app == app && people.whose(it.app, it.key)?.id == p.id } }.forEach { people.seen(p.id, it) }
    }

    /** [loud] is whether it has just come in, and isn't one you've silenced. */
    internal fun arrived(sbn: StatusBarNotification, loud: Boolean = false) {
        if (!mayListen || sbn.packageName == context.packageName) return
        val n = sbn.notification
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        val said = read(sbn)
        val id = chatId(n.shortcutId, sbn.tag)
        val note = said?.let { ChatNote.of(sbn.packageName, id, it.title, it.isGroup, it.lines) }
        val replies = replyActions(n)
        // Some leave the chat's id off now and then. In the same place, by the same name, it's the same chat.
        val link = note?.let { if (id != null) it.link else ways.before(sbn.key, it.link) } ?: if (said?.isOnlyYours == true) ways.yours(sbn.key, sbn.packageName, id, replies) else null
        ways.learn(sbn.packageName, link, replies, n.contentIntent)
        ways.put(sbn.key, link)
        _news.value++
        if (link == null) showing.remove(sbn.key) else showing[sbn.key] = link
        if (note == null || link == null) return
        // Until its id was known, it went by whoever wrote.
        if (link.key != note.sender) ChatLink(link.app, note.sender, note.sender).let { people.rename(it, link); book.rename(it, link) }
        val before = seen.value.firstOrNull { it.link.id == link.id }
        // It has buttons and none to answer with: a channel, or a shop that texts you codes, and not somebody.
        if (replies.isEmpty() && !n.actions.isNullOrEmpty() && before?.answers != true && people.whose(link.app, link.key) == null) {
            if (before != null) book.drop(listOf(link))
            return
        }
        book.saw(link, note.lines.lastOrNull()?.atMillis ?: sbn.postTime, replies.isNotEmpty())
        val person = people.whose(link.app, link.key) ?: return
        val new = people.heard(person.id, note.messages.filter { it.atMillis >= settings.peopleSinceMillis }, settings.peopleKeep)
        if (loud && new.any { System.currentTimeMillis() - it.atMillis < JUST_NOW_MS }) onWrote?.invoke(person)
        // In a private chat, the picture on the notification is of whoever it's with.
        val icon = said.face ?: n.getLargeIcon() ?: return
        scope.launch {
            val image = withContext(Dispatchers.IO) { faceFrom(context, icon) } ?: return@launch
            if (mayListen) faces.put(link, image) { people.whose(link.app, link.key) != null }
        }
    }

    internal fun gone(sbn: StatusBarNotification, reason: Int) {
        val link = showing.remove(sbn.key)
        if (!mayListen) return
        val byYou = reason == NotificationListenerService.REASON_CLICK
        // A group, or something that isn't a chat: it's nobody you're going to.
        if (link == null) { if (byYou) sense.opened(sbn.packageName, null, byYou = true); return }
        val person = people.whose(link.app, link.key)
        // You've read it there or cleared it, so it isn't waiting here.
        if (person != null && reason != NotificationListenerService.REASON_SNOOZED) people.seen(person.id, link.app)
        // Its app took it away, by itself or with all the others.
        if (byYou || reason == NotificationListenerService.REASON_APP_CANCEL || reason == NotificationListenerService.REASON_APP_CANCEL_ALL) sense.opened(link.app, person?.id, byYou, link.takeIf { person == null && seen.value.any { s -> s.link.id == it.id } })
    }

    /** Private chats in any app that are with nobody you've added. */
    fun loose(): List<ChatLink> = seen.value.map { it.link }.filter { people.whose(it.app, it.key) == null }
    fun leave(chat: ChatLink) = book.leave(chat)
    fun isLeft(chat: ChatLink) = book.isLeft(chat)
    fun notWith(person: YapPerson, chats: List<ChatLink>) = book.notWith(person, chats)

    /** Whether [chat] can be answered from here, rather than by opening its app. */
    fun canReply(chat: ChatLink) = if (chat.isId) near?.mayWrite(chat.key) == true else ways.reply(chat) != null

    /** Chats from alo to alo, once they've been asked for. */
    internal var near: NearChats? = null
    internal fun nearChanged() { _news.value++ }

    /** It has written, but its app puts no reply button on that: there's nothing to wait for. */
    fun neverReplies(chat: ChatLink) = ways.neverReplies(chat)

    /** Sends [text] the way the notification's own reply button would. False if the app didn't take it. */
    fun reply(person: YapPerson, chat: ChatLink, text: String): Boolean {
        if (chat.isId) return near?.send(chat.key, text) == true
        if (send(person, chat, text)) return true
        // What's on screen now may have another way.
        catchUp()
        return send(person, chat, text)
    }

    private fun send(person: YapPerson, chat: ChatLink, text: String): Boolean {
        val action = ways.reply(chat) ?: return false
        val inputs = action.remoteInputs ?: return false
        val intent = Intent()
        val answers = Bundle().apply { inputs.filter { it.allowFreeFormInput }.forEach { putCharSequence(it.resultKey, text) } }
        RemoteInput.addResultsToIntent(inputs, intent, answers)
        RemoteInput.setResultsSource(intent, RemoteInput.SOURCE_FREE_FORM_INPUT)
        return try {
            action.actionIntent.send(context, 0, intent)
            people.said(person.id, chat.app, text, settings.peopleKeep)
            true
        } catch (e: PendingIntent.CanceledException) {
            ways.withdrawn(chat)
            _news.value++
            false
        }
    }

    /** Opens the chat itself if there's a way to, or else its app. */
    fun open(chat: ChatLink, from: Context): Boolean {
        // It's in alo already.
        if (chat.isId) return false
        val chatItself = ways.open(chat)
        if (chatItself != null) {
            val sent = runCatching {
                val options = android.app.ActivityOptions.makeBasic()
                if (android.os.Build.VERSION.SDK_INT >= 34) options.pendingIntentBackgroundActivityStartMode = android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                chatItself.send(from, 0, null, null, null, null, options.toBundle())
            }.isSuccess
            if (sent) {
                people.whose(chat.app, chat.key)?.let {
                    people.seen(it.id, chat.app)
                    sense.opened(chat.app, it.id, byYou = true)
                }
                return true
            }
        }
        val app = from.packageManager.getLaunchIntentForPackage(chat.app) ?: return false
        return runCatching { from.startActivity(app) }.isSuccess
    }

    /** You say they're all with one person: somebody you've added, or somebody new. */
    fun confirm(match: Match, chats: List<ChatLink> = match.chats, theme: YapThemeMode? = null): YapPerson {
        val person = match.person ?: people.add(match.name, theme)
        if (match.other != null) people.merge(person.id, match.other.id)
        chats.forEach { people.link(person.id, it) }
        val not = match.chats - chats.toSet()
        if (not.isNotEmpty()) book.keepApart(Match(person, person.name, not, match.why))
        catchUp()
        return people.find(person.id) ?: person
    }

    fun keepApart(match: Match) = book.keepApart(match)

    /** Somebody was removed, and their chats with them. */
    fun drop(chats: List<ChatLink>) = book.drop(chats)

    /** You've switched this off: not even the names of chats are kept. */
    fun forgetChats() = book.forget()

    /** No way left to answer or open any chat, as when this is switched off or Privacy Lock comes on. */
    fun forget() {
        ways.clear()
        showing.clear()
        _news.value++
        sense.forget()
    }

    private fun read(sbn: StatusBarNotification): Said? = runCatching {
        val n = sbn.notification
        // The phone app says who you missed as if they'd written it.
        if (n.category == Notification.CATEGORY_CALL || n.category == Notification.CATEGORY_MISSED_CALL) return null
        val style = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n) ?: return null
        val me = style.user
        val lines = (style.historicMessages + style.messages).map { m ->
            val who = m.person
            val mine = who == null || if (who.key != null || me.key != null) who.key == me.key else who.name?.toString() == me.name?.toString()
            ChatLine(if (mine) null else who!!.name?.toString().orEmpty(), m.text?.toString().orEmpty(), m.timestamp)
        }
        val theirs = (style.historicMessages + style.messages).zip(lines).lastOrNull { (_, line) -> line.from != null }?.first?.person?.icon
        Said(style.conversationTitle?.toString(), style.isGroupConversation, lines, theirs?.toIcon(context))
    }.onFailure { Log.w("YapChats", "a notification couldn't be read: ${it.javaClass.simpleName}") }.getOrNull()

    private companion object { const val JUST_NOW_MS = 60_000L }

    /** Its own reply button first, or else one it has for a watch. */
    private fun replyActions(n: Notification): List<Notification.Action> =
        (n.actions.orEmpty().toList() + Notification.WearableExtender(n).actions)
            .filter { a -> a.actionIntent != null && a.remoteInputs?.any { it.allowFreeFormInput } == true }
            .sortedByDescending { it.semanticAction == Notification.Action.SEMANTIC_ACTION_REPLY }
}

/** Android's side of [YapChats]: it only runs once you've allowed it in Android's settings. */
class YapChatListener : NotificationListenerService() {
    private val chats get() = yap.chats
    override fun onListenerConnected() = chats.connection(this)
    override fun onListenerDisconnected() = chats.connection(null)
    override fun onNotificationPosted(sbn: StatusBarNotification?, rankings: RankingMap?) {
        if (sbn == null) return
        val rank = Ranking()
        val loud = rankings?.getRanking(sbn.key, rank) == true && rank.importance >= NotificationManager.IMPORTANCE_DEFAULT && rank.matchesInterruptionFilter() && !rank.isSuspended
        chats.arrived(sbn, loud)
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification?, rankings: RankingMap?, reason: Int) { sbn?.let { chats.gone(it, reason) } }
}
