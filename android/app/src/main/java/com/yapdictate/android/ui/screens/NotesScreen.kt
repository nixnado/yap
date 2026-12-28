package com.yapdictate.android.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import com.yapdictate.android.people.PersonFace
import androidx.compose.material.icons.rounded.Group
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import com.yapdictate.android.ui.components.belowBar
import com.yapdictate.android.ui.components.PageBar
import com.yapdictate.android.ui.components.folds
import com.yapdictate.android.ui.components.underBar
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.material3.LocalContentColor
import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.material3.ToggleFloatingActionButtonDefaults
import com.yapdictate.android.ui.theme.carved
import android.content.ClipboardManager
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.SeekableTransitionState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.staggeredgrid.LazyStaggeredGridState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.EditNote
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.FloatingActionButtonMenu
import androidx.compose.material3.FloatingActionButtonMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SearchBarDefaults
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleFloatingActionButton
import androidx.compose.material3.ToggleFloatingActionButtonDefaults.animateIcon
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.core.YapNotes
import com.yapdictate.android.notes.NoteEditing
import com.yapdictate.android.notes.NoteEditor
import com.yapdictate.android.notes.NoteInk
import com.yapdictate.android.notes.NoteTools
import com.yapdictate.android.notes.PaperButton
import com.yapdictate.android.notes.PaperRow
import com.yapdictate.android.notes.notePaper
import com.yapdictate.android.notes.paint
import com.yapdictate.android.notes.rememberPaperPicker
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/** Your notes, and the one you're writing. The keyboard's note card has the same ones. */
@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
fun NotesScreen(activity: MainActivity, snackbar: SnackbarHostState, open: String?, onOpen: (String?) -> Unit) {
    if (activity.yap.repository.settings.collectAsState().value.privacyLockEnabled) return Quiet("Privacy Lock is on", "Your notes are hidden until you turn it off in Settings.", lock = true)
    val notes = activity.yap.notes
    val scope = rememberCoroutineScope()
    fun remove(id: String) {
        val note = notes.remove(id) ?: return
        activity.yap.haptics.play(YapHaptic.UNDO)
        scope.launch {
            val answer = snackbar.showSnackbar("Note deleted", "Undo", duration = SnackbarDuration.Long)
            if (answer == SnackbarResult.ActionPerformed) notes.put(note)
        }
    }

    val wall = rememberLazyStaggeredGridState()
    var query by rememberSaveable { mutableStateOf("") }

    // Swiping back pulls the note towards its place on the wall, as far as you've swiped.
    val moving = remember { SeekableTransitionState(open) }
    LaunchedEffect(open) { if (moving.currentState != open || moving.targetState != open) moving.animateTo(open) }
    PredictiveBackHandler(enabled = open != null) { swipe ->
        try {
            swipe.collect { moving.seekTo(it.progress * 0.45f, null) }
            onOpen(null)
        } catch (stopped: CancellationException) {
            scope.launch { moving.animateTo(open) }
            throw stopped
        }
    }

    SharedTransitionLayout {
        rememberTransition(moving, label = "note").AnimatedContent(
            transitionSpec = {
                (fadeIn(tween(220)) + slideInVertically(springy(dampingRatio = 0.85f, stiffness = 380f)) { if (targetState != null) it / 5 else 0 })
                    .togetherWith(fadeOut(tween(180)) + slideOutVertically(tween(260)) { if (targetState == null) it / 5 else 0 })
            }
        ) { id ->
            val page = this
            /** The same paper on the wall and filling the screen: one grows into the other. */
            @Composable
            fun Modifier.paperOf(note: String, wall: Boolean) = sharedBounds(
                rememberSharedContentState(note), page,
                enter = if (wall) fadeIn(tween(110, delayMillis = 240)) else fadeIn(tween(130)),
                exit = if (wall) fadeOut(tween(60, delayMillis = 130)) else fadeOut(tween(60, delayMillis = 350)),
                boundsTransform = { _, _ -> springy(dampingRatio = 0.84f, stiffness = 360f) },
                resizeMode = SharedTransitionScope.ResizeMode.scaleToBounds(ContentScale.FillWidth, Alignment.TopStart),
                clipInOverlayDuringTransition = OverlayClip(carved(24.dp))
            )
            if (id == null) NoteWall(activity, wall, query, { query = it }, onOpen) { note -> Modifier.paperOf(note, wall = true) }
            else NotePage(activity, id, Modifier.paperOf(id, wall = false), onBack = { onOpen(null) }, onDelete = { onOpen(null); remove(id) })
        }
    }
}

/** A note asked for but not written yet: it isn't kept until there's something on it. */
private var fresh: YapNote? = null

/** A clean sheet to open. */
internal fun freshNote(notes: YapNotes, initialText: String = "", titled: Boolean = false, person: String? = null): String =
    YapNote(paper = notes.nextPaper(), text = initialText, titled = titled, person = person).also { fresh = it }.id

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun NoteWall(
    activity: MainActivity,
    state: LazyStaggeredGridState,
    query: String,
    onQuery: (String) -> Unit,
    onOpen: (String) -> Unit,
    paper: @Composable (String) -> Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val notes by activity.yap.notes.notes.collectAsState()
    val shown = remember(notes, query) { if (query.isBlank()) notes else notes.filter { it.text.contains(query.trim(), ignoreCase = true) } }
    val pinnedCount = remember(notes) { notes.count { it.pinned } }
    val room = LocalPageRoom.current
    val dir = LocalLayoutDirection.current
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    var fabMenuOpen by rememberSaveable { mutableStateOf(false) }

    val flows = LocalFinish.current.isFlowing
    fun checklist() = onOpen(freshNote(activity.yap.notes, initialText = "\n${NoteText.TODO}", titled = true))
    fun pasted() {
        val clip = activity.getSystemService(ClipboardManager::class.java)
            ?.primaryClip?.takeIf { it.itemCount > 0 }
            ?.getItemAt(0)?.coerceToText(activity)?.toString()?.trim().orEmpty()
        if (clip.isBlank()) activity.yap.emit("Clipboard is empty") else onOpen(freshNote(activity.yap.notes, initialText = "\n$clip", titled = true))
    }

    BackHandler(enabled = fabMenuOpen) { fabMenuOpen = false }

    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier
                .fillMaxSize()
                .folds(scrollBehavior)
        ) {
            PageBar(
                "Notes", scrollBehavior, about = "Quick sheets, synced with alo Keyboard",
                count = if (notes.isEmpty()) null else "${notes.size} note${if (notes.size == 1) "" else "s"}" + if (pinnedCount > 0) " · $pinnedCount pinned" else ""
            )

            LazyVerticalStaggeredGrid(
                columns = StaggeredGridCells.Adaptive(160.dp),
                state = state,
                modifier = Modifier.fillMaxSize().underBar().imePadding(),
                contentPadding = PaddingValues(
                    start = room.calculateStartPadding(dir) + 12.dp,
                    end = room.calculateEndPadding(dir) + 12.dp,
                    top = belowBar(6.dp),
                    bottom = room.calculateBottomPadding() + 86.dp,
                ),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalItemSpacing = 8.dp,
            ) {
                if (notes.size > 3 || query.isNotEmpty()) {
                    item(key = "search", span = StaggeredGridItemSpan.FullLine) {
                        Surface(
                            shape = CircleShape,
                            color = colors.surfaceContainerHigh,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp),
                        ) {
                            SearchBarDefaults.InputField(
                                query = query,
                                onQueryChange = onQuery,
                                onSearch = {},
                                expanded = false,
                                onExpandedChange = {},
                                placeholder = { Text("Search notes") },
                                leadingIcon = { Icon(Icons.Rounded.Search, null) },
                                trailingIcon = {
                                    if (query.isNotEmpty()) {
                                        IconButton(onClick = { onQuery("") }) {
                                            Icon(Icons.Rounded.Close, "Clear")
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }
                if (notes.isEmpty() && flows) {
                    item(key = "blank") { Starter(Icons.Rounded.EditNote, "Blank note", "Write it, or dictate it.", 1, 236.dp, { Lines(listOf(1f, 0.86f, 0.94f, 0.4f), it) }) { activity.yap.haptics.lightClick(); onOpen(freshNote(activity.yap.notes, titled = true)) } }
                    item(key = "list") { Starter(Icons.Rounded.Checklist, "Checklist", "Tick things off as you go.", 2, 200.dp, { Lines(listOf(0.7f, 0.9f, 0.5f), it, boxes = true) }) { activity.yap.haptics.lightClick(); checklist() } }
                    item(key = "about") { Starter(Icons.Rounded.Group, "About someone", "There when you write to them.", 3, 236.dp, { Somebody(activity, it) }) { activity.yap.haptics.lightClick(); activity.showPeople() } }
                    item(key = "paste") { Starter(Icons.Rounded.ContentPaste, "From clipboard", "Keep what you've just copied.", 0, 200.dp, { Lines(listOf(1f, 0.62f), it) }) { activity.yap.haptics.lightClick(); pasted() } }
                    item(key = "anywhere", span = StaggeredGridItemSpan.FullLine) {
                        Text(
                            "In any other app, tap the note on your alo Keyboard and write right over what you're looking at.",
                            Modifier.padding(horizontal = 10.dp, vertical = 12.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant
                        )
                    }
                } else if (notes.isEmpty()) {
                    item(key = "none", span = StaggeredGridItemSpan.FullLine) {
                        Column(
                            Modifier.fillMaxWidth().padding(horizontal = 28.dp, vertical = 88.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            YapMorphBadge(
                                from = MaterialShapes.Flower,
                                to = MaterialShapes.Cookie9Sided,
                                morphed = fabMenuOpen,
                                containerColor = colors.primaryContainer,
                                size = 112.dp,
                            ) {
                                Icon(Icons.AutoMirrored.Rounded.StickyNote2, null, Modifier.size(42.dp), tint = colors.onPrimaryContainer)
                            }
                            Text(
                                "Nothing here yet",
                                Modifier.padding(top = 18.dp),
                                style = MaterialTheme.typography.headlineSmallEmphasized,
                                color = colors.onSurface,
                            )
                            Text(
                                "Start one with + below, or from any app: tap the note on your alo Keyboard and write right over what you're looking at.",
                                Modifier.padding(top = 6.dp),
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.onSurfaceVariant,
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                }
                items(shown, key = { it.id }) { note ->
                    NoteTile(note, Modifier.animateItem().then(paper(note.id))) {
                        activity.yap.haptics.keyTick()
                        onOpen(note.id)
                    }
                }
            }
        }

        // Subtle scrim behind the expanded M3 Expressive FAB menu
        AnimatedVisibility(
            visible = fabMenuOpen,
            enter = fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
            exit = fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
        ) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(colors.scrim.copy(alpha = 0.28f))
                    .clickable(remember { MutableInteractionSource() }, indication = null) { fabMenuOpen = false }
            )
        }

        // Material 3 Expressive FloatingActionButtonMenu above the PageDock
        if (!flows || notes.isNotEmpty()) FloatingActionButtonMenu(
            expanded = fabMenuOpen,
            button = {
                ToggleFloatingActionButton(
                    checked = fabMenuOpen,
                    onCheckedChange = {
                        activity.yap.haptics.lightClick()
                        fabMenuOpen = it
                    },
                    containerColor = if (flows) ToggleFloatingActionButtonDefaults.containerColor(colors.primary, colors.primary) else ToggleFloatingActionButtonDefaults.containerColor(),
                ) {
                    val iconVector by remember {
                        derivedStateOf { if (checkedProgress > 0.5f) Icons.Rounded.Close else Icons.Rounded.Add }
                    }
                    Icon(
                        painter = rememberVectorPainter(iconVector),
                        contentDescription = if (fabMenuOpen) "Close new note menu" else "New note",
                        // White all the way in alo Originals, and turning as it opens.
                        modifier = if (flows) Modifier.size(26.dp).graphicsLayer { rotationZ = 90f * checkedProgress } else Modifier.animateIcon({ checkedProgress }),
                        tint = if (flows) colors.onPrimary else LocalContentColor.current,
                    )
                }
            },
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(end = room.calculateEndPadding(dir) + 8.dp, bottom = room.calculateBottomPadding() - 6.dp),
        ) {
            FloatingActionButtonMenuItem(
                onClick = {
                    fabMenuOpen = false
                    activity.yap.haptics.lightClick()
                    onOpen(freshNote(activity.yap.notes))
                },
                icon = { Icon(Icons.Rounded.EditNote, null) },
                text = { Text("Blank note", style = MaterialTheme.typography.labelLargeEmphasized) },
            )
            FloatingActionButtonMenuItem(
                onClick = {
                    fabMenuOpen = false
                    activity.yap.haptics.lightClick()
                    checklist()
                },
                icon = { Icon(Icons.Rounded.Checklist, null) },
                text = { Text("Checklist", style = MaterialTheme.typography.labelLargeEmphasized) },
            )
            FloatingActionButtonMenuItem(
                onClick = {
                    fabMenuOpen = false
                    activity.yap.haptics.lightClick()
                    pasted()
                },
                icon = { Icon(Icons.Rounded.ContentPaste, null) },
                text = { Text("From clipboard", style = MaterialTheme.typography.labelLargeEmphasized) },
            )
        }
    }
}

/** Writing as it looks from afar: each line as [wide] as it says, behind a box to tick if there are [boxes]. */
@Composable
private fun Lines(wide: List<Float>, ink: NoteInk, boxes: Boolean = false) = Canvas(Modifier.fillMaxWidth().height((wide.size * 20 - 6).dp)) {
    val thick = 5.dp.toPx()
    wide.forEachIndexed { i, w ->
        val y = 7.dp.toPx() + i * 20.dp.toPx()
        val from = if (boxes) 24.dp.toPx() else 0f
        val done = boxes && i == 0
        if (boxes) {
            val side = 14.dp.toPx()
            val at = Offset(0f, y - side / 2)
            val round = CornerRadius(4.5.dp.toPx())
            if (done) drawRoundRect(ink.accent, at, Size(side, side), round)
            else (1.75.dp.toPx()).let { drawRoundRect(ink.accent, at + Offset(it / 2, it / 2), Size(side - it, side - it), round, Stroke(it)) }
        }
        drawLine(ink.text.copy(alpha = if (done) 0.12f else 0.22f), Offset(from + thick / 2, y), Offset(from + (size.width - from) * w - thick / 2, y), thick, StrokeCap.Round)
    }
}

/** The first few of your people: tapping one starts a note about them. */
@Composable
private fun Somebody(activity: MainActivity, ink: NoteInk) {
    val app = activity.yap
    val people by app.people.people.collectAsState()
    val settings by app.repository.settings.collectAsState()
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        if (people.isEmpty()) repeat(3) { Box(Modifier.size(42.dp).background(ink.text.copy(alpha = 0.10f), CircleShape)) }
        people.take(3).forEach { p ->
            PersonFace(p, settings.look, "", 42.dp, Modifier.clip(CircleShape).clickable(onClickLabel = "Note about ${p.name}") { app.haptics.lightClick(); activity.showNote(freshNote(app.notes, person = p.id)) })
        }
    }
}

/** A sheet that isn't a note yet, for when there are none. [looks] is what would be on it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Starter(icon: ImageVector, title: String, about: String, paper: Int, high: Dp, looks: @Composable (NoteInk) -> Unit, onClick: () -> Unit) {
    val sheet = notePaper(paper)
    Surface(onClick, Modifier.fillMaxWidth(), shape = carved(24.dp), color = sheet.sheet, contentColor = sheet.ink.text) {
        Column(Modifier.heightIn(min = high).padding(16.dp), verticalArrangement = Arrangement.SpaceBetween) {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Icon(icon, null, Modifier.size(28.dp), tint = sheet.ink.accent)
                looks(sheet.ink)
            }
            Column(Modifier.padding(top = 16.dp)) {
                Text(title, style = MaterialTheme.typography.titleMediumEmphasized)
                Text(about, style = MaterialTheme.typography.bodyMedium, color = sheet.ink.text.copy(alpha = 0.78f))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun NoteTile(note: YapNote, modifier: Modifier, onClick: () -> Unit) {
    val paper = notePaper(note.paper)
    Surface(onClick = onClick, shape = carved(24.dp), color = paper.sheet, modifier = modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            if (note.pinned) Icon(Icons.Rounded.PushPin, "Pinned", Modifier.size(14.dp), tint = paper.ink.accent)
            Text(
                remember(note, paper.ink) { preview(note, paper.ink) },
                style = MaterialTheme.typography.bodyMedium, color = paper.ink.text,
                maxLines = 9, overflow = TextOverflow.Ellipsis, modifier = Modifier.heightIn(min = if (LocalFinish.current.isFlowing) 84.dp else 40.dp)
            )
            NoteText.progress(note.text)?.let { (done, all) ->
                val doneRatio = (done / all.toFloat()).coerceIn(0f, 1f)
                val waveAmp by animateFloatAsState(
                    targetValue = if (done in 1 until all) 0.75f else 0f,
                    animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
                    label = "tileWave",
                )
                Spacer(Modifier.height(10.dp))
                LinearWavyProgressIndicator(
                    progress = { doneRatio },
                    color = paper.ink.accent,
                    trackColor = paper.ink.text.copy(alpha = 0.14f),
                    amplitude = { waveAmp },
                    wavelength = 16.dp,
                    stopSize = 0.dp,
                    modifier = Modifier.fillMaxWidth().height(8.dp),
                )
            }
        }
    }
}

/** The note as it looks, smaller, with boxes as characters. */
private fun preview(whole: YapNote, ink: NoteInk): AnnotatedString = buildAnnotatedString {
    val note = whole.forShow()
    append(note.text)
    paint(note.text, note.marks, ink) { style, start, end ->
        val seen = if (style.color == Color.Transparent) style.copy(color = ink.accent, letterSpacing = 1.sp) else style
        addStyle(if (seen.fontSize.isSp) seen.copy(fontSize = seen.fontSize * 0.74f) else seen, start, end)
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun NotePage(activity: MainActivity, id: String, modifier: Modifier, onBack: () -> Unit, onDelete: () -> Unit) {
    val notes = activity.yap.notes
    val editing = remember(id) { NoteEditing(notes.find(id) ?: fresh?.takeIf { it.id == id } ?: YapNote(id = id)) }
    val paper = notePaper(editing.paper)
    val focus = remember { FocusRequester() }
    val haptics = activity.yap.haptics

    LaunchedEffect(id) {
        snapshotFlow { listOf(editing.text.text.toString(), editing.marks, editing.paper, editing.pinned) }.drop(1).collect { notes.put(editing.current()) }
    }
    LaunchedEffect(id) {
        if (!editing.text.text.isBlank()) return@LaunchedEffect
        editing.startWithTitle()
        runCatching { focus.requestFocus() }
    }
    val papers = rememberPaperPicker(editing, haptics)
    DisposableEffect(id) {
        onDispose {
            if (notes.find(id)?.isBlank == true) notes.remove(id)
            notes.flush()
        }
    }

    var roomy by remember { mutableStateOf(true) }
    val roomNeeded = with(LocalDensity.current) { 200.dp.roundToPx() }
    val sheet by animateColorAsState(paper.sheet, MaterialTheme.motionScheme.fastEffectsSpec(), label = "sheet")

    Column(modifier.fillMaxSize().background(sheet).windowInsetsPadding(WindowInsets.safeDrawing).onSizeChanged { roomy = it.height > roomNeeded }) {
        if (roomy) Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                FilledTonalIconButton(
                    onClick = onBack,
                    shapes = IconButtonDefaults.shapes(),
                    colors = IconButtonDefaults.filledTonalIconButtonColors(
                        containerColor = paper.ink.text.copy(alpha = 0.08f),
                        contentColor = paper.ink.text,
                    ),
                ) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") }
                Spacer(Modifier.weight(1f))
                Row(
                    Modifier.height(48.dp).background(paper.ink.text.copy(alpha = 0.08f), CircleShape).padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    PaperButton(papers, Modifier.size(44.dp), dot = 22.dp)
                    IconButton(onClick = { haptics.keyTick(); editing.pinned = !editing.pinned }) {
                        Icon(
                            if (editing.pinned) Icons.Rounded.PushPin else Icons.Outlined.PushPin,
                            "Pin",
                            tint = if (editing.pinned) paper.ink.accent else paper.ink.text,
                        )
                    }
                    IconButton(onClick = {
                        val text = editing.text.text.toString().trim()
                        if (text.isNotEmpty()) activity.startActivity(
                            Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null)
                        )
                    }) { Icon(Icons.Rounded.Share, "Share", tint = paper.ink.text) }
                    IconButton(onClick = onDelete) { Icon(Icons.Rounded.DeleteOutline, "Delete", tint = paper.ink.text) }
                }
            }
            PaperRow(papers, Modifier.matchParentSize().padding(vertical = 2.dp))
        }
        NoteEditor(
            editing, paper.ink, placeholder = "Write something", focus = focus,
            onTick = { done -> haptics.play(if (done) YapHaptic.SPARKLE else YapHaptic.DETENT) },
            modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 22.dp, vertical = 6.dp)
        )
        NoteText.progress(editing.text.text)?.let { (done, all) ->
            val ratio = (done / all.toFloat()).coerceIn(0f, 1f)
            val waveAmp by animateFloatAsState(
                targetValue = if (done in 1 until all) 0.9f else 0f,
                animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
                label = "editorWave",
            )
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 22.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                LinearWavyProgressIndicator(
                    progress = { ratio },
                    color = paper.ink.accent,
                    trackColor = paper.ink.text.copy(alpha = 0.14f),
                    amplitude = { waveAmp },
                    wavelength = 18.dp,
                    stopSize = 0.dp,
                    modifier = Modifier.weight(1f).height(8.dp),
                )
                Text(
                    if (done == all) "All $all done" else "$done of $all done",
                    style = MaterialTheme.typography.labelMediumEmphasized,
                    fontWeight = FontWeight.SemiBold,
                    color = paper.ink.accent,
                )
            }
        }
        NoteTools(editing, paper, Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 8.dp)) { on ->
            haptics.play(if (on) YapHaptic.THOCK else YapHaptic.DETENT)
        }
    }
}
