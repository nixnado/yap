package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.SetupStatus
import com.yapdictate.android.core.AdaptiveKeyMode
import com.yapdictate.android.core.ClipboardKeep
import com.yapdictate.android.core.KeyboardCurve
import com.yapdictate.android.ime.KeyReachStats
import com.yapdictate.android.ime.YapKeyReachability
import com.yapdictate.android.ime.outwardCurve
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapSegmentedActionRow
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.ui.screens.playground.PlaygroundDoor
import com.yapdictate.android.yap
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun KeyboardSettingsContent(activity: MainActivity, setup: SetupStatus) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val weights by YapKeyReachability.displayWeights.collectAsState()
    val stats by YapKeyReachability.statsSnapshot.collectAsState()
    val colors = MaterialTheme.colorScheme
    var sandboxText by remember { mutableStateOf("") }

    PlaygroundDoor(settings.tricks.done.size, { app.haptics.lightClick(); activity.playing = true })

    // 1. Setup & Activation
    YapSegmentedSection("Activation") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 1),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    if (setup.keyboardEnabled) "alo Keyboard is enabled" else "Keyboard is off",
                    style = MaterialTheme.typography.titleMediumEmphasized,
                )
                Text(
                    when {
                        setup.keyboardSelected -> "Active as your current keyboard"
                        setup.keyboardEnabled -> "Switch to alo from any text field"
                        else -> "Enable alo Keyboard in Android settings to type and dictate anywhere"
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (!setup.keyboardEnabled) {
                        Button(onClick = activity::openKeyboardSettings, shapes = ButtonDefaults.shapes()) { Text("Enable") }
                    } else if (!setup.keyboardSelected) {
                        Button(onClick = activity::showKeyboardPicker, shapes = ButtonDefaults.shapes()) { Text("Switch to alo") }
                    }
                    OutlinedButton(onClick = activity::openKeyboardSettings, shapes = ButtonDefaults.shapes()) { Text("System settings") }
                }
            }
        }
    }

    YapSegmentedSection("Keyboard style") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 1),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (curve in KeyboardCurve.entries) CurveTile(curve, settings.keyboardCurve == curve, Modifier.weight(1f)) {
                        app.haptics.lightClick()
                        repo.updateSettings { it.copy(keyboardCurve = curve) }
                    }
                }
                Text(
                    settings.keyboardCurve.subtitle,
                    style = MaterialTheme.typography.labelMediumEmphasized,
                    color = colors.primary,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
    }

    // 2. Organic Reachability Key Sizing + Visual Heatmap
    YapSegmentedSection("Adaptive key reachability") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 1),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "alo observes which letters you miss or clip with your thumbs and adapts touch targets — and can organically grow hard-to-reach keys between sessions.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                )
                YapConnectedButtonGroup(
                    items = AdaptiveKeyMode.entries,
                    selected = settings.keyboardAdaptiveMode,
                    onSelect = { mode ->
                        app.haptics.lightClick()
                        repo.updateSettings { it.copy(keyboardAdaptiveMode = mode) }
                    },
                ) { mode ->
                    Text(
                        when (mode) {
                            AdaptiveKeyMode.OFF -> "Off"
                            AdaptiveKeyMode.HITBOX_ONLY -> "Hitbox"
                            AdaptiveKeyMode.ORGANIC -> "Organic"
                        },
                        style = MaterialTheme.typography.labelLargeEmphasized,
                    )
                }
                Text(
                    settings.keyboardAdaptiveMode.subtitle,
                    style = MaterialTheme.typography.labelMediumEmphasized,
                    color = colors.primary,
                )
                ReachabilityMapPreview(
                    weights = if (settings.keyboardAdaptiveMode == AdaptiveKeyMode.ORGANIC) weights else emptyMap(),
                    stats = stats,
                )
                val obs = remember(stats) { stats.values.sumOf { it.hits + it.misses } }
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        if (obs == 0) "Learning as you type" else "$obs taps observed",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSurfaceVariant,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = {
                        app.haptics.lightClick()
                        YapKeyReachability.loadSampleReachProfile()
                        repo.updateSettings { it.copy(keyboardAdaptiveMode = AdaptiveKeyMode.ORGANIC) }
                        app.emit("Sample thumb reach profile applied")
                    }) { Text("Preview fit") }
                    TextButton(
                        onClick = {
                            app.haptics.lightClick()
                            YapKeyReachability.reset()
                            app.emit("Key sizes reset to uniform")
                        },
                        enabled = obs > 0,
                    ) { Text("Reset") }
                }
            }
        }
    }

    // 3. Typing & Toolbar Preferences (true Android 17 segmented switch group)
    YapSegmentedSection("Typing & toolbar") {
        YapSegmentedSwitchRow(
            index = 0, count = 5,
            title = "Clipboard paste bar",
            subtitle = "Shows what you copied for a moment, then clears. Tap it to paste",
            checked = settings.keyboardClipboardStrip,
            onCheckedChange = { v -> repo.updateSettings { it.copy(keyboardClipboardStrip = v) } },
        )
        YapSegmentedSwitchRow(
            index = 1, count = 5,
            title = "Key press pop-up",
            subtitle = "Float a crisp letter preview above your thumb",
            checked = settings.keyboardKeyPreview,
            onCheckedChange = { v -> repo.updateSettings { it.copy(keyboardKeyPreview = v) } },
        )
        YapSegmentedSwitchRow(
            index = 2, count = 5,
            title = "Word suggestions",
            subtitle = "Completions and next-word predictions",
            checked = settings.keyboardSuggestions,
            onCheckedChange = { v -> repo.updateSettings { it.copy(keyboardSuggestions = v) } },
        )
        YapSegmentedSwitchRow(
            index = 3, count = 5,
            title = "Autocorrect",
            subtitle = "Fixes typos on space; backspace once to undo",
            checked = settings.keyboardAutocorrect,
            onCheckedChange = { v -> repo.updateSettings { it.copy(keyboardAutocorrect = v) } },
        )
        YapSegmentedSwitchRow(
            index = 4, count = 5,
            title = "Glide typing",
            subtitle = "Slide across letters to type words",
            checked = settings.keyboardGlideTyping,
            onCheckedChange = { v -> repo.updateSettings { it.copy(keyboardGlideTyping = v) } },
        )
    }
    Text(
        "Tips: hold a key and slide for its number, accents and signs. Hold comma or the emoji button and slide to a favourite (stay on one to pin it). Drag along the space bar to move the cursor. Drag left from delete to erase exactly what you want (slow for letters, fast for words). Hold the mic for push-to-talk. The rest is in the Playground.",
        style = MaterialTheme.typography.bodySmall,
        color = colors.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 12.dp),
    )

    YapSegmentedSection("How you write") {
        YapSegmentedActionRow(
            index = 0, count = 1,
            title = "What it has learned",
            subtitle = "Sentences you've written and what you say after what, to finish yours and suggest the next. It stays on this phone, sealed, and nothing is learned in private fields or under Privacy Lock.",
            action = "Forget",
        ) {
            app.haptics.keyTick()
            app.writing.forgetLearned()
            app.emit("Forgotten. Your pocket and your words are still there")
        }
    }

    YapSegmentedSection("Clipboard history") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 3),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Keep what you copy for", style = MaterialTheme.typography.titleSmallEmphasized)
                YapConnectedButtonGroup(
                    items = ClipboardKeep.entries,
                    selected = settings.clipboardKeep,
                    onSelect = { keep ->
                        app.haptics.lightClick()
                        repo.updateSettings { it.copy(clipboardKeep = keep) }
                    },
                    contentPadding = PaddingValues(horizontal = 4.dp),
                ) { keep ->
                    Text(keep.label, style = MaterialTheme.typography.labelMediumEmphasized, maxLines = 1)
                }
            }
        }
        YapSegmentedSwitchRow(
            index = 1, count = 3,
            title = "Pinned clips expire too",
            subtitle = if (settings.clipboardPinsExpire) "Pinned clips go after the same time" else "Pinned clips stay until you unpin or clear them",
            checked = settings.clipboardPinsExpire,
            onCheckedChange = { v -> repo.updateSettings { it.copy(clipboardPinsExpire = v) } },
        )
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 2, count = 3),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "One-time codes, card and bank account numbers, passwords, and anything an app marks as sensitive are never kept. alo tells most of them by how they look, so clear the history if one slips through.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                )
                OutlinedButton(
                    onClick = {
                        app.haptics.keyTick()
                        repo.clearClipboard()
                        app.emit("Clipboard history cleared")
                    },
                    shapes = ButtonDefaults.shapes(),
                ) { Text("Clear all, pinned too") }
            }
        }
    }

    // 4. Built-in Sandbox to test the keyboard right away!
    YapSegmentedSection("Try the keyboard") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 1),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = sandboxText,
                    onValueChange = { sandboxText = it },
                    placeholder = { Text("Tap here to test alo Keyboard, clipboard bar & organic keys…") },
                    shape = carved(20.dp),
                    minLines = 2,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (sandboxText.isNotEmpty()) {
                    FilledTonalButton(
                        onClick = { sandboxText = "" },
                        shapes = ButtonDefaults.shapes(),
                    ) { Text("Clear") }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun ReachabilityMapPreview(
    weights: Map<Char, Float>,
    stats: Map<Char, KeyReachStats>,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(carved(20.dp))
            .background(colors.surfaceContainerHighest.copy(alpha = 0.7f))
            .padding(horizontal = 8.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        YapKeyReachability.rows.forEachIndexed { rowIdx, row ->
            Row(
                Modifier.fillMaxWidth().height(34.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                YapKeyReachability.layout.edge(rowIdx).let { if (it > 0) Spacer(Modifier.weight(it)) }
                row.forEach { ch ->
                    val targetW = weights[ch] ?: 1f
                    val animW by animateFloatAsState(
                        targetW,
                        MaterialTheme.motionScheme.defaultSpatialSpec(),
                        label = "prev-$ch",
                    )
                    val deltaPct = ((targetW - 1f) * 100f).roundToInt()
                    val grown = deltaPct >= 4
                    val trimmed = deltaPct <= -4
                    val bg = when {
                        grown -> colors.primaryContainer
                        trimmed -> colors.surfaceContainerLow
                        else -> colors.surfaceContainerHigh
                    }
                    val fg = when {
                        grown -> colors.onPrimaryContainer
                        trimmed -> colors.onSurfaceVariant
                        else -> colors.onSurface
                    }
                    Box(
                        Modifier
                            .weight(animW.coerceAtLeast(0.6f))
                            .fillMaxHeight()
                            .clip(carved(8.dp))
                            .background(bg),
                        contentAlignment = Alignment.Center,
                    ) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(
                                ch.uppercaseChar().toString(),
                                fontSize = 11.sp,
                                fontWeight = if (grown) FontWeight.Bold else FontWeight.Medium,
                                color = fg,
                                lineHeight = 11.sp,
                            )
                            if (grown || trimmed) {
                                Text(
                                    if (deltaPct > 0) "+$deltaPct%" else "$deltaPct%",
                                    fontSize = 7.5.sp,
                                    color = fg.copy(alpha = 0.85f),
                                    lineHeight = 8.sp,
                                )
                            }
                        }
                    }
                }
                YapKeyReachability.layout.edge(rowIdx).let { if (it > 0) Spacer(Modifier.weight(it)) }
            }
        }
    }
}

/** The keyboard under an app, in small, with its corners going the way [curve] does. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun CurveTile(curve: KeyboardCurve, chosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val bend by animateFloatAsState(
        if (chosen) 1f else 0.7f,
        MaterialTheme.motionScheme.defaultSpatialSpec(),
        label = "bend",
    )
    val ring by animateDpAsState(
        if (chosen) 2.5.dp else 0.dp,
        MaterialTheme.motionScheme.fastSpatialSpec(),
        label = "ring",
    )
    val shape = carved(20.dp)
    Column(
        modifier.clip(shape).selectable(chosen, role = Role.RadioButton, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Canvas(
            Modifier.fillMaxWidth().height(104.dp).clip(shape).background(colors.surfaceContainerHighest)
                .then(if (ring > 0.dp) Modifier.border(ring, colors.primary, shape) else Modifier)
        ) {
            val top = size.height * 0.46f
            val radius = 20.dp.toPx() * bend
            for (i in 0..1) drawRoundRect(
                colors.onSurfaceVariant.copy(alpha = 0.35f), Offset(size.width * 0.24f, 14.dp.toPx() + i * 11.dp.toPx()),
                Size(size.width * (if (i == 0) 0.52f else 0.34f), 5.dp.toPx()), CornerRadius(3.dp.toPx())
            )
            if (curve == KeyboardCurve.OUTWARD) {
                outwardCurve(colors.primaryContainer, radius, top)
                drawRect(colors.primaryContainer, Offset(0f, top), Size(size.width, size.height - top))
            } else {
                drawRoundRect(colors.primaryContainer, Offset(0f, top), Size(size.width, size.height), CornerRadius(radius))
            }
            val gap = 5.dp.toPx()
            val side = 16.dp.toPx()
            for (row in 0..1) {
                val keys = 6 - row
                val width = (size.width - 2 * side - gap * 5) / 6
                val from = side + row * (width + gap) / 2
                for (i in 0 until keys) drawRoundRect(
                    colors.onPrimaryContainer.copy(alpha = 0.3f), Offset(from + i * (width + gap), top + 15.dp.toPx() + row * 17.dp.toPx()),
                    Size(width, 12.dp.toPx()), CornerRadius(4.dp.toPx())
                )
            }
        }
        Text(
            curve.label,
            style = if (chosen) MaterialTheme.typography.labelLargeEmphasized else MaterialTheme.typography.labelLarge,
            color = if (chosen) colors.primary else colors.onSurfaceVariant,
            modifier = Modifier.padding(vertical = 8.dp),
        )
    }
}
