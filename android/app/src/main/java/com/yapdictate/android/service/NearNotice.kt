package com.yapdictate.android.service

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import com.yapdictate.android.MainActivity
import com.yapdictate.android.R
import com.yapdictate.android.core.CapturePass
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.mesh.MeshArrival
import com.yapdictate.android.people.NearChats
import com.yapdictate.android.yap
import com.yapdictate.android.yapper.YapperId
import java.util.concurrent.ConcurrentHashMap

/**
 * Somebody wrote from their alo. Like any chat app's notification it can be answered where it is, and with the
 * phone locked it says that there's a message and not what's in it. Chats here don't allow screenshots until both
 * of you do, and a notification can be in one: what was written is only in it once they're allowed.
 */
internal object NearNotice {
    private const val CHANNEL = "chats"
    private const val ANSWER = "answer"
    private const val WHO = "who"

    /** Whose notifications are up, as far as is known here. The system takes a moment to say so itself. */
    private val up: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /**
     * The last step. [pass] is from when the message came, and asks for the lock as it's on the disk: if it
     * has come on since, nothing is posted, and while this posts it can't come on. Whatever is up by then is in [up].
     */
    internal fun post(pass: CapturePass, id: String, notify: () -> Unit): Boolean = pass.keep { up += id; notify(); true } ?: false
    /** Everything that was posted until now, for whoever takes it down. */
    internal fun takeUp(): Set<String> = up.toSet().also { up -= it }

    fun show(context: Context, new: MeshArrival, who: YapPerson?, pass: CapturePass) {
        val app = context.yap; val id = YapperId.id(new.card.identityKey)
        if (new.isMuted || !pass.isOpen) return
        // It's in front of you.
        if (who != null && app.talkingWith == who.id) return
        if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && android.os.Build.VERSION.SDK_INT >= 33) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Chats from alo to alo", NotificationManager.IMPORTANCE_HIGH))
        val name = who?.name ?: new.card.name
        val shows = app.near.chats.value[id]?.allowsScreenshots == true
        val text = if (shows) NearChats.words(new.message.body, isMine = false) else "New message"
        val open = PendingIntent.getActivity(
            context, id.hashCode(), Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(MainActivity.EXTRA_PERSON, who?.id.orEmpty()), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val answer = PendingIntent.getBroadcast(context, id.hashCode(), Intent(context, NearAnswer::class.java).putExtra(WHO, id), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        val they = Person.Builder().setName(name).setKey(id).build()
        val hidden = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_yap_people).setContentTitle("alo").setContentText("New message").build()
        val notice = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_yap_people).setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setStyle(NotificationCompat.MessagingStyle(Person.Builder().setName("You").build()).addMessage(text, new.message.atMillis, they))
            .setContentIntent(open).setAutoCancel(true).setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(hidden)
            .addAction(NotificationCompat.Action.Builder(null, "Reply", answer).addRemoteInput(RemoteInput.Builder(ANSWER).setLabel("Reply").build()).setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY).build())
            .build()
        post(pass, id) { manager.notify(id, 0, notice) }
    }

    /** You've read it, or it may not be shown any more. */
    fun clear(context: Context, id: String? = null) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (id != null) { up -= id; return manager.cancel(id, 0) }
        takeUp().forEach { manager.cancel(it, 0) }
        manager.activeNotifications.filter { it.notification.channelId == CHANNEL }.forEach { manager.cancel(it.tag, it.id) }
    }

    internal fun answered(context: Context, intent: Intent) {
        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(ANSWER)?.toString()?.trim().orEmpty()
        val id = intent.getStringExtra(WHO) ?: return
        if (text.isNotEmpty() && !context.yap.near.send(id, text)) context.yap.emit("It didn't go. Open alo to send it.")
        context.yap.near.read(id)
        clear(context, id)
    }
}

/** What you typed into the notification. */
class NearAnswer : BroadcastReceiver() { override fun onReceive(context: Context, intent: Intent) = NearNotice.answered(context, intent) }
