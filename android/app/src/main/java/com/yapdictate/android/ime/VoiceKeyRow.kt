package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carvedAt
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Hold one while you talk, and it does something to those words. */
@Composable
internal fun VoiceKeyRow(held: VoiceKey?, onHold: (VoiceKey) -> Unit, onLift: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val hold by rememberUpdatedState(onHold)
    val lift by rememberUpdatedState(onLift)
    Row(modifier.fillMaxWidth().height(46.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        VoiceKey.entries.forEach { key ->
            val on = key == held
            // The one that's down takes room from the others.
            val wide by animateFloatAsState(if (on) 1.45f else 1f, springy(dampingRatio = 0.55f, stiffness = 700f), label = "wide")
            val round by animateDpAsState(if (on) 23.dp else 13.dp, springy(dampingRatio = 0.6f, stiffness = 900f), label = "round")
            Column(
                Modifier.weight(wide).fillMaxHeight().clip(carvedAt(round)).background(if (on) colors.tertiary else colors.surfaceContainerHighest)
                    .semantics { contentDescription = "Hold for ${key.label.lowercase()}: ${key.about}" }
                    .pointerInput(key) {
                        awaitEachGesture {
                            val down = awaitFirstDown()
                            down.consume()
                            hold(key)
                            try {
                                while (true) {
                                    val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                                    change.consume()
                                    if (!change.pressed) break
                                }
                            } finally {
                                lift()
                            }
                        }
                    },
                verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally
            ) {
                val ink = if (on) colors.onTertiary else colors.onSurface
                Text(key.sign, fontSize = 17.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold, color = ink, maxLines = 1)
                Text(key.label, fontSize = 10.5.sp, lineHeight = 12.sp, fontWeight = FontWeight.Medium, color = ink.copy(alpha = 0.75f), maxLines = 1)
            }
        }
    }
}

/** The words that were on offer as you began to talk, with the numbers you can call them by. */
@Composable
internal fun SayOne(words: List<String>, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        words.forEachIndexed { i, word ->
            Row(
                Modifier.weight(1f, fill = false).height(32.dp).clip(CircleShape).background(colors.surfaceContainerHighest).padding(start = 5.dp, end = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Box(Modifier.size(22.dp).clip(CircleShape).background(colors.tertiary).graphicsLayer { }, contentAlignment = Alignment.Center) {
                    Text("${i + 1}", fontSize = 12.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold, color = colors.onTertiary)
                }
                Text(word, style = MaterialTheme.typography.labelLarge, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}
