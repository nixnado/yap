package com.yapdictate.android.service

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.core.net.toUri
import androidx.lifecycle.lifecycleScope
import com.yapdictate.android.MainActivity
import com.yapdictate.android.QuickDictateActivity
import com.yapdictate.android.core.Hold
import com.yapdictate.android.ghost.GhostReach
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Starts listening from anywhere outside Yap. Android only hands the microphone to an app that's in
 * front of you, so this is there for as long as that takes, and there's nothing to see. No other
 * app can open it.
 */
class ListenActivity : ComponentActivity() {
    private var asked = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // You can go on with what's under it.
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        if (savedInstanceState != null) finish()
    }

    override fun onResume() {
        super.onResume()
        if (asked || isFinishing) return
        asked = true
        val meeting = intent.getBooleanExtra(EXTRA_MEETING, false)
        if (yap.repository.isAmbientListening.value || !YapAmbientService.start(this, meeting)) return finish()
        yap.haptics.startListening()
        // Gone any sooner, and Android might not count Yap as in front of you when the service asks for the microphone.
        lifecycleScope.launch {
            withTimeoutOrNull(1_500) { yap.repository.isAmbientListening.first { it } }
            finish()
        }
    }

    companion object {
        private const val EXTRA_MEETING = "meeting"

        fun intent(context: Context, meeting: Boolean): Intent = Intent(context, ListenActivity::class.java)
            // One for each, or Android would hand both buttons the same one.
            .setAction(if (meeting) "meeting" else "ambient")
            .putExtra(EXTRA_MEETING, meeting)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS)
    }
}

@SuppressLint("StartActivityAndCollapseDeprecated")
private fun TileService.open(intent: Intent) {
    if (Build.VERSION.SDK_INT >= 34) {
        startActivityAndCollapse(PendingIntent.getActivity(this, intent.action.hashCode(), intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
    } else {
        @Suppress("DEPRECATION")
        startActivityAndCollapse(intent)
    }
}

/** Quick Settings tile → Quick Dictate overlay. */
class YapQuickTileService : TileService() {
    override fun onClick() {
        super.onClick()
        open(Intent(this, QuickDictateActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/** Follows what it's about for as long as the shade is open. */
abstract class LiveTile : TileService() {
    private var scope: CoroutineScope? = null

    protected abstract suspend fun follow()

    protected fun show(on: Boolean, about: String?, possible: Boolean = true) {
        val tile = qsTile ?: return
        tile.state = if (!possible) Tile.STATE_UNAVAILABLE else if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.subtitle = about
        tile.updateTile()
    }

    override fun onStartListening() {
        super.onStartListening()
        scope?.cancel()
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).also { it.launch { follow() } }
    }

    override fun onStopListening() {
        scope?.cancel()
        scope = null
        super.onStopListening()
    }

    override fun onDestroy() {
        scope?.cancel()
        super.onDestroy()
    }
}

/** Listening, or a meeting: on while it's going, and a tap ends it. */
abstract class CaptureTile(private val meeting: Boolean) : LiveTile() {
    override suspend fun follow() {
        val repo = yap.repository
        combine(repo.isAmbientListening, repo.activeMeetingStartedAt, repo.ambientHold, repo.settings) { listening, meetingAt, hold, settings ->
            val mine = listening && (meetingAt != null) == meeting
            show(mine, if (settings.privacyLockEnabled) "Privacy Lock is on" else if (!mine) "Off" else if (hold == Hold.GHOST) "Someone's a ghost" else if (hold != null) "Paused" else "Listening", !settings.privacyLockEnabled)
        }.collect {}
    }

    override fun onClick() {
        super.onClick()
        // By what's going on, not by how the tile looks: it may not have caught up yet.
        if (yap.repository.run { isAmbientListening.value && (activeMeetingStartedAt.value != null) == meeting }) {
            yap.haptics.lightClick()
            YapAmbientService.stop(this)
        } else open(ListenActivity.intent(this, meeting))
    }
}

class YapAmbientTile : CaptureTile(meeting = false)

class YapMeetingTile : CaptureTile(meeting = true)

/** On for an hour with a tap. Without the permission for it, or Bluetooth, it opens Yap where that can be put right. */
class YapGhostTile : LiveTile() {
    override suspend fun follow() = yap.ghost.status.collect { status ->
        val on = status.isOn || status.isTurningOn
        show(on, if (!on) "Off" else if (status.reach == GhostReach.READY) status.until?.let { "Until ${YapGhostService.clock(it)}" } ?: "On" else "Nobody is told", status.reach != GhostReach.UNSUPPORTED)
    }

    override fun onClick() {
        super.onClick()
        val ghost = yap.ghost
        yap.haptics.lightClick()
        if (ghost.status.value.run { isOn || isTurningOn }) return ghost.turnOff()
        ghost.refresh()
        if (ghost.status.value.reach == GhostReach.READY || ghost.status.value.reach == GhostReach.WAITING) ghost.turnOn()
        else open(Intent(Intent.ACTION_VIEW, "yap://settings/privacy".toUri(), this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
