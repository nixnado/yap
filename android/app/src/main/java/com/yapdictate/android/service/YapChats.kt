package com.yapdictate.android.service

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import androidx.core.app.NotificationCompat
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.ChatSense
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPeople
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapRepository
import com.yapdictate.android.yap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** One line of a chat's notification. [from] is null when it's yours. */
internal data class ChatLine(val from: String?, val text: String, val atMillis: Long)

/** A notification from a chat, taken apart. */
internal class ChatNote(val link: ChatLink, val lines: List<ChatLine>) {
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
            return ChatNote(ChatLink(app, id?.takeIf { it.isNotBlank() } ?: name, name), lines.filter { it.text.isNotBlank() })
        }
    }
}

/** A private chat that has a notification, for you to say whose it is. Only ever in memory. */
data class SeenChat(val link: ChatLink, val atMillis: Long)

/**
 * What chat apps' notifications say, for the people you've added. Off until you turn it on, twice:
 * in Yap and in Android's settings. A chat you haven't linked is known by its name, for you to link,
 * and by nothing else; what's said in it isn't looked at again.
 *
 * Main thread only.
 */
class YapChats(private val context: Context, private val repository: YapRepository, private val people: YapPeople, val sense: ChatSense) {
    private val _seen = MutableStateFlow<List<SeenChat>>(emptyList())
    /** The latest first. */
    val seen: StateFlow<List<SeenChat>> = _seen.asStateFlow()
    private val _connected = MutableStateFlow(false)
    /** Android lets Yap read notifications. */
    val connected: StateFlow<Boolean> = _connected.asStateFlow()

    private class Way(val reply: Notification.Action?, val open: PendingIntent?)
    /** How to answer in a chat, or to open it, for as long as Yap runs. */
    private val ways = HashMap<Pair<String, String>, Way>()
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
        if (listener == null) forget() else catchUp()
    }
    private var listener: YapChatListener? = null

    /** Takes in what's on screen already, as when you've just turned this on or linked a chat. */
    fun catchUp() {
        if (!mayListen) return
        runCatching { listener?.activeNotifications }.getOrNull()?.forEach(::arrived)
    }

    internal fun arrived(sbn: StatusBarNotification) {
        if (!mayListen || sbn.packageName == context.packageName) return
        val note = read(sbn) ?: return
        val link = note.link
        val at = note.lines.lastOrNull()?.atMillis ?: sbn.postTime
        _seen.value = (listOf(SeenChat(link, at)) + _seen.value.filterNot { it.link.app == link.app && it.link.key == link.key }).sortedByDescending { it.atMillis }.take(MOST_SEEN)
        val person = people.whose(link.app, link.key) ?: return
        showing[sbn.key] = link
        ways[link.app to link.key] = Way(replyAction(sbn.notification), sbn.notification.contentIntent)
        _news.value++
        people.heard(person.id, note.messages.filter { it.atMillis >= settings.peopleSinceMillis }, settings.peopleKeep)
    }

    internal fun gone(sbn: StatusBarNotification, reason: Int) {
        val link = showing.remove(sbn.key) ?: return
        if (!mayListen) return
        val byYou = reason == NotificationListenerService.REASON_CLICK
        // Its app took it away, by itself or with all the others.
        if (!byYou && reason != NotificationListenerService.REASON_APP_CANCEL && reason != NotificationListenerService.REASON_APP_CANCEL_ALL) return
        people.whose(link.app, link.key)?.let { sense.opened(link.app, it.id, byYou) }
    }

    /** Whether [chat] can be answered from here, rather than by opening its app. */
    fun canReply(chat: ChatLink) = ways[chat.app to chat.key]?.reply != null

    /** Sends [text] the way the notification's own reply button would. False if the app didn't take it. */
    fun reply(person: YapPerson, chat: ChatLink, text: String): Boolean {
        val action = ways[chat.app to chat.key]?.reply ?: return false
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
            // The app has withdrawn it.
            ways.remove(chat.app to chat.key)
            _news.value++
            false
        }
    }

    /** Opens the chat itself if there's a way to, or else its app. */
    fun open(chat: ChatLink, from: android.app.Activity): Boolean {
        val chatItself = ways[chat.app to chat.key]?.open
        if (chatItself != null) {
            val sent = runCatching {
                val options = android.app.ActivityOptions.makeBasic()
                if (android.os.Build.VERSION.SDK_INT >= 34) options.pendingIntentBackgroundActivityStartMode = android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                chatItself.send(from, 0, null, null, null, null, options.toBundle())
            }.isSuccess
            if (sent) {
                people.whose(chat.app, chat.key)?.let { sense.opened(chat.app, it.id, byYou = true) }
                return true
            }
        }
        val app = from.packageManager.getLaunchIntentForPackage(chat.app) ?: return false
        return runCatching { from.startActivity(app) }.isSuccess
    }

    /** Nothing seen or known of any chat, as when this is switched off or Privacy Lock comes on. */
    fun forget() {
        _seen.value = emptyList()
        ways.clear()
        showing.clear()
        _news.value++
        sense.forget()
    }

    private fun read(sbn: StatusBarNotification): ChatNote? = runCatching {
        val n = sbn.notification
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return null
        val style = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n) ?: return null
        val me = style.user
        val lines = (style.historicMessages + style.messages).map { m ->
            val who = m.person
            val mine = who == null || if (who.key != null || me.key != null) who.key == me.key else who.name?.toString() == me.name?.toString()
            ChatLine(if (mine) null else who!!.name?.toString().orEmpty(), m.text?.toString().orEmpty(), m.timestamp)
        }
        ChatNote.of(sbn.packageName, n.shortcutId, style.conversationTitle?.toString(), style.isGroupConversation, lines)
    }.onFailure { Log.w("YapChats", "a notification couldn't be read: ${it.javaClass.simpleName}") }.getOrNull()

    /** Its own reply button, or the one it has for a watch. */
    private fun replyAction(n: Notification): Notification.Action? {
        val all = n.actions.orEmpty().toList() + Notification.WearableExtender(n).actions
        return all.filter { a -> a.actionIntent != null && a.remoteInputs?.any { it.allowFreeFormInput } == true }
            .let { can -> can.firstOrNull { it.semanticAction == Notification.Action.SEMANTIC_ACTION_REPLY } ?: can.firstOrNull() }
    }

    private companion object { const val MOST_SEEN = 40 }
}

/** Android's side of [YapChats]: it only runs once you've allowed it in Android's settings. */
class YapChatListener : NotificationListenerService() {
    private val chats get() = yap.chats
    override fun onListenerConnected() = chats.connection(this)
    override fun onListenerDisconnected() = chats.connection(null)
    override fun onNotificationPosted(sbn: StatusBarNotification?) { sbn?.let(chats::arrived) }
    override fun onNotificationRemoved(sbn: StatusBarNotification?, rankings: RankingMap?, reason: Int) { sbn?.let { chats.gone(it, reason) } }
}
