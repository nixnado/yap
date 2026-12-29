package com.yapdictate.android.ui.screens

import com.yapdictate.android.core.key
import com.yapdictate.android.people.UnderIt
import com.yapdictate.android.people.slant
import com.yapdictate.android.people.Preview
import com.yapdictate.android.people.Answered
import com.yapdictate.android.people.NearChats
import com.yapdictate.android.people.Regarding
import com.yapdictate.android.people.NearMenu
import com.yapdictate.android.people.isAnEvent
import com.yapdictate.android.people.EventLine
import com.yapdictate.android.people.rememberDoing
import com.yapdictate.android.people.Unpictured
import com.yapdictate.android.people.rememberTalk
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.ExperimentalFoundationApi
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.service.NearNotice
import com.yapdictate.android.YapApplication
import com.yapdictate.android.mesh.MeshMessage
import com.yapdictate.android.mesh.MeshBody
import com.yapdictate.android.core.isId
import com.yapdictate.android.core.YapStyle
import com.yapdictate.android.ui.theme.paper
import com.yapdictate.android.ui.theme.carved
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import com.yapdictate.android.people.litUp
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.PlatformImeOptions
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import com.yapdictate.android.gestures.Ear
import com.yapdictate.android.people.LiftToHear
import com.yapdictate.android.people.Saying
import com.yapdictate.android.ui.components.BuzzPad
import com.yapdictate.android.core.Aloud
import com.yapdictate.android.people.rememberSaidBetween
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.ChatMatch
import com.yapdictate.android.core.Likeness
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.core.answerThrough
import com.yapdictate.android.ime.PERSON_OPTION
import com.yapdictate.android.notes.notePaper
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.PersonFace
import com.yapdictate.android.people.appName
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.theme.YapTheme
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme
import com.yapdictate.android.yap
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private enum class PersonTab(val label: String) { Chat("Chat"), Aloud("Out loud"), Notes("Notes"), Keyboard("Keyboard") }

/** Everything about one person, in their own colours. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun PersonPage(activity: MainActivity, id: String, resumeTick: Int, onBack: () -> Unit, onRemove: () -> Unit) {
    val app = activity.yap
    val settings by app.repository.settings.collectAsState()
    val all by app.people.people.collectAsState()
    // Held on to while the page slides away after they've been removed.
    var shown by remember { mutableStateOf(app.people.find(id)) }
    all.firstOrNull { it.id == id }?.let { shown = it }
    val person = shown ?: return
    var tab by rememberSaveable { mutableStateOf(PersonTab.Chat) }
    LaunchedEffect(activity.showChat) { if (activity.showChat == id) { tab = PersonTab.Chat; activity.showChat = null } }
    var renaming by remember { mutableStateOf(false) }
    val voices by app.voicesHeard.collectAsState()
    // Where nobody's voice is known there's nothing to say about it.
    val tabs = if (voices.isEmpty() && person.voices.isEmpty()) PersonTab.entries - PersonTab.Aloud else PersonTab.entries

    YapTheme(person.theme?.let { settings.look.copy(mode = it) } ?: settings.look) {
        val colors = MaterialTheme.colorScheme
        if (renaming) RenameDialog(person.name, onDismiss = { renaming = false }) { name -> renaming = false; app.people.update(id) { it.copy(name = name) } }
        Column(Modifier.fillMaxSize().background(colors.surface).paper().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                FilledTonalIconButton(onClick = onBack, shapes = IconButtonDefaults.shapes()) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") }
                Spacer(Modifier.width(12.dp))
                PersonBadge(person, settings.look, 44.dp)
                Text(person.name, Modifier.weight(1f).padding(horizontal = 12.dp), style = MaterialTheme.typography.headlineSmallEmphasized, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
                IconButton(onClick = { renaming = true }) { Icon(Icons.Rounded.Edit, "Change name", tint = colors.onSurfaceVariant) }
            }
            YapConnectedButtonGroup(tabs, tab, { app.haptics.lightClick(); tab = it }, Modifier.padding(horizontal = 16.dp, vertical = 4.dp), contentPadding = PaddingValues(horizontal = 4.dp)) {
                Text(it.label, style = MaterialTheme.typography.labelLargeEmphasized, maxLines = 1, softWrap = false)
            }
            AnimatedContent(tab, Modifier.weight(1f), transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "part") { part ->
                when (part) {
                    PersonTab.Chat -> Conversation(activity, person, resumeTick)
                    PersonTab.Aloud -> PersonAloud(activity, person, voices)
                    PersonTab.Notes -> PersonNotes(activity, person)
                    PersonTab.Keyboard -> PersonKeyboard(activity, person, settings.look, onRemove)
                }
            }
        }
    }
}

// ---------- the conversation ----------

@Composable
private fun Conversation(activity: MainActivity, person: YapPerson, resumeTick: Int) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val messages = rememberTalk(app, person.id)
    val ways = person.ways(settings.nearChats)
    if (settings.privacyLockEnabled) return Quiet("Privacy Lock is on", "Messages are hidden until you turn it off in Settings.", lock = true)
    var asking by rememberSaveable { mutableStateOf(false) }
    if (asking) ChatsDialog(activity) { asking = false }
    if (!settings.nearChats && person.ids.isNotEmpty() && person.chats.isEmpty())
        return Quiet("Write to ${person.name} from alo to alo", "No account and no server. It goes straight to ${person.name} when you're both on the same Wi-Fi, sealed, and waits until then.", action = "Turn it on") { activity.turnOnNearChats() }
    val isInAlo = ways.any { it.isId }
    if (!settings.peopleChats && !isInAlo) return Quiet("Your chats with ${person.name}, in one place", "Everything they write to you, whichever app it's in, and your answers.", action = "Bring chats together") { asking = true }
    val allowed = remember(resumeTick, settings.peopleChats) { app.chats.isAllowed }
    if (!allowed && messages.isEmpty() && !isInAlo) return Quiet("Android has to allow it too", "Turn on alo People on the next page.", action = "Open Android's settings") { askAndroid(activity) }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val apps = remember(messages) { messages.distinctBy { it.app }.size > 1 }
    var lit by remember(person.id) { mutableStateOf<YapMessage?>(null) }
    LaunchedEffect(lit) { if (lit != null) { delay(1_600); lit = null } }
    val canLift = settings.raiseToTalk && app.earVoice.isPossible && activity.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
    var fresh by remember(person.id) { mutableStateOf<List<YapMessage>>(emptyList()) }
    val ear = activity.ear.phase
    LaunchedEffect(messages, resumeTick, ear) {
        // What went from alo to alo isn't read out: that would leave it on the phone as sound.
        val others = messages.filter { it.near == null }
        app.fresh.opened(person, others)
        app.people.seen(person.id)
        if (app.inFront.value) person.ids.firstOrNull()?.let { app.near.read(it.key); NearNotice.clear(app, app.near.idOf(it.key)) }
        fresh = app.fresh.of(person.id, others)
        // Ready by the time it's at your ear.
        if (fresh.isNotEmpty() && canLift) app.earVoice.prepare(fresh.map { it.text })
    }
    DisposableEffect(person.id) {
        app.talkingWith = person.id
        onDispose {
            if (app.talkingWith == person.id) app.talkingWith = null
            activity.ear.away()
            app.fresh.closed(person.id)
            app.earVoice.forget()
        }
    }
    LaunchedEffect(messages.size, ear is Ear.Going, fresh.isNotEmpty()) { if (messages.isNotEmpty() && list.firstVisibleItemIndex < 3) list.animateScrollToItem(0) }

    val nearby by app.near.chats.collectAsState()
    val alo = person.ids.firstOrNull()?.key
    Unpictured(activity.window, messages.any { it.near != null } && nearby[alo?.let(app.near::idOf)]?.allowsScreenshots != true)
    var held by remember(person.id) { mutableStateOf<YapMessage?>(null) }
    var about by remember(person.id) { mutableStateOf<About?>(null) }
    val doing = rememberDoing(app, person)

    Column(Modifier.fillMaxSize()) {
        val said by rememberSaidBetween(app, person.id)
        if (ways.isEmpty()) return@Column LinkChats(activity, person, Modifier.weight(1f))
        PersonAsks(activity, person, messages, said) { m -> if (m.app == Aloud.SAID) activity.showSaid(m.atMillis, person.id) else scope.launch { list.animateScrollToItem((messages.size - 1 - messages.indexOf(m)).coerceAtLeast(0)); lit = m } }
        if (messages.isEmpty()) Box(Modifier.weight(1f)) {
            if (isInAlo) Quiet("Nothing yet", "What you write in alo goes straight to ${person.name} when you're both on the same Wi-Fi, and waits until then.")
            else Quiet("Nothing yet", "What ${person.name} writes from now on shows up here. Older messages stay in their apps.")
        }
        else LazyColumn(Modifier.weight(1f).fillMaxWidth(), list, reverseLayout = true, contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp)) {
            item(key = "saying") { Saying(activity.ear) }
            if (doing != null) item(key = "doing") { EventLine(doing) }
            if (canLift && fresh.isNotEmpty() && ear == Ear.Quiet) item(key = "lift") { LiftToHear(fresh.size, Modifier.padding(top = 10.dp)) }
            itemsIndexed(messages.asReversed(), key = { i, m -> "${m.atMillis}-${m.app}-${m.mine}-${messages.size - i}" }) { i, m ->
                val before = messages.getOrNull(messages.size - 2 - i)
                val next = messages.getOrNull(messages.size - i)
                Column {
                    val another = before == null || day(before.atMillis) != day(m.atMillis)
                    // Where you went on in another app, it says which.
                    val moved = apps && before?.app != m.app
                    if (another || moved) {
                        Text(listOfNotNull(day(m.atMillis).takeIf { another }, appName(activity, m.app).takeIf { moved }).joinToString(" · "), Modifier.fillMaxWidth().padding(vertical = 10.dp), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
                    }
                    if (m.isAnEvent) EventLine(m.text)
                    else Box(Modifier.litUp(lit != null && lit?.key == m.key && lit?.near?.id == m.near?.id)) {
                        NearMenu(app, m.near.takeIf { it != null && held?.near?.id == it.id }, alo, onDismiss = { held = null }, onAnswer = { about = About(it, isEdit = false) }, onEdit = { about = About(it, isEdit = true) })
                        Bubble(app, m, isNewest = i == 0 || messages.drop(messages.size - i).none { it.mine && it.near != null }, onHold = { app.haptics.play(YapHaptic.THOCK); held = m }, onReact = { e -> if (alo != null) m.near?.let { app.near.react(alo, it.id, e) } },  first = another || moved || before!!.mine != m.mine, last = next == null || next.mine != m.mine || next.app != m.app || day(next.atMillis) != day(m.atMillis), person, settings.look)
                    }
                }
            }
        }
        about?.let { a -> Regarding(if (a.isEdit) "Changing your message" else if (a.message.isMine) "Answering yourself" else "Answering ${person.name}", NearChats.words(a.message.body, a.message.isMine)) { about = null } }
        Composer(activity, person, ways, messages, about) { about = null }
    }
}

/** The message from alo to alo that what you write now is about. */
private class About(val message: MeshMessage, val isEdit: Boolean)

private fun day(at: Long): String = SimpleDateFormat("EEEE d MMMM", Locale.getDefault()).format(Date(at))

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Bubble(app: YapApplication, m: YapMessage, isNewest: Boolean, onHold: () -> Unit, onReact: (String?) -> Unit, first: Boolean, last: Boolean, person: YapPerson, look: YapLook) {
    val colors = MaterialTheme.colorScheme
    val time = remember(m.atMillis) { java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(Date(m.atMillis)) }
    val corner = 22.dp
    val shape = if (m.mine) carved(corner, if (first) corner else 6.dp, 6.dp, corner) else carved(if (first) corner else 6.dp, corner, corner, 6.dp)
    Row(
        Modifier.fillMaxWidth().padding(top = if (first) 8.dp else 2.dp),
        horizontalArrangement = if (m.mine) Arrangement.End else Arrangement.Start, verticalAlignment = Alignment.Bottom
    ) {
        if (!m.mine) Box(Modifier.width(40.dp)) { if (last) PersonFace(person, look, m.app, 32.dp) }
        Column(horizontalAlignment = if (m.mine) Alignment.End else Alignment.Start) { Surface(shape = shape, color = if (m.mine) colors.primaryContainer else colors.surfaceContainerHigh, contentColor = if (m.mine) colors.onPrimaryContainer else colors.onSurface, modifier = Modifier.widthIn(max = 290.dp).then(if (m.near == null) Modifier else Modifier.clip(shape).combinedClickable(onLongClickLabel = "What you can do with it", onLongClick = onHold) {})) {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 8.dp)) {
                Answered(m, person.name)
                Preview(m)
                Text(m.text, style = MaterialTheme.typography.bodyLarge, fontStyle = m.slant)
                Text(time, Modifier.align(Alignment.End), style = MaterialTheme.typography.labelSmall, color = (if (m.mine) colors.onPrimaryContainer else colors.onSurface).copy(alpha = 0.6f))
            }
        }
            UnderIt(app, m, person, isNewest, onReact = onReact)
        }
    }
}

/** Writes to them through whichever app you pick, starting with the one they last wrote in, or one that can be answered from here. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Composer(activity: MainActivity, person: YapPerson, ways: List<ChatLink>, messages: List<YapMessage>, about: About?, onDone: () -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val news by app.chats.news.collectAsState()
    var picked by rememberSaveable(person.id) { mutableStateOf<String?>(null) }
    val chat = remember(news, messages.lastOrNull()?.app, picked, ways, about) {
        // An answer to one that came from alo goes back there.
        (if (about != null) ways.firstOrNull { it.isId } else null) ?: answerThrough(ways, messages, ways.firstOrNull { it.app + it.key == picked }, app.chats::canReply)
    } ?: return
    val direct = remember(news, chat) { app.chats.canReply(chat) }
    var text by rememberSaveable(person.id) { mutableStateOf("") }
    var choosing by remember { mutableStateOf(false) }
    SideEffect { activity.earHost.picked = ways.firstOrNull { it.app + it.key == picked }; activity.isWriting = text.isNotBlank() }
    LaunchedEffect(about) { if (about?.isEdit == true) text = (about.message.body as? MeshBody.Text)?.text.orEmpty() }
    // They see that you're writing, while you are.
    LaunchedEffect(text, chat) {
        if (!chat.isId) return@LaunchedEffect
        app.near.typing(chat.key, text.isNotBlank())
        if (text.isNotBlank()) { delay(5_000); app.near.typing(chat.key, false) }
    }
    val status by app.near.status.collectAsState()
    val isHere = chat.isId && remember(status.near, chat) { app.near.isNear(chat.key) }
    DisposableEffect(Unit) { onDispose { activity.isWriting = false } }
    // What you said with the phone at your ear, or the camera read, waits in the bar with whatever you'd written.
    val left = app.unsent[person.id]
    LaunchedEffect(left) {
        if (left.isNullOrBlank()) return@LaunchedEffect
        text = if (text.isBlank()) left else text.trimEnd() + " " + left
        app.unsent.remove(person.id)
    }

    fun send() {
        val message = text.trim()
        if (about != null && chat.isId && message.isNotEmpty()) {
            val went = if (about.isEdit) app.near.edit(chat.key, about.message.id, message) else app.near.send(chat.key, message, about.message.id)
            if (went) { text = ""; onDone(); app.haptics.dictationLanded() }
            return
        }
        if (direct && message.isNotEmpty()) {
            if (app.chats.reply(person, chat, message)) {
                text = ""
                app.haptics.dictationLanded()
            } else app.emit("${appName(activity, chat.app)} didn't take it. Open the chat to send it.")
            return
        }
        // Only the app itself can send this one.
        if (message.isNotEmpty()) {
            app.copyToClipboard(message)
            app.emit("Copied, to paste in ${appName(activity, chat.app)}")
        }
        if (!app.chats.open(chat, activity)) app.emit("${appName(activity, chat.app)} couldn't be opened")
    }

    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box {
            IconButton(onClick = { if (ways.size > 1) choosing = true else app.chats.open(chat, activity) }) { AppIcon(chat.app, 30.dp) }
            DropdownMenu(choosing, { choosing = false }) {
                ways.forEach { c ->
                    DropdownMenuItem(
                        text = { Text(appName(activity, c.app)) }, leadingIcon = { AppIcon(c.app, 22.dp) },
                        onClick = { picked = c.app + c.key; choosing = false }
                    )
                }
            }
        }
        TextField(
            text, { text = it }, Modifier.weight(1f), shape = carved(26.dp), maxLines = 5,
            trailingIcon = if (text.isEmpty() && !chat.isId) { { IconButton(onClick = { activity.openCamera(person.id) }) { Icon(Icons.Rounded.PhotoCamera, "Camera", tint = colors.onSurfaceVariant) } } } else null,
            placeholder = { Text(if (!chat.isId) "Reply in ${appName(activity, chat.app)}" else if (isHere) "Straight to ${person.name}" else "For when ${person.name} is nearby", maxLines = 1, overflow = TextOverflow.Ellipsis) },
            // Tells Yap Keyboard whose colours to come up in.
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, platformImeOptions = PlatformImeOptions(PERSON_OPTION + person.id)),
            colors = TextFieldDefaults.colors(
                focusedContainerColor = colors.surfaceContainerHigh, unfocusedContainerColor = colors.surfaceContainerHigh,
                focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent
            )
        )
        Spacer(Modifier.width(8.dp))
        FilledIconButton(onClick = ::send, enabled = !direct || text.isNotBlank(), shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(52.dp)) {
            if (direct) Icon(Icons.AutoMirrored.Rounded.Send, "Send in ${appName(activity, chat.app)}") else Icon(Icons.AutoMirrored.Rounded.OpenInNew, "Open ${appName(activity, chat.app)}")
        }
    }
}

/**
 * Saying which chats are theirs. Yap never decides that by itself: two people can have one name.
 * [scrolls] on a page of its own; inside one that scrolls already it must not.
 */
@Composable
private fun LinkChats(activity: MainActivity, person: YapPerson, modifier: Modifier = Modifier, scrolls: Boolean = true) {
    val app = activity.yap
    val seen by app.chats.seen.collectAsState()
    val people by app.people.people.collectAsState()
    val free = remember(seen, people) {
        seen.filter { app.people.whose(it.link.app, it.link.key) == null }.sortedBy { ChatMatch.likeName(it.link.title, person.name)?.ordinal ?: Int.MAX_VALUE }
    }
    Column(
        modifier.fillMaxWidth().then(if (scrolls) Modifier.verticalScroll(rememberScrollState()) else Modifier).padding(horizontal = if (scrolls) 16.dp else 0.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text("Which chats are with ${person.name}?", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface)
        Text(
            if (free.isEmpty()) "Chats show up here once they've written to you. The next time ${person.name} does, come back and tap it." else "These have written to you. Others show up as messages come in.",
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        free.forEach { chat ->
            ChatRow(activity, chat) {
                app.people.link(person.id, chat.link)
                app.chats.catchUp()
                app.haptics.play(YapHaptic.CLUNK)
            }
        }
    }
}

@Composable
internal fun Quiet(title: String, about: String, lock: Boolean = false, action: String? = null, onAction: () -> Unit = {}) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(horizontal = 40.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        if (lock) Icon(Icons.Rounded.Lock, null, Modifier.padding(bottom = 10.dp).size(32.dp), tint = colors.primary)
        Text(title, style = MaterialTheme.typography.titleLarge, color = colors.onSurface, textAlign = TextAlign.Center)
        Text(about, Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
        if (action != null) Button(onAction, Modifier.padding(top = 18.dp)) { Text(action) }
    }
}

// ---------- notes ----------

@Composable
private fun PersonNotes(activity: MainActivity, person: YapPerson) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val all by app.notes.notes.collectAsState()
    val notes = all.filter { it.person == person.id }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item(key = "new") {
            Surface(onClick = { app.haptics.lightClick(); activity.showNote(freshNote(app.notes, person = person.id)) }, shape = carved(24.dp), color = colors.primaryContainer, contentColor = colors.onPrimaryContainer, modifier = Modifier.fillMaxWidth()) {
                Row(Modifier.padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Add, null)
                    Text("Note about ${person.name}", Modifier.padding(start = 10.dp), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        items(notes, key = { it.id }) { note ->
            val paper = notePaper(note.paper)
            val title = NoteText.title(note.text).ifEmpty { "Empty note" }
            Surface(onClick = { app.haptics.keyTick(); activity.showNote(note.id) }, shape = carved(24.dp), color = paper.sheet, modifier = Modifier.fillMaxWidth().animateItem()) {
                Column(Modifier.padding(18.dp)) {
                    Text(title, style = MaterialTheme.typography.titleMedium, color = paper.ink.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val rest = note.text.substringAfter(title, "").trim()
                    if (rest.isNotEmpty()) Text(rest, Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium, color = paper.ink.text.copy(alpha = 0.8f), maxLines = 5, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

// ---------- their keyboard ----------

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun PersonKeyboard(activity: MainActivity, person: YapPerson, mine: YapLook, onRemove: () -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    var reply by rememberSaveable(person.id) { mutableStateOf("") }
    var removing by remember { mutableStateOf(false) }
    var forgetting by remember { mutableStateOf(false) }
    var linking by remember { mutableStateOf(false) }
    var joining by remember { mutableStateOf(false) }
    val everyone by app.people.people.collectAsState()
    val others = everyone.filter { it.id != person.id }
    if (joining) SameAsDialog(activity, person, others, onDismiss = { joining = false }) { other ->
        joining = false
        app.haptics.play(YapHaptic.SPARKLE)
        app.samePerson(Match(person, person.name, other.chats, Likeness.NAME, other))
        app.emit("${other.name} is part of ${person.name} now")
    }
    fun addReply() {
        val text = reply.trim()
        if (text.isEmpty()) return
        app.people.update(person.id) { if (text in it.replies) it else it.copy(replies = it.replies + text) }
        app.haptics.lightClick()
        reply = ""
    }
    if (removing) Sure("Remove ${person.name}?", "Their theme, quick replies and messages are deleted from alo. Your notes about them stay, and so does what Ambient heard them say. Nothing changes in your chat apps.", "Remove", { removing = false }) { removing = false; onRemove() }
    if (forgetting) Sure("Delete these messages?", "Every message with ${person.name} is deleted from alo. They stay in your chat apps." + if (person.ids.isEmpty() || !settings.nearChats) "" else " What went from alo to alo is deleted on your other devices too, and stays with ${person.name}.", "Delete", { forgetting = false }) {
        forgetting = false; app.people.forgetMessages(person.id); person.ids.forEach { app.near.forget(it.key) }
    }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Theme", Modifier.padding(horizontal = 30.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = colors.primary)
            val modes = remember(mine.style) { listOf<YapThemeMode?>(null) + (if (mine.style == YapStyle.ORIGINALS) YapThemeMode.of(mine.style) + YapThemeMode.of(YapStyle.TRIBUTE) else YapThemeMode.of(mine.style) + listOfNotNull(person.theme)).distinct() }
            val at = rememberLazyListState(modes.indexOf(person.theme).coerceAtLeast(0))
            LazyRow(state = at, contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(modes, key = { it?.name ?: "mine" }) { mode ->
                    ThemeChip(mode, mine, mode == person.theme) {
                        app.haptics.play(YapHaptic.CLUNK)
                        app.people.update(person.id) { it.copy(theme = mode) }
                    }
                }
            }
        }
        if (settings.peopleChats && settings.hapticFeedbackEnabled) Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Buzz", Modifier.padding(horizontal = 14.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = colors.primary)
            BuzzPad(person.name, person.buzz, onPress = { if (it) app.haptics.hold() else app.haptics.letGo() }, play = app.haptics::play, onBuzz = { b -> app.people.update(person.id) { it.copy(buzz = b) } })
        }
        YapSegmentedSection("Quick replies", Modifier.padding(horizontal = 16.dp)) {
            person.replies.forEach { r ->
                Line(r) { IconButton(onClick = { app.haptics.keyTick(); app.people.update(person.id) { it.copy(replies = it.replies - r) } }) { Icon(Icons.Rounded.Close, "Remove") } }
            }
            OutlinedTextField(
                reply, { reply = it }, Modifier.fillMaxWidth().padding(top = 6.dp), shape = carved(22.dp), maxLines = 3,
                label = { Text("Something you often tell ${person.name}", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                trailingIcon = { IconButton(onClick = ::addReply, enabled = reply.isNotBlank()) { Icon(Icons.Rounded.Add, "Add") } },
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { addReply() }
            )
        }
        TheirId(activity, person)
        val known by app.voicesHeard.collectAsState()
        if (person.voices.isNotEmpty() || known.isNotEmpty()) YapSegmentedSection("Voice", Modifier.padding(horizontal = 16.dp)) {
            person.voices.forEach { v ->
                Line("${v.title} on ${appName(activity, v.app)}", { AppIcon(v.app, 26.dp) }) {
                    IconButton(onClick = { app.haptics.keyTick(); app.people.unlink(person.id, v) }) { Icon(Icons.Rounded.Close, "Not theirs") }
                }
            }
            var hearing by remember { mutableStateOf(false) }
            if (hearing) LinkVoices(activity, person, known, Modifier.padding(top = 6.dp)) { hearing = false }
            else TextButton(onClick = { hearing = true }) { Text(if (person.voices.isEmpty()) "Which voice is theirs?" else "Link another voice") }
        }
        if (settings.peopleChats) YapSegmentedSection("Chats", Modifier.padding(horizontal = 16.dp)) {
            person.chats.forEach { c: ChatLink ->
                Line("${c.title} in ${appName(activity, c.app)}", { AppIcon(c.app, 26.dp) }) {
                    IconButton(onClick = { app.haptics.keyTick(); app.people.unlink(person.id, c) }) { Icon(Icons.Rounded.Close, "Not theirs") }
                }
            }
            if (linking) LinkChats(activity, person, scrolls = false)
            else Row {
                TextButton(onClick = { linking = true }) { Text("Link another chat") }
                if (others.isNotEmpty()) TextButton(onClick = { joining = true }) { Text("I've added them twice") }
            }
        }
        Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (settings.hasChats) OutlinedButton(onClick = { forgetting = true }, shapes = ButtonDefaults.shapes()) { Text("Delete messages") }
            OutlinedButton(onClick = { removing = true }, shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error)) { Text("Remove") }
        }
    }
}

/** Their alo ID, or how to come by it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun TheirId(activity: MainActivity, person: YapPerson) {
    val app = activity.yap
    val me by app.yapper.me.collectAsState()
    val now = me?.takeIf { !it.isUnreadable } ?: return
    val contact = person.ids.firstNotNullOfOrNull { now.book.contact(it.key) }
    var open by remember { mutableStateOf(false) }
    if (open && contact != null) ContactDialog(activity, contact) { open = false }
    YapSegmentedSection("alo ID", Modifier.padding(horizontal = 16.dp)) {
        if (contact != null) Surface(onClick = { app.haptics.keyTick(); open = true }, shape = carved(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
            Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                KeyPicture(contact.card.badge, 38.dp)
                Column(Modifier.weight(1f).padding(start = 14.dp)) {
                    Text(contact.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(contact.trust.label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        val settings by app.repository.settings.collectAsState()
        val chats by app.near.chats.collectAsState()
        val chat = contact?.let { chats[it.card.id] }
        if (chat != null && settings.nearChats) {
            YapSegmentedSwitchRow(0, 2, "Allow screenshots", if (chat.allowsScreenshots) "Of what you wrote from alo to alo" else if (chat.iAllowScreenshots) "Once ${person.name} allows them as well" else "Both of you have to. It's told in the chat", chat.iAllowScreenshots) { on -> app.haptics.lightClick(); app.near.allowScreenshots(chat.peer, on) }
            YapSegmentedSwitchRow(1, 2, "Mute", "No notification when ${person.name} writes from alo", chat.isMuted) { on -> app.haptics.lightClick(); app.near.mute(chat.peer, on) }
        }
        if (contact == null) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = { activity.scanId(person.id) }, shapes = ButtonDefaults.shapes()) { Text("Scan theirs") }
            // It goes in the bar, for you to send.
            val share = now.share
            if (person.chats.isNotEmpty()) TextButton(onClick = {
                app.haptics.lightClick()
                if (share == null) activity.showCard() else { app.unsent[person.id] = "Add me on alo: ${share.webLink}"; activity.showChat = person.id }
            }) { Text("Send them mine") }
        }
    }
}

@Composable
private fun Line(text: String, leading: (@Composable () -> Unit)? = null, trailing: @Composable () -> Unit) {
    Surface(shape = carved(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            leading?.let { it(); Spacer(Modifier.width(12.dp)) }
            Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, maxLines = 3, overflow = TextOverflow.Ellipsis)
            trailing()
        }
    }
}

/** A theme as a few keys of its keyboard. Null is your own. */
@Composable
private fun ThemeChip(mode: YapThemeMode?, mine: YapLook, chosen: Boolean, onClick: () -> Unit) {
    val context = LocalContext.current
    val dark = mine.isDark()
    val look = if (mode == null) mine else mine.copy(mode = mode)
    val c = remember(look, dark) { yapColorScheme(context, look, dark) }
    Surface(
        onClick = onClick, shape = carved(22.dp), color = c.surfaceContainer,
        border = BorderStroke(if (chosen) 3.dp else 1.dp, if (chosen) c.primary else c.outlineVariant), modifier = Modifier.width(112.dp)
    ) {
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) { repeat(4) { Box(Modifier.weight(1f).height(18.dp).clip(carved(6.dp)).background(c.surfaceContainerHighest)) } }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(Modifier.weight(1f).height(18.dp).clip(carved(6.dp)).background(c.secondaryContainer))
                Box(Modifier.weight(2f).height(18.dp).clip(carved(6.dp)).background(c.surfaceContainerHighest))
                Box(Modifier.weight(1f).height(18.dp).clip(CircleShape).background(c.primary))
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(mode?.label ?: "Same as mine", Modifier.weight(1f), style = MaterialTheme.typography.labelMedium, color = c.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (chosen) Icon(Icons.Rounded.Check, "Chosen", Modifier.size(15.dp), tint = c.primary)
            }
        }
    }
}

@Composable
private fun RenameDialog(name: String, onDismiss: () -> Unit, onDone: (String) -> Unit) {
    var text by rememberSaveable { mutableStateOf(name) }
    AlertDialog(
        onDismissRequest = onDismiss, title = { Text("Name") },
        text = { OutlinedTextField(text, { text = it.take(40) }, singleLine = true, shape = carved(20.dp), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words)) },
        confirmButton = { Button(onClick = { onDone(text.trim()) }, enabled = text.isNotBlank()) { Text("Save") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    )
}

@Composable
private fun Sure(title: String, about: String, yes: String, onDismiss: () -> Unit, onYes: () -> Unit) = AlertDialog(
    onDismissRequest = onDismiss, title = { Text(title) }, text = { Text(about) },
    confirmButton = { TextButton(onClick = onYes) { Text(yes, color = MaterialTheme.colorScheme.error) } },
    dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
)
