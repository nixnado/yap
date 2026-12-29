package com.yapdictate.android.ui.screens

import com.yapdictate.android.core.Overheard
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.thinOut
import com.yapdictate.android.ui.theme.carved
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.material.icons.rounded.Laptop
import com.yapdictate.android.core.Ears
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.BatteryManager
import android.text.format.DateUtils
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Science
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.AmbientRow
import com.yapdictate.android.core.AmbientTalk
import com.yapdictate.android.R
import com.yapdictate.android.core.Hold
import com.yapdictate.android.ghost.GhostBluetooth
import com.yapdictate.android.core.ScreenAwake
import com.yapdictate.android.core.Reach
import com.yapdictate.android.core.Said
import com.yapdictate.android.core.Talk
import com.yapdictate.android.core.YapTurnSource
import com.yapdictate.android.core.YapTranscriptTurn
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.Likeness
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.VOICE_ON_MAC
import com.yapdictate.android.core.VOICE_ON_PHONE
import com.yapdictate.android.core.voice
import com.yapdictate.android.meeting.LinkState
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.service.YapAmbientService
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Date
import kotlin.math.hypot

internal fun clock(millis: Long): String = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(millis))

/** "5:14 – 6:18 PM", with the day in front if it wasn't today. */
@Composable
internal fun timeSpan(from: Long, to: Long): String {
    val context = LocalContext.current
    return remember(from, to) {
        val times = if (clock(from) == clock(to)) clock(to) else DateUtils.formatDateRange(context, from, to, DateUtils.FORMAT_SHOW_TIME)
        if (DateUtils.isToday(from)) times else "${dayName(java.time.Instant.ofEpochMilli(from).atZone(java.time.ZoneId.systemDefault()).toLocalDate())}, $times"
    }
}

private fun dayName(date: LocalDate): String = when (date) {
    LocalDate.now() -> "Today"
    LocalDate.now().minusDays(1) -> "Yesterday"
    else -> date.format(DateTimeFormatter.ofPattern(if (date.isAfter(LocalDate.now().minusDays(7))) "EEEE" else "EEEE d MMMM"))
}

private fun length(millis: Long): String {
    val minutes = (millis / 60_000).toInt()
    return when {
        minutes < 1 -> "Under a minute"
        minutes < 60 -> "$minutes min"
        minutes % 60 == 0 -> "${minutes / 60} h"
        else -> "${minutes / 60} h ${minutes % 60} min"
    }
}

/**
 * What's being said around you, as it's said, and everything before it: one page that reads down to
 * now. The controls are under your thumb, and Catch-Up is one of them.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun AmbientScreen(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    if (settings.privacyLockEnabled) return Quiet("Privacy Lock is on", "alo isn't listening, and what it heard is hidden until you turn it off in Settings.", lock = true)

    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val heard by repo.heard.collectAsState()
    val notYet = heard === Overheard.NOT_YET
    val turns = heard.shown
    val marks by repo.bookmarks.collectAsState()
    val people by app.people.people.collectAsState()
    val listening by repo.isAmbientListening.collectAsState()
    val meetingStart by repo.activeMeetingStartedAt.collectAsState()
    val hold by repo.ambientHold.collectAsState()
    val paused = hold != null
    LifecycleResumeEffect(Unit) {
        app.reading.value = true
        onPauseOrDispose { app.reading.value = false }
    }
    val room = LocalPageRoom.current
    val way = LocalLayoutDirection.current
    val low = LocalConfiguration.current.screenHeightDp < 480

    val since0 by repo.ambientSince.collectAsState()
    val talks = remember(heard, since0) { AmbientTalk.talks(heard, since0) }
    val rows = remember(talks, marks) { AmbientTalk.rows(talks, marks).asReversed() }
    val names = remember(turns) { turns.map { it.voice }.distinct() }
    val known by app.voicesHeard.collectAsState()
    val voices = rememberVoices(names, people, settings.look)

    var reach by rememberSaveable { mutableStateOf(Reach.of(settings.defaultCatchUpWindow)) }
    var asked by remember { mutableStateOf<Asked?>(null) }
    var naming by remember { mutableStateOf<Unknown?>(null) }
    var showVoices by remember { mutableStateOf(false) }
    var sharing by remember { mutableStateOf(false) }
    var forgetting by remember { mutableStateOf<Talk?>(null) }
    var forgettingAll by remember { mutableStateOf(false) }
    var found by remember { mutableStateOf<String?>(null) }
    /** How far back the finger is reaching, while it slides. */
    var trying by remember { mutableStateOf<Reach?>(null) }
    val since = trying?.let { how -> talks.lastOrNull()?.last(how)?.first()?.timestampMillis }

    val list = rememberLazyListState()
    fun showLine(id: String) {
        val i = rows.indexOfFirst { it is AmbientRow.Words && id in it.said.ids }
        if (i < 0) return
        found = rows[i].key
        // The words come to rest a little above the middle. The live line is before them all.
        scope.launch { list.animateScrollToItem(i + 1, -list.layoutInfo.viewportSize.height * 2 / 5) }
    }
    /** Somebody you know: their page. Anybody else: who is it? */
    fun tapped(turn: YapTranscriptTurn, lines: List<YapTranscriptTurn>) {
        turn.person?.let { activity.showPerson(it); return }
        val link = if (turn.speaker == YapSpeakers.OWNER) null else known.firstOrNull { v -> (v.link.app == VOICE_ON_MAC) == turn.mac && v.link.title.trim().equals(turn.speaker.trim(), ignoreCase = true) }?.link
        naming = Unknown(turn.speakerKey, turn.speaker, if (turn.mac) lines.map { it.id }.toSet() else emptySet(), link)
    }
    fun catchUp(talk: Talk, how: Reach) {
        app.haptics.play(YapHaptic.THOCK)
        asked = Asked(talk, how)
    }
    LaunchedEffect(activity.openCatchUp, talks.isNotEmpty(), notYet) {
        if (!activity.openCatchUp || notYet) return@LaunchedEffect
        activity.openCatchUp = false
        talks.lastOrNull()?.let { asked = Asked(it, reach) }
    }
    LaunchedEffect(activity.openLine, rows.isNotEmpty()) {
        val line = activity.openLine ?: return@LaunchedEffect
        if (rows.isEmpty()) return@LaunchedEffect
        activity.openLine = null
        showLine(line)
    }
    if (listening && meetingStart != null) KeepAwake()
    var noticing by remember { mutableStateOf<Boolean?>(null) }
    fun start(meeting: Boolean) {
        if (!settings.askedToNotice && !app.ghost.status.value.mayNotice) { noticing = meeting; return }
        activity.requestNotifications()
        YapAmbientService.start(activity, meeting = meeting)
    }
    noticing?.let { meeting ->
        fun go(allow: Boolean) {
            noticing = null
            repo.updateSettings { it.copy(askedToNotice = true) }
            scope.launch {
                if (allow) activity.ensurePermissions(GhostBluetooth.PERMISSIONS.toList())
                app.ghost.refresh()
                start(meeting)
            }
        }
        AlertDialog(
            onDismissRequest = { noticing = null }, icon = { Icon(painterResource(R.drawable.ic_yap_ghost), null) },
            title = { Text("Be fair to ghosts?") },
            text = { Text("Someone in Ghost Mode has asked every alo near them not to record. To notice them, yours needs to find nearby devices. It never learns who they are, and never looks at where you are.") },
            confirmButton = { TextButton({ go(true) }) { Text("Allow it") } }, dismissButton = { TextButton({ go(false) }) { Text("Not now") } }
        )
    }

    // Listening, the whole page is another colour. It pours out of the button, and drains back in.
    val flood = remember { Animatable(if (listening) 1f else 0f) }
    LaunchedEffect(listening) { flood.animateTo(if (listening) 1f else 0f, tween(if (listening) 620 else 420, easing = FastOutSlowInEasing)) }
    var orbAt by remember { mutableStateOf(Offset.Unspecified) }
    val wet by remember { derivedStateOf { flood.value > 0.5f } }
    val ink by animateColorAsState(if (wet) colors.onPrimaryContainer else colors.onSurface, tween(220), label = "ink")
    val ground by animateColorAsState(if (listening) colors.primaryContainer else colors.surface, tween(420), label = "ground")

    CompositionLocalProvider(LocalContentColor provides ink) {
        Box(
            Modifier.fillMaxSize().drawBehind {
                val t = flood.value
                if (t > 0f) {
                    val from = if (orbAt.x.isNaN()) Offset(size.width / 2, size.height) else orbAt
                    if (t >= 1f) drawRect(colors.primaryContainer) else drawCircle(colors.primaryContainer, hypot(size.width, size.height) * t, from)
                }
            }
        ) {
            val soft = LocalFinish.current.isFlowing && !listening
            // As far down as the title and what's under it go, whatever size you read at.
            var headed by remember { mutableStateOf(room.calculateTopPadding() + 62.dp) }
            if (rows.isEmpty() && !listening && !notYet) {
                if (!soft) NothingYet(Modifier.align(Alignment.Center).padding(bottom = 60.dp))
                else FirstTalk(
                    PaddingValues(start = room.calculateStartPadding(way) + 14.dp, end = room.calculateEndPadding(way) + 14.dp, top = headed + 16.dp, bottom = room.calculateBottomPadding() + if (low) 16.dp else AmbientBarHeight + 24.dp),
                    onListen = { app.haptics.lightClick(); start(meeting = false) }, onMeeting = { app.haptics.lightClick(); start(meeting = true) }
                )
            }
            LazyColumn(
                Modifier.fillMaxSize().thinOut(soft, headed, headed + 34.dp, room.calculateBottomPadding() + if (low) 16.dp else AmbientBarHeight + 24.dp, room.calculateBottomPadding() + if (low) 0.dp else AmbientBarHeight - 22.dp), list, reverseLayout = true,
                contentPadding = PaddingValues(
                    start = room.calculateStartPadding(way) + 12.dp, end = room.calculateEndPadding(way) + 14.dp,
                    top = maxOf(room.calculateTopPadding() + 108.dp, if (soft) headed + 40.dp else 0.dp), bottom = room.calculateBottomPadding() + if (low) 8.dp else AmbientBarHeight + 18.dp
                )
            ) {
                // Always there, so the list holds on to its end and new words push the old ones up.
                item(key = "live") { if (listening) Live(activity, hold) else Spacer(Modifier.size(1.dp)) }
                items(rows, key = { it.key }, contentType = { it::class }) { row ->
                    // What it wouldn't cover steps back.
                    val lit by animateFloatAsState(if (since != null && row.timeMillis < since) 0.22f else 1f, tween(160), label = "lit")
                    val place = Modifier.animateItem().graphicsLayer { alpha = lit }
                    when (row) {
                        is AmbientRow.Day -> Text(dayName(row.date), place.padding(start = 8.dp, top = 26.dp, bottom = 2.dp), style = MaterialTheme.typography.headlineMediumEmphasized)
                        is AmbientRow.Begins -> TalkHeading(row.talk, ink, place, onCatchUp = { catchUp(row.talk, Reach.ALL) }, onForget = { forgetting = row.talk })
                        is AmbientRow.Marked -> MarkRow(row, place)
                        is AmbientRow.Words -> WordsRow(row.said, row.goesOn, voices[row.said.turn.voice], ink, row.key == found, place, onFound = { found = null }) {
                            app.haptics.keyTick()
                            // Its "Speaker 1" is somebody else the next time.
                            val lines = talks.firstOrNull { t -> t.lines.any { it.id == row.said.turn.id } }?.lines.orEmpty()
                            tapped(row.said.turn, lines.filter { it.mac == row.said.turn.mac && it.voice == row.said.turn.voice })
                        }
                    }
                }
            }

            Header(
                activity, if (soft) Color.Transparent else ground, ink, listening, hold, meetingStart != null, voices, names,
                // Further up, it says when you're reading about.
                reading = remember(rows) {
                    derivedStateOf {
                        if (list.firstVisibleItemIndex < 3) null
                        else list.layoutInfo.visibleItemsInfo.lastOrNull()?.index?.let { rows.getOrNull(it - 1) }?.timeMillis
                    }
                }.value,
                empty = rows.isEmpty(), onVoices = { showVoices = true }, onShare = { sharing = true }, onForgetAll = { forgettingAll = true }, onHigh = { headed = it }
            )

            // The words thin out before they get to the buttons.
            Box(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(room.calculateBottomPadding() + if (low) 16.dp else AmbientBarHeight + 20.dp)
                    .background(if (soft) Brush.verticalGradient(listOf(Color.Transparent, Color.Transparent)) else Brush.verticalGradient(0f to ground.copy(alpha = 0f), 0.32f to ground, 1f to ground))
            )

            val away by remember { derivedStateOf { list.firstVisibleItemIndex > 2 } }
            AnimatedVisibility(
                away && asked == null,
                Modifier.align(Alignment.BottomEnd).padding(end = room.calculateEndPadding(way) + 20.dp, bottom = room.calculateBottomPadding() + if (low) 76.dp else AmbientBarHeight + 14.dp),
                enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()
            ) {
                Surface(onClick = { app.haptics.lightClick(); scope.launch { list.animateScrollToItem(0) } }, shape = CircleShape, color = colors.primary, contentColor = colors.onPrimary, shadowElevation = 8.dp, modifier = Modifier.size(46.dp)) {
                    Box(contentAlignment = Alignment.Center) { Icon(Icons.Rounded.ArrowDownward, "Back to now", Modifier.size(22.dp)) }
                }
            }

            AmbientBar(
                app = app, listening = listening, paused = paused, talk = talks.lastOrNull(), low = low,
                onListen = { if (hold == Hold.YOU) YapAmbientService.goOn(activity) else if (listening) YapAmbientService.stop(activity) else start(meeting = false) },
                onMeeting = { start(meeting = true) },
                onMark = { repo.addBookmark(); app.haptics.play(YapHaptic.LANDED); scope.launch { list.animateScrollToItem(0) } },
                onCatchUp = { how -> talks.lastOrNull()?.let { catchUp(it, how ?: reach) } ?: app.emit("Nothing to catch up on yet") },
                onTry = { trying = it },
                onOrbAt = { orbAt = it },
                modifier = if (low) Modifier.align(Alignment.BottomEnd).padding(end = room.calculateEndPadding(way) + 12.dp, bottom = 10.dp)
                else Modifier.align(Alignment.BottomCenter).padding(bottom = room.calculateBottomPadding() + 4.dp)
            )

            asked?.let { now ->
                CatchUpPanel(
                    activity, now, voices, bottom = if (low) 10.dp else room.calculateBottomPadding() + 4.dp, top = room.calculateTopPadding() + if (low) 4.dp else 56.dp,
                    onReach = { how ->
                        reach = how
                        // The keyboard and the widget go by the same one.
                        how.window?.let { w -> repo.updateSettings { it.copy(defaultCatchUpWindow = w) } }
                        asked = now.copy(reach = how)
                    },
                    onLine = ::showLine, onClosed = { asked = null }
                )
            }
        }
    }

    if (sharing) SharedMeetingSheet(activity) { sharing = false }
    if (showVoices) VoicesSheet(turns, voices, onDismiss = { showVoices = false }) { lines ->
        showVoices = false
        tapped(lines.lastOrNull { it.speakerKey != null } ?: lines.last(), if (lines.all { it.mac }) lines else emptyList())
    }
    naming?.let { who ->
        fun theirs(link: ChatLink, person: YapPerson?) {
            naming = null
            app.haptics.play(YapHaptic.CLUNK)
            val they = app.samePerson(Match(person, person?.name ?: link.title, listOf(link), Likeness.NAME))
            app.emit("What ${they.name} says out loud is on their page now")
        }
        if (who.link != null) return@let WhoseDialog(activity, who.link, people, onDismiss = { naming = null }, onOther = { naming = who.copy(link = null) }) { theirs(who.link, it) }
        fun name(name: String, person: YapPerson?) {
            if (who.onMac.isNotEmpty() && person != null) {
                repo.renameLines(who.onMac, name, person.id)
                app.haptics.play(YapHaptic.CLUNK)
                app.emit("Those words are ${person.name}'s now")
                naming = null
                return
            }
            if (who.onMac.isNotEmpty()) {
                repo.renameLines(who.onMac, name)
                app.haptics.play(YapHaptic.LANDED)
                app.emit("Renamed to $name")
                naming = null
                return
            }
            val key = who.key ?: YapSpeakers.session.value.firstOrNull { it.label == who.label }?.key
            if (key != null) YapSpeakers.rename(key, name)
            repo.renameSpeaker(key, who.label, name)
            // From now on it's this phone that knows them, so they're linked by the voice it has just learned.
            YapSpeakers.profiles.value.firstOrNull { person != null && key != null && it.name.equals(name, ignoreCase = true) }?.let { return theirs(ChatLink(VOICE_ON_PHONE, it.id, it.name), person) }
            app.haptics.play(YapHaptic.LANDED)
            app.emit(if (name == YapSpeakers.OWNER) "Got it, that's you" else if (key != null) "alo will know $name's voice from now on" else "Renamed to $name")
            naming = null
        }
        NameVoiceDialog(who, people, onDismiss = { naming = null }, onPerson = { name(it.name, it) }) { name(it, null) }
    }
    forgetting?.let { talk ->
        val stays = if (talk.ears == Ears.PHONE) "" else " It stays on your Mac."
        ForgetDialog("Forget this?", "Everything said from ${clock(talk.startMillis)} to ${clock(talk.endMillis)} is deleted from this phone.$stays It can't be undone.", { forgetting = null }) {
            repo.forgetTalk(talk)
            app.haptics.play(YapHaptic.UNDO)
        }
    }
    if (forgettingAll) ForgetDialog("Forget everything?", "All that Ambient has heard is deleted from this phone. It can't be undone.", { forgettingAll = false }) {
        repo.clearTimeline()
        app.haptics.play(YapHaptic.UNDO)
    }
}

@Composable
private fun ForgetDialog(title: String, about: String, onDone: () -> Unit, onForget: () -> Unit) = AlertDialog(
    onDismissRequest = onDone, icon = { Icon(Icons.Rounded.DeleteOutline, null) }, title = { Text(title) }, text = { Text(about) },
    confirmButton = { TextButton(onClick = { onDone(); onForget() }) { Text("Forget", color = MaterialTheme.colorScheme.error) } },
    dismissButton = { TextButton(onClick = onDone) { Text("Keep") } }
)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Header(
    activity: MainActivity, ground: Color, ink: Color, listening: Boolean, hold: Hold?, meeting: Boolean, voices: Map<String, VoiceLook>, names: List<String>,
    reading: Long?, empty: Boolean, onVoices: () -> Unit, onShare: () -> Unit, onForgetAll: () -> Unit, onHigh: (androidx.compose.ui.unit.Dp) -> Unit = {},
) {
    val app = activity.yap
    val density = LocalDensity.current
    val room = LocalPageRoom.current
    val way = LocalLayoutDirection.current
    val since by app.repository.ambientSince.collectAsState()
    val link by app.meetingLink.state.collectAsState()
    val sync by app.repository.syncState.collectAsState()
    var menu by remember { mutableStateOf(false) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(since) { while (since != null) { now = System.currentTimeMillis(); delay(1_000 - now % 1_000) } }
    Row(
        Modifier
            .fillMaxWidth()
            .background(Brush.verticalGradient(0f to ground, 0.84f to ground, 1f to ground.copy(alpha = 0f)))
            .padding(start = room.calculateStartPadding(way) + 20.dp, end = room.calculateEndPadding(way) + 8.dp, top = room.calculateTopPadding() + 8.dp, bottom = 24.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f).onGloballyPositioned { onHigh(with(density) { it.boundsInRoot().bottom.toDp() }) }) {
            Text("Ambient", style = MaterialTheme.typography.displaySmallEmphasized, color = ink, maxLines = 1)
            val status = when {
                reading != null -> "${dayName(java.time.Instant.ofEpochMilli(reading).atZone(java.time.ZoneId.systemDefault()).toLocalDate())}, ${clock(reading)}"
                listening && hold == Hold.GHOST -> "Paused for a ghost"
                listening && hold == Hold.YOU -> "Paused"
                listening && hold == Hold.FACE_DOWN -> "Paused while it's face down"
                listening -> "${if (meeting) "Meeting" else "Listening"} · ${DateUtils.formatElapsedTime(((now - (since ?: now)) / 1000).coerceAtLeast(0))}"
                else -> listOfNotNull(if (sync.isPaired) "Off" else "Not listening", sync.lastSyncedAtSeconds?.takeIf { sync.isPaired }?.let { (it * 1000).toLong() }?.let { at ->
                    val day = java.time.Instant.ofEpochMilli(at).atZone(java.time.ZoneId.systemDefault()).toLocalDate()
                    "Mac synced ${if (day == LocalDate.now()) clock(at) else dayName(day).lowercase()}"
                }).joinToString(" · ")
            }
            Text(status, style = MaterialTheme.typography.titleSmall, color = ink.copy(alpha = 0.75f), maxLines = if (listening) 1 else 2, overflow = TextOverflow.Ellipsis)
        }
        if (!empty) IconButton(onClick = { app.haptics.lightClick(); activity.searching = true }) { Icon(Icons.Rounded.Search, "Search", tint = ink) }
        if (names.isNotEmpty()) Row(
            Modifier.clickable(onClickLabel = "Name the voices", onClick = onVoices).padding(8.dp),
            horizontalArrangement = Arrangement.spacedBy((-9).dp), verticalAlignment = Alignment.CenterVertically
        ) { names.takeLast(3).forEach { name -> voices[name]?.let { VoiceBadge(it, 32.dp) } } }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, "More", tint = ink) }
            DropdownMenu(menu, { menu = false }, shape = carved(22.dp)) {
                DropdownMenuItem(
                    { Text((link as? LinkState.Connected)?.let { "Sharing with ${it.name}" } ?: "Meeting with another phone") }, { menu = false; onShare() },
                    leadingIcon = { Icon(Icons.Rounded.Smartphone, null) }
                )
                if (sync.isPaired) DropdownMenuItem(
                    { Text("Get the latest from your Mac") }, {
                        menu = false
                        app.scope.launch {
                            if (!activity.ensureLocalNetwork()) return@launch
                            val before = app.repository.turns.value.size
                            app.syncClient.syncNow().onSuccess {
                                app.learnVoices(now = true)
                                val new = app.repository.turns.value.size - before
                                app.emit(if (new > 0) "$new new line${if (new == 1) "" else "s"} from your Mac" else "Nothing new from your Mac")
                            }.onFailure { app.emit(it.message ?: "Couldn't reach your Mac") }
                        }
                    }, leadingIcon = { Icon(Icons.Rounded.Laptop, null) }
                )
                if (empty) DropdownMenuItem({ Text("Show me a sample") }, { menu = false; app.repository.seedSampleConversation() }, leadingIcon = { Icon(Icons.Rounded.Science, null) })
                else DropdownMenuItem({ Text("Forget everything") }, { menu = false; onForgetAll() }, leadingIcon = { Icon(Icons.Rounded.DeleteOutline, null) })
            }
        }
    }
}

/** The screen stays on while a meeting is written down in front of you. */
@Composable
private fun KeepAwake() {
    val view = LocalView.current
    LifecycleResumeEffect(view) {
        val sensors = view.context.getSystemService(SensorManager::class.java)
        val battery = view.context.getSystemService(BatteryManager::class.java)
        val awake = ScreenAwake()
        val reader = object : SensorEventListener {
            private var last = 0L
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            override fun onSensorChanged(e: SensorEvent) {
                // Android sends them as often as it likes.
                if (e.timestamp - last < 450_000_000) return
                last = e.timestamp
                awake.gravity(e.values[0], e.values[1], e.values[2])
                view.keepScreenOn = awake.stays(battery.isCharging)
            }
        }
        sensors.getDefaultSensor(Sensor.TYPE_GRAVITY)?.let { sensors.registerListener(reader, it, 500_000) }
        onPauseOrDispose {
            sensors.unregisterListener(reader)
            view.keepScreenOn = false
        }
    }
}

/** What Ambient is for, before it has heard anything. */
@Composable
private fun FirstTalk(room: PaddingValues, onListen: () -> Unit, onMeeting: () -> Unit) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(room), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Offer(Icons.Rounded.Hearing, "Listen around you", "Writes down what's said near you and by whom.", onClick = onListen)
        Offer(Icons.Rounded.Groups, "Sit in on a meeting", "Read along live, with the screen kept on.", onClick = onMeeting)
        Text(
            "Once there's something here, Catch-Up tells you what you missed.",
            Modifier.padding(horizontal = 12.dp, vertical = 8.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun NothingYet(modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.padding(horizontal = 40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        ShapeBadge(8, colors.primaryContainer, 120.dp) { Icon(Icons.Rounded.Hearing, null, Modifier.size(48.dp), tint = colors.onPrimaryContainer) }
        Text("Nothing heard yet", Modifier.padding(top = 22.dp), style = MaterialTheme.typography.headlineSmallEmphasized, textAlign = TextAlign.Center)
        Text(
            "Tap the ear. alo writes down what's said around you and who said it, and Catch-Up tells you what you missed.",
            Modifier.padding(top = 8.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, textAlign = TextAlign.Center
        )
    }
}

/** What's being said this second, before anyone knows who said it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Live(activity: MainActivity, hold: Hold?) {
    val text by activity.yap.repository.ambientLiveText.collectAsState()
    val words = text.takeIf { hold == null }.orEmpty().trim()
    Text(
        words.ifEmpty {
            when (hold) {
                Hold.GHOST -> "Someone near you doesn't want to be heard. alo goes on once they've gone."
                Hold.YOU -> "Tap the ear to go on"
                Hold.FACE_DOWN -> "Turn the phone over to go on"
                null -> "Listening…"
            }
        },
        Modifier.fillMaxWidth().padding(start = 8.dp, top = 18.dp, bottom = 10.dp),
        style = MaterialTheme.typography.headlineSmallEmphasized, color = LocalContentColor.current.copy(alpha = if (words.isEmpty()) 0.5f else 1f)
    )
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun TalkHeading(talk: Talk, ink: Color, modifier: Modifier, onCatchUp: () -> Unit, onForget: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    var menu by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth().padding(start = 8.dp, top = 18.dp, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(
                if (clock(talk.startMillis) == clock(talk.endMillis)) clock(talk.startMillis)
                else DateUtils.formatDateRange(LocalContext.current, talk.startMillis, talk.endMillis, DateUtils.FORMAT_SHOW_TIME),
                style = MaterialTheme.typography.titleLargeEmphasized
            )
            val n = talk.voices.size
            Row(Modifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                if (talk.ears != Ears.PHONE) Row(
                    Modifier.padding(end = 8.dp).background(ink.copy(alpha = 0.12f), CircleShape).padding(start = 7.dp, end = 9.dp, top = 2.dp, bottom = 2.dp)
                        .clearAndSetSemantics { contentDescription = if (talk.ears == Ears.MAC) "Heard by your Mac" else "Heard by this phone and your Mac" },
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (talk.ears == Ears.BOTH) Icon(Icons.Rounded.Smartphone, null, Modifier.size(13.dp), tint = ink)
                    Icon(Icons.Rounded.Laptop, null, Modifier.size(14.dp), tint = ink)
                    Text(if (talk.ears == Ears.MAC) "Mac" else "Both", Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelMediumEmphasized, color = ink, maxLines = 1)
                }
                Text(
                    listOfNotNull("Meeting".takeIf { talk.lines.any { it.source == YapTurnSource.MEETING } }, length(talk.endMillis - talk.startMillis), "$n voice${if (n == 1) "" else "s"}").joinToString(" · "),
                    style = MaterialTheme.typography.bodyMedium, color = ink.copy(alpha = 0.7f), maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
        }
        Surface(onClick = onCatchUp, shape = CircleShape, color = colors.secondaryContainer, contentColor = colors.onSecondaryContainer) {
            Row(Modifier.padding(start = 12.dp, end = 16.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.AutoAwesome, null, Modifier.size(18.dp))
                Text("Catch up", Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelLargeEmphasized)
            }
        }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, "More", tint = ink.copy(alpha = 0.7f)) }
            DropdownMenu(menu, { menu = false }, shape = carved(22.dp)) {
                DropdownMenuItem({ Text("Forget this") }, { menu = false; onForget() }, leadingIcon = { Icon(Icons.Rounded.DeleteOutline, null) })
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun WordsRow(said: Said, goesOn: Boolean, voice: VoiceLook?, ink: Color, found: Boolean, modifier: Modifier, onFound: () -> Unit, onVoice: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    // The one a Catch-Up led to lights up, and slowly goes out.
    val glow by animateFloatAsState(if (found) 1f else 0f, tween(if (found) 200 else 1_200), label = "found")
    LaunchedEffect(found) { if (found) { delay(1_400); onFound() } }
    Row(modifier.fillMaxWidth().padding(vertical = 1.dp).background(colors.tertiaryContainer.copy(alpha = glow), carved(24.dp)).padding(start = 8.dp, top = if (goesOn) 0.dp else 8.dp, bottom = 8.dp)) {
        if (goesOn) Spacer(Modifier.width(36.dp)) else if (voice != null) VoiceBadge(voice, 36.dp, Modifier.clickable(onClickLabel = if (voice.person != null) "Show ${voice.person.name}" else "Name this voice", onClick = onVoice)) else Spacer(Modifier.width(36.dp))
        val on = if (glow > 0.5f) colors.onTertiaryContainer else ink
        Column(Modifier.weight(1f).padding(start = 12.dp, end = 6.dp)) {
            if (!goesOn) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(said.turn.speaker, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmallEmphasized, color = on, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(clock(said.turn.timestampMillis), style = MaterialTheme.typography.labelMedium, color = on.copy(alpha = 0.6f))
            }
            Text(said.turn.text, Modifier.padding(top = 1.dp), style = MaterialTheme.typography.bodyLarge, color = on)
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MarkRow(row: AmbientRow.Marked, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.padding(start = 56.dp, top = 4.dp, bottom = 4.dp).background(colors.tertiary, CircleShape).padding(start = 8.dp, end = 12.dp, top = 5.dp, bottom = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Bookmark, null, Modifier.size(16.dp), tint = colors.onTertiary)
        Text("Marked at ${clock(row.timeMillis)}", Modifier.padding(start = 5.dp), style = MaterialTheme.typography.labelMediumEmphasized, color = colors.onTertiary)
    }
}
