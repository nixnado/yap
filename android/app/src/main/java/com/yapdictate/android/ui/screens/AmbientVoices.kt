package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SuggestionChip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.core.YapTranscriptTurn
import com.yapdictate.android.core.voice
import com.yapdictate.android.people.PersonFace
import com.yapdictate.android.yap
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme
import kotlin.math.pow
import kotlin.math.sqrt

/** How one voice looks: the same wherever it turns up on the page. */
internal class VoiceLook(val colour: Color, val on: Color, val shape: Int, val initial: String, val person: YapPerson? = null)

/** Colours far enough apart to tell who's who at a glance. */
private val voiceThemes = listOf(
    YapThemeMode.COBALT, YapThemeMode.BUBBLEGUM, YapThemeMode.JUNGLE, YapThemeMode.TANGERINE,
    YapThemeMode.ULTRAVIOLET, YapThemeMode.LAGOON, YapThemeMode.CHERRY, YapThemeMode.SUNFLOWER,
)

private const val UNNAMED = "Speaker "
internal val String.isUnnamed: Boolean get() = startsWith(UNNAMED)

/**
 * You have the app's own colour, and somebody whose voice you've linked has theirs. Everyone else gets
 * one that starts from their name and is far enough from the others' to tell them apart. By
 * [YapTranscriptTurn.voice], in the order they were first heard.
 */
@Composable
internal fun rememberVoices(names: List<String>, all: List<YapPerson>, look: YapLook): Map<String, VoiceLook> {
    // That somebody wrote to you just now doesn't change how they look.
    val people = remember(all.map { listOf(it.id, it.name, it.theme, it.shape, it.chats) }) { all }
    val context = LocalContext.current
    val dark = look.isDark()
    val mine = MaterialTheme.colorScheme
    return remember(names, people, look, dark, mine) {
        val theirs = voiceThemes.map { yapColorScheme(context, look.copy(mode = it), dark) }
        // Not one that could be taken for you, or for somebody who's here already.
        val used = mutableListOf(mine.primary)
        names.associateWith { name ->
            val person = people.firstOrNull { it.id == name }
            val initial = if (person != null) person.initial else if (name.isUnnamed) name.removePrefix(UNNAMED).take(2).trim() else name.trim().take(1).uppercase().ifEmpty { "?" }
            when {
                name == YapSpeakers.OWNER -> VoiceLook(mine.primary, mine.onPrimary, 0, initial)
                else -> {
                    val first = name.lowercase().hashCode().mod(voiceThemes.size)
                    val order = voiceThemes.indices.map { (first + it) % voiceThemes.size }
                    val pick = order.firstOrNull { i -> used.all { apart(it, theirs[i].primary) > 0.16f } }
                        ?: order.maxBy { i -> used.minOf { apart(it, theirs[i].primary) } }
                    val scheme = person?.theme?.let { yapColorScheme(context, look.copy(mode = it), dark) } ?: theirs[pick]
                    used += scheme.primary
                    VoiceLook(scheme.primary, scheme.onPrimary, person?.shape ?: (pick + 1), initial, person)
                }
            }
        }
    }
}

/** How different two colours look, about 0 to 1. */
private fun apart(a: Color, b: Color): Float {
    val x = a.convert(ColorSpaces.Oklab)
    val y = b.convert(ColorSpaces.Oklab)
    return sqrt((x.red - y.red).pow(2) + (x.green - y.green).pow(2) + (x.blue - y.blue).pow(2))
}

@Composable
internal fun VoiceBadge(voice: VoiceLook, size: Dp, modifier: Modifier = Modifier) {
    if (voice.person != null) return PersonFace(voice.person, LocalContext.current.yap.repository.settings.collectAsState().value.look, "", size, modifier)
    ShapeBadge(voice.shape, voice.colour, size, modifier) {
        val px = with(LocalDensity.current) { (size * 0.44f).toSp() }
        Text(voice.initial, style = MaterialTheme.typography.titleMedium.copy(fontSize = px, lineHeight = px), fontWeight = FontWeight.ExtraBold, color = voice.on, maxLines = 1)
    }
}

/** A voice to put a name to. */
internal data class Unknown(
    val key: String?, val label: String,
    /** Your Mac heard it, in these lines: it's the Mac that knows its voices. */
    val onMac: Set<String> = emptySet(),
    /** It's known by name already, on your Mac or here. */
    val link: ChatLink? = null,
)

/** Everyone who was heard, most talkative first. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun VoicesSheet(turns: List<YapTranscriptTurn>, voices: Map<String, VoiceLook>, onDismiss: () -> Unit, onVoice: (List<YapTranscriptTurn>) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val heard = remember(turns) { turns.groupBy { it.voice }.toList().sortedByDescending { it.second.size } }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.surfaceContainerHigh) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding()) {
            Text("Who's been talking", Modifier.padding(horizontal = 24.dp), style = MaterialTheme.typography.headlineSmallEmphasized, color = colors.onSurface)
            Text(
                "Tap a voice to say whose it is. alo knows it from then on.", Modifier.padding(start = 24.dp, end = 24.dp, top = 4.dp, bottom = 14.dp),
                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant
            )
            LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                itemsIndexed(heard, key = { _, it -> it.first }) { i, (voice, lines) ->
                    val name = lines.last().speaker
                    val theirs = lines.last().person != null
                    SegmentedListItem(
                        onClick = { onVoice(lines) },
                        shapes = ListItemDefaults.segmentedShapes(i, heard.size),
                        colors = yapSegmentedItemColors(),
                        leadingContent = { voices[voice]?.let { VoiceBadge(it, 40.dp) } },
                        supportingContent = { Text(if (lines.size == 1) "Spoke once" else "Spoke ${lines.size} times") },
                        trailingContent = { Icon(if (theirs) Icons.AutoMirrored.Rounded.ArrowForward else Icons.Rounded.Edit, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant) },
                    ) { Text(name, style = MaterialTheme.typography.titleMediumEmphasized) }
                }
            }
        }
    }
}

@Composable
internal fun NameVoiceDialog(who: Unknown, people: List<YapPerson>, onDismiss: () -> Unit, onPerson: (YapPerson) -> Unit, onSave: (String) -> Unit) {
    var name by remember { mutableStateOf(if (who.label.isUnnamed) "" else who.label) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Who is ${who.label}?") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (who.onMac.isEmpty()) "alo learns this voice and knows it from now on." else "This changes the name here. To have the voice known from now on, name it in alo on your Mac.", style = MaterialTheme.typography.bodyMedium)
                OutlinedTextField(
                    name, { name = it.take(40) }, label = { Text("Name") }, singleLine = true, shape = carved(20.dp),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words), modifier = Modifier.fillMaxWidth()
                )
                if (people.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    people.forEach { SuggestionChip(onClick = { onPerson(it) }, label = { Text(it.name) }) }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onSave(name.trim()) }, enabled = name.isNotBlank()) { Text("Save") } },
        dismissButton = { TextButton(onClick = { onSave(YapSpeakers.OWNER) }) { Text("That's me") } },
    )
}
