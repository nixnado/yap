package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carvedAt
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.service.SoundCue
import com.yapdictate.android.service.SoundPack
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Settings → Sounds. Tap one to hear it; it's yours from then on. */
@Composable
internal fun SoundsSection(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val chosen = SoundPack.of(settings.soundPack)
    YapSegmentedSection {
        YapSegmentedSwitchRow(0, 1, "Sounds", "As alo starts and stops listening. Quiet whenever your phone is", settings.sounds) { on ->
            repo.updateSettings { it.copy(sounds = on) }
            if (on) app.sounds.preview(chosen)
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SoundPack.entries.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                pair.forEach { pack ->
                    PackCard(pack, settings.sounds && pack == chosen, Modifier.weight(1f)) {
                        repo.updateSettings { it.copy(sounds = true, soundPack = pack.id) }
                        app.haptics.lightClick()
                        app.sounds.preview(pack)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun PackCard(pack: SoundPack, on: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val back by animateColorAsState(if (on) colors.primary else colors.surfaceContainerHigh, MaterialTheme.motionScheme.fastEffectsSpec(), label = "pack")
    val ink = if (on) colors.onPrimary else colors.onSurface
    val corner by animateDpAsState(if (on) 40.dp else 24.dp, MaterialTheme.motionScheme.fastSpatialSpec(), label = "corner")
    var plays by remember { mutableIntStateOf(0) }
    val head = remember { Animatable(1f) }
    // The two halves of it: the start, and the end that goes with it.
    val bars by produceState(FloatArray(0), pack) { value = withContext(Dispatchers.Default) { pack.bars(SoundCue.PRESS, 18) + pack.bars(SoundCue.RELEASE, 12) } }
    LaunchedEffect(plays) { if (plays > 0) { head.snapTo(0f); head.animateTo(1f, tween(620, easing = LinearEasing)) } }
    Surface({ plays++; onClick() }, modifier, shape = carvedAt(corner), color = back, contentColor = ink) {
        Column(Modifier.padding(18.dp)) {
            Wave(bars, if (on) colors.onPrimary else colors.primary, { if (plays == 0) 1f else head.value }, Modifier.fillMaxWidth().height(44.dp))
            Text(pack.title, Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleMediumEmphasized, maxLines = 1)
            Text(pack.subtitle, style = MaterialTheme.typography.bodySmall, color = ink.copy(alpha = 0.8f), minLines = 2, maxLines = 2)
            Surface(Modifier.padding(top = 8.dp), CircleShape, if (on) colors.onPrimary else colors.tertiaryContainer, if (on) colors.primary else colors.onTertiaryContainer) {
                Text(pack.character, Modifier.padding(horizontal = 10.dp, vertical = 4.dp), style = MaterialTheme.typography.labelMedium)
            }
        }
    }
}

/** The sound itself, drawn as it plays. */
@Composable
private fun Wave(bars: FloatArray, color: Color, head: () -> Float, modifier: Modifier) = Canvas(modifier) {
    if (bars.isEmpty()) return@Canvas
    val step = size.width / bars.size
    val at = head() * bars.size
    bars.forEachIndexed { i, bar ->
        val tall = (bar * size.height).coerceAtLeast(step * 0.6f)
        drawRoundRect(
            if (i <= at) color else color.copy(alpha = 0.28f), Offset(i * step + step * 0.2f, (size.height - tall) / 2), Size(step * 0.6f, tall), CornerRadius(step * 0.3f)
        )
    }
}
