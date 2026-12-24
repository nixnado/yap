package com.yapdictate.android.ui.screens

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
import androidx.compose.animation.core.spring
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
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.material3.FloatingToolbarDefaults
import androidx.compose.material3.HorizontalFloatingToolbar
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeFlexibleTopAppBar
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
import androidx.compose.ui.input.nestedscroll.nestedScroll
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
                (fadeIn(tween(220)) + slideInVertically(spring(dampingRatio = 0.85f, stiffness = 380f)) { if (targetState != null) it / 5 else 0 })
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
                boundsTransform = { _, _ -> spring(dampingRatio = 0.84f, stiffness = 360f) },
                resizeMode = SharedTransitionScope.ResizeMode.scaleToBounds(ContentScale.FillWidth, Alignment.TopStart),
                clipInOverlayDuringTransition = OverlayClip(RoundedCornerShape(24.dp))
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

    BackHandler(enabled = fabMenuOpen) { fabMenuOpen = false }

    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier
                .fillMaxSize()
                .nestedScroll(scrollBehavior.nestedScrollConnection)
        ) {
            LargeFlexibleTopAppBar(
                title = { Text("Notes") },
                subtitle = {
                    Text(
                        when {
                            notes.isEmpty() -> "Quick sheets, synced with Yap Keyboard"
                            pinnedCount > 0 -> "${notes.size} note${if (notes.size == 1) "" else "s"} · $pinnedCount pinned"
                            else -> "${notes.size} note${if (notes.size == 1) "" else "s"}"
                        }
                    )
                },
                windowInsets = WindowInsets(top = room.calculateTopPadding()),
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = colors.surface,
                    scrolledContainerColor = colors.surfaceContainer,
                ),
                scrollBehavior = scrollBehavior,
            )

            LazyVerticalStaggeredGrid(
                columns = StaggeredGridCells.Adaptive(160.dp),
                state = state,
                modifier = Modifier.fillMaxSize().imePadding(),
                contentPadding = PaddingValues(
                    start = room.calculateStartPadding(dir) + 12.dp,
                    end = room.calculateEndPadding(dir) + 12.dp,
                    top = 6.dp,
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
                if (notes.isEmpty()) {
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
                                "Start one with + below, or from any app: tap the note on your Yap Keyboard and write right over what you're looking at.",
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
        FloatingActionButtonMenu(
            expanded = fabMenuOpen,
            button = {
                ToggleFloatingActionButton(
                    checked = fabMenuOpen,
                    onCheckedChange = {
                        activity.yap.haptics.lightClick()
                        fabMenuOpen = it
                    },
                ) {
                    val iconVector by remember {
                        derivedStateOf { if (checkedProgress > 0.5f) Icons.Rounded.Close else Icons.Rounded.Add }
                    }
                    Icon(
                        painter = rememberVectorPainter(iconVector),
                        contentDescription = if (fabMenuOpen) "Close new note menu" else "New note",
                        modifier = Modifier.animateIcon({ checkedProgress }),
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
                    onOpen(freshNote(activity.yap.notes, initialText = "\n${NoteText.TODO}", titled = true))
                },
                icon = { Icon(Icons.Rounded.Checklist, null) },
                text = { Text("Checklist", style = MaterialTheme.typography.labelLargeEmphasized) },
            )
            FloatingActionButtonMenuItem(
                onClick = {
                    fabMenuOpen = false
                    activity.yap.haptics.lightClick()
                    val clip = activity.getSystemService(ClipboardManager::class.java)
                        ?.primaryClip?.takeIf { it.itemCount > 0 }
                        ?.getItemAt(0)?.coerceToText(activity)?.toString()?.trim().orEmpty()
                    if (clip.isBlank()) {
                        activity.yap.emit("Clipboard is empty")
                    } else {
                        onOpen(freshNote(activity.yap.notes, initialText = "\n$clip", titled = true))
                    }
                },
                icon = { Icon(Icons.Rounded.ContentPaste, null) },
                text = { Text("From clipboard", style = MaterialTheme.typography.labelLargeEmphasized) },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun NoteTile(note: YapNote, modifier: Modifier, onClick: () -> Unit) {
    val paper = notePaper(note.paper)
    Surface(onClick = onClick, shape = RoundedCornerShape(24.dp), color = paper.sheet, modifier = modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            if (note.pinned) Icon(Icons.Rounded.PushPin, "Pinned", Modifier.size(14.dp), tint = paper.ink.accent)
            Text(
                remember(note, paper.ink) { preview(note, paper.ink) },
                style = MaterialTheme.typography.bodyMedium, color = paper.ink.text,
                maxLines = 9, overflow = TextOverflow.Ellipsis, modifier = Modifier.heightIn(min = 40.dp)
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
                HorizontalFloatingToolbar(
                    expanded = true,
                    colors = FloatingToolbarDefaults.standardFloatingToolbarColors(
                        toolbarContainerColor = paper.ink.text.copy(alpha = 0.08f),
                        toolbarContentColor = paper.ink.text,
                    ),
                    contentPadding = PaddingValues(horizontal = 4.dp),
                    expandedShadowElevation = 0.dp,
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
