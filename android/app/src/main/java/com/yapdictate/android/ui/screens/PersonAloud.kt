package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carved
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.ChatMatch
import com.yapdictate.android.core.Ears
import com.yapdictate.android.core.HeardVoice
import com.yapdictate.android.core.OutLoud
import com.yapdictate.android.core.SeenChat
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.id
import com.yapdictate.android.core.voice
import com.yapdictate.android.people.appName
import com.yapdictate.android.people.rememberOutLoud
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.yap

/** This much of one talk, before the rest is a tap away. */
private const val LINES = 4

/** What they've said around you, talk by talk, the latest first. Each leads to the whole of it. */
@Composable
internal fun PersonAloud(activity: MainActivity, person: YapPerson, known: List<HeardVoice>) {
    val settings by activity.yap.repository.settings.collectAsState()
    if (settings.privacyLockEnabled) return Quiet("Privacy Lock is on", "What was said is hidden until you turn it off in Settings.", lock = true)
    val talks by rememberOutLoud(activity.yap, person.id)
    if (talks.isEmpty() && person.voices.isEmpty()) return Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp)) { LinkVoices(activity, person, known) }
    if (talks.isEmpty()) return Quiet("Nothing yet", "What ${person.name} says while Ambient listens, here or on your Mac, shows up on this page.")
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        items(talks, key = { it.talk.lines.first().id }) { SaidIn(activity, person, it) }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun SaidIn(activity: MainActivity, person: YapPerson, out: OutLoud) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val others = remember(out) { out.talk.lines.filter { it.person != person.id && !it.speaker.isUnnamed }.distinctBy { it.voice }.map { if (it.speaker == YapSpeakers.OWNER) "you" else it.speaker }.sortedBy { it != "you" } }
    Surface(
        onClick = { app.haptics.keyTick(); activity.showLine(out.said.first().ids.first()) },
        shape = carved(28.dp), color = colors.surfaceContainerHigh, contentColor = colors.onSurface,
        modifier = Modifier.fillMaxWidth().semantics { role = Role.Button }
    ) {
        Column(Modifier.padding(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(timeSpan(out.said.first().turn.timestampMillis, out.said.last().turn.timestampMillis), Modifier.weight(1f), style = MaterialTheme.typography.titleMediumEmphasized, color = colors.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (out.talk.ears != Ears.MAC) Icon(Icons.Rounded.Smartphone, "Heard by this phone", Modifier.size(16.dp), tint = colors.onSurfaceVariant)
                if (out.talk.ears != Ears.PHONE) Icon(Icons.Rounded.Laptop, "Heard by your Mac", Modifier.size(17.dp), tint = colors.onSurfaceVariant)
            }
            if (others.isNotEmpty()) Text("With ${listed(others)}", style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                out.said.take(LINES).forEach { Text(it.turn.text, style = MaterialTheme.typography.bodyLarge, maxLines = 6, overflow = TextOverflow.Ellipsis) }
            }
            val more = out.said.size - LINES
            if (more > 0) Text("$more more in Ambient", Modifier.padding(top = 8.dp), style = MaterialTheme.typography.labelLargeEmphasized, color = colors.primary)
        }
    }
}

/** "you, Ana and Ben", or "you, Ana and 3 others". */
internal fun listed(names: List<String>): String = when {
    names.size < 2 -> names.joinToString()
    names.size < 4 -> names.dropLast(1).joinToString() + " and " + names.last()
    else -> names.take(2).joinToString() + " and ${names.size - 2} others"
}

/** Saying which voice is theirs. alo never decides that by itself: a Mac mostly knows people by one name, and two can share it. */
@Composable
internal fun LinkVoices(activity: MainActivity, person: YapPerson, known: List<HeardVoice>, modifier: Modifier = Modifier, onDone: () -> Unit = {}) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val people by app.people.people.collectAsState()
    val free = remember(known, people) {
        val taken = people.flatMap { p -> p.voices.map { it.id } }.toSet()
        known.filter { it.link.id !in taken }.sortedBy { ChatMatch.likeName(it.link.title, person.name)?.ordinal ?: Int.MAX_VALUE }
    }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Which voice is ${person.name}'s?", style = MaterialTheme.typography.titleMedium, color = colors.onSurface)
        Text(
            if (free.isEmpty()) "Every voice that has a name is somebody's already. Tap one in Ambient to name it."
            else "These are the voices your Mac and this phone know by name. Pick one, and what it says shows up here. That stays on this phone.",
            Modifier.padding(bottom = 6.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant
        )
        free.forEach { voice ->
            Box {
                ChatRow(activity, SeenChat(voice.link, voice.atMillis), voice) {
                    app.people.link(person.id, voice.link)
                    app.haptics.play(YapHaptic.CLUNK)
                    app.emit("${voice.link.title} on ${appName(activity, voice.link.app)} is ${person.name}")
                    onDone()
                }
            }
        }
    }
}
