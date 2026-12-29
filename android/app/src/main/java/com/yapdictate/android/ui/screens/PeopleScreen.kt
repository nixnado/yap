package com.yapdictate.android.ui.screens

import com.yapdictate.android.people.inAList
import com.yapdictate.android.people.rememberTalk
import com.yapdictate.android.ui.components.belowBar
import com.yapdictate.android.ui.components.PageBar
import com.yapdictate.android.ui.components.folds
import com.yapdictate.android.ui.components.underBar
import com.yapdictate.android.ui.theme.looksLike
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.lift
import com.yapdictate.android.ui.theme.ribbon
import androidx.compose.material3.FloatingActionButtonDefaults
import androidx.compose.ui.graphics.Color
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.people.rememberAsks
import com.yapdictate.android.people.rememberOutLoud
import com.yapdictate.android.people.rememberSaidBetween
import com.yapdictate.android.people.where
import com.yapdictate.android.core.HeardVoice
import com.yapdictate.android.core.isId
import com.yapdictate.android.core.isVoice
import com.yapdictate.android.yapper.YapperMe
import com.yapdictate.android.yapper.link
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.QrCodeScanner
import com.yapdictate.android.core.AskKind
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
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.Likeness
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.MessageKeep
import com.yapdictate.android.core.id
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.CountBadge
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.appName
import com.yapdictate.android.people.personColors
import com.yapdictate.android.core.SeenChat
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.yap
import kotlinx.coroutines.launch

/** How many chats without a person are shown at first. */
private const val FEW = 4

/** Themes given to new people, so that no two you have look alike until these run out. */
private val given = listOf(
    YapThemeMode.COBALT, YapThemeMode.BUBBLEGUM, YapThemeMode.JUNGLE, YapThemeMode.VOLCANO, YapThemeMode.ULTRAVIOLET, YapThemeMode.SUNFLOWER,
    YapThemeMode.LAGOON, YapThemeMode.CHERRY, YapThemeMode.NEON, YapThemeMode.TANGERINE, YapThemeMode.PEACOCK, YapThemeMode.ARCADE,
    YapThemeMode.AURORA, YapThemeMode.SUNSET, YapThemeMode.MATCHA, YapThemeMode.MIAMI, YapThemeMode.ACID, YapThemeMode.SHERBET,
)

internal fun themeForSomeoneNew(people: List<YapPerson>, mine: YapThemeMode): YapThemeMode {
    // Nor like you: Cobalt is all but Pearl.
    val free = given.filter { it != mine && !looksLike(it, mine) }.ifEmpty { given }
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
    val page = person?.id ?: if (activity.openCard) MY_CARD else null
    BackHandler(enabled = page != null) { if (person != null) onOpen(null) else activity.openCard = false }
    NewCards(activity, all, onOpen)
    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<androidx.compose.ui.unit.IntOffset>()
    val effects = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
    val scope = rememberCoroutineScope()

    AnimatedContent(
        page,
        transitionSpec = {
            val on = if (targetState != null) 1 else -1
            (fadeIn(effects) + slideInHorizontally(spatial) { on * it / 5 }).togetherWith(fadeOut(effects) + slideOutHorizontally(spatial) { -on * it / 8 })
        },
        label = "person"
    ) { id ->
        if (id == null) Everyone(activity, snackbar, resumeTick, onOpen)
        else if (id == MY_CARD) IdPage(activity, resumeTick) { activity.openCard = false }
        else PersonPage(activity, id, resumeTick, onBack = { onOpen(null) }, onRemove = {
            val gone = people.find(id) ?: return@PersonPage
            onOpen(null)
            activity.yap.haptics.play(YapHaptic.UNDO)
            people.remove(id)
            activity.yap.chats.drop(gone.chats)
            // You keep their card, and aren't asked at once whose it is.
            gone.ids.forEach(activity.yap.chats::leave)
            activity.yap.notes.withoutPerson(id)
            scope.launch { snackbar.showSnackbar("${gone.name} and their messages are gone") }
        })
    }
}

/** Where a person's id would be, for your own card. */
private const val MY_CARD = "card"

/** Somebody's card has just come: whether you want it, and who among your people they are. */
@Composable
private fun NewCards(activity: MainActivity, people: List<YapPerson>, onOpen: (String?) -> Unit) {
    val app = activity.yap
    val desk = app.yapper
    val me by desk.me.collectAsState()
    val asks by desk.asks.collectAsState()
    val added by desk.added.collectAsState()
    asks?.let { share -> CardQuestion(activity, share, namesake = me?.book?.contacts.orEmpty().any { it.name.equals(share.card.name, ignoreCase = true) }) }
    val contact = added?.let { me?.book?.contact(it) } ?: return
    var unsure by remember(contact.id) { mutableStateOf(false) }
    fun done(who: YapPerson) { app.emit("${contact.name}'s alo ID is on their page now"); onOpen(who.id) }
    LaunchedEffect(contact.id) { val who = app.place(contact); if (who == null) unsure = true else done(who) }
    if (unsure) WhoseDialog(activity, contact.link, people, onDismiss = desk::placed) { who ->
        app.haptics.play(YapHaptic.CLUNK)
        done(app.place(contact, who ?: app.people.add(contact.name, themeForSomeoneNew(people, app.repository.settings.value.look.mode)))!!)
    }
}

/** Your own card, for whoever is in front of you. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MyCard(activity: MainActivity, me: YapperMe, modifier: Modifier) {
    val app = activity.yap
    val card = me.card ?: return Offer(Icons.Rounded.QrCode2, "Your alo ID", "A card people scan to add you. No account and no number.", modifier) { app.haptics.lightClick(); activity.openCard = true }
    val colour = cardColour(card.color); val ink = inkOn(colour)
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Surface({ app.haptics.lightClick(); activity.openCard = true }, Modifier.weight(1f), shape = carved(22.dp), color = colour, contentColor = ink) {
            Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.QrCode2, null, Modifier.size(28.dp))
                Text("Show my card", Modifier.padding(start = 12.dp), style = MaterialTheme.typography.titleMediumEmphasized, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Surface({ activity.scanId() }, shape = carved(22.dp), color = MaterialTheme.colorScheme.secondaryContainer, contentColor = MaterialTheme.colorScheme.onSecondaryContainer) {
            Row(Modifier.padding(horizontal = 18.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.QrCodeScanner, null, Modifier.size(24.dp))
                Text("Scan", Modifier.padding(start = 10.dp), style = MaterialTheme.typography.titleMediumEmphasized, maxLines = 1)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Everyone(activity: MainActivity, snackbar: SnackbarHostState, resumeTick: Int, onOpen: (String) -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val people by app.people.people.collectAsState()
    val seen by app.chats.seen.collectAsState()
    val room = LocalPageRoom.current
    val way = LocalLayoutDirection.current
    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    var adding by rememberSaveable { mutableStateOf(false) }

    val apart by app.chats.apart.collectAsState()
    val known by app.voicesHeard.collectAsState()
    val voices = remember(known) { known.associateBy { it.link.id } }
    // Somebody who hasn't been heard here is no puzzle yet.
    val me by app.yapper.me.collectAsState()
    // Not the one you're being asked about in front of this.
    val asking by app.yapper.added.collectAsState()
    val cards = remember(me, asking) { me?.book?.contacts.orEmpty().filter { it.id != asking } }
    val all = remember(seen, known, cards, settings.peopleChats) {
        (if (settings.peopleChats) seen else emptyList()) + known.filter { it.times > 0 }.map { SeenChat(it.link, it.atMillis) } + cards.map { SeenChat(it.link, 0) }.filterNot { app.chats.isLeft(it.link) }
    }
    val matches by rememberMatches(people, all, apart)
    val loose = remember(people, all) { all.filter { app.people.whose(it.link.app, it.link.key) == null }.sortedByDescending { it.atMillis } }
    // Not the ones you're being asked about already.
    val rest = remember(loose, matches) { matches.flatMap { m -> m.chats.map { it.id } }.toSet().let { asked -> loose.filter { it.link.id !in asked } } }
    var allLoose by rememberSaveable { mutableStateOf(false) }
    val list = rememberLazyListState()
    // It comes in over the first person, who'd otherwise stay at the top with the question out of sight above them.
    LaunchedEffect(matches.isNotEmpty()) { if (matches.isNotEmpty() && list.firstVisibleItemIndex <= 1) { withFrameNanos {}; list.animateScrollToItem(0) } }
    var whose by remember { mutableStateOf<ChatLink?>(null) }
    val scope = rememberCoroutineScope()
    fun said(what: String) { scope.launch { snackbar.showSnackbar(what) } }
    whose?.let { chat ->
        WhoseDialog(activity, chat, people, onDismiss = { whose = null }) { person ->
            whose = null
            app.haptics.play(YapHaptic.CLUNK)
            val they = app.samePerson(Match(person, person?.name ?: chat.title, listOf(chat), Likeness.NAME))
            said(if (chat.isVoice) "What ${they.name} says out loud is on their page now" else if (chat.isId) "That's ${they.name}'s alo ID" else "${chat.title} in ${appName(activity, chat.app)} is with ${they.name}")
        }
    }

    if (adding) AddDialog(activity, loose, onDismiss = { adding = false }) { adding = false; onOpen(it) }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().folds(scroll)) {
            PageBar("People", scroll, count = if (people.isEmpty()) null else if (people.size == 1) "1 person" else "${people.size} people", about = "A keyboard for everyone you write to")
            LazyColumn(
                Modifier.fillMaxSize().underBar(), list,
                contentPadding = PaddingValues(start = room.calculateStartPadding(way) + 12.dp, end = room.calculateEndPadding(way) + 12.dp, top = belowBar(6.dp), bottom = room.calculateBottomPadding() + 96.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                me?.takeIf { !it.isUnreadable }?.let { item(key = "card") { MyCard(activity, it, Modifier.animateItem()) } }
                if (matches.isNotEmpty()) item(key = "match") { SamePerson(activity, matches, voices, Modifier.animateItem(), ::said) }
                if (people.isEmpty() && matches.isEmpty()) item(key = "none") {
                    if (LocalFinish.current.isFlowing) Offer(Icons.Rounded.Group, "Add someone", "Your keyboard takes on their colours when you write to them, with their notes and quick replies.") { app.haptics.lightClick(); adding = true }
                    else Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Rounded.Group, null, Modifier.size(48.dp), tint = colors.primary)
                        Text(
                            "Add someone, and your keyboard takes on their colours when you write to them. Their notes and quick replies come with it.",
                            Modifier.padding(top = 14.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, textAlign = TextAlign.Center
                        )
                    }
                }
                items(people, key = { it.id }) { p -> PersonCard(activity, p, Modifier.animateItem()) { app.haptics.keyTick(); onOpen(p.id) } }
                if (rest.isNotEmpty()) {
                    item(key = "loose") {
                        Text("Whose are these?", Modifier.animateItem().padding(start = 18.dp, top = 18.dp, bottom = 2.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = colors.primary)
                    }
                    items(if (allLoose) rest else rest.take(FEW), key = { "loose-" + it.link.id }) { chat -> Box(Modifier.animateItem()) { ChatRow(activity, chat, voices[chat.link.id]) { app.haptics.lightClick(); whose = chat.link } } }
                    if (!allLoose && rest.size > FEW) item(key = "more") { TextButton(onClick = { allLoose = true }) { Text("${rest.size - FEW} more") } }
                }
                item(key = "chats") { ChatAccess(activity, resumeTick, settings.peopleChats, settings.peopleKeep) }
            }
        }
        val flows = LocalFinish.current.isFlowing
        val plus = carved(28.dp)
        MediumFloatingActionButton(
            onClick = { app.haptics.lightClick(); adding = true },
            modifier = Modifier.align(Alignment.BottomEnd).padding(end = room.calculateEndPadding(way) + 20.dp, bottom = room.calculateBottomPadding() + 4.dp)
                .then(if (flows) Modifier.lift(8.dp, plus).ribbon(plus, colors.primary) else Modifier),
            shape = if (flows) plus else FloatingActionButtonDefaults.mediumShape,
            containerColor = if (flows) Color.Transparent else FloatingActionButtonDefaults.containerColor,
            contentColor = if (flows) LocalFinish.current.onRibbon else colors.onPrimaryContainer,
            elevation = if (flows) FloatingActionButtonDefaults.elevation(0.dp, 0.dp, 0.dp, 0.dp) else FloatingActionButtonDefaults.elevation(),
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
    val messages = rememberTalk(app, person.id)
    val notes by app.notes.notes.collectAsState()
    val last = messages.lastOrNull().takeIf { settings.hasChats && !settings.privacyLockEnabled }
    val loud by rememberOutLoud(app, person.id)
    val said by rememberSaidBetween(app, person.id)
    val spoken = loud.firstOrNull()?.said?.lastOrNull()?.turn?.takeIf { !settings.privacyLockEnabled && it.timestampMillis > (last?.atMillis ?: 0) }
    val asks by rememberAsks(person.id, if (last == null) emptyList() else messages, person.settled, said)
    val open = asks.count { it.kind == AskKind.ASKED && !it.answered }
    Surface(onClick = onClick, shape = carved(28.dp), color = theirs.primaryContainer, contentColor = theirs.onPrimaryContainer, modifier = modifier.fillMaxWidth()) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Box {
                PersonBadge(person, settings.look, 56.dp)
                if (last != null) CountBadge(person.waiting, Modifier.align(Alignment.TopEnd))
            }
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
                    spoken?.let { "Out loud: ${it.text}" } ?: last?.inAList(app, person.ids.firstOrNull()?.key) ?: about,
                    style = MaterialTheme.typography.bodyMedium, color = theirs.onPrimaryContainer.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                if (open > 0) Surface(Modifier.padding(top = 7.dp), carved(12.dp), theirs.primary, theirs.onPrimary) {
                    Text("$open to answer", Modifier.padding(horizontal = 10.dp, vertical = 4.dp), style = MaterialTheme.typography.labelMediumEmphasized, maxLines = 1)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) { person.links.map { it.app }.distinct().take(4).forEach { AppIcon(it, 24.dp) } }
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
                "alo reads chat notifications as they arrive. It only keeps messages from people you've added, in chats you've linked to them. Of other private chats it remembers the app and the name, to help you match them up.\n\n" +
                    "All of it is encrypted on this phone, never sent to your Mac or anywhere else, and hidden while Privacy Lock is on.\n\n" +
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
    val seen by app.chats.seen.collectAsState()
    val apps = remember(seen) { seen.groupBy { it.link.app }.map { (app, chats) -> app to if (chats.any { it.answers == true }) true else if (chats.any { it.answers == false }) false else null }.sortedBy { (_, can) -> if (can == true) 0 else 1 } }
    var asking by rememberSaveable { mutableStateOf(false) }
    if (asking) ChatsDialog(activity) { asking = false }
    YapSegmentedSection("Chats", Modifier.padding(top = 14.dp)) {
        YapSegmentedSwitchRow(
            0, if (on) 2 else 1, "Bring chats together",
            if (on && !allowed) "Waiting for Android's permission" else if (on) "Messages from people you've added, from now on" else "One conversation with each person, across your apps",
            on
        ) { v -> app.haptics.lightClick(); if (v) asking = true else app.repository.updateSettings { it.copy(peopleChats = false) } }
        if (on) Surface(shape = carved(topStart = 6.dp, topEnd = 6.dp, bottomStart = 22.dp, bottomEnd = 22.dp), color = colors.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!allowed) Button(onClick = { askAndroid(activity) }, shapes = ButtonDefaults.shapes()) { Text("Open Android's settings") }
                Text("Keep messages for", style = MaterialTheme.typography.titleSmall)
                YapConnectedButtonGroup(MessageKeep.entries, keep, { k -> app.haptics.lightClick(); app.repository.updateSettings { it.copy(peopleKeep = k) } }, contentPadding = PaddingValues(horizontal = 4.dp)) {
                    Text(if (it == MessageKeep.ALWAYS) "Always" else it.label, style = MaterialTheme.typography.labelMedium, maxLines = 1)
                }
                // What each app turned out to allow, not what it says it does.
                if (apps.isNotEmpty()) Text("Your chat apps", Modifier.padding(top = 6.dp), style = MaterialTheme.typography.titleSmall)
                apps.forEach { (id, can) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        AppIcon(id, 28.dp)
                        Column(Modifier.padding(start = 12.dp)) {
                            Text(appName(activity, id), style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(
                                when (can) { true -> "Read and answered from alo"; false -> "Read here, answered in the app"; null -> "Waiting for its next message" },
                                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }
}

/** A name, typed or taken from a chat that has written to you. */
@Composable
private fun AddDialog(activity: MainActivity, seen: List<SeenChat>, onDismiss: () -> Unit, onAdded: (String) -> Unit) {
    val app = activity.yap
    val settings by app.repository.settings.collectAsState()
    var name by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    fun add(name: String, chat: SeenChat? = null) {
        if (name.isBlank()) return
        val theme = themeForSomeoneNew(app.people.people.value, app.repository.settings.value.look.mode)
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
                    name, { name = it.take(40) }, label = { Text("Name") }, singleLine = true, shape = carved(20.dp),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { add(name) },
                    modifier = Modifier.fillMaxWidth().focusRequester(focus)
                )
                if (seen.isNotEmpty()) {
                    Text(if (settings.peopleChats) "Or from your chats and voices" else "Or somebody you've heard", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
internal fun ChatRow(activity: MainActivity, chat: SeenChat, voice: HeardVoice? = null, onClick: () -> Unit) {
    Surface(onClick = onClick, shape = carved(18.dp), color = MaterialTheme.colorScheme.surfaceContainerHighest, modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            AppIcon(chat.link.app, 26.dp)
            Column(Modifier.padding(start = 12.dp)) {
                Text(chat.link.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(chat.link.where(activity) + voice?.let { ", ${it.often}" }.orEmpty(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
