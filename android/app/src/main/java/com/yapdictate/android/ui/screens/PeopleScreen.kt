package com.yapdictate.android.ui.screens

import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MediumFloatingActionButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.MessageKeep
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.appName
import com.yapdictate.android.people.personColors
import com.yapdictate.android.service.SeenChat
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.yap
import kotlinx.coroutines.launch

/** Themes given to new people, so that no two you have look alike until these run out. */
private val given = listOf(
    YapThemeMode.COBALT, YapThemeMode.BUBBLEGUM, YapThemeMode.JUNGLE, YapThemeMode.VOLCANO, YapThemeMode.ULTRAVIOLET, YapThemeMode.SUNFLOWER,
    YapThemeMode.LAGOON, YapThemeMode.CHERRY, YapThemeMode.NEON, YapThemeMode.TANGERINE, YapThemeMode.PEACOCK, YapThemeMode.ARCADE,
    YapThemeMode.AURORA, YapThemeMode.SUNSET, YapThemeMode.MATCHA, YapThemeMode.MIAMI, YapThemeMode.ACID, YapThemeMode.SHERBET,
)

internal fun themeForSomeoneNew(people: List<YapPerson>, mine: YapThemeMode): YapThemeMode {
    val free = given.filter { it != mine }
    return free.minBy { theme -> people.count { it.theme == theme } }
}

/** Everyone you've added, and the page of the one you've opened. */
@Composable
fun PeopleScreen(activity: MainActivity, snackbar: SnackbarHostState, open: String?, resumeTick: Int, onOpen: (String?) -> Unit) {
    val people = activity.yap.people
    val all by people.people.collectAsState()
    val settings by activity.yap.repository.settings.collectAsState()
    if (settings.privacyLockEnabled) return Quiet("Privacy Lock is on", "Your people and their messages are hidden until you turn it off in Settings.", lock = true)
    val person = all.firstOrNull { it.id == open }
    LaunchedEffect(open, person == null) { if (open != null && person == null) onOpen(null) }
    BackHandler(enabled = person != null) { onOpen(null) }
    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<androidx.compose.ui.unit.IntOffset>()
    val effects = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
    val scope = rememberCoroutineScope()

    AnimatedContent(
        person?.id,
        transitionSpec = {
            val on = if (targetState != null) 1 else -1
            (fadeIn(effects) + slideInHorizontally(spatial) { on * it / 5 }).togetherWith(fadeOut(effects) + slideOutHorizontally(spatial) { -on * it / 8 })
        },
        label = "person"
    ) { id ->
        if (id == null) Everyone(activity, resumeTick, onOpen)
        else PersonPage(activity, id, resumeTick, onBack = { onOpen(null) }, onRemove = {
            val gone = people.find(id) ?: return@PersonPage
            onOpen(null)
            activity.yap.haptics.play(YapHaptic.UNDO)
            people.remove(id)
            activity.yap.notes.withoutPerson(id)
            scope.launch { snackbar.showSnackbar("${gone.name} and their messages are gone") }
        })
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Everyone(activity: MainActivity, resumeTick: Int, onOpen: (String) -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val people by app.people.people.collectAsState()
    val seen by app.chats.seen.collectAsState()
    val room = LocalPageRoom.current
    val way = LocalLayoutDirection.current
    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    var adding by rememberSaveable { mutableStateOf(false) }

    if (adding) AddDialog(activity, seen.filter { app.people.whose(it.link.app, it.link.key) == null }, onDismiss = { adding = false }) { adding = false; onOpen(it) }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().nestedScroll(scroll.nestedScrollConnection)) {
            LargeFlexibleTopAppBar(
                title = { Text("People") },
                subtitle = { Text(if (people.isEmpty()) "A keyboard for everyone you write to" else if (people.size == 1) "1 person" else "${people.size} people") },
                windowInsets = WindowInsets(top = room.calculateTopPadding()),
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.surface, scrolledContainerColor = colors.surfaceContainer),
                scrollBehavior = scroll,
            )
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = room.calculateStartPadding(way) + 12.dp, end = room.calculateEndPadding(way) + 12.dp, top = 6.dp, bottom = room.calculateBottomPadding() + 96.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                if (people.isEmpty()) item(key = "none") {
                    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Rounded.Group, null, Modifier.size(48.dp), tint = colors.primary)
                        Text(
                            "Add someone, and your keyboard takes on their colours when you write to them. Their notes and quick replies come with it.",
                            Modifier.padding(top = 14.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, textAlign = TextAlign.Center
                        )
                    }
                }
                items(people, key = { it.id }) { p -> PersonCard(activity, p, Modifier.animateItem()) { app.haptics.keyTick(); onOpen(p.id) } }
                item(key = "chats") { ChatAccess(activity, resumeTick, settings.peopleChats, settings.peopleKeep) }
            }
        }
        MediumFloatingActionButton(
            onClick = { app.haptics.lightClick(); adding = true },
            modifier = Modifier.align(Alignment.BottomEnd).padding(end = room.calculateEndPadding(way) + 20.dp, bottom = room.calculateBottomPadding() + 4.dp)
        ) { Icon(Icons.Rounded.Add, "Add someone", Modifier.size(28.dp)) }
    }
}

/** Someone, in their own colours. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun PersonCard(activity: MainActivity, person: YapPerson, modifier: Modifier, onClick: () -> Unit) {
    val app = activity.yap
    val settings by app.repository.settings.collectAsState()
    val theirs = personColors(person, settings.look)
    val messages by remember(person.id) { app.people.messages(person.id) }.collectAsState()
    val notes by app.notes.notes.collectAsState()
    val last = messages.lastOrNull().takeIf { settings.peopleChats && !settings.privacyLockEnabled }
    Surface(onClick = onClick, shape = RoundedCornerShape(28.dp), color = theirs.primaryContainer, contentColor = theirs.onPrimaryContainer, modifier = modifier.fillMaxWidth()) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            PersonBadge(person, settings.look, 56.dp)
            Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                Text(person.name, style = MaterialTheme.typography.titleLargeEmphasized, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val about = remember(notes, person) {
                    val n = notes.count { it.person == person.id }
                    listOfNotNull(
                        if (n > 0) "$n note${if (n == 1) "" else "s"}" else null,
                        person.replies.size.takeIf { it > 0 }?.let { "$it quick repl${if (it == 1) "y" else "ies"}" }
                    ).joinToString(" · ").ifEmpty { "${person.theme?.label ?: "Your"} keyboard" }
                }
                Text(
                    last?.let { if (it.mine) "You: ${it.text}" else it.text } ?: about,
                    style = MaterialTheme.typography.bodyMedium, color = theirs.onPrimaryContainer.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) { person.chats.map { it.app }.distinct().take(4).forEach { AppIcon(it, 24.dp) } }
        }
    }
}

/** Android's own page for it. */
internal fun askAndroid(activity: MainActivity) = try {
    activity.startActivity(activity.yap.chats.askAndroid())
} catch (e: ActivityNotFoundException) {
    activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
}

/** What reading notifications means, before it's turned on. */
@Composable
internal fun ChatsDialog(activity: MainActivity, onDone: () -> Unit) {
    val app = activity.yap
    AlertDialog(
        onDismissRequest = onDone,
        icon = { Icon(Icons.Rounded.Forum, null) },
        title = { Text("Bring your chats together?") },
        text = {
            Text(
                "Yap reads chat notifications as they arrive. It only keeps messages from people you've added, in chats you've linked to them.\n\n" +
                    "They're encrypted on this phone, never sent to your Mac or anywhere else, and hidden while Privacy Lock is on.\n\n" +
                    "Android will show you a page to allow it. That permission covers every notification, so only turn it on if you're happy with that."
            )
        },
        confirmButton = {
            TextButton(onClick = {
                onDone()
                app.repository.updateSettings { it.copy(peopleChats = true) }
                if (!app.chats.isAllowed) askAndroid(activity)
            }) { Text("Turn on") }
        },
        dismissButton = { TextButton(onClick = onDone) { Text("Not now") } }
    )
}

/** Whether chats are brought together, and for how long. */
@Composable
private fun ChatAccess(activity: MainActivity, resumeTick: Int, on: Boolean, keep: MessageKeep) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val allowed = remember(resumeTick, on) { app.chats.isAllowed }
    var asking by rememberSaveable { mutableStateOf(false) }
    if (asking) ChatsDialog(activity) { asking = false }
    YapSegmentedSection("Chats", Modifier.padding(top = 14.dp)) {
        YapSegmentedSwitchRow(
            0, if (on) 2 else 1, "Bring chats together",
            if (on && !allowed) "Waiting for Android's permission" else if (on) "Messages from people you've added, from now on" else "One conversation with each person, across your apps",
            on
        ) { v -> app.haptics.lightClick(); if (v) asking = true else app.repository.updateSettings { it.copy(peopleChats = false) } }
        if (on) Surface(shape = RoundedCornerShape(topStart = 6.dp, topEnd = 6.dp, bottomStart = 22.dp, bottomEnd = 22.dp), color = colors.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!allowed) Button(onClick = { askAndroid(activity) }, shapes = ButtonDefaults.shapes()) { Text("Open Android's settings") }
                Text("Keep messages for", style = MaterialTheme.typography.titleSmall)
                YapConnectedButtonGroup(MessageKeep.entries, keep, { k -> app.haptics.lightClick(); app.repository.updateSettings { it.copy(peopleKeep = k) } }, contentPadding = PaddingValues(horizontal = 4.dp)) {
                    Text(if (it == MessageKeep.ALWAYS) "Always" else it.label, style = MaterialTheme.typography.labelMedium, maxLines = 1)
                }
            }
        }
    }
}

/** A name, typed or taken from a chat that has a notification right now. */
@Composable
private fun AddDialog(activity: MainActivity, seen: List<SeenChat>, onDismiss: () -> Unit, onAdded: (String) -> Unit) {
    val app = activity.yap
    var name by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    fun add(name: String, chat: SeenChat? = null) {
        if (name.isBlank()) return
        val theme = themeForSomeoneNew(app.people.people.value, app.repository.settings.value.themeMode)
        val person = app.people.add(name, theme, chat?.link)
        if (chat != null) app.chats.catchUp()
        app.haptics.play(YapHaptic.SPARKLE)
        onAdded(person.id)
    }
    LaunchedEffect(Unit) { if (seen.isEmpty()) runCatching { focus.requestFocus() } }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Who is it?") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    name, { name = it.take(40) }, label = { Text("Name") }, singleLine = true, shape = RoundedCornerShape(20.dp),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { add(name) },
                    modifier = Modifier.fillMaxWidth().focusRequester(focus)
                )
                if (seen.isNotEmpty()) {
                    Text("Or from your notifications", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    LazyColumn(Modifier.height(minOf(seen.size * 56, 224).dp)) {
                        items(seen, key = { it.link.app + it.link.key }) { chat -> ChatRow(activity, chat) { add(chat.link.title, chat) } }
                    }
                }
            }
        },
        confirmButton = { Button(onClick = { add(name) }, enabled = name.isNotBlank(), shapes = ButtonDefaults.shapes()) { Text("Add") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    )
}

@Composable
internal fun ChatRow(activity: MainActivity, chat: SeenChat, onClick: () -> Unit) {
    Surface(onClick = onClick, shape = RoundedCornerShape(18.dp), color = MaterialTheme.colorScheme.surfaceContainerHighest, modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            AppIcon(chat.link.app, 26.dp)
            Column(Modifier.padding(start = 12.dp)) {
                Text(chat.link.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(appName(activity, chat.link.app), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
