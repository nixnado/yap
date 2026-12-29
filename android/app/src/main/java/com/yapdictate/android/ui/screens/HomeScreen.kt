package com.yapdictate.android.ui.screens

import com.yapdictate.android.people.inAList
import com.yapdictate.android.people.rememberTalk
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.ui.platform.LocalConfiguration
import com.yapdictate.android.ui.theme.thinOut
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import com.yapdictate.android.ui.theme.springy
import kotlinx.coroutines.launch
import kotlin.math.abs
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.SetupStatus
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.Rhythm
import com.yapdictate.android.core.Talk
import com.yapdictate.android.core.YapDictationItem
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.notes.notePaper
import com.yapdictate.android.people.CountBadge
import com.yapdictate.android.people.PersonFace
import com.yapdictate.android.service.SoundCue
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.ui.components.AloLettering
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.VoiceBars
import com.yapdictate.android.ui.screens.playground.PlaygroundDoor
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.lift
import com.yapdictate.android.ui.theme.ribbon
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow

private val BarTall = 64.dp
private val Gap = 10.dp

/**
 * The first page in alo Originals: whoever is waiting for you, what you said last, your day, your notes
 * and what was heard around you, with the button to talk under your thumb. Each of them is there from
 * the first day on, and says what it's for until there's something in it.
 */
@Composable
internal fun HomeScreen(activity: MainActivity, setup: SetupStatus, state: DictationState, onDevice: Boolean, onMac: Boolean, last: YapDictationItem?, onOpenHistory: () -> Unit, latest: @Composable (YapDictationItem) -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val engine = activity.engine
    val room = LocalPageRoom.current
    val way = LocalLayoutDirection.current
    val settings by app.repository.settings.collectAsState()
    val sync by app.repository.syncState.collectAsState()
    val locked = settings.privacyLockEnabled
    val talking = state is DictationState.Listening || state is DictationState.Finishing || state is DictationState.Error
    // On its side there's no height to spare, so the bar goes beside the dock.
    val low = LocalConfiguration.current.screenHeightDp < 480
    val foot = if (low) 0.dp else BarTall
    val hush by animateFloatAsState(if (talking) 1f else 0f, tween(180), label = "hush")

    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().graphicsLayer { alpha = 1f - hush }
                .thinOut(true, room.calculateTopPadding() * 0.5f, room.calculateTopPadding() + 4.dp, room.calculateBottomPadding() + foot + 18.dp, room.calculateBottomPadding() + foot * 0.45f)
                .verticalScroll(rememberScrollState())
                .padding(start = room.calculateStartPadding(way) + 14.dp, end = room.calculateEndPadding(way) + 14.dp, top = room.calculateTopPadding() + 6.dp, bottom = room.calculateBottomPadding() + foot + 22.dp),
            verticalArrangement = Arrangement.spacedBy(Gap)
        ) {
            Row(Modifier.fillMaxWidth().height(48.dp).padding(start = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                AloLettering(38.dp)
                Spacer(Modifier.weight(1f))
                if (sync.isPaired) Icon(Icons.Rounded.Laptop, "Paired with ${sync.macName ?: "your Mac"}", Modifier.padding(end = 6.dp).size(20.dp), tint = colors.onSurfaceVariant)
                IconButton(onClick = { app.haptics.lightClick(); activity.searching = true }) { Icon(Icons.Rounded.Search, "Search everything", tint = colors.onSurfaceVariant) }
            }
            if (!setup.complete) SetupCard(activity, setup)
            if (!locked) People(activity) else Offer(Icons.Rounded.Lock, "Privacy Lock is on", "Your people, your notes and what was heard are hidden.") { app.haptics.lightClick(); activity.showSettings("privacy") }
            if (last != null) latest(last) else FirstWords()
            if (!locked) {
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(Gap)) {
                    Week(activity, Modifier.weight(1f).fillMaxHeight(), onOpenHistory)
                    LastNote(activity, Modifier.weight(1f).fillMaxHeight())
                }
            }
            if (!locked) Overheard(activity)
            if (!settings.tricks.seen && setup.complete) PlaygroundDoor(settings.tricks.done.size, { app.haptics.lightClick(); activity.playing = true })
        }

        // What you're saying, as you say it, right over the button. The page behind it can wait.
        if (hush > 0.01f) Box(Modifier.fillMaxSize().pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent().changes.forEach { it.consume() } } }.graphicsLayer { alpha = hush }, contentAlignment = Alignment.BottomStart) {
            Words(state, onDevice, onMac, Modifier.padding(start = room.calculateStartPadding(way) + 24.dp, end = room.calculateEndPadding(way) + 24.dp, top = room.calculateTopPadding() + 60.dp, bottom = room.calculateBottomPadding() + foot + 34.dp))
        }
        TalkBar(
            state, engine.level,
            locked = locked,
            onTalk = {
                if (!setup.micGranted) activity.requestMic() else {
                    app.haptics.startListening()
                    engine.reset()
                    engine.start(SoundCue.LATCH)
                }
            },
            onCamera = { activity.openCamera() },
            onTick = { app.haptics.play(YapHaptic.DETENT_MAJOR) },
            onDone = engine::stop, onCancel = { app.haptics.lightClick(); engine.cancel() },
            modifier = if (low) Modifier.align(Alignment.BottomEnd).padding(end = room.calculateEndPadding(way) + 14.dp, bottom = 8.dp).widthIn(max = 270.dp)
            else Modifier.align(Alignment.BottomCenter).padding(start = room.calculateStartPadding(way) + 14.dp, end = room.calculateEndPadding(way) + 14.dp, bottom = room.calculateBottomPadding() + 4.dp)
        )
    }
}

// ---------- talking ----------

/**
 * One bar for all of it. It never moves or changes its size: only what's on it does. Swiped to the
 * right it opens the camera instead, as the keyboard's does, and to the left it's for talking again.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun TalkBar(state: DictationState, level: StateFlow<Float>, locked: Boolean, onTalk: () -> Unit, onCamera: () -> Unit, onTick: () -> Unit, onDone: () -> Unit, onCancel: () -> Unit, modifier: Modifier) {
    val finish = LocalFinish.current
    val ink = finish.onRibbon
    val touch = remember { MutableInteractionSource() }
    val pressed by touch.collectIsPressedAsState()
    val press by animateFloatAsState(if (pressed) 0.985f else 1f, tween(110), label = "press")
    val ready = state is DictationState.Idle || state is DictationState.Error || state is DictationState.Done
    var camera by rememberSaveable { mutableStateOf(false) }
    val mayTurn by rememberUpdatedState(ready && !locked)
    val tick by rememberUpdatedState(onTick)
    val shift = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    // Talking, by whatever way it began, or Privacy Lock, means it's no camera any more.
    LaunchedEffect(ready, locked) { if (!ready || locked) camera = false }
    val turning = Modifier.pointerInput(Unit) {
        var gone = 0f
        var turned = false
        detectHorizontalDragGestures(
            onDragStart = { gone = 0f; turned = false },
            onDragEnd = { scope.launch { shift.animateTo(0f, springy(0.7f, 600f)) } }, onDragCancel = { scope.launch { shift.animateTo(0f, springy(0.7f, 600f)) } }
        ) { change, by ->
            if (!mayTurn) return@detectHorizontalDragGestures
            change.consume()
            gone += by
            if (!turned && abs(gone) > 56.dp.toPx() && camera != gone > 0) { turned = true; camera = gone > 0; tick() }
            scope.launch { shift.snapTo((gone * 0.35f).coerceIn(-44.dp.toPx(), 44.dp.toPx())) }
        }
    }
    Box(
        modifier.widthIn(max = 520.dp).fillMaxWidth().height(BarTall).graphicsLayer { scaleX = press; scaleY = press }.lift(6.dp, CircleShape).clip(CircleShape).ribbon(CircleShape, MaterialTheme.colorScheme.primary, forWords = true).then(turning)
            .clickable(touch, null, enabled = ready || state is DictationState.Listening, role = Role.Button, onClickLabel = if (!ready) "Stop dictation" else if (!locked && camera) "Open the camera" else "Start dictation") { if (!ready) onDone() else if (!locked && camera) { camera = false; onCamera() } else onTalk() },
        contentAlignment = Alignment.Center
    ) {
        AnimatedContent(
            when (state) { is DictationState.Listening -> 1; is DictationState.Finishing -> 2; is DictationState.Done -> 3; is DictationState.Error -> 4; DictationState.Idle -> 0 },
            Modifier.fillMaxSize(), transitionSpec = { fadeIn(tween(160, delayMillis = 60)) togetherWith fadeOut(tween(90)) }, contentAlignment = Alignment.Center, label = "bar"
        ) { now ->
            if (now == 1) return@AnimatedContent Row(Modifier.fillMaxSize().padding(horizontal = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(46.dp).clip(CircleShape).background(ink.copy(alpha = 0.16f)).clickable(role = Role.Button, onClick = onCancel), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, "Cancel", Modifier.size(22.dp), tint = ink) }
                val loud by level.collectAsState()
                VoiceBars(loud, active = state is DictationState.Listening, ink, Modifier.weight(1f).height(34.dp).padding(horizontal = 14.dp))
                Clock(ink)
                Box(Modifier.padding(start = 12.dp).size(46.dp).clip(CircleShape).background(ink).clickable(role = Role.Button, onClick = onDone), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Check, "Done", Modifier.size(24.dp), tint = finish.ribbon.last()) }
            }
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                AnimatedContent(!locked && camera && now != 2, Modifier.graphicsLayer { translationX = shift.value }, transitionSpec = {
                    // The way your finger went.
                    val way = if (targetState) 1 else -1
                    (slideInHorizontally(springy(0.8f, 500f)) { -way * it / 3 } + fadeIn(tween(140))) togetherWith (slideOutHorizontally(springy(0.8f, 500f)) { way * it / 3 } + fadeOut(tween(90)))
                }, contentAlignment = Alignment.Center, label = "which") { asCamera -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (asCamera) { Icon(Icons.Rounded.PhotoCamera, null, Modifier.size(24.dp), tint = ink); Text("Open the camera", style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 1); return@Row }
                    if (now == 2) CircularProgressIndicator(Modifier.size(20.dp), color = ink, strokeWidth = 2.5.dp, trackColor = ink.copy(alpha = 0.25f))
                    else Icon(when (now) { 3 -> Icons.Rounded.Check; 4 -> Icons.Rounded.Refresh; else -> Icons.Rounded.Mic }, null, Modifier.size(24.dp), tint = ink)
                    Text(when (now) { 2 -> "Cleaning it up"; 3 -> "Copied"; 4 -> "Try again"; else -> "Tap to talk" }, style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 1)
                } }
                // Always there, so it can be found without knowing about the swipe.
                if (!locked && now != 2 && !camera) Box(Modifier.align(Alignment.CenterEnd).padding(end = 9.dp).size(46.dp).clip(CircleShape).background(ink.copy(alpha = 0.16f)).clickable(role = Role.Button, onClick = onCamera), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.PhotoCamera, "Open the camera", Modifier.size(22.dp), tint = ink)
                }
            }
        }
    }
}

@Composable
private fun Clock(ink: Color) {
    var seconds by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { while (true) { delay(1_000); seconds++ } }
    Text("%d:%02d".format(seconds / 60, seconds % 60), style = MaterialTheme.typography.labelLarge, color = ink, maxLines = 1)
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Words(state: DictationState, onDevice: Boolean, onMac: Boolean, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    val words = when (state) { is DictationState.Listening -> state.text; is DictationState.Finishing -> state.text; else -> "" }
    val scroll = rememberScrollState()
    LaunchedEffect(words) { scroll.animateScrollTo(scroll.maxValue) }
    Column(modifier) {
        // Where it's being written down, once that's settled.
        if (state is DictationState.Listening && state.ready || state is DictationState.Finishing) Row(Modifier.padding(bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (onMac) Icons.Rounded.Laptop else if (onDevice) Icons.Rounded.Smartphone else Icons.Rounded.Cloud, null, Modifier.size(16.dp), tint = colors.primary)
            Text(if (onMac) "On your Mac" else if (onDevice) "On this phone" else "In the cloud", Modifier.padding(start = 6.dp), style = MaterialTheme.typography.labelLarge, color = colors.primary)
        }
        Text(
        when { state is DictationState.Error -> state.message; words.isNotBlank() -> words; state is DictationState.Listening && !state.ready -> "Starting the microphone"; else -> "Listening" },
        Modifier.weight(1f, fill = false).verticalScroll(scroll), style = if (state is DictationState.Error) MaterialTheme.typography.titleLarge else MaterialTheme.typography.headlineMediumEmphasized,
        color = if (state is DictationState.Error) colors.error else if (words.isBlank()) colors.onSurfaceVariant else colors.onSurface
        )
    }
}

// ---------- what's on the page ----------

@Composable
private fun Card(onClick: () -> Unit, modifier: Modifier = Modifier, colour: Color = MaterialTheme.colorScheme.surfaceContainerLow, content: @Composable () -> Unit) =
    Surface(onClick, modifier.fillMaxWidth(), shape = carved(28.dp), color = colour, contentColor = MaterialTheme.colorScheme.onSurface, content = content)

/** A card that has nothing in it yet, and says what will be. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun Offer(icon: ImageVector, title: String, about: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Card(onClick, modifier) {
        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).background(colors.primaryContainer, carved(16.dp)), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(22.dp), tint = colors.primary) }
            Column(Modifier.weight(1f).padding(start = 14.dp)) {
                Text(title, style = MaterialTheme.typography.titleMediumEmphasized)
                Text(about, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            }
        }
    }
}

/** Everybody in a row, those who are waiting first, and what they wrote. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun People(activity: MainActivity) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val people by app.people.people.collectAsState()
    if (people.isEmpty()) return Offer(Icons.Rounded.Forum, "Bring your people here", "One conversation each, across your apps.") { app.haptics.lightClick(); activity.showPeople() }
    val inOrder = remember(people) { people.sortedByDescending { it.waiting > 0 } }
    val waiting = if (settings.hasChats) inOrder.filter { it.waiting > 0 }.sortedByDescending { it.wroteAtMillis }.take(3) else emptyList()
    Surface(Modifier.fillMaxWidth(), carved(28.dp), colors.surfaceContainerLow, colors.onSurface) {
        Column(Modifier.padding(vertical = 14.dp)) {
            LazyRow(contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(inOrder, key = { it.id }) { p ->
                    Column(
                        Modifier.width(66.dp).clip(carved(16.dp)).clickable(role = Role.Button) { app.haptics.keyTick(); activity.showPerson(p.id) }.padding(vertical = 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Box {
                            PersonFace(p, settings.look, "", 50.dp)
                            if (settings.hasChats) CountBadge(p.waiting, Modifier.align(Alignment.TopEnd))
                        }
                        Text(p.name.substringBefore(' '), Modifier.padding(top = 5.dp), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                item(key = "more") {
                    Column(Modifier.width(66.dp).clip(carved(16.dp)).clickable(role = Role.Button) { app.haptics.lightClick(); activity.showPeople() }.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(Modifier.size(50.dp).background(colors.surfaceContainerHigh, CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Add, null, Modifier.size(22.dp), tint = colors.onSurfaceVariant) }
                        Text("Add", Modifier.padding(top = 5.dp), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant, maxLines = 1)
                    }
                }
            }
            if (waiting.isNotEmpty()) Spacer(Modifier.height(4.dp))
            waiting.forEach { p -> WaitingRow(activity, p) }
        }
    }
}

@Composable
private fun WaitingRow(activity: MainActivity, person: YapPerson) {
    val app = activity.yap
    val messages = rememberTalk(app, person.id)
    val last = messages.lastOrNull { !it.mine } ?: return
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Open the conversation") { app.haptics.keyTick(); activity.showPerson(person.id) }.padding(horizontal = 20.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(person.name.substringBefore(' '), style = MaterialTheme.typography.titleSmall, maxLines = 1)
        Text(last.inAList(app, person.ids.firstOrNull()?.key), Modifier.weight(1f).padding(horizontal = 8.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(clock(last.atMillis), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Until you've said something. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun FirstWords() {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth(), carved(28.dp), colors.surfaceContainerLow, colors.onSurface) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Say it like you'd say it", style = MaterialTheme.typography.titleLargeEmphasized)
            Text("“um so tell Ana we're, no wait, I'm running ten minutes late”", style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
            Text("Tell Ana I'm running ten minutes late.", style = MaterialTheme.typography.bodyLarge)
            Text("It's copied as soon as you're done, ready to paste.", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
    }
}

/** Your words today, or this week if there are none yet, over a bar for each day. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Week(activity: MainActivity, modifier: Modifier, onOpen: () -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val all by app.repository.days.collectAsState()
    val today = Rhythm.dayOf(System.currentTimeMillis())
    val days = remember(all, today) { Rhythm.last(all, today, 7) }
    val streak = remember(all, today) { Rhythm.streak(all, today) }
    val most = days.maxOf { it.words }.coerceAtLeast(1)
    Card({ app.haptics.lightClick(); onOpen() }, modifier) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.SpaceBetween) {
            Column {
                val now = days.last().words
                val week = days.sumOf { it.words }
                Text(if (week == 0) "Your week" else "${if (now > 0) now else week}", style = if (week == 0) MaterialTheme.typography.titleMediumEmphasized else MaterialTheme.typography.headlineLargeEmphasized, maxLines = 1)
                Text(if (week == 0) "What you say adds up here." else if (now == 0) "words this week" else if (streak > 1) "words today, $streak days in a row" else "words today", style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant, maxLines = 2)
            }
            Row(Modifier.fillMaxWidth().padding(top = 12.dp).height(74.dp).semantics { contentDescription = "This week: ${days.sumOf { it.words }} words" }, horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.Bottom) {
                days.forEach { d ->
                    val now = d.day == today
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(Modifier.widthIn(max = 24.dp).fillMaxWidth().height((54 * d.words / most).coerceAtLeast(4).dp).background(if (now) colors.primary else colors.primaryContainer, CircleShape))
                        Text(Rhythm.initial(d.day), Modifier.padding(top = 3.dp), style = MaterialTheme.typography.labelSmall, color = if (now) colors.primary else colors.onSurfaceVariant, maxLines = 1)
                    }
                }
            }
        }
    }
}

/** The note you last wrote on, on its own paper, or a clean one. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LastNote(activity: MainActivity, modifier: Modifier) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val notes by app.notes.notes.collectAsState()
    val note: YapNote? = remember(notes) { notes.filterNot { it.isBlank }.maxByOrNull { it.updatedAtMillis } }
    val paper = note?.let { notePaper(it.paper) }
    val ink = paper?.ink?.text ?: colors.onSurface
    fun fresh() { app.haptics.lightClick(); activity.showNote(freshNote(app.notes, titled = true)) }
    Card({ if (note != null) { app.haptics.keyTick(); activity.showNote(note.id) } else fresh() }, modifier, paper?.sheet ?: colors.surfaceContainerLow) {
        Box(Modifier.fillMaxSize().heightIn(min = 150.dp).padding(16.dp)) {
            Column {
                val title = note?.let { NoteText.title(it.text).ifEmpty { "Note" } } ?: "New note"
                Text(title, style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    note?.text?.substringAfter(title, "")?.trim() ?: "Write something down, or dictate it.", Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium,
                    color = ink.copy(alpha = 0.78f), maxLines = 4, overflow = TextOverflow.Ellipsis
                )
            }
            Box(
                Modifier.align(Alignment.BottomEnd).size(38.dp).clip(CircleShape).background(ink.copy(alpha = 0.10f)).clickable(role = Role.Button, onClick = ::fresh), contentAlignment = Alignment.Center
            ) { Icon(Icons.Rounded.Add, "New note", Modifier.size(20.dp), tint = ink) }
        }
    }
}

/** The end of what was last heard around you. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Overheard(activity: MainActivity) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val talks by app.talks.collectAsState()
    val talk: Talk = talks.lastOrNull() ?: return Offer(Icons.Rounded.Hearing, "Hear what you missed", "Ambient writes down what's said near you.") { app.haptics.lightClick(); activity.showAmbient() }
    val who = remember(talk) { talk.lines.filter { it.person != null || !it.speaker.isUnnamed && it.speaker != YapSpeakers.OWNER }.map { it.speaker }.distinct() }
    Card({ app.haptics.lightClick(); activity.showLine(talk.lines.last().id) }) {
        Column(Modifier.padding(start = 18.dp, end = 12.dp, top = 12.dp, bottom = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(if (who.isEmpty()) "Heard around you" else "Heard ${listed(who)}", style = MaterialTheme.typography.titleMediumEmphasized, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(timeSpan(talk.startMillis, talk.endMillis), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
                }
                Surface({ app.haptics.play(YapHaptic.THOCK); activity.catchUp() }, shape = CircleShape, color = colors.primaryContainer, contentColor = colors.onPrimaryContainer) { Text("Catch-Up", Modifier.padding(horizontal = 14.dp, vertical = 9.dp), style = MaterialTheme.typography.labelLargeEmphasized) }
            }
            Column(Modifier.padding(top = 8.dp, end = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                talk.lines.takeLast(2).forEach { Text("${it.speaker.substringBefore(" ·")}: ${it.text.trim()}", style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            }
        }
    }
}
