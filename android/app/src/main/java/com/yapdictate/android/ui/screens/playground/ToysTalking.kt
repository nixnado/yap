package com.yapdictate.android.ui.screens.playground

import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.DictationTone
import com.yapdictate.android.ime.PocketDraft
import com.yapdictate.android.ime.ProofCard
import com.yapdictate.android.ime.ReplyPad
import com.yapdictate.android.ime.SayOne
import com.yapdictate.android.ime.StanceReplies
import com.yapdictate.android.ime.ToneDial
import com.yapdictate.android.ime.TypingFixes
import com.yapdictate.android.ime.VoiceKey
import com.yapdictate.android.ime.VoiceKeyRow
import com.yapdictate.android.ime.VoiceWords
import com.yapdictate.android.service.YapHaptic
import kotlinx.coroutines.delay

@Composable
internal fun ReplyPadToy(app: YapApplication) {
    val all = listOf("Dinner at ours on Friday?", "Can you send me the photos?", "When will you be home?", "Sorry I'm late!")
    var message by remember { mutableStateOf(all[0]) }
    var across by remember { mutableIntStateOf(2) }
    var up by remember { mutableIntStateOf(1) }
    var sent by remember { mutableStateOf<String?>(null) }
    val text = remember(message, across, up) { StanceReplies.reply(message, across, up) }
    Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        ToyBubble(message, mine = false)
        Box(Modifier.fillMaxWidth().height(48.dp)) { sent?.let { key(it) { ToyBubble(it, mine = true) } } }
        ReplyPad(
            text, written = false, across, up, onStance = { a, u -> if (a != across || u != up) { across = a; up = u; app.haptics.play(YapHaptic.DETENT) } }, onSettle = {},
            onUse = { sent = text; app.haptics.dictationLanded() }, modifier = Modifier.weight(1f)
        )
        Along { all.forEach { m -> Pick(m, m == message, { app.haptics.lightClick(); message = m; sent = null }, height = 40.dp) } }
    }
}

@Composable
internal fun FollowUpsToy(app: YapApplication) {
    val firsts = listOf("On my way", "Can you pick up milk?", "Happy birthday!", "Running late", "Good night", "See you at 7")
    var chat by remember { mutableStateOf(listOf(firsts[0])) }
    val next = remember(chat) { app.writing.followUps.offer(chat.last(), null) }
    ToyFrame(top = {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) { chat.takeLast(4).forEachIndexed { i, m -> key("$m$i") { ToyBubble(m, mine = true) } } }
    }) {
        Text(if (next.isEmpty()) "Nothing comes to mind after that" else "You might say", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Picks(Modifier.height(108.dp)) { next.forEach { m -> Pick(m, true, { app.haptics.dictationLanded(); chat = chat + m }) } }
        Text("Or start with", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Along { firsts.forEach { m -> Pick(m, false, { app.haptics.lightClick(); chat = listOf(m) }) } }
    }
}

/** The real pocket: what you put in here is there in any chat. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun PocketToy(app: YapApplication) {
    val drafts by app.writing.pocket.drafts.collectAsState()
    val locked = app.repository.settings.collectAsState().value.privacyLockEnabled
    var text by remember { mutableStateOf("") }
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(horizontal = 18.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (locked) return@Column Text("Privacy Lock is on, so your pocket is shut.", Modifier.fillMaxWidth().padding(40.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
        OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), placeholder = { Text("Tell Ben the keys are under the mat") }, shape = carved(26.dp), maxLines = 3)
        Button(
            {
                if (app.writing.pocket.save(text) != null) { text = ""; app.haptics.play(YapHaptic.CLUNK) } else { app.haptics.play(YapHaptic.WOBBLE); app.emit("Your pocket is full. Throw something out first") }
            },
            shapes = ButtonDefaults.shapes(), enabled = text.isNotBlank(), modifier = Modifier.fillMaxWidth().height(54.dp)
        ) { Icon(Icons.Rounded.Inventory2, null, Modifier.padding(end = 8.dp).size(20.dp)); Text("Into the pocket", style = MaterialTheme.typography.titleMediumEmphasized) }
        if (drafts.isEmpty()) Text(
            "Nothing in it yet. Things stay for a week, and leave when you use them.", Modifier.fillMaxWidth().padding(24.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant
        )
        LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(drafts, key = { it.id }) { d -> Draft(d, Modifier.animateItem()) { app.haptics.play(YapHaptic.UNDO); app.writing.pocket.remove(d.id) } }
        }
    }
}

@Composable
private fun Draft(draft: PocketDraft, modifier: Modifier, onRemove: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(modifier.fillMaxWidth(), shape = carved(26.dp), color = colors.tertiaryContainer, contentColor = colors.onTertiaryContainer) {
        Row(Modifier.padding(start = 18.dp, end = 6.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(draft.label, style = MaterialTheme.typography.titleMediumEmphasized)
                Text(draft.text, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text("Type “${draft.label.take(2).lowercase()}” in any chat", Modifier.padding(top = 3.dp), style = MaterialTheme.typography.labelMedium, color = colors.onTertiaryContainer.copy(alpha = 0.7f))
            }
            IconButton(onRemove) { Icon(Icons.Rounded.Close, "Throw it out") }
        }
    }
}

@Composable
internal fun SentencesToy(app: YapApplication) {
    val starts = listOf("Can you ", "Thanks for ", "I'll be there ", "Let me know ", "How about ", "Do you want ")
    var text by remember { mutableStateOf(starts[0]) }
    val ends = remember(text) { app.writing.sentences.finish(text) }
    ToyFrame(top = { ToyField(text) }) {
        Text(if (ends.isEmpty()) "That's a whole sentence" else "Tap an ending", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Picks(Modifier.height(116.dp)) { ends.forEach { e -> Pick(e, true, { app.haptics.dictationLanded(); text += e }) } }
        Along { starts.forEach { s -> Pick(s.trim() + "…", s == text, { app.haptics.lightClick(); text = s }) } }
    }
}

private const val SAID = "um so I was thinking we we could meet Ana on Thursday, and then uh get lunch after"

/** [SAID] as each tone would have it; polishing is Nano's to do, so this one is only what it would be about. */
private fun toned(app: YapApplication, tone: DictationTone): String = when (tone) {
    DictationTone.VERBATIM -> SAID
    DictationTone.CLEAN -> app.repository.formatDictation(SAID)
    DictationTone.POLISHED -> "I was thinking we could meet Ana on Thursday and get lunch afterwards."
    DictationTone.BULLETS -> TypingFixes.asList(app.repository.formatDictation(SAID))
}

@Composable
internal fun ProofToy(app: YapApplication) {
    var tone by remember { mutableStateOf(DictationTone.CLEAN) }
    var landed by remember { mutableStateOf<String?>(null) }
    var round by remember { mutableIntStateOf(0) }
    Column(Modifier.fillMaxSize().padding(horizontal = 8.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        ToyField(landed ?: "", Modifier.padding(horizontal = 10.dp))
        Box(Modifier.weight(1f)) {
            key(round) {
                ProofCard(
                    toned(app, tone), false, tone, { tone = it }, onTick = { app.haptics.play(YapHaptic.DETENT) },
                    onInsert = { landed = toned(app, tone); app.haptics.dictationLanded(); round++ }, onDrop = { landed = null; app.haptics.play(YapHaptic.UNDO); round++ }, onLater = { app.haptics.play(YapHaptic.CLUNK); round++ }
                )
            }
        }
    }
}

@Composable
internal fun ToneToy(app: YapApplication) {
    val tone = app.repository.settings.collectAsState().value.tricks.tone
    ToyFrame(top = { Hop(toned(app, tone), MaterialTheme.typography.headlineSmallEmphasized, align = if (tone == DictationTone.BULLETS) TextAlign.Start else TextAlign.Center) }) {
        Text(tone.about, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        ToneDial(tone, { t -> app.repository.updateSettings { it.copy(tricks = it.tricks.copy(tone = t)) } }, { app.haptics.play(YapHaptic.DETENT) }, height = 58.dp)
    }
}

@Composable
internal fun VoiceKeysToy(app: YapApplication) {
    val said = mapOf(VoiceKey.TITLE to "the lord of the rings", VoiceKey.DIGITS to "call four one five oh one", VoiceKey.CODE to "user dot name open paren close paren", VoiceKey.EMOJI to "great job thumbs up")
    var held by remember { mutableStateOf<VoiceKey?>(null) }
    var last by remember { mutableStateOf(VoiceKey.DIGITS) }
    val words = said.getValue(last).split(' ')
    var heard by remember { mutableIntStateOf(99) }
    LaunchedEffect(held) {
        val key = held ?: return@LaunchedEffect Unit.also { heard = 99 }
        last = key
        heard = 0
        // About as fast as you'd say it.
        repeat(said.getValue(key).split(' ').size) { delay(190); heard++; app.haptics.play(YapHaptic.SYLLABLE) }
    }
    val part = words.take(heard).joinToString(" ")
    val change = { t: String -> VoiceWords.change(last, t) { if (it == "thumbs up") "👍" else null } }
    ToyFrame(top = {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.Mic, null, tint = if (held != null) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.onSurfaceVariant)
                Text("“${words.joinToString(" ")}”", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Hop(change(part).ifEmpty { "…" }, MaterialTheme.typography.displaySmallEmphasized, color = MaterialTheme.colorScheme.tertiary)
        }
    }) {
        Text("Hold one down", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        VoiceKeyRow(held, { app.haptics.play(YapHaptic.THOCK); held = it }, { app.haptics.keyTick(); held = null }, Modifier.height(74.dp))
    }
}

@Composable
internal fun SpeakToPickToy(app: YapApplication) {
    val offered = listOf("there", "their", "they're")
    var said by remember { mutableStateOf("the second one") }
    val at = remember(said) { VoiceWords.picked(said, offered) }
    ToyFrame(top = {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Text("“$said”", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Hop(at?.let { offered[it] } ?: said, MaterialTheme.typography.displayMediumEmphasized, color = if (at != null) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface)
            if (at == null) Text("You were just talking, so it's written down", style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }) {
        SayOne(offered)
        Text("Say", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Picks { listOf("the second one", "their", "number three", "pick the first one", "there you go").forEach { s -> Pick(s, s == said, { said = s; app.haptics.play(if (VoiceWords.picked(s, offered) != null) YapHaptic.THOCK else YapHaptic.KEY_REPEAT) }) } }
    }
}
