package com.yapdictate.android.ime

import com.yapdictate.android.people.inAList
import com.yapdictate.android.people.rememberTalk
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.notes.notePaper
import com.yapdictate.android.people.PersonFace
import com.yapdictate.android.people.CountBadge
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme
import com.yapdictate.android.yap
import kotlin.math.hypot

/** The look the keyboard has now, and the wave of colour that goes over it as it becomes somebody else's. */
internal class Splash(val look: YapLook, val modifier: Modifier)

@Composable
internal fun rememberSplash(ime: YapInputMethodService, mine: YapLook): Splash {
    val who = ime.person
    val look = ime.dressedFor?.theme?.let { mine.copy(mode = it) } ?: mine
    val context = LocalContext.current
    val dark = look.isDark()
    val colour = remember(look, dark) { yapColorScheme(context, look, dark).primary }
    val wave = remember { Animatable(1f) }
    var last by remember { mutableStateOf(who?.id) }
    LaunchedEffect(who?.id) {
        if (last == who?.id) return@LaunchedEffect
        last = who?.id
        wave.snapTo(0f)
        wave.animateTo(1f, tween(560, easing = FastOutSlowInEasing))
    }
    val modifier = remember(colour) {
        Modifier.drawWithContent {
            drawContent()
            val t = wave.value
            // Out from the People button, thinning as it goes.
            if (t < 1f) drawCircle(colour, hypot(size.width, size.height) * t, Offset(size.width * 9f / 14f, 24.dp.toPx()), alpha = 0.75f * (1f - t) * (1f - t))
        }
    }
    return Splash(look, modifier)
}

/** Whoever you're writing to: what you often say to them, your notes about them, and what was said last. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PeopleDrawer(ime: YapInputMethodService) {
    val app = ime.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val latest by app.people.people.collectAsState()
    // They keep their places while you're looking at them, though the one you pick is now the last you wrote to.
    val places = remember { latest.map { it.id } }
    val people = latest.sortedBy { p -> places.indexOf(p.id).let { if (it < 0) places.size else it } }
    val who = ime.person
    if (settings.privacyLockEnabled) return EmptyDrawerState(Icons.Rounded.Lock, "Privacy Lock is on", "Turn it off in Settings to see your people here.")

    val whose = rememberWhose(ime)
    val list = rememberLazyListState()
    // A list stays with what it was showing, so what comes in at the top would be out of sight.
    LaunchedEffect(whose?.let { it::class }) { if (whose != null && whose !is Whose.Loose) list.animateScrollToItem(0) }
    LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (whose != null && whose !is Whose.Loose) item(key = "whose") { WhoseCard(ime, whose) }
        item(key = "who") {
            LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterHorizontally)) {
                if (people.isNotEmpty()) item(key = "nobody") {
                    Face("Anyone", who == null, onClick = { ime.pickPerson(null) }) {
                        ShapeBadge(11, colors.surfaceContainerHighest, 44.dp) { Icon(Icons.Rounded.Group, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant) }
                    }
                }
                items(people, key = { it.id }) { p ->
                    Face(p.name, p.id == who?.id, onClick = { ime.pickPerson(p.takeIf { it.id != ime.person?.id }) }) {
                        Box {
                            PersonBadge(p, settings.look, 44.dp)
                            CountBadge(p.waiting, Modifier.align(Alignment.TopEnd))
                        }
                    }
                }
                item(key = "add") {
                    Face("Add", false, onClick = { ime.openPeople() }) {
                        ShapeBadge(11, colors.secondaryContainer, 44.dp) { Icon(Icons.Rounded.Add, null, Modifier.size(22.dp), tint = colors.onSecondaryContainer) }
                    }
                }
            }
        }
        if (whose is Whose.Loose) item(key = "loose") { WhoseCard(ime, whose) }
        if (people.isEmpty() && whose == null) item(key = "none") {
            Text(
                "Add someone, and the keyboard takes on their colours when you write to them, with your notes and quick replies for them.",
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp)
            )
        }
        if (who != null) {
            if (settings.hasChats && !settings.privacyLockEnabled) item(key = "said") { LastSaid(ime, who) }
            item(key = "replies") {
                FlowRow(Modifier.padding(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    who.replies.forEach { reply -> Chip(reply) { ime.insertReply(reply) } }
                    Chip("Keep what I've typed", Icons.Rounded.Add) { ime.keepAsReply() }
                }
            }
            item(key = "notes") { TheirNotes(ime, who) }
        }
        val snippets = settings.activeSnippets
        if (snippets.isNotEmpty()) {
            item(key = "all") {
                Text(if (who == null) "Snippets" else "For anyone", Modifier.padding(start = 16.dp, top = 2.dp), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
            }
            items(snippets, key = { "s" + it.id }) { s ->
                Surface(
                    onClick = { ime.pasteClip(s.expansion, consumeFresh = false) }, shape = carved(18.dp), color = colors.surfaceContainerHigh,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp)
                ) {
                    Column(Modifier.padding(horizontal = 14.dp, vertical = 9.dp)) {
                        Text(s.trigger, style = MaterialTheme.typography.labelLarge, color = colors.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(s.expansion, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

@Composable
private fun Face(name: String, chosen: Boolean, onClick: () -> Unit, badge: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.width(62.dp).clip(carved(18.dp)).background(if (chosen) colors.surfaceContainerHighest else colors.surfaceContainer)
            .clickable(onClick = onClick).semantics { selected = chosen }.padding(vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        badge()
        Spacer(Modifier.height(2.dp))
        Text(
            name, style = MaterialTheme.typography.labelSmall, fontWeight = if (chosen) FontWeight.Bold else FontWeight.Medium,
            color = if (chosen) colors.primary else colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 4.dp)
        )
    }
}

@Composable
private fun Chip(text: String, icon: ImageVector? = null, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val quiet = icon != null
    Surface(onClick = onClick, shape = CircleShape, color = if (quiet) colors.surfaceContainerHigh else colors.primaryContainer) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) Icon(icon, null, Modifier.padding(end = 4.dp).size(16.dp), tint = colors.onSurfaceVariant)
            Text(text, style = MaterialTheme.typography.labelLarge, color = if (quiet) colors.onSurfaceVariant else colors.onPrimaryContainer, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 260.dp))
        }
    }
}

@Composable
private fun TheirNotes(ime: YapInputMethodService, who: YapPerson) {
    val all by ime.yap.notes.notes.collectAsState()
    val colors = MaterialTheme.colorScheme
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        all.filter { it.person == who.id }.forEach { note ->
            val paper = notePaper(note.paper)
            val title = NoteText.title(note.text).ifEmpty { "Empty note" }
            Surface(onClick = { ime.openTheirNote(note.id) }, shape = carved(16.dp), color = paper.sheet, modifier = Modifier.width(132.dp).height(52.dp)) {
                Column(Modifier.padding(horizontal = 12.dp, vertical = 7.dp)) {
                    Text(title, style = MaterialTheme.typography.labelLarge, color = paper.ink.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        NoteText.progress(note.text)?.let { (done, of) -> "$done of $of done" } ?: note.text.substringAfter(title, "").trim().replace('\n', ' '),
                        style = MaterialTheme.typography.bodySmall, color = paper.ink.text.copy(alpha = 0.7f), maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
        Surface(onClick = { ime.openTheirNote(null) }, shape = carved(16.dp), color = colors.surfaceContainerHigh, modifier = Modifier.height(52.dp)) {
            Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Add, null, Modifier.size(18.dp), tint = colors.primary)
                Text("Note about ${who.name}", Modifier.padding(start = 6.dp).widthIn(max = 200.dp), style = MaterialTheme.typography.labelLarge, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** The last few things said, whichever app it was in. */
@Composable
private fun LastSaid(ime: YapInputMethodService, who: YapPerson) {
    val messages = rememberTalk(ime.yap, who.id)
    if (messages.isEmpty()) return
    val look = ime.yap.repository.settings.collectAsState().value.look
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 10.dp).clip(carved(18.dp)).background(colors.surfaceContainerHigh)
            .clickable(onClickLabel = "All of it") { if (ime.canChat(who)) ime.openChat() else ime.openPeople(who.id) }.padding(horizontal = 12.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        messages.takeLast(2).forEach { m ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(20.dp)) { if (!m.mine) PersonFace(who, look, m.app, 20.dp) }
                Text(
                    m.inAList(ime.yap, who.ids.firstOrNull()?.key), Modifier.padding(start = 8.dp), style = MaterialTheme.typography.bodySmall,
                    color = if (m.mine) colors.onSurfaceVariant else colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}
