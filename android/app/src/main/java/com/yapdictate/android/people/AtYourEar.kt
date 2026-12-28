package com.yapdictate.android.people

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.yapdictate.android.gestures.Ear
import com.yapdictate.android.gestures.EarTalk
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved

/** You can have what's new read to you. */
@Composable
internal fun LiftToHear(count: Int, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Surface(shape = carved(14.dp), color = colors.inverseSurface, contentColor = colors.inverseOnSurface, shadowElevation = 4.dp) {
            Row(Modifier.padding(start = 10.dp, end = 13.dp, top = 7.dp, bottom = 7.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Rounded.Hearing, null, Modifier.size(16.dp))
                Text(if (count == 1) "Lift the phone to hear it" else "Lift the phone to hear $count new", style = MaterialTheme.typography.labelMedium, maxLines = 1)
            }
        }
    }
}

/**
 * What you said with the phone at your ear, as a message that isn't sent yet. Colour runs across it
 * for as long as you can still stop it.
 */
@Composable
internal fun Saying(ear: EarTalk, modifier: Modifier = Modifier) {
    val phase = ear.phase
    val going = phase as? Ear.Going
    val text = going?.text ?: ear.live.takeIf { phase is Ear.YourTurn || phase is Ear.Settling } ?: return
    if (text.isBlank()) return
    var gone by remember(going?.sinceMillis) { mutableFloatStateOf(0f) }
    LaunchedEffect(going?.sinceMillis) {
        val from = going?.sinceMillis ?: return@LaunchedEffect
        while (gone < 1f) withFrameMillis { gone = ((android.os.SystemClock.uptimeMillis() - from).toFloat() / EarTalk.MOMENT_MS).coerceIn(0f, 1f) }
    }
    val colors = MaterialTheme.colorScheme
    val finish = LocalFinish.current
    val shape = carved(22.dp, 22.dp, 7.dp, 22.dp)
    val ink = if (finish.isFlowing) finish.onRibbon else colors.onPrimary
    val about = if (going == null) "Writing it down" else "Sending. Touch to change it"
    @Composable
    fun Words(ink: Color, modifier: Modifier) = Column(modifier.padding(horizontal = 15.dp, vertical = 9.dp)) {
        Text(text, style = MaterialTheme.typography.bodyLarge, color = ink)
        Text(about, Modifier.padding(top = 2.dp), style = MaterialTheme.typography.labelSmall, color = ink.copy(alpha = 0.85f))
    }
    Row(modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.End) {
        Surface(
            Modifier.widthIn(max = 280.dp).clip(shape).clickable(enabled = going != null, role = Role.Button, onClickLabel = "Change it", onClick = ear::hold).semantics { liveRegion = LiveRegionMode.Polite },
            shape, colors.primaryContainer, shadowElevation = 6.dp
        ) {
            Box {
                Words(colors.onPrimaryContainer, Modifier)
                Words(ink, Modifier.clearAndSetSemantics { }.drawWithContent {
                    clipRect(right = size.width * gone) {
                        drawRect(if (finish.isFlowing) finish.ribbonOver(size) else SolidColor(colors.primary))
                        if (finish.isFlowing) drawRect(Color.Black.copy(alpha = 0.16f))
                        this@drawWithContent.drawContent()
                    }
                })
            }
        }
    }
}
