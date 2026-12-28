package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.R
import com.yapdictate.android.ghost.GhostBluetooth
import com.yapdictate.android.ghost.GhostDuration
import com.yapdictate.android.ghost.GhostReach
import com.yapdictate.android.ghost.GhostWords
import com.yapdictate.android.service.YapGhostService
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.launch

/** Ask everybody's Yap near you not to hear you. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun GhostSection(activity: MainActivity) {
    val app = activity.yap
    val ghost = app.ghost
    val status by ghost.status.collectAsState()
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    if (status.reach == GhostReach.UNSUPPORTED) return
    val on = status.isOn || status.isTurningOn
    val back by animateColorAsState(if (on) colors.tertiary else colors.surfaceContainerHigh, MaterialTheme.motionScheme.defaultEffectsSpec(), label = "ghost")
    val ink = if (on) colors.onTertiary else colors.onSurface

    fun turnOn(how: GhostDuration) {
        scope.launch {
            if (!activity.ensurePermissions(GhostBluetooth.PERMISSIONS.toList())) { ghost.refresh(); return@launch app.emit("alo needs that to tell others near you") }
            // The notification says that it's on, and turns it off.
            activity.requestNotifications()
            ghost.refresh()
            // Android asks you itself, and comes back once you've answered.
            if (ghost.status.value.reach == GhostReach.OFF && !activity.turnOnBluetooth()) return@launch app.emit("Ghost Mode needs Bluetooth")
            ghost.refresh()
            if (ghost.turnOn(how) || ghost.status.value.isTurningOn) app.haptics.play(YapHaptic.REVEAL)
            else app.emit(GhostWords.obstacle(ghost.status.value.reach) ?: "That didn't work. Try again in a moment")
        }
    }

    Surface(Modifier.fillMaxWidth(), carved(32.dp), back, ink) {
        Column(Modifier.padding(22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            YapMorphBadge(MaterialShapes.Circle, MaterialShapes.Ghostish, on, if (on) colors.onTertiary else colors.tertiaryContainer, 88.dp, rotateDegrees = 0f) {
                Icon(painterResource(R.drawable.ic_yap_ghost), null, Modifier.size(38.dp), tint = if (on) colors.tertiary else colors.onTertiaryContainer)
            }
            Text(if (on) "You're a ghost" else GhostWords.TITLE, Modifier.padding(top = 12.dp), style = MaterialTheme.typography.headlineSmallEmphasized)
            Text(
                if (on) GhostWords.status(status, YapGhostService::clock) else GhostWords.EXPLANATION,
                Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center
            )
            val obstacle = GhostWords.obstacle(status.reach)
            if (on && obstacle != null) Surface(
                {
                    if (status.reach == GhostReach.NOT_ALLOWED) turnOn(GhostDuration.ONE_HOUR)
                    else scope.launch { activity.turnOnBluetooth(); ghost.refresh() }
                },
                Modifier.padding(top = 12.dp), shape = carved(18.dp), color = colors.errorContainer, contentColor = colors.onErrorContainer
            ) { Text(obstacle, Modifier.padding(horizontal = 16.dp, vertical = 10.dp), style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }
            if (on) Button(
                { app.haptics.play(YapHaptic.SETTLE); ghost.turnOff() }, shapes = ButtonDefaults.shapes(), modifier = Modifier.padding(top = 16.dp),
                colors = ButtonDefaults.buttonColors(containerColor = colors.onTertiary, contentColor = colors.tertiary)
            ) { Text("Be seen again", Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.titleMediumEmphasized) }
            else Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                GhostDuration.entries.forEach { how ->
                    Surface({ turnOn(how) }, Modifier.weight(1f), shape = CircleShape, color = colors.tertiary, contentColor = colors.onTertiary) {
                        Text(if (how.millis == null) "Stay" else how.label, Modifier.padding(vertical = 13.dp), style = MaterialTheme.typography.titleSmallEmphasized, textAlign = TextAlign.Center, maxLines = 1)
                    }
                }
            }
        }
    }
}
