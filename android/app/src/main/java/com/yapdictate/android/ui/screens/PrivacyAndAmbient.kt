package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.Export
import com.yapdictate.android.core.OneRoom
import com.yapdictate.android.core.WatchWords
import com.yapdictate.android.core.YapSettings
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.components.YapSegmentedActionRow
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Settings → Privacy. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun PrivacySection(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val itself by repo.lockedItself.collectAsState()
    val paired = repo.syncState.collectAsState().value.isPaired
    var clearing by remember { mutableStateOf<Clear?>(null) }

    LockCard(settings.privacyLockEnabled, itself) {
        app.haptics.play(if (settings.privacyLockEnabled) YapHaptic.LIFT_OFF else YapHaptic.THOCK)
        repo.updateSettings { it.copy(privacyLockEnabled = !it.privacyLockEnabled) }
    }
    GhostSection(activity)
    if (paired) YapSegmentedSection("While it's locked") {
        YapSegmentedSwitchRow(
            0, 1, "Your Mac may still write your dictations", if (settings.macWhileLocked) "What you dictate goes to your own Mac, encrypted, and nowhere else" else "Off: what you dictate stays on this phone",
            settings.macWhileLocked
        ) { on -> repo.updateSettings { it.copy(macWhileLocked = on) } }
    }
    SpeechPrivacySection(activity)

    val scope = rememberCoroutineScope()
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/markdown")) { to: Uri? ->
        // Locked while the picker was open, say.
        if (to == null || repo.settings.value.privacyLockEnabled) return@rememberLauncherForActivityResult
        scope.launch {
            val done = withContext(Dispatchers.IO) {
                runCatching { activity.contentResolver.openOutputStream(to, "wt")!!.use { it.write(Export.history(repo.history.value, repo.who.value.named(OneRoom.of(repo.turns.value)).shown).toByteArray()) } }.isSuccess
            }
            app.emit(if (done) "Saved" else "alo couldn't save it there")
        }
    }
    YapSegmentedSection("What alo has kept") {
        YapSegmentedActionRow(0, 3, "Save it as a file", if (settings.privacyLockEnabled) "Turn Privacy Lock off first" else "Your dictations and what Ambient heard. It goes only where you put it", "Save") {
            if (settings.privacyLockEnabled) app.emit("Turn Privacy Lock off first") else save.launch("alo history.md")
        }
        YapSegmentedActionRow(1, 3, "Dictations", "Every one of them, from this phone", "Delete") { clearing = Clear.DICTATIONS }
        YapSegmentedActionRow(2, 3, "What Ambient heard", "Meetings and marks too", "Delete") { clearing = Clear.HEARD }
    }
    clearing?.let { what ->
        AlertDialog(
            onDismissRequest = { clearing = null }, icon = { Icon(Icons.Rounded.DeleteOutline, null) },
            title = { Text(if (what == Clear.DICTATIONS) "Delete all dictations?" else "Delete all Ambient has heard?") },
            text = { Text("They're gone from this phone, and a sync with your Mac won't bring them back. It can't be undone. Your notes, words and snippets stay.") },
            confirmButton = {
                TextButton({
                    if (what == Clear.DICTATIONS) repo.clearHistory() else repo.clearTimeline()
                    app.haptics.play(YapHaptic.UNDO)
                    clearing = null
                }) { Text("Delete", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton({ clearing = null }) { Text("Keep") } }
        )
    }
}

private enum class Clear { DICTATIONS, HEARD }

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LockCard(locked: Boolean, itself: Boolean, onTurn: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth(), carved(32.dp), if (locked) colors.primary else colors.primaryContainer, if (locked) colors.onPrimary else colors.onPrimaryContainer) {
        Column(Modifier.padding(22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            YapMorphBadge(MaterialShapes.Cookie9Sided, MaterialShapes.Clover4Leaf, locked, if (locked) colors.onPrimary else colors.primary, 88.dp) {
                Icon(if (locked) Icons.Rounded.Lock else Icons.Rounded.LockOpen, null, Modifier.size(38.dp), tint = if (locked) colors.primary else colors.onPrimary)
            }
            Text("Privacy Lock is ${if (locked) "on" else "off"}", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.headlineSmallEmphasized)
            Text(
                when {
                    itself -> "alo couldn't read its settings, so it locked itself to be safe. Nothing you've kept is lost. Turn it off if you didn't want it on."
                    locked -> "Everything said, written or copied is hidden, here and in the keyboard and widgets. Nothing listens around you, and nothing new is learned. You can still dictate."
                    else -> "One tap hides everything said, written or copied, and stops all listening around you."
                },
                Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyMedium, textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
            Button(
                onTurn, shapes = ButtonDefaults.shapes(), modifier = Modifier.padding(top = 16.dp),
                colors = ButtonDefaults.buttonColors(containerColor = if (locked) colors.onPrimary else colors.primary, contentColor = if (locked) colors.primary else colors.onPrimary)
            ) { Text(if (locked) "Turn it off" else "Lock alo", Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.titleMediumEmphasized) }
        }
    }
}

/** Settings → Ambient. */
@Composable
internal fun AmbientSection(activity: MainActivity) {
    val repo = activity.yap.repository
    val s by repo.settings.collectAsState()
    fun set(change: (YapSettings) -> YapSettings) = repo.updateSettings(change)
    YapSegmentedSection("Listening") {
        YapSegmentedSwitchRow(0, 4, "Listen when alo opens", "Ambient starts by itself each time you open alo afresh", s.ambientOnOpen) { on -> set { it.copy(ambientOnOpen = on) } }
        YapSegmentedSwitchRow(1, 4, "Flip to pause", "Turn the phone face down to pause, face up to go on", s.flipToPause) { on -> set { it.copy(flipToPause = on) } }
        YapSegmentedSwitchRow(2, 4, "Knock to mark", "Knock twice on the back of the phone to mark the moment", s.knockToMark) { on -> set { it.copy(knockToMark = on) } }
        YapSegmentedSwitchRow(3, 4, "Tell voices apart by direction", "Uses both microphones", s.speakerDirection) { on -> set { it.copy(speakerDirection = on) } }
    }
    YapSegmentedSection("Words you're waiting for") {
        YapSegmentedSwitchRow(0, 2, "Tell me when they're said", "Your name, or anything else. It works while Ambient listens, and never leaves this phone", s.mentionAlerts) { on ->
            if (on) activity.requestNotifications()
            set { it.copy(mentionAlerts = on) }
        }
        WordChips(s.watchWords) { words -> set { it.copy(watchWords = words, mentionAlerts = it.mentionAlerts || words.isNotEmpty() && it.watchWords.isEmpty()) }; if (words.isNotEmpty()) activity.requestNotifications() }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)
@Composable
private fun WordChips(typed: String, onChange: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val words = WatchWords.parse(typed)
    var next by rememberSaveable { mutableStateOf("") }
    fun add() {
        if (next.isNotBlank()) onChange((words + WatchWords.parse(next)).joinToString(", "))
        next = ""
    }
    SegmentedListItem(shapes = ListItemDefaults.segmentedShapes(1, 2), colors = yapSegmentedItemColors()) {
        Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (words.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                words.forEach { word ->
                    Surface(onClick = { onChange((words - word).joinToString(", ")) }, shape = CircleShape, color = colors.tertiaryContainer, contentColor = colors.onTertiaryContainer) {
                        Row(Modifier.padding(start = 16.dp, end = 10.dp, top = 9.dp, bottom = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(word, style = MaterialTheme.typography.titleSmallEmphasized)
                            Icon(Icons.Rounded.Close, "Remove $word", Modifier.size(16.dp))
                        }
                    }
                }
            }
            TextField(
                next, { v -> if (v.endsWith(",")) { next = v.dropLast(1); add() } else next = v }, Modifier.fillMaxWidth(), placeholder = { Text(if (words.isEmpty()) "Your name, for a start" else "Another word") },
                singleLine = true, shape = CircleShape, keyboardOptions = KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { add() },
                trailingIcon = { if (next.isNotBlank()) TextButton({ add() }) { Text("Add") } },
                colors = TextFieldDefaults.colors(focusedContainerColor = colors.surfaceContainerHighest, unfocusedContainerColor = colors.surfaceContainerHighest, focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent)
            )
        }
    }
}
