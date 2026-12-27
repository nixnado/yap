package com.yapdictate.android.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import com.yapdictate.android.MainActivity
import com.yapdictate.android.R
import com.yapdictate.android.ghost.GhostReach
import com.yapdictate.android.ghost.GhostStatus
import com.yapdictate.android.ghost.GhostWords
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

/**
 * Keeps Yap going for as long as Ghost Mode is on. Without it Android would put Yap to sleep once
 * it's off the screen, and nobody near would be told any more, with nothing to show for it.
 */
class YapGhostService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var following = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_OFF) yap.ghost.turnOff()
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Ghost Mode", NotificationManager.IMPORTANCE_LOW))
        try {
            ServiceCompat.startForeground(this, ID, notice(yap.ghost.status.value), if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0)
        } catch (e: RuntimeException) {
            // From the background, or without the permission. It still tells others while Yap is open.
            Log.w("YapGhostService", "Android won't keep it going from here", e)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!following) scope.launch {
            following = true
            yap.ghost.status.collect { status ->
                if (status.isOn || status.isTurningOn) getSystemService(NotificationManager::class.java).notify(ID, notice(status))
                else stopSelf()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun notice(status: GhostStatus): Notification {
        val off = PendingIntent.getService(this, 1, Intent(this, YapGhostService::class.java).setAction(ACTION_OFF), PendingIntent.FLAG_IMMUTABLE)
        val open = PendingIntent.getActivity(
            this, 2, Intent(Intent.ACTION_VIEW, "yap://settings/privacy".toUri(), this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val told = status.reach == GhostReach.READY || status.reach == GhostReach.WAITING
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_yap_ghost)
            .setContentTitle(if (told) "You're a ghost" else "Nobody near you is told")
            .setContentText(GhostWords.obstacle(status.reach) ?: GhostWords.status(status, ::clock))
            .setOngoing(true).setOnlyAlertOnce(true).setRequestPromotedOngoing(true).setShortCriticalText("Ghost")
            .setContentIntent(open).addAction(0, "Turn it off", off)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        private const val CHANNEL = "yap_ghost"
        private const val ID = 45
        private const val ACTION_OFF = "com.yapdictate.android.GHOST_OFF"

        internal fun clock(millis: Long): String = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(millis))

        /** Follows the switch, for as long as Yap runs. */
        suspend fun follow(context: Context) {
            var going = false
            context.yap.ghost.status.collect { status ->
                val on = status.isOn || status.isTurningOn
                if (on && !going) going = runCatching { ContextCompat.startForegroundService(context, Intent(context, YapGhostService::class.java)) }.isSuccess
                if (!on) going = false
            }
        }
    }
}
