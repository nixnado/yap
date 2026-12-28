package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.ChatMatch
import com.yapdictate.android.core.HeardVoice
import com.yapdictate.android.core.isChat
import com.yapdictate.android.core.isId
import com.yapdictate.android.core.isVoice
import com.yapdictate.android.people.where
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.SeenChat
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.id
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.people.appName
import com.yapdictate.android.people.personColors
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Chats that look like they're with one person, for you to say. */
@Composable
internal fun rememberMatches(people: List<YapPerson>, seen: List<SeenChat>, apart: Set<String>): State<List<Match>> =
    produceState(emptyList(), people, seen, apart) { value = withContext(Dispatchers.Default) { ChatMatch.find(people, seen, apart) } }

private val Match.key: String get() = listOfNotNull(person?.id, other?.id).joinToString() + chats.joinToString { it.id }

/** The first of [matches], and the next once you've said. */
@Composable
internal fun SamePerson(activity: MainActivity, matches: List<Match>, voices: Map<String, HeardVoice>, modifier: Modifier = Modifier, onSaid: (String) -> Unit) {
    AnimatedContent(
        matches.first(), modifier, contentKey = { it.key }, label = "match",
        transitionSpec = { (scaleIn(springy(dampingRatio = 0.7f, stiffness = 420f), initialScale = 0.86f) + fadeIn()) togetherWith (scaleOut(targetScale = 0.92f) + fadeOut()) }
    ) { match -> MatchCard(activity, match, voices, matches.size - 1, onSaid) }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MatchCard(activity: MainActivity, match: Match, voices: Map<String, HeardVoice>, more: Int, onSaid: (String) -> Unit) {
    val app = activity.yap
    val settings by app.repository.settings.collectAsState()
    val theirs = match.person?.let { personColors(it, settings.look) } ?: MaterialTheme.colorScheme
    /** The ones you say aren't theirs. */
    var not by remember(match.key) { mutableStateOf(emptySet<String>()) }
    val chosen = match.chats.filter { it.id !in not }
    Surface(shape = carved(32.dp), color = theirs.primaryContainer, contentColor = theirs.onPrimaryContainer, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(horizontalArrangement = Arrangement.spacedBy((-10).dp)) {
                    if (match.person == null) ShapeBadge(8, theirs.primary, 52.dp) { Text(match.name.take(1).uppercase(), style = MaterialTheme.typography.titleLargeEmphasized, color = theirs.onPrimary) }
                    listOfNotNull(match.person, match.other).forEach { PersonBadge(it, settings.look, 52.dp) }
                }
                Column(Modifier.weight(1f).padding(start = 14.dp)) {
                    Text("Same person?", style = MaterialTheme.typography.titleLargeEmphasized)
                    Text(
                        match.other?.let { "${match.name} and ${it.name}" } ?: match.name,
                        style = MaterialTheme.typography.bodyMedium, color = theirs.onPrimaryContainer.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
                if (more > 0) Text("$more more", style = MaterialTheme.typography.labelMedium, color = theirs.onPrimaryContainer.copy(alpha = 0.7f))
            }
            Column(Modifier.padding(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                match.person?.links.orEmpty().forEach { ChatLine(activity, it, null) }
                match.chats.forEach { chat ->
                    ChatLine(activity, chat, chosen = chat.id !in not, fixed = match.other != null, voices[chat.id]) {
                        app.haptics.keyTick()
                        not = if (chat.id in not) not - chat.id else not + chat.id
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(
                    onClick = { app.haptics.play(YapHaptic.UNDO); app.chats.keepApart(match) }, shapes = ButtonDefaults.shapes(),
                    colors = ButtonDefaults.textButtonColors(contentColor = theirs.onPrimaryContainer)
                ) { Text("Not the same") }
                Spacer(Modifier.weight(1f))
                Button(
                    onClick = {
                        app.haptics.play(YapHaptic.SPARKLE)
                        val person = app.samePerson(match, chosen)
                        val apps = person.chats.map { appName(activity, it.app) }.distinct()
                        onSaid(if (chosen.all { it.isId }) "${person.name}'s alo ID is on their page now" else if (chosen.all { !it.isChat }) "What ${person.name} says out loud is on their page now" else if (apps.size > 1) "${person.name} is one conversation now: ${apps.joinToString(", ")}" else "${person.name} is in People")
                    },
                    enabled = chosen.isNotEmpty(), shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.buttonColors(containerColor = theirs.primary, contentColor = theirs.onPrimary)
                ) { Text("Same person") }
            }
        }
    }
}

/** One chat, and whether it counts. Null is one that's theirs already. */
@Composable
private fun ChatLine(activity: MainActivity, chat: ChatLink, chosen: Boolean?, fixed: Boolean = false, voice: HeardVoice? = null, onChange: () -> Unit = {}) {
    val icon: ImageVector? = if (chosen == null || fixed) null else if (chosen) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked
    Row(
        Modifier.fillMaxWidth().clip(carved(16.dp))
            .then(if (icon != null) Modifier.toggleable(chosen == true, role = Role.Checkbox) { onChange() } else Modifier).heightIn(min = 48.dp).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        AppIcon(chat.app, 28.dp)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(chat.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(chat.where(activity) + if (chosen == null) ", already linked" else voice?.let { ", ${it.often}" }.orEmpty(), style = MaterialTheme.typography.bodySmall)
            // Whose voice it is, you know best by what it said.
            if (voice != null && voice.last.isNotBlank()) Text("“${voice.last.trim()}”", Modifier.padding(top = 2.dp), style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (icon != null) Icon(icon, null, Modifier.size(24.dp))
    }
}

internal val HeardVoice.often: String get() = if (times == 0) "not heard yet" else if (times == 1) "spoke once" else "spoke $times times"

/** Saying whose [chat] is: somebody you've added, the likeliest first, or somebody new. */
@Composable
internal fun WhoseDialog(activity: MainActivity, chat: ChatLink, people: List<YapPerson>, onDismiss: () -> Unit, onOther: (() -> Unit)? = null, onPick: (YapPerson?) -> Unit) {
    val settings by activity.yap.repository.settings.collectAsState()
    val inOrder = remember(chat, people) { people.sortedBy { ChatMatch.likeName(chat.title, it.name)?.ordinal ?: Int.MAX_VALUE } }
    PeoplePicker("Who is ${chat.title}?", if (chat.isVoice) "A voice on ${appName(activity, chat.app)}" else if (chat.isId) "Their alo ID goes on their page" else "In ${appName(activity, chat.app)}", onDismiss, onOther) {
        item(key = "new") {
            PickRow("Someone new", { onPick(null) }) {
                ShapeBadge(11, MaterialTheme.colorScheme.secondaryContainer, 40.dp) { Icon(Icons.Rounded.Add, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSecondaryContainer) }
            }
        }
        items(inOrder, key = { it.id }) { p -> PickRow(p.name, { onPick(p) }) { PersonBadge(p, settings.look, 40.dp) } }
    }
}

/** Saying that [person] is somebody you've added as well, whatever they're called there. */
@Composable
internal fun SameAsDialog(activity: MainActivity, person: YapPerson, others: List<YapPerson>, onDismiss: () -> Unit, onPick: (YapPerson) -> Unit) {
    val settings by activity.yap.repository.settings.collectAsState()
    PeoplePicker("Who else is ${person.name}?", "Their chats, messages, notes and quick replies come together under ${person.name}. This can't be undone.", onDismiss) {
        items(others, key = { it.id }) { p -> PickRow(p.name, { onPick(p) }) { PersonBadge(p, settings.look, 40.dp) } }
    }
}

@Composable
private fun PeoplePicker(title: String, about: String, onDismiss: () -> Unit, onOther: (() -> Unit)? = null, rows: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) = AlertDialog(
    onDismissRequest = onDismiss, title = { Text(title) },
    text = {
        Column {
            Text(about, Modifier.padding(bottom = 10.dp), style = MaterialTheme.typography.bodyMedium)
            LazyColumn(Modifier.heightIn(max = 340.dp), verticalArrangement = Arrangement.spacedBy(4.dp), content = rows)
        }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    dismissButton = onOther?.let { { TextButton(onClick = it) { Text("Wrong name") } } }
)

@Composable
private fun PickRow(name: String, onClick: () -> Unit, badge: @Composable () -> Unit) =
    Surface(onClick = onClick, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHighest, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            badge()
            Text(name, Modifier.padding(start = 12.dp), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
