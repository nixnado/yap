package com.yapdictate.android.ime

import androidx.compose.ui.graphics.luminance
import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.components.YapWaveform
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carve
import com.yapdictate.android.ui.components.lettering
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.yapdictate.android.ui.theme.carved
import android.os.SystemClock
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.animateFloat
import androidx.compose.material.icons.rounded.SpaceBar
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialShapes
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.input.pointer.PointerEventPass
import com.yapdictate.android.core.EnterShape
import com.yapdictate.android.core.KeyCapStyle
import com.yapdictate.android.core.KeyboardTricks
import com.yapdictate.android.core.Trick
import com.yapdictate.android.ui.components.YapMorphBadge
import androidx.compose.ui.unit.toSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.KeyboardCapslock
import androidx.compose.material.icons.rounded.KeyboardHide
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Mood
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.yapdictate.android.core.AdaptiveKeyMode
import com.yapdictate.android.core.KeyboardCurve
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.ui.components.OrbMode
import com.yapdictate.android.ui.components.YapOrb
import com.yapdictate.android.ui.components.YapWaveform
import com.yapdictate.android.ui.components.orbMode
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** Clear room kept over the keyboard for what rises out of it: a key's letter, an emoji you're sliding to. */
internal const val PopupHeadroomDp = 46f
/** A note has its own room over the keyboard. */
internal const val NoteHeadroomDp = 24f

private val KeyHeight = 52.dp
/** Sideways there's little screen to share with the app you're typing in. */
private val KeyHeightShort = 37.dp
private val LocalKeyHeight = staticCompositionLocalOf { KeyHeight }
/** A key that shares its place with the camera has room for its letter and nothing else. */
private val LocalTight = compositionLocalOf { false }
/** What the camera covers, on the screen. */
private val LocalCutouts = compositionLocalOf<List<Rect>> { emptyList() }
/** What the space bar says: whom your words are going to. */
private val LocalWhose = compositionLocalOf<String?> { null }
private const val SHORT_SCREEN_DP = 480

/** How tall the keyboard is on a screen [screenDp] tall, without the system's strip below it. */
internal fun keyboardHeight(screenDp: Int, tricks: KeyboardTricks) = ToolbarHeight + keysAreaHeight(keyHeight(screenDp, tricks), tricks.numberRow)
private fun keyHeight(screenDp: Int, tricks: KeyboardTricks) = (if (screenDp < SHORT_SCREEN_DP) KeyHeightShort else KeyHeight) * tricks.height.coerceIn(KeyboardTricks.HEIGHTS)
private val KeyVGap = 8.dp
/** A key's corners at rest, in alo Originals. */
private val KEY_CORNER = 14.dp
/** A row of numbers doesn't need all the height of the letters. */
private const val NUMBER_ROW = 0.78f
private val ToolbarHeight = 48.dp
private fun keysAreaHeight(key: Dp, numbers: Boolean) = key * 4 + KeyVGap * 3 + 14.dp + if (numbers) key * NUMBER_ROW + KeyVGap else 0.dp

/** These don't get by with less than the usual height. */
private val needRoom = setOf(KeyboardDeckMode.Voice, KeyboardDeckMode.Proof, KeyboardDeckMode.Reply)
private val symbolRows = listOf("1234567890", "@#\$_&-+()/", "*\"':;!?")
private val moreSymbolRows = listOf("~`|•√π÷×¶∆", "£¢€¥^°={}\\", "%©®™✓[]")

private enum class KeyboardDeckMode { Keys, Voice, Emoji, Clipboard, Notes, People, CatchUp, Proof, Reply }

@Composable
internal fun YapKeyboard(ime: YapInputMethodService, splash: Splash) {
    val colors = MaterialTheme.colorScheme
    val deckMode = when {
        ime.tricks.proof != null -> KeyboardDeckMode.Proof
        ime.voiceMode -> KeyboardDeckMode.Voice
        ime.tricks.reply != null -> KeyboardDeckMode.Reply
        // Looking for an emoji by name needs the letters.
        ime.drawer == KeyboardDrawer.Emoji -> if (ime.emojiQuery == null) KeyboardDeckMode.Emoji else KeyboardDeckMode.Keys
        ime.drawer == KeyboardDrawer.Clipboard -> KeyboardDeckMode.Clipboard
        ime.drawer == KeyboardDrawer.Notes -> KeyboardDeckMode.Notes
        ime.drawer == KeyboardDrawer.People -> KeyboardDeckMode.People
        ime.drawer == KeyboardDrawer.CatchUp -> KeyboardDeckMode.CatchUp
        else -> KeyboardDeckMode.Keys
    }

    var rootOrigin by remember { mutableStateOf(Offset.Zero) }
    var rootWidthPx by remember { mutableIntStateOf(0) }
    var keyPopup by remember { mutableStateOf<KeyPopupState?>(null) }
    var tray by remember { mutableStateOf<TrayState?>(null) }
    var tonePopup by remember { mutableStateOf<TonePopupState?>(null) }
    var dockLabel by remember { mutableStateOf<DockLabel?>(null) }
    val ribbon = rememberEmojiRibbon(ime)
    val people = rememberPeopleRibbon(ime)
    val top = if (ime.noteOpen) NoteHeadroomDp.dp + ime.noteSpace else if (ime.chatOpen) NoteHeadroomDp.dp + ime.chatSpace else PopupHeadroomDp.dp
    val settings by ime.yap.repository.settings.collectAsState()
    val tricks = settings.tricks
    val keyHeight = keyHeight(LocalConfiguration.current.screenHeightDp, tricks)

    LaunchedEffect(deckMode) {
        if (deckMode != KeyboardDeckMode.Keys) {
            keyPopup = null
            tray = null
        }
        if (deckMode != KeyboardDeckMode.Emoji) tonePopup = null
    }

    // 1 is rounded off, -1 is curved up and out; changing your mind bends it from one to the other.
    val curve by animateFloatAsState(
        if (settings.keyboardCurve == KeyboardCurve.OUTWARD) -1f else 1f,
        springy(dampingRatio = 0.62f, stiffness = 260f), label = "curve"
    )
    val flows = LocalFinish.current.isFlowing

    // Outer unclipped Box includes transparent PopupHeadroom at the top so top-row key popups
    // rise cleanly past the keyboard's rounded edge without getting sheared off.
    Box(
        Modifier
            .fillMaxWidth()
            .onGloballyPositioned {
                rootOrigin = it.positionInRoot()
                rootWidthPx = it.size.width
            }
    ) {
        // The colour goes from edge to edge, and so do the keys. What you read stays clear of the camera.
        val sides = with(LocalDensity.current) { PaddingValues(start = ime.cutLeftPx.toDp(), end = ime.cutRightPx.toDp()) }
        if (ime.chatOpen) ChatOver(ime, bottom = top, curve, sides)
        if (ime.chatOpen && !ime.chatLeaving || ime.noteOpen && !ime.noteLeaving) DisposableEffect(ime) {
            val stop = ime.watchBack()
            onDispose { stop() }
        }
        Column(
            Modifier
                .fillMaxWidth()
                .padding(top = top)
                .drawBehind { outwardCurve(colors.surfaceContainer, EdgeRadius.toPx() * (-curve).coerceIn(0f, 1f), flows = flows) }
                // The bar for a message is the top of it, while there is one.
                .then(if (ime.chatOpen) Modifier else Modifier.gleam(curve))
                .clip(boardShape(curve))
                .background(colors.surfaceContainer)
                .then(splash.modifier)
                .padding(bottom = with(LocalDensity.current) { ime.bottomInsetPx.toDp() })
        ) {
            KeyboardToolbar(ime, deckMode, ribbon, people, onLabel = { dockLabel = it })
            AnimatedContent(
                targetState = deckMode,
                transitionSpec = {
                    val enter = fadeIn(tween(150)) + slideInVertically(
                        springy(dampingRatio = 0.8f, stiffness = Spring.StiffnessMediumLow)
                    ) { it / 6 }
                    val exit = fadeOut(tween(110))
                    enter.togetherWith(exit)
                },
                label = "kbDeck"
            ) { mode ->
                // Talking needs its whole panel; the rest fits or scrolls.
                Box(Modifier.fillMaxWidth().height(keysAreaHeight(keyHeight, tricks.numberRow).let { if (mode in needRoom) maxOf(it, keysAreaHeight(KeyHeight, false)) else it }).then(if (mode == KeyboardDeckMode.Keys) Modifier else Modifier.padding(sides))) {
                    when (mode) {
                        KeyboardDeckMode.Keys -> CompositionLocalProvider(LocalKeyHeight provides keyHeight, LocalKeyCaps provides tricks.keyCaps, LocalCutouts provides ime.cutouts, LocalWhose provides ime.dressedFor?.let { if (ime.noteOpen) "About ${it.name}" else "To ${it.name}" }) {
                            KeyGrid(
                                ime = ime,
                                ribbon = ribbon,
                                onKeyPopup = { keyPopup = it },
                                onTray = { tray = it },
                                width = rootWidthPx,
                            )
                        }
                        KeyboardDeckMode.Voice -> VoicePanel(ime)
                        KeyboardDeckMode.Emoji -> EmojiDrawer(ime, onTones = { tonePopup = it })
                        KeyboardDeckMode.Clipboard -> ClipboardDrawer(ime)
                        KeyboardDeckMode.Notes -> NotesDrawer(ime)
                        KeyboardDeckMode.People -> PeopleDrawer(ime)
                        KeyboardDeckMode.CatchUp -> CatchUpDrawer(ime)
                        KeyboardDeckMode.Proof -> ime.tricks.proof?.let { p ->
                            ProofCard(
                                p.text, p.working, p.tone, ime.tricks::proofTone, onTick = { ime.yap.haptics.play(YapHaptic.DETENT) },
                                onInsert = ime.tricks::insertProof, onDrop = ime.tricks::dropProof, onLater = ime.tricks::proofForLater
                            )
                        }
                        KeyboardDeckMode.Reply -> ime.tricks.reply?.let { r ->
                            ReplyPad(r.text, r.written, r.across, r.up, ime.tricks::stance, ime.tricks::settle, ime.tricks::useReply)
                        }
                    }
                }
            }
        }

        if (ime.noteOpen) Box(Modifier.padding(sides)) { NoteCard(ime, bottom = top - NoteGap) }

        // Rendered above the clipped keyboard Column so popups float freely into headroom.
        keyPopup?.let { popup ->
            KeyPreviewBubble(popup = popup, origin = rootOrigin, maxWidthPx = rootWidthPx)
        }
        tray?.let { SlideTray(it, rootOrigin, rootWidthPx) }
        LensOver(ime.tricks.lens, top)
        ime.word?.let { DockLabelBubble(DockLabel(it, rootOrigin.x + rootWidthPx / 2f), rootOrigin, top = top - 25.dp) }
        tonePopup?.let { ToneTray(tray = it, origin = rootOrigin, widthPx = rootWidthPx) }
        dockLabel?.let { DockLabelBubble(it, rootOrigin, top = top - 25.dp) }
        Box(Modifier.matchParentSize()) { EmojiRibbonRow(ribbon, rootOrigin) }
        Box(Modifier.matchParentSize()) { PeopleRibbonRow(people, ime, rootOrigin) }
    }
}

/**
 * One strip with one microphone in it. Before you type, the mic is in the middle with the tools
 * either side; as soon as there are words to offer it moves over to the right and makes room.
 */
@Composable
private fun KeyboardToolbar(ime: YapInputMethodService, deckMode: KeyboardDeckMode, ribbon: EmojiRibbon, people: PeopleRibbon, onLabel: (DockLabel?) -> Unit) {
    val settings by ime.yap.repository.settings.collectAsState()
    val freshClip by ime.yap.clipboard.fresh.collectAsState()
    var dragDown by remember { mutableStateOf(0f) }
    val touch = remember { DockTouch() }

    // What you just copied gets a moment on top, then clears to show the controls. It comes back
    // each time the keyboard opens while it's fresh, and gives way as soon as you type.
    var clipDismissedKey by remember { mutableStateOf<Pair<Long, Int>?>(null) }
    val clipKey = freshClip?.takeIf { settings.keyboardClipboardStrip && !settings.privacyLockEnabled }?.let { it.capturedAtMillis to ime.timesShown }
    val typing = ime.strip.let { it != null && it.kind != StripKind.Prediction }
    val emojiQuery = ime.emojiQuery
    val clipHasRoom = !typing && ime.tricks.selected == null && ime.tricks.blind == null && emojiQuery == null && deckMode == KeyboardDeckMode.Keys && !ime.field.isPassword
    val clipShowing = clipKey != null && clipHasRoom && clipDismissedKey != clipKey
    LaunchedEffect(clipKey, clipHasRoom) {
        if (clipKey == null || !clipHasRoom || clipDismissedKey == clipKey) return@LaunchedEffect
        delay(if (freshClip?.otpCode != null) CODE_SHOWN_MS else CLIP_SHOWN_MS)
        clipDismissedKey = clipKey
    }

    val strip = ime.strip
    // Suggestions cover the controls; this brings them back until the next word.
    var showControls by remember(strip) { mutableStateOf(false) }
    val keys = deckMode == KeyboardDeckMode.Keys && emojiQuery == null && !ime.field.isPassword
    val picking = keys && ime.tricks.selected != null
    val blind = keys && ime.tricks.blind != null
    val dock = keys && !picking && !blind && (strip == null || showControls)
    val dockShown by rememberUpdatedState(dock)
    val settingsNow by rememberUpdatedState(settings)
    val hasMic = !ime.field.isPassword && !ime.voiceMode && emojiQuery == null && deckMode != KeyboardDeckMode.Proof && deckMode != KeyboardDeckMode.Reply && !picking && !blind

    BoxWithConstraints(
        Modifier
            .fillMaxWidth()
            .height(ToolbarHeight)
            .pointerInput(Unit) {
                detectVerticalDragGestures(
                    onDragStart = { dragDown = 0f },
                    onDragEnd = { if (dragDown > 44.dp.toPx()) ime.hideKeyboard() },
                    onVerticalDrag = { change, amount ->
                        dragDown += amount
                        change.consume()
                    }
                )
            }
            // A swipe along the words: sentences instead, and back. It sees the finger before they do.
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    val kind = ime.strip?.kind
                    if (kind != StripKind.Completion && kind != StripKind.Prediction && kind != StripKind.Sentence) return@awaitEachGesture
                    if (dockShown || !settingsNow.tricks.sentences) return@awaitEachGesture
                    while (true) {
                        val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed) break
                        val moved = change.position - down.position
                        if (abs(moved.y) > 24.dp.toPx()) break
                        if (abs(moved.x) < 56.dp.toPx()) continue
                        ime.tricks.swapSentences()
                        change.consume()
                        while (true) {
                            val rest = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                            rest.consume()
                            if (!rest.pressed) break
                        }
                        break
                    }
                }
            }
            .padding(horizontal = 4.dp)
            // The keys start a little below this strip: halfway between them and the top edge is lower than its middle.
            .offset(y = ToolbarDrop)
    ) {
        val centred = dock && !clipShowing
        // Off in the middle, or at the end of the row, where it's out of the words' way.
        val micX by animateDpAsState(if (centred) (maxWidth - MicSlot) / 2 else maxWidth - MicSlot, springy(dampingRatio = 0.74f, stiffness = 520f), label = "micX")

        val fadeMs = if (typing) 80 else CLIP_FADE_MS
        // What's underneath waits for the copied text to clear, so the two never tangle.
        val under by animateFloatAsState(
            if (clipShowing) 0f else 1f,
            if (clipShowing || typing) tween(80) else tween(CLIP_FADE_MS, delayMillis = CLIP_FADE_MS * 2 / 3),
            label = "under"
        )
        if (dock) {
            Box(Modifier.fillMaxSize().graphicsLayer { alpha = under }) {
                if (!clipShowing) Dock(ime, touch, hasWords = strip != null, onWords = { showControls = false }, onLabel = onLabel, ribbon = ribbon, people = people)
            }
        }
        Box(
            Modifier.fillMaxSize().padding(start = 4.dp, end = if (hasMic) MicSlot + 2.dp else 0.dp),
            contentAlignment = Alignment.CenterStart
        ) {
            when {
                ime.field.isPassword -> PrivateNote()
                deckMode == KeyboardDeckMode.Voice -> VoiceStatus(ime)
                emojiQuery != null -> EmojiSearchRow(ime, emojiQuery)
                deckMode == KeyboardDeckMode.Emoji -> EmojiSearchPill(ime)
                deckMode != KeyboardDeckMode.Keys -> DrawerTitle(ime, deckMode)
                picking -> SelectionRow(ime)
                blind -> BlindRow(ime)
                strip != null && !showControls -> Box(Modifier.fillMaxSize().graphicsLayer { alpha = under }) {
                    SuggestionRow(ime, strip, onShowControls = {
                        ime.yap.haptics.lightClick()
                        showControls = true
                    })
                }
            }
            if (keys) ClipFlash(clip = freshClip, visible = clipShowing, fadeMs = fadeMs, onPaste = { ime.pasteClip(it.pasteValue) })
        }
        if (hasMic) {
            MicButton(ime, centred, touch, onLabel, Modifier.align(Alignment.CenterStart).offset { IntOffset(micX.roundToPx(), 0) })
        }
    }
}

private val MicSlot = 48.dp
private val ToolbarDrop = 3.dp

@Composable
private fun PrivateNote() {
    val colors = MaterialTheme.colorScheme
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(start = 6.dp)) {
        Icon(Icons.Rounded.Lock, null, Modifier.size(15.dp), tint = colors.onSurfaceVariant)
        Spacer(Modifier.width(6.dp))
        Text(
            "Private field · voice & learning paused",
            style = MaterialTheme.typography.labelMedium,
            color = colors.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun VoiceStatus(ime: YapInputMethodService) {
    val colors = MaterialTheme.colorScheme
    val speechState by ime.speech.state.collectAsState()
    val isListening = speechState is DictationState.Listening
    var listenSeconds by remember { mutableIntStateOf(0) }
    LaunchedEffect(isListening) {
        listenSeconds = 0
        while (isListening) {
            delay(1_000)
            listenSeconds++
        }
    }
    val livePreview = when (val s = speechState) {
        is DictationState.Listening -> s.text.takeLast(48)
        is DictationState.Finishing -> s.text.takeLast(48)
        else -> ""
    }
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(start = 4.dp)) {
        val choices = ime.tricks.offered?.slots?.mapNotNull { it?.text }.orEmpty()
        if (isListening && livePreview.isBlank() && choices.size > 1) {
            SayOne(choices, Modifier.weight(1f))
        } else {
        if (speechState is DictationState.Finishing) {
            LoadingIndicator(Modifier.size(16.dp), color = colors.primary)
        } else {
            Box(
                Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(if (isListening) colors.primary else colors.onSurfaceVariant.copy(alpha = 0.4f))
            )
        }
        Spacer(Modifier.width(8.dp))
        Text(
            text = livePreview.ifBlank { if (isListening) "Listening…" else if (speechState is DictationState.Finishing) "Polishing…" else "Voice mode" },
            style = MaterialTheme.typography.bodyMediumEmphasized,
            color = if (livePreview.isBlank()) colors.onSurfaceVariant else colors.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        if (isListening) {
            Spacer(Modifier.width(8.dp))
            Text(
                "%d:%02d".format(listenSeconds / 60, listenSeconds % 60),
                style = MaterialTheme.typography.labelMediumEmphasized,
                color = colors.primary
            )
        }
        }
        Spacer(Modifier.width(6.dp))
        if (isListening) {
            FilledIconButton(onClick = { ime.stopVoice() }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(38.dp)) {
                Icon(Icons.Rounded.Check, "Finish and insert", Modifier.size(20.dp))
            }
        } else {
            IconButton(onClick = { ime.exitVoiceMode() }, modifier = Modifier.size(38.dp)) {
                Icon(Icons.Rounded.KeyboardHide, "Back to keys", tint = colors.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun DrawerTitle(ime: YapInputMethodService, deckMode: KeyboardDeckMode) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        ToolbarIconPill(
            icon = Icons.Rounded.Keyboard,
            contentDescription = "Back to keys",
            selected = false,
            onClick = { if (deckMode == KeyboardDeckMode.Proof) ime.tricks.dropProof() else if (deckMode == KeyboardDeckMode.Reply) ime.tricks.closeReply() else ime.closeDrawer() }
        )
        Spacer(Modifier.width(2.dp))
        val removed = if (deckMode == KeyboardDeckMode.Notes) ime.notesRemoved.size else 0
        Text(
            if (removed == 1) "Note deleted" else if (removed > 1) "$removed notes deleted" else when (deckMode) {
                KeyboardDeckMode.Clipboard -> "Clipboard"
                KeyboardDeckMode.Notes -> "Notes"
                KeyboardDeckMode.People -> ime.person?.name ?: "People"
                KeyboardDeckMode.CatchUp -> "Catch-Up"
                KeyboardDeckMode.Proof -> "Flick it up to put it in"
                KeyboardDeckMode.Reply -> "“${ime.tricks.reply?.message.orEmpty().replace('\n', ' ')}”"
                else -> ""
            },
            style = MaterialTheme.typography.titleSmall,
            color = colors.onSurface,
            maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        if (removed > 0) TitleAction("Undo") { ime.undoDeleteNote() }
        if (deckMode == KeyboardDeckMode.People) ime.person?.let { TitleAction("Open page") { ime.openPeople(it.id) } }
        if (deckMode == KeyboardDeckMode.Clipboard) {
            val settings = ime.yap.repository.settings.collectAsState().value
            if (!settings.privacyLockEnabled) {
                // Something somebody wrote, copied: the pad can answer that as well.
                val clips = ime.yap.repository.clipboardHistory.collectAsState().value
                val latest = clips.maxByOrNull { it.createdAtMillis }?.text
                val on = settings.tricks.replyPad
                if (on && latest != null && ' ' in latest.trim() && latest.length < 1_000) TitleAction("Reply") {
                    ime.closeDrawer()
                    ime.tricks.answer(latest, null, inChat = false)
                }
                val hasUnpinned = clips.any { !it.pinned }
                if (hasUnpinned) TitleAction("Clear") {
                    ime.yap.haptics.keyTick()
                    ime.yap.repository.clearUnpinnedClipboard()
                }
            }
        }
    }
}

@Composable
private fun TitleAction(label: String, onClick: () -> Unit) = Text(
    label,
    style = MaterialTheme.typography.labelMedium,
    color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.clip(carved(10.dp)).clickable(onClick = onClick).padding(horizontal = 10.dp, vertical = 6.dp)
)

private const val CLIP_SHOWN_MS = 1_300L
/** One-time codes stay up longer: you need to read them. */
private const val CODE_SHOWN_MS = 4_000L
private const val CLIP_FADE_MS = 320

/** The latest copy, over the toolbar. It fades back towards the clipboard button, where it lives on. */
@Composable
private fun ClipFlash(clip: FreshClip?, visible: Boolean, fadeMs: Int, onPaste: (FreshClip) -> Unit) {
    val colors = MaterialTheme.colorScheme
    var last by remember { mutableStateOf(clip) }
    if (clip != null) last = clip
    AnimatedVisibility(
        visible = visible && clip != null,
        enter = fadeIn(tween(120)) + scaleIn(tween(160), initialScale = 0.96f, transformOrigin = TransformOrigin(0f, 0.5f)),
        exit = fadeOut(tween(fadeMs)) + scaleOut(tween(fadeMs), targetScale = 0.9f, transformOrigin = TransformOrigin(0f, 0.5f)),
    ) {
        val shown = last ?: return@AnimatedVisibility
        val code = shown.otpCode != null
        Surface(
            onClick = { onPaste(shown) },
            enabled = visible,
            shape = carved(14.dp),
            color = if (code) colors.primaryContainer else colors.surfaceContainerHighest,
            modifier = Modifier.fillMaxWidth().height(36.dp)
        ) {
            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (code) Icons.Rounded.Key else Icons.Rounded.ContentPaste, "Paste",
                    Modifier.size(16.dp),
                    tint = if (code) colors.onPrimaryContainer else colors.primary
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = if (code) "Code · ${shown.otpCode}" else shown.displayPreview,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.labelLarge,
                    color = if (code) colors.onPrimaryContainer else colors.onSurface,
                )
            }
        }
    }
}

@Composable
private fun ToolbarIconPill(
    icon: ImageVector,
    contentDescription: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier
            .size(36.dp)
            .clip(carved(12.dp))
            .background(if (selected) colors.secondaryContainer else Color.Transparent)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            icon,
            contentDescription,
            modifier = Modifier.size(20.dp),
            tint = if (selected) colors.onSecondaryContainer else colors.onSurfaceVariant
        )
    }
}

/** Speech couldn't be read on this phone and wasn't sent anywhere else. Stays until you've read it. */
@Composable
private fun LocalOnlyPanel(ime: YapInputMethodService, message: String) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxSize().padding(horizontal = 20.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(
            message,
            style = MaterialTheme.typography.bodyMedium,
            color = colors.onSurface,
            textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = { ime.cancelVoice() }) { Text("Back to keys") }
            TextButton(onClick = {
                ime.cancelVoice()
                ime.openApp()
            }) { Text("Open alo") }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun VoicePanel(ime: YapInputMethodService) {
    val colors = MaterialTheme.colorScheme
    val state by ime.speech.state.collectAsState()
    val level by ime.speech.level.collectAsState()
    val onDevice by ime.speech.onDevice.collectAsState()
    val onMac by ime.speech.onMac.collectAsState()
    val mode = state.orbMode()

    (state as? DictationState.Error)?.takeIf { it.local != null }?.let { return LocalOnlyPanel(ime, it.message) }

    val waveAmp by animateFloatAsState(
        targetValue = if (mode == OrbMode.Listening) (0.35f + level * 0.65f).coerceIn(0f, 1f) else 0f,
        animationSpec = MaterialTheme.motionScheme.fastSpatialSpec(),
        label = "imeVoiceWave",
    )

    val tricks = ime.yap.repository.settings.collectAsState().value.tricks
    // Somewhere to hold on to while you talk, and how it's to be written, under the voice itself.
    val held = tricks.voiceKeys && ime.editor.maySuggest
    Column(Modifier.fillMaxSize().padding(bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
    Row(
        Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            FilledTonalIconButton(
                onClick = { ime.cancelVoice() },
                shapes = IconButtonDefaults.shapes(),
                modifier = Modifier.size(54.dp),
            ) {
                Icon(Icons.Rounded.Close, "Cancel")
            }
            Spacer(Modifier.size(6.dp))
            Text("Cancel", style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
        }
        Column(Modifier.weight(2.2f), horizontalAlignment = Alignment.CenterHorizontally) {
            YapOrb(
                mode = mode,
                level = level,
                size = if (held) 86.dp else 104.dp,
                onClick = {
                    when (mode) {
                        OrbMode.Listening -> ime.stopVoice()
                        OrbMode.Idle, OrbMode.Error, OrbMode.Done -> ime.startVoice()
                        OrbMode.Thinking -> Unit
                    }
                }
            )
            if (LocalFinish.current.isFlowing) YapWaveform(level, mode == OrbMode.Listening, colors.primary, Modifier.fillMaxWidth(0.86f).height(16.dp))
            else if (mode == OrbMode.Thinking) {
                LinearWavyProgressIndicator(
                    color = colors.primary,
                    trackColor = colors.primaryContainer.copy(alpha = 0.5f),
                    wavelength = 18.dp,
                    modifier = Modifier.fillMaxWidth(0.86f).height(12.dp),
                )
            } else {
                LinearWavyProgressIndicator(
                    progress = { 1f },
                    color = if (mode == OrbMode.Listening) colors.primary else colors.outlineVariant,
                    trackColor = colors.primaryContainer.copy(alpha = 0.35f),
                    amplitude = { waveAmp },
                    wavelength = 20.dp,
                    stopSize = 0.dp,
                    modifier = Modifier.fillMaxWidth(0.86f).height(12.dp),
                )
            }
            Spacer(Modifier.size(6.dp))
            Text(
                text = when (val s = state) {
                    is DictationState.Listening -> when {
                        !s.ready -> "Starting mic…"
                        s.text.isBlank() -> if (onMac) "Listening · on your Mac" else if (onDevice) "Listening · on-device" else "Listening…"
                        else -> "Tap to insert"
                    }
                    is DictationState.Finishing -> "Polishing…"
                    is DictationState.Done -> "Inserted ✓"
                    is DictationState.Error -> s.message
                    DictationState.Idle -> "Tap to talk"
                },
                style = MaterialTheme.typography.labelLargeEmphasized,
                color = if (state is DictationState.Error) colors.error else colors.onSurfaceVariant,
                textAlign = TextAlign.Center,
                maxLines = 1
            )
        }
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            FilledIconButton(
                onClick = { ime.stopVoice() },
                enabled = mode == OrbMode.Listening,
                shapes = IconButtonDefaults.shapes(),
                modifier = Modifier.size(54.dp),
            ) {
                Icon(Icons.Rounded.Check, "Insert")
            }
            Spacer(Modifier.size(6.dp))
            Text(if (ime.tricks.proofs) "Look" else "Insert", style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
        }
    }
        if (ime.editor.maySuggest) ToneDial(
            tricks.tone, onTone = { t -> ime.yap.repository.updateSettings { it.copy(tricks = it.tricks.copy(tone = t)) }; ime.yap.did(Trick.TONE) },
            onTick = { ime.yap.haptics.play(YapHaptic.DETENT) }, modifier = Modifier.padding(horizontal = 10.dp), height = 34.dp
        )
        if (held) VoiceKeyRow(ime.tricks.voiceKey, ime.tricks::holdVoiceKey, ime.tricks::liftVoiceKey, Modifier.padding(horizontal = 10.dp))
    }
}

/** What a key does. */
sealed interface KeyAction {
    data class Type(val text: String, val altText: String? = null) : KeyAction
    data object Shift : KeyAction
    data object Backspace : KeyAction
    data object Space : KeyAction
    data object Enter : KeyAction
    data class Page(val to: KeyboardPage) : KeyAction
}

/** Floating key-press preview shown above the thumb so typing feels crisp and certain. */
data class KeyPopupState(
    val label: String,
    val bounds: Rect,
    val isAlt: Boolean = false,
)

/** Live state for one key: where it sits, whether it's held, and where its ripple starts. */
@Stable
class KeyState(initialAction: KeyAction) {
    var action: KeyAction = initialAction
    var bounds: Rect = Rect.Zero
    var pressed by mutableStateOf(false)
    /** Secondary mode: space-bar cursor drag, delete-key word selection. */
    var active by mutableStateOf(false)
    /** Normalized horizontal cursor drag indicator (-1..+1) while sliding on Space. */
    var dragBias by mutableStateOf(0f)
    var rippleOrigin = Offset.Zero
    var rippleTick by mutableIntStateOf(0)
    val letterChar: Char? get() = (action as? KeyAction.Type)?.text?.singleOrNull()?.takeIf { it in 'a'..'z' }
    val isLetter: Boolean get() = letterChar != null
    /** One of the letters' own rows, where some layouts have a comma or a full stop as well. */
    var inRows = false
    val zone: KeyZone get() = when (action) {
        is KeyAction.Type -> KeyZone.LETTER
        KeyAction.Space -> KeyZone.SPACE
        KeyAction.Enter -> KeyZone.ENTER
        KeyAction.Backspace -> KeyZone.DELETE
        else -> KeyZone.OTHER
    }

    fun press(root: Offset) {
        rippleOrigin = root - bounds.topLeft
        rippleTick++
        pressed = true
    }
}

/**
 * Every key on screen, hit-tested as one surface: a touch anywhere — including gaps and edges —
 * goes to the best key, factoring in learned thumb reachability when enabled.
 */
class KeyRegistry {
    val keys = LinkedHashMap<String, KeyState>()
    var origin = Offset.Zero

    fun hit(p: Offset, adaptive: Boolean, except: KeyState? = null): KeyState? {
        var best: KeyState? = null
        var bestD = Float.MAX_VALUE
        for (k in keys.values) {
            val r = k.bounds
            if (r.isEmpty || k === except) continue
            val letter = k.letterChar
            val d = if (adaptive && letter != null) {
                YapKeyReachability.effectiveDistanceSq(letter, p, r)
            } else {
                val dx = maxOf(r.left - p.x, 0f, p.x - r.right)
                val dy = maxOf(r.top - p.y, 0f, p.y - r.bottom)
                dx * dx + dy * dy
            }
            if (d < bestD) {
                bestD = d
                best = k
            }
        }
        return best
    }

    fun letterCenters(): Map<Char, Offset> =
        keys.values.filter { it.isLetter }.associate { (it.action as KeyAction.Type).text[0] to it.bounds.center }

    /** The letters, and where they are. */
    fun letters(): List<Pair<Char, Rect>> = keys.values.mapNotNull { k -> k.letterChar?.let { it to k.bounds } }
    fun letter(c: Char): KeyState? = keys.values.firstOrNull { it.letterChar == c }
    /** From the middle of one letter to the middle of the next. */
    fun pitch(layout: LetterLayout): Float = layout.pitch(letterCenters()) ?: letterSize().width

    fun letterSize(): Size = keys.values.firstOrNull { it.isLetter }?.bounds?.size ?: Size.Zero
}

/** [editor]: the field this finger came down in. Lifting it in another does nothing there. */
private class Touch(val key: KeyState, val down: Offset, val downRoot: Offset, val editor: EditorSession) {
    var done = false
    var moved = false
    var gliding = false
    var repeating = false
    /** Set once a drag on delete starts choosing how much to remove. */
    var scrub: DeleteScrubber? = null
    var scrubRefused = false
    var lastPosition = down
    var lastTime = 0L
    /** Rolled out over the key: this finger is choosing. */
    var tray: TrayState? = null
    /** On its way straight down, for the sign on the key; [strayed] once it can't be. */
    var flicking = false
    var strayed = false
    /** Held on the comma: this finger is choosing an emoji. */
    var ribbon = false
    var steps = 0
    var job: Job? = null
    var lastGlideKey: KeyState? = null
    val trail = ArrayList<Offset>()
}

@Composable
private fun KeyGrid(
    ime: YapInputMethodService,
    ribbon: EmojiRibbon,
    onKeyPopup: (KeyPopupState?) -> Unit,
    onTray: (TrayState?) -> Unit,
    width: Int,
) {
    val colors = MaterialTheme.colorScheme
    val settings by ime.yap.repository.settings.collectAsState()
    val reachWeights by YapKeyReachability.displayWeights.collectAsState()
    val organicSizing = settings.keyboardAdaptiveMode == AdaptiveKeyMode.ORGANIC
    val adaptiveHitboxes = settings.keyboardAdaptiveMode != AdaptiveKeyMode.OFF
    val showKeyPreview = settings.keyboardKeyPreview

    val page = ime.page
    val tricks = settings.tricks
    val layout = tricks.layout
    val rows = when (page) {
        KeyboardPage.Letters, KeyboardPage.Numbers -> layout.rows
        KeyboardPage.Symbols -> symbolRows
        KeyboardPage.MoreSymbols -> moreSymbolRows
    }
    val letters = page == KeyboardPage.Letters
    val upper = ime.shift != ShiftState.Off && letters
    val registry = remember { KeyRegistry() }
    val trail = remember { mutableStateListOf<TrailPoint>() }
    val trailAlpha = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()

    // Read live, never used as pointerInput keys: a changed key restarts the handler, which would
    // drop every finger currently down (shift flips mid-gesture whenever auto-caps kicks in).
    val currentAdaptive by rememberUpdatedState(adaptiveHitboxes)
    val currentPreview by rememberUpdatedState(showKeyPreview)
    val currentUpper by rememberUpdatedState(upper)
    val currentKeyPopup by rememberUpdatedState(onKeyPopup)
    val currentTray by rememberUpdatedState(onTray)
    val currentWidth by rememberUpdatedState(width)
    val currentTricks by rememberUpdatedState(tricks)

    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { registry.origin = it.positionInRoot() }
            .pointerInput(ime, registry) {
                handleKeyTouches(
                    ime = ime,
                    ribbon = ribbon,
                    registry = registry,
                    scope = scope,
                    trail = trail,
                    trailAlpha = trailAlpha,
                    adaptiveHitboxes = { currentAdaptive },
                    showKeyPreview = { currentPreview },
                    upper = { currentUpper },
                    onKeyPopup = { currentKeyPopup(it) },
                    onTray = { currentTray(it) },
                    width = { currentWidth },
                    tricks = { currentTricks },
                )
            }
    ) {
        if (page == KeyboardPage.Numbers) NumberPad(registry, ime.field)
        else {
        Column(
            Modifier.fillMaxSize().padding(horizontal = 4.dp, vertical = 7.dp),
            verticalArrangement = Arrangement.spacedBy(tricks.keyCaps.down)
        ) {
            if (tricks.numberRow && letters) KeyRow(NUMBER_ROW) {
                "1234567890".forEach { CharKey(registry, page, it, upper = false, small = true) }
            }
            // Row 1: q-p (with subtle top-right digit hints in Letters mode)
            KeyRow {
                rows[0].forEach { ch ->
                    val w = if (letters && organicSizing) reachWeights[ch] ?: 1f else 1f
                    val animatedW by animateFloatAsState(
                        w,
                        springy(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow),
                        label = "w-$ch"
                    )
                    CharKey(
                        registry = registry,
                        page = page,
                        char = ch,
                        upper = upper,
                        weight = animatedW,
                        altHint = if (letters && !tricks.numberRow) layout.digit(ch) else null,
                        blind = ime.tricks.blind != null,
                    )
                }
            }
            // Row 2: a-l
            KeyRow {
                if (letters && layout.edge(1) > 0) Spacer(Modifier.weight(layout.edge(1)))
                rows[1].forEach { ch ->
                    val w = if (letters && organicSizing) reachWeights[ch] ?: 1f else 1f
                    val animatedW by animateFloatAsState(
                        w,
                        springy(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow),
                        label = "w-$ch"
                    )
                    CharKey(
                        registry = registry,
                        page = page,
                        char = ch,
                        upper = upper,
                        weight = animatedW,
                        blind = ime.tricks.blind != null,
                    )
                }
                if (letters && layout.edge(1) > 0) Spacer(Modifier.weight(layout.edge(1)))
            }
            // Row 3: Shift + z-m + Backspace
            KeyRow {
                when (page) {
                    KeyboardPage.Letters -> ShiftKey(registry, ime.shift, layout.edge(2))
                    KeyboardPage.Symbols -> LabelKey(registry, "page-more", KeyAction.Page(KeyboardPage.MoreSymbols), "=\\<", 1.45f)
                    KeyboardPage.MoreSymbols -> LabelKey(registry, "page-sym", KeyAction.Page(KeyboardPage.Symbols), "?123", 1.45f)
                }
                rows[2].forEach { ch ->
                    val w = if (letters && organicSizing) reachWeights[ch] ?: 1f else 1f
                    val animatedW by animateFloatAsState(
                        w,
                        springy(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow),
                        label = "w-$ch"
                    )
                    CharKey(
                        registry = registry,
                        page = page,
                        char = ch,
                        upper = upper,
                        weight = animatedW,
                        blind = ime.tricks.blind != null,
                    )
                }
                BackspaceKey(registry, if (letters) layout.edge(2) else 1.45f)
            }
            // Row 4: No duplicate globe! Wide confident spacebar centered between thumbs.
            KeyRow {
                val more = if (ime.field.isNumeric && tricks.numberPad) KeyboardPage.Numbers else KeyboardPage.Symbols
                LabelKey(
                    registry, "page-toggle",
                    KeyAction.Page(if (letters) more else KeyboardPage.Letters),
                    if (letters) "?123" else "ABC", 1.45f
                )
                val kind = if (tricks.fieldKeys && ime.emojiQuery == null) ime.field.kind else FieldKind.TEXT
                when (kind) {
                    FieldKind.EMAIL -> CharKey(registry, page, '@', false, weight = 0.95f, functional = true)
                    FieldKind.WEB -> CharKey(registry, page, '/', false, weight = 0.95f, functional = true)
                    else -> CharKey(registry, page, ',', false, weight = 0.95f, functional = true, hintIcon = Icons.Rounded.Mood)
                }
                val addresses = kind == FieldKind.EMAIL || kind == FieldKind.WEB
                SpaceKey(registry, if (addresses) 3.75f else 5.15f, blind = ime.tricks.blind != null)
                CharKey(registry, page, '.', false, weight = 0.95f, functional = true, altHint = "?")
                if (addresses) LabelKey(registry, "dotcom", KeyAction.Type(".com"), ".com", 1.4f)
                EnterKey(registry, if (ime.emojiQuery != null) EnterAction.Done else ime.field.actionLabel, tricks.enterShape)
            }
        }
        }

        SwipeTrail(tricks.trail, trail, { trailAlpha.value }, { registry.letterSize().width })
        if (ime.tricks.blind != null) BlindGlow(ime.tricks)
    }
}

/** Whatever follows the finger, drawn afresh each frame for as long as any of it is there. */
@Composable
private fun SwipeTrail(style: TrailStyle, trail: List<TrailPoint>, fade: () -> Float, keyWidth: () -> Float) {
    val colors = MaterialTheme.colorScheme
    val painter = remember { TrailPainter() }
    val hues = remember(colors) { TrailColors(colors.primary, colors.tertiary, colors.secondary, colors.surfaceContainerHighest) }
    var now by remember { mutableLongStateOf(0L) }
    val moving = trail.isNotEmpty()
    LaunchedEffect(moving) { while (moving) withFrameNanos { now = SystemClock.uptimeMillis() } }
    Canvas(Modifier.fillMaxSize()) {
        val a = fade()
        if (trail.size < 2 || a <= 0f) return@Canvas
        with(painter) { draw(style, trail, hues, a, now, keyWidth()) }
    }
}

/** Where the last few taps came down, going out like embers: there's nothing to read. */
@Composable
private fun BlindGlow(tricks: Tricks) {
    val colors = MaterialTheme.colorScheme
    val breath = rememberInfiniteTransition(label = "blind").animateFloat(0.05f, 0.13f, infiniteRepeatable(tween(1_900), RepeatMode.Reverse), label = "breath")
    Canvas(Modifier.fillMaxSize()) {
        drawRect(Brush.radialGradient(listOf(colors.primary.copy(alpha = breath.value), Color.Transparent), center, size.width * 0.6f))
    }
}

@Composable
private fun KeyPreviewBubble(popup: KeyPopupState, origin: Offset, maxWidthPx: Int) {
    val colors = MaterialTheme.colorScheme
    val density = LocalDensity.current
    val bubbleW = if (LocalFinish.current.isFlowing) 50.dp else 44.dp
    val bubbleH = 50.dp
    val marginPx = with(density) { 6.dp.toPx() }
    val bubbleWPx = with(density) { bubbleW.toPx() }
    val bubbleHPx = with(density) { bubbleH.toPx() }
    val rawX = popup.bounds.center.x - origin.x - bubbleWPx / 2f
    val clampedX = if (maxWidthPx > 0) {
        rawX.coerceIn(marginPx, (maxWidthPx - bubbleWPx - marginPx).coerceAtLeast(marginPx))
    } else rawX
    val xPx = clampedX.roundToInt()
    val yPx = (popup.bounds.top - origin.y - bubbleHPx - with(density) { 6.dp.toPx() })
        .coerceAtLeast(with(density) { 4.dp.toPx() })
        .roundToInt()

    // One drop with the key it comes from, in alo Originals.
    val finish = LocalFinish.current
    if (finish.isFlowing) return KeyDrop(popup, xPx, yPx, popup.bounds.center.x - origin.x - xPx, popup.bounds.top - origin.y - yPx, bubbleW, bubbleH)
    Box(
        Modifier
            .offset { IntOffset(xPx, yPx) }
            .size(bubbleW, bubbleH)
            .zIndex(10f)
            .shadow(8.dp, carved(16.dp))
            .clip(carved(16.dp))
            .background(if (popup.isAlt) colors.primary else colors.primaryContainer),
        contentAlignment = Alignment.Center
    ) {
        Text(
            popup.label,
            fontSize = 24.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (popup.isAlt) colors.onPrimary else colors.onPrimaryContainer
        )
    }
}

/**
 * Single multi-touch handler for the entire key grid:
 *  - Instant haptic, sound, ripple and floating key preview on touch-down;
 *  - Rollover commits prior held letter keys in exact touch order;
 *  - A held key rolls out its accents and signs, and the finger slides to one;
 *  - Letters glide, Space drags the cursor (and long-presses to switch IME) or writes out what's short;
 *  - Delete taps, repeats while held, and scrubs when dragged (see [DeleteScrubber]);
 *  - Two fingers held on the letters: typing without looking, and back.
 */
private suspend fun PointerInputScope.handleKeyTouches(
    ime: YapInputMethodService,
    registry: KeyRegistry,
    scope: CoroutineScope,
    trail: SnapshotStateList<TrailPoint>,
    trailAlpha: Animatable<Float, AnimationVector1D>,
    adaptiveHitboxes: () -> Boolean,
    showKeyPreview: () -> Boolean,
    upper: () -> Boolean,
    onKeyPopup: (KeyPopupState?) -> Unit,
    onTray: (TrayState?) -> Unit,
    width: () -> Int,
    tricks: () -> KeyboardTricks,
    ribbon: EmojiRibbon,
) {
    val touches = HashMap<PointerId, Touch>()
    val slop = viewConfiguration.touchSlop
    val dp = density
    val cursorStep = 12.dp.toPx()
    val row = { registry.letterSize().height + KeyVGap.toPx() }
    var pair: Job? = null

    fun pan(root: Offset): Float = (root.x / width().coerceAtLeast(1) * 2f - 1f).coerceIn(-1f, 1f)

    fun release(t: Touch) {
        t.key.pressed = false
        t.key.active = false
        t.key.dragBias = 0f
        t.job?.cancel()
        ime.keySound(t.key.zone, pan(t.downRoot), down = false)
    }

    /** Dragging on delete, straight away or after holding, picks exactly how much to remove. */
    fun scrubDelete(t: Touch, change: PointerInputChange) {
        val scrub = t.scrub ?: run {
            // While auto-repeat is running, react to a smaller nudge so it stops sooner.
            val threshold = if (t.repeating) slop / 2 else slop
            if (t.scrubRefused || t.down.x - change.position.x < threshold) return
            val before = ime.beginDeleteScrub()
            if (before == null) {
                t.scrubRefused = true
                return
            }
            t.job?.cancel()
            t.key.active = true
            t.lastPosition = change.position
            t.lastTime = change.uptimeMillis
            DeleteScrubber(before, density).also { t.scrub = it }
        }
        val step = scrub.move(change.position.x - t.lastPosition.x, change.uptimeMillis - t.lastTime)
        t.lastPosition = change.position
        t.lastTime = change.uptimeMillis
        if (step == DeleteScrubber.Step.None) return
        ime.previewDeleteScrub(scrub.length)
        ime.yap.haptics.play(if (step == DeleteScrubber.Step.Word) YapHaptic.THOCK else YapHaptic.DETENT)
    }

    fun fire(t: Touch) {
        if (t.done) return
        t.done = true
        when (val a = t.key.action) {
            is KeyAction.Type -> {
                val letter = t.key.letterChar
                if (letter != null) {
                    ime.recordKeyTouch(letter, t.downRoot, t.key.bounds, t.editor)
                    ime.tricks.blindTap(t.downRoot, letter)
                }
                ime.typeChar(a.text)
            }
            KeyAction.Shift -> ime.toggleShift()
            KeyAction.Backspace -> ime.backspace()
            KeyAction.Space -> { ime.tricks.spaceAt = t.downRoot; ime.space() }
            KeyAction.Enter -> ime.enter()
            is KeyAction.Page -> ime.page = a.to
        }
    }

    /** The key for a finger at [root], by where it is and by what would make sense there. */
    fun keyAt(root: Offset): KeyState? {
        val space = registry.keys["space"]?.bounds
        val at = if (space == null || !tricks().smartTouch || ime.tricks.blind != null) root
        else TouchBias.settled(root, space, ime.wordSoFar, dp, tricks().keyCaps.down.value * dp)
        val key = registry.hit(at, adaptive = adaptiveHitboxes()) ?: return null
        if (key.action == KeyAction.Enter && tricks().sendGuard && ime.field.actionLabel == EnterAction.Send && ime.midWord) {
            // In the middle of a word, the near edges of Send belong to the keys beside it.
            val r = key.bounds
            val beside = root.x < r.left + minOf(r.width * 0.16f, 12 * dp) || root.y < r.top + minOf(r.height * 0.14f, 7 * dp)
            if (beside) return registry.hit(root, adaptive = false, except = key) ?: key
        }
        val letter = key.letterChar ?: return key
        val next = if (ime.tricks.blind == null) ime.nextLetters ?: return key else return key
        val meant = TouchGuess.meant(root, letter, registry.letters(), next, dp, gap = (KeyCapStyle.SOFT.across.value * dp))
        if (meant == letter) return key
        ime.yap.did(Trick.SMART_TOUCH)
        return registry.letter(meant) ?: key
    }

    /** What a hold on [a] offers. */
    fun options(key: KeyState, a: KeyAction.Type): List<String> {
        if (a.text == "." && !key.inRows) return listOf("?", "!", "'", "\"", "-", "/", "@")
        if (a.text == ".com") return KeyAlternates.domains
        val c = a.text.singleOrNull() ?: return emptyList()
        val digit = tricks().layout.digit(c)
        val all = if (tricks().accents) tricks().layout.held(c, upper() && key.isLetter) else listOfNotNull(digit)
        return (listOfNotNull(a.altText) + if (tricks().numberRow) all - setOfNotNull(digit) else all).distinct()
    }

    fun rollOut(t: Touch, a: KeyAction.Type) {
        val options = options(t.key, a)
        if (options.isEmpty()) return
        t.job = scope.launch {
            delay(if (a.text == ".") 300 else 340)
            if (t.done || t.gliding || t.flicking) return@launch
            onKeyPopup(null)
            t.tray = TrayState.over(t.key.bounds, options, trayItem(options.size, width().toFloat(), dp), width().toFloat()).also(onTray)
            ime.tick()
        }
    }

    try {
        awaitPointerEventScope {
            while (true) {
                val event = awaitPointerEvent()
                for (change in event.changes) {
                    val id = change.id
                    when {
                        change.changedToDownIgnoreConsumed() -> {
                            touches.values.forEach { o ->
                                if (!o.done && !o.gliding && o.tray == null && o.key.action is KeyAction.Type) {
                                    fire(o)
                                    o.key.pressed = false
                                    o.job?.cancel()
                                }
                            }
                            if (touches.values.none { it.tray != null }) onTray(null)
                            val root = change.position + registry.origin
                            val key = keyAt(root) ?: continue
                            ime.haptic()
                            ime.keySound(key.zone, pan(root), down = true)
                            key.press(root)
                            val t = Touch(key, change.position, root, ime.editor)
                            touches[id] = t

                            val action = key.action
                            val blind = ime.tricks.blind != null
                            if (showKeyPreview() && !blind && action is KeyAction.Type && action.text != "," && action.text != "." && action.text.length == 1) {
                                val label = if (upper() && key.isLetter) action.text.uppercase() else action.text
                                onKeyPopup(KeyPopupState(label, key.bounds, isAlt = false))
                            } else {
                                onKeyPopup(null)
                            }

                            // Two fingers resting on the letters, and staying there.
                            val other = touches.values.singleOrNull { it !== t }
                            if (tricks().blindBurst && key.isLetter && other?.key?.isLetter == true && touches.size == 2) {
                                pair?.cancel()
                                pair = scope.launch {
                                    delay(BOTH_HELD_MS)
                                    if (touches.size != 2 || touches.values.any { it.moved || it.gliding || it.tray != null }) return@launch
                                    // What the first of them typed on the way isn't part of it.
                                    touches.values.forEach { if (it.done) ime.backspace(); it.done = true; it.job?.cancel() }
                                    onKeyPopup(null)
                                    ime.tricks.toggleBlind(registry.letterCenters(), registry.pitch(tricks().layout))
                                }
                                change.consume()
                                continue
                            }

                            when (action) {
                                is KeyAction.Type -> {
                                    if (blind) Unit
                                    else if (action.text == "," && !key.inRows && !ime.field.isPassword && ime.emojiQuery == null && !ime.field.isNumeric) {
                                        t.job = scope.launch {
                                            delay(HOLD_FOR_RIBBON_MS)
                                            if (t.done) return@launch
                                            t.done = true
                                            // The whole row it's in, from the page key to Enter.
                                            val beside = registry.keys.values.map { it.bounds }.filter { key.bounds.center.y in it.top..it.bottom }
                                            val line = Rect(beside.minOf { it.left }, key.bounds.top, beside.maxOf { it.right }, key.bounds.bottom)
                                            t.ribbon = ribbon.open(line, key.bounds.center.x, overKeys = true)
                                            if (!t.ribbon) ime.toggleDrawer(KeyboardDrawer.Emoji)
                                        }
                                    } else rollOut(t, action)
                                }
                                KeyAction.Backspace -> t.job = scope.launch {
                                    delay(380)
                                    t.repeating = true
                                    var n = 0
                                    while (isActive) {
                                        if (n > 18) ime.deleteWord(held = n) else ime.backspace(held = n)
                                        ime.tick()
                                        n++
                                        delay(if (n > 18) 150 else 55)
                                    }
                                }
                                KeyAction.Space -> t.job = scope.launch {
                                    delay(550)
                                    if (!t.moved && !t.done) {
                                        t.done = true
                                        ime.switchKeyboard()
                                    }
                                }
                                else -> Unit
                            }
                            change.consume()
                        }

                        change.pressed -> {
                            val t = touches[id] ?: continue
                            if (t.ribbon) {
                                ribbon.move(change.position + registry.origin)
                                change.consume()
                                continue
                            }
                            val delta = change.position - t.down
                            if (delta.getDistance() > slop * 1.5f && t.key.isLetter) t.moved = true
                            when (val a = t.key.action) {
                                is KeyAction.Type -> {
                                    val open = t.tray
                                    if (open != null) {
                                        val on = open.at(delta.x, trayItem(open.options.size, width().toFloat(), dp))
                                        if (on != open.selected) {
                                            t.tray = open.copy(selected = on).also(onTray)
                                            ime.yap.haptics.play(YapHaptic.DETENT)
                                        }
                                    } else if (t.gliding) {
                                        // The screen reports faster than it draws: corners live in between.
                                        for (h in change.historical) {
                                            t.trail += h.position
                                            trail += TrailPoint(h.position.x, h.position.y, h.uptimeMillis)
                                        }
                                        t.trail += change.position
                                        trail += TrailPoint(change.position.x, change.position.y, change.uptimeMillis)
                                        val over = registry.hit(change.position + registry.origin, adaptive = false)
                                        if (over != null && over.isLetter && over !== t.lastGlideKey) {
                                            t.lastGlideKey = over
                                            ime.yap.haptics.play(YapHaptic.GLIDE_KEY)
                                        }
                                    } else if (!t.done && t.key.inRows && touches.size == 1 && ime.tricks.blind == null) {
                                        val sign = if (tricks().flickDown) tricks().layout.flick(a.text[0]) else null
                                        val was = t.flicking
                                        // Once it has strayed it's never a flick again.
                                        if (sign != null && !t.strayed) {
                                            if (abs(delta.x) > delta.y.coerceAtLeast(6 * dp) * 0.7f || delta.y > row() * 0.95f) t.strayed = true
                                            t.flicking = !t.strayed && KeyAlternates.isFlick(delta.x, delta.y, dp, row())
                                        }
                                        if (t.flicking != was) {
                                            t.job?.cancel()
                                            if (t.flicking) ime.tick()
                                            onKeyPopup(if (t.flicking) KeyPopupState(sign!!, t.key.bounds, isAlt = true) else null)
                                        }
                                        val maybeFlick = sign != null && !t.strayed && delta.y > 0f
                                        if (!maybeFlick && t.key.isLetter && ime.glideEnabled && delta.getDistance() > registry.letterSize().width * 0.8f) {
                                            t.job?.cancel()
                                            onKeyPopup(null)
                                            t.gliding = true
                                            t.flicking = false
                                            t.key.pressed = false
                                            t.trail += t.down
                                            t.trail += change.position
                                            trail.clear()
                                            trail += TrailPoint(t.down.x, t.down.y, change.uptimeMillis - 16)
                                            trail += TrailPoint(change.position.x, change.position.y, change.uptimeMillis)
                                            scope.launch { trailAlpha.snapTo(1f) }
                                            ime.tick()
                                        }
                                    }
                                }
                                KeyAction.Space -> {
                                    if (!t.moved && !t.done && tricks().shorthand && ime.tricks.blind == null && -delta.y > 26 * dp && -delta.y > abs(delta.x) * 1.4f) {
                                        // Straight up: write out what's been typed short.
                                        t.done = true
                                        t.job?.cancel()
                                        ime.tricks.writeOut()
                                    }
                                    if (!t.moved && !t.done && abs(delta.x) > slop && abs(delta.x) > abs(delta.y)) {
                                        t.moved = true
                                        t.key.active = true
                                        t.job?.cancel()
                                        ime.tricks.lensOpens()
                                    }
                                    if (t.moved) {
                                        t.key.dragBias = (delta.x / (t.key.bounds.width.coerceAtLeast(1f) * 0.45f)).coerceIn(-1f, 1f)
                                        val target = (delta.x / cursorStep).toInt()
                                        if (ime.tricks.lens != null) {
                                            if (ime.tricks.lensMoves(target, up = -delta.y, dp = dp)) ime.yap.haptics.cursorDetent(target)
                                            t.steps = target
                                        } else if (target != t.steps) {
                                            ime.moveCursor(target - t.steps)
                                            ime.yap.haptics.cursorDetent(target)
                                            t.steps = target
                                        }
                                    }
                                }
                                KeyAction.Backspace -> scrubDelete(t, change)
                                else -> Unit
                            }
                            change.consume()
                        }

                        else -> {
                            val t = touches.remove(id) ?: continue
                            pair?.cancel()
                            release(t)
                            if (touches.isEmpty()) onKeyPopup(null)
                            val open = t.tray
                            when {
                                t.ribbon -> ribbon.lift(cancelled = change.isConsumed)
                                open != null -> {
                                    onTray(null)
                                    if (!t.done && !change.isConsumed) {
                                        t.done = true
                                        ime.typeChosen(open.options[open.selected])
                                        if (t.key.isLetter && open.options[open.selected].first().isLetter()) ime.yap.did(Trick.ACCENTS)
                                    }
                                }
                                t.gliding -> {
                                    ime.commitGlide(t.trail.map { it + registry.origin }, registry.letterCenters(), t.editor)
                                    scope.launch {
                                        trailAlpha.animateTo(0f, tween(TRAIL_LEAVES_MS))
                                        trail.clear()
                                    }
                                }
                                t.flicking && !t.done -> {
                                    t.done = true
                                    ime.typeChosen(tricks().layout.flick((t.key.action as KeyAction.Type).text[0])!!)
                                    ime.yap.did(Trick.FLICK)
                                }
                                t.key.action == KeyAction.Backspace -> {
                                    val scrub = t.scrub
                                    when {
                                        // Compose reports a cancelled gesture as an already-consumed lift.
                                        scrub != null && change.isConsumed -> ime.cancelDeleteScrub()
                                        scrub != null && scrub.engaged -> ime.commitDeleteScrub(scrub.length)
                                        else -> {
                                            ime.cancelDeleteScrub()
                                            if (t.repeating) ime.tricks.offerBack() else if (!change.isConsumed) fire(t)
                                        }
                                    }
                                }
                                t.key.action == KeyAction.Space -> if (t.moved) ime.lensDone() else fire(t)
                                else -> fire(t)
                            }
                            change.consume()
                        }
                    }
                }
            }
        }
    } finally {
        // Torn down with fingers still down (drawer opened, keyboard hidden): leave nothing running.
        pair?.cancel()
        touches.values.forEach(::release)
        if (touches.values.any { it.ribbon }) ribbon.lift(cancelled = true)
        ime.cancelDeleteScrub()
        ime.tricks.lensCloses()
        onKeyPopup(null)
        onTray(null)
    }
}

/** Two fingers down for this long: long enough that no two quick letters ever are. */
private const val BOTH_HELD_MS = 430L
private const val TRAIL_LEAVES_MS = 320

@Composable
private fun SuggestionRow(ime: YapInputMethodService, strip: SuggestionStrip, onShowControls: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    if (strip.kind !in WORDS) return OfferRow(ime, strip, onShowControls)
    if (strip.kind == StripKind.Polish) {
        val s = strip.slots.firstOrNull() ?: return
        Row(
            Modifier
                .fillMaxSize()
                .padding(vertical = 5.dp)
                .clip(carved(14.dp))
                .background(colors.tertiaryContainer)
                .pointerInput(s) { detectTapGestures { ime.pickSuggestion(s) } }
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                "\u2728 " + s.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.labelLarge,
                color = colors.onTertiaryContainer,
                modifier = Modifier.weight(1f)
            )
        }
        return
    }
    // About to autocorrect to it, sure of it, or just guessing: the main word's weight says which.
    val correcting = strip.slots.firstOrNull()?.literal == true
    val flows = LocalFinish.current.isFlowing
    val under = if (flows) colors.surfaceContainerHighest else colors.secondaryContainer
    Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        ControlsArrow(ime, onShowControls)
        // An emoji takes the place of the least likely word.
        val words = if (strip.emoji.isEmpty()) strip.slots else strip.slots.take(2)
        words.forEachIndexed { i, slot ->
            if (i > 0 && !flows) {
                Box(Modifier.size(width = 1.dp, height = 18.dp).background(colors.outlineVariant.copy(alpha = 0.6f)))
            }
            val main = i == 1
            val current by rememberUpdatedState(slot)
            val pill by animateColorAsState(
                if (slot?.emphasized == true) under else under.copy(alpha = 0f),
                tween(180), label = "pill"
            )
            Box(
                Modifier
                    .weight(if (main) 1.2f else 1f)
                    .fillMaxHeight()
                    .padding(horizontal = 2.dp, vertical = 5.dp)
                    .clip(carved(12.dp))
                    .pointerInput(ime) { detectTapGestures { current?.let(ime::pickSuggestion) } }
                    .background(pill),
                contentAlignment = Alignment.Center
            ) {
                if (main) {
                    MorphingWord(
                        text = slot?.text.orEmpty(),
                        weight = if (slot?.emphasized != true) 560f else if (correcting) 860f else 700f,
                        color = if (slot?.emphasized == true) colors.onSecondaryContainer else colors.onSurface,
                        modifier = Modifier.padding(horizontal = 6.dp)
                    )
                } else if (slot != null) {
                    Text(
                        if (slot.literal) "\u201C${slot.text}\u201D" else slot.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = if (slot.emphasized) FontWeight.Bold else FontWeight.Medium,
                        color = if (slot.emphasized) colors.onSecondaryContainer else colors.onSurface,
                        modifier = Modifier.padding(horizontal = 6.dp)
                    )
                }
            }
        }
        strip.emoji.forEach { e ->
            Box(
                Modifier.fillMaxHeight().width(42.dp).clip(carved(14.dp)).clickable(onClickLabel = "Add $e") { ime.addEmoji(e) },
                contentAlignment = Alignment.Center
            ) { Text(e, fontSize = 23.sp) }
        }
    }
}

private val WORDS = setOf(StripKind.Completion, StripKind.Prediction, StripKind.Glide, StripKind.Polish)

@Composable
private fun KeyRow(share: Float = 1f, content: @Composable RowScope.() -> Unit) {
    val caps = LocalKeyCaps.current
    Row(
        // Closer together, they're that much taller: the keyboard stays as high as it was.
        Modifier.fillMaxWidth().height(LocalKeyHeight.current * share + (KeyVGap - caps.down) * 3 / 4),
        horizontalArrangement = Arrangement.spacedBy(caps.across),
        content = content
    )
}

@Composable
private fun RowScope.Key(
    registry: KeyRegistry,
    id: String,
    action: KeyAction,
    weight: Float,
    container: Color,
    pressedContainer: Color,
    rippleColor: Color,
    /** The one key with the ribbon on it, in alo Originals. */
    ribbon: Boolean = false,
    content: @Composable (pressed: Boolean) -> Unit,
) {
    val finish = LocalFinish.current
    val state = remember(id) { KeyState(action).also { it.inRows = id.startsWith("${KeyboardPage.Letters.name}-") } }
    SideEffect { state.action = action }
    DisposableEffect(state) {
        registry.keys[id] = state
        onDispose { if (registry.keys[id] === state) registry.keys.remove(id) }
    }
    val cutouts = LocalCutouts.current
    var spot by remember { mutableStateOf(Rect.Zero) }
    val covered = remember(spot, cutouts) { clearOf(spot, cutouts) }
    val caps = LocalKeyCaps.current
    // Every other cap is somebody's own choice, and stays as they chose it.
    val carves = finish.isFlowing && caps == KeyCapStyle.SOFT
    val cut = remember { Path() }
    val pressed = state.pressed || state.active
    val scale by animateFloatAsState(
        if (pressed && caps != KeyCapStyle.DISH) 1.05f else 1f,
        springy(dampingRatio = 0.6f, stiffness = 4_200f),
        label = "keyScale"
    )
    val corner by animateDpAsState(
        if (carves) { if (pressed) 21.dp else KEY_CORNER } else caps.corner(pressed, LocalKeyHeight.current),
        springy(dampingRatio = 0.65f, stiffness = 3_200f),
        label = "keyCorner"
    )
    val press by animateFloatAsState(if (pressed) 1f else 0f, if (pressed) snap() else springy(dampingRatio = 0.55f, stiffness = 1_300f), label = "press")
    val bg by animateColorAsState(
        if (pressed) pressedContainer else container,
        if (pressed) snap() else tween(140),
        label = "keyBg"
    )
    val ripple = remember(id) { Animatable(1f) }
    LaunchedEffect(state.rippleTick) {
        if (state.rippleTick > 0) {
            try {
                ripple.snapTo(0f)
                ripple.animateTo(1f, tween(340, easing = FastOutSlowInEasing))
            } finally {
                ripple.snapTo(1f)
            }
        } else {
            ripple.snapTo(1f)
        }
    }
    Box(
        Modifier
            .weight(weight.coerceAtLeast(0.5f))
            .fillMaxHeight()
            .onGloballyPositioned {
                state.bounds = it.boundsInRoot()
                spot = Rect(it.positionOnScreen(), it.size.toSize())
            }
            .zIndex(if (pressed) 1f else 0f)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                shape = RoundedCornerShape(corner)
                clip = !carves
            }
            .drawBehind {
                if (carves) {
                    val round = corner.toPx()
                    if (!ribbon && press == 0f && bg == container && corner == KEY_CORNER && ripple.value >= 1f) {
                        drawImage(KeyStamps.of(size, round, bg, finish.lip, 1.dp.toPx()))
                        return@drawBehind
                    }
                    cut.rewind()
                    cut.carve(size, round, round, round, round)
                    if (finish.lip.alpha > 0f && press < 1f) translate(top = 1.dp.toPx() * (1f - press.coerceIn(0f, 1f))) { drawPath(cut, finish.lip) }
                    drawPath(cut, bg)
                    if (ribbon && press < 1f) drawPath(cut, finish.ribbonOver(size), alpha = 1f - press.coerceIn(0f, 1f))
                    val p = ripple.value
                    // A letter rises out of its key, which says it already.
                    if (p < 1f && !state.inRows) clipPath(cut) { drawCircle(rippleColor.copy(alpha = 0.18f * (1f - p)), sqrt(size.width * size.width + size.height * size.height) * (0.15f + 0.85f * p), state.rippleOrigin) }
                    return@drawBehind
                }
                keyCap(caps, bg, corner.toPx(), press.coerceIn(0f, 1f))
                val p = ripple.value
                if (p < 1f) {
                    val maxR = sqrt(size.width * size.width + size.height * size.height)
                    drawCircle(
                        color = rippleColor.copy(alpha = 0.30f * (1f - p)),
                        radius = maxR * (0.15f + 0.85f * p),
                        center = state.rippleOrigin
                    )
                }
            },
        contentAlignment = Alignment.Center
    ) {
        // The key is as wide as ever; what's on it moves over to where you can see it.
        Box(
            with(LocalDensity.current) { Modifier.fillMaxSize().padding(start = covered.first.toDp(), end = covered.second.toDp()) }.graphicsLayer { translationY = caps.sink(press) * density },
            contentAlignment = Alignment.Center
        ) { CompositionLocalProvider(LocalTight provides (covered.first + covered.second > 0f)) { content(pressed) } }
    }
}

/** How much of [key] the camera takes, from its left and from its right. */
internal fun clearOf(key: Rect, cutouts: List<Rect>): Pair<Float, Float> {
    for (c in cutouts) {
        if (!c.overlaps(key)) continue
        val left = c.right - key.left
        val right = key.right - c.left
        // On the side where the most is left.
        return if (left <= right) left.coerceIn(0f, key.width * 0.8f) to 0f else 0f to right.coerceIn(0f, key.width * 0.8f)
    }
    return 0f to 0f
}

@Composable
private fun RowScope.CharKey(
    registry: KeyRegistry,
    page: KeyboardPage,
    char: Char,
    upper: Boolean,
    weight: Float = 1f,
    functional: Boolean = false,
    altHint: String? = null,
    hintIcon: ImageVector? = null,
    small: Boolean = false,
    big: Boolean = false,
    /** Nothing on it: there's nobody looking. */
    blind: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    val flows = LocalFinish.current.isFlowing
    Key(
        registry = registry,
        id = if (functional) "f-$char" else "${page.name}-$char",
        action = KeyAction.Type(char.toString(), altText = altHint),
        weight = weight,
        container = if (functional) colors.secondaryContainer else colors.surfaceContainerHighest,
        pressedContainer = colors.primaryContainer,
        rippleColor = colors.primary,
    ) { pressed ->
        Box(Modifier.fillMaxSize()) {
            if (altHint != null && !LocalTight.current && !blind) {
                Text(
                    altHint,
                    fontSize = 9.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = (if (pressed) colors.onPrimaryContainer else colors.onSurfaceVariant).copy(alpha = 0.6f),
                    modifier = Modifier.align(Alignment.TopEnd).padding(top = 3.dp, end = if (flows) 6.dp else 4.dp)
                )
            }
            if (hintIcon != null) {
                Icon(
                    hintIcon, null,
                    tint = (if (pressed) colors.onPrimaryContainer else colors.onSurfaceVariant).copy(alpha = 0.6f),
                    modifier = Modifier.align(Alignment.TopEnd).padding(top = if (flows) 7.dp else 5.dp, end = if (flows) 7.dp else 5.dp).size(11.dp)
                )
            }
            Text(
                if (blind) "" else if (upper) char.uppercaseChar().toString() else char.toString(),
                style = if (big) MaterialTheme.typography.headlineSmall else LocalTextStyle.current,
                fontSize = if (small) 17.sp else if (big) 27.sp else 21.sp,
                fontWeight = if (big) FontWeight.SemiBold else FontWeight.Medium,
                color = if (pressed) colors.onPrimaryContainer else if (functional) functionInk() else colors.onSurface,
                modifier = Modifier.align(Alignment.Center)
            )
        }
    }
}

@Composable
private fun RowScope.LabelKey(registry: KeyRegistry, id: String, action: KeyAction, label: String, weight: Float) {
    val colors = MaterialTheme.colorScheme
    Key(registry, id, action, weight, colors.secondaryContainer, colors.primaryContainer, colors.primary) { pressed ->
        Text(
            label,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = if (pressed) colors.onPrimaryContainer else functionInk()
        )
    }
}

/** On the keys that don't write anything. Without a cap under it, it has to stand out from the keyboard. */
@Composable
private fun functionInk(): Color = if (LocalKeyCaps.current.isOpen) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSecondaryContainer

@Composable
private fun RowScope.ShiftKey(registry: KeyRegistry, shift: ShiftState, weight: Float) {
    val colors = MaterialTheme.colorScheme
    val on = shift != ShiftState.Off
    Key(
        registry, "shift", KeyAction.Shift, weight,
        container = if (on) colors.primaryContainer else colors.secondaryContainer,
        pressedContainer = colors.primary,
        rippleColor = colors.onPrimaryContainer,
    ) { pressed ->
        Icon(
            if (shift == ShiftState.Locked) Icons.Rounded.KeyboardCapslock else Icons.Rounded.ArrowUpward,
            "Shift",
            modifier = Modifier.size(21.dp),
            tint = when {
                pressed -> colors.onPrimary
                on -> if (LocalKeyCaps.current.isOpen) colors.primary else colors.onPrimaryContainer
                else -> functionInk()
            }
        )
    }
}

@Composable
private fun RowScope.BackspaceKey(registry: KeyRegistry, weight: Float = 1.45f) {
    val colors = MaterialTheme.colorScheme
    Key(registry, "backspace", KeyAction.Backspace, weight, colors.secondaryContainer, colors.errorContainer, colors.error) { pressed ->
        Icon(
            Icons.AutoMirrored.Outlined.Backspace, "Delete",
            modifier = Modifier.size(20.dp),
            tint = if (pressed) colors.onErrorContainer else functionInk()
        )
    }
}

@Composable
private fun RowScope.SpaceKey(registry: KeyRegistry, weight: Float = 5.15f, blind: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    val name = LocalWhose.current
    Key(registry, "space", KeyAction.Space, weight, colors.surfaceContainerHighest, colors.primaryContainer, colors.primary) { pressed ->
        val state = registry.keys["space"]
        val dragging = state?.active == true
        val bias = state?.dragBias ?: 0f
        if (dragging) {
            Box(Modifier.fillMaxSize().padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(3.dp)
                        .clip(CircleShape)
                        .background(colors.onPrimaryContainer.copy(alpha = 0.22f))
                )
                Box(
                    Modifier
                        .graphicsLayer { translationX = bias * 52.dp.toPx() }
                        .size(width = 28.dp, height = 8.dp)
                        .clip(CircleShape)
                        .background(colors.primary)
                )
            }
        } else if (LocalFinish.current.isFlowing && name == null) {
            if (!blind) SpaceLettering(pressed)
        } else {
            Text(
                if (blind) "" else name ?: "alo",
                style = MaterialTheme.typography.labelLarge,
                fontWeight = if (name == null) FontWeight.Medium else FontWeight.Bold,
                color = (if (pressed) colors.onPrimaryContainer else if (name == null) colors.onSurfaceVariant else colors.primary).copy(alpha = if (name == null) 0.55f else 0.9f),
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 8.dp)
            )
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun RowScope.EnterKey(registry: KeyRegistry, action: EnterAction, shape: EnterShape = EnterShape.KEY, weight: Float = 1.5f) {
    val colors = MaterialTheme.colorScheme
    val icon = when (action) {
        EnterAction.Newline -> Icons.AutoMirrored.Rounded.KeyboardReturn
        EnterAction.Search -> Icons.Rounded.Search
        EnterAction.Send -> Icons.AutoMirrored.Rounded.Send
        EnterAction.Go, EnterAction.Next -> Icons.AutoMirrored.Rounded.ArrowForward
        EnterAction.Done -> Icons.Rounded.Check
    }
    val cut = shape.polygon
    if (cut != null) {
        CompositionLocalProvider(LocalKeyCaps provides KeyCapStyle.BARE) {
            Key(registry, "enter", KeyAction.Enter, weight, Color.Transparent, Color.Transparent, Color.Transparent) { pressed ->
                YapMorphBadge(from = cut, to = MaterialShapes.Circle, morphed = pressed, containerColor = if (pressed) colors.primaryContainer else colors.primary, size = minOf(LocalKeyHeight.current, 56.dp), rotateDegrees = 70f, ribbon = !pressed) {
                    Icon(icon, "Enter", Modifier.size(21.dp), tint = if (pressed) colors.onPrimaryContainer else colors.onPrimary)
                }
            }
        }
        return
    }
    val open = LocalKeyCaps.current.isOpen
    // In alo Originals it lights up when it does something: sends, searches, goes. A new line is just a key.
    val flows = LocalFinish.current.isFlowing
    val lit = !flows || action != EnterAction.Newline
    // The one key that always has something behind it.
    CompositionLocalProvider(LocalKeyCaps provides if (open) KeyCapStyle.SOFT else LocalKeyCaps.current) {
        Key(registry, "enter", KeyAction.Enter, weight, if (lit) colors.primary else colors.primaryContainer, if (lit) colors.primaryContainer else colors.secondaryContainer, if (lit) colors.onPrimary else colors.primary, ribbon = flows && lit) { pressed ->
            Icon(
                icon,
                "Enter",
                modifier = Modifier.size(21.dp),
                tint = if (pressed) colors.onPrimaryContainer else if (!lit) colors.primary else if (flows) LocalFinish.current.onRibbon else colors.onPrimary
            )
        }
    }
}

/** alo, pressed into the space bar, with its flick. */
@Composable
private fun SpaceLettering(pressed: Boolean) {
    val finish = LocalFinish.current
    val colors = MaterialTheme.colorScheme
    val ink = if (pressed) colors.onPrimaryContainer else colors.onSurfaceVariant.copy(alpha = 0.42f)
    Canvas(Modifier.size(43.dp, 24.dp).semantics { contentDescription = "Space" }) { lettering(SolidColor(ink), SolidColor(if (pressed) ink else finish.flick.copy(alpha = 0.9f))) }
}

/** The outlines of [KeyDrop], which is as good as the same for every key. Main thread only. */
private val drops = HashMap<Long, Path>()

/**
 * A drop [w] by [h] with a neck down to [foot], where it's [half] to either side of [at]. One line all
 * the way round: joining two shapes would take longer than the rest of the frame.
 */
private fun dropPath(w: Float, h: Float, at: Float, half: Float, foot: Float): Path =
    drops.getOrPut(((at * 4).toLong() shl 40) or ((half * 4).toLong() shl 20) or (foot * 4).toLong()) {
        if (drops.size > 120) drops.clear()
        val r = h * 0.42f
        Path().apply {
            // The shoulders ease into the top like every other corner.
            moveTo(w / 2, 0f)
            cubicTo(w - r * 0.62f, 0f, w, r * 0.30f, w, r * 1.12f)
            if (foot > h * 0.9f) {
                cubicTo(w, h * 0.82f, at + half, h * 0.78f, at + half, foot)
                lineTo(at - half, foot)
                cubicTo(at - half, h * 0.78f, 0f, h * 0.82f, 0f, r * 1.12f)
            } else {
                cubicTo(w, h - r * 0.30f, w - r * 0.62f, h, w / 2, h)
                cubicTo(r * 0.62f, h, 0f, h - r * 0.30f, 0f, r * 1.12f)
            }
            cubicTo(0f, r * 0.30f, r * 0.62f, 0f, w / 2, 0f)
            close()
        }
    }

/** What a key says, risen out of the key itself. [at] and [down] are where the key's middle and top are, from the drop's own corner. */
@Composable
private fun KeyDrop(popup: KeyPopupState, x: Int, y: Int, at: Float, down: Float, wide: Dp, high: Dp) {
    val colors = MaterialTheme.colorScheme
    val back = if (popup.isAlt) colors.primary else colors.primaryContainer
    // By day it stands out from the keys by a little shade. By night it's lighter than they are.
    val shade = if (colors.surface.luminance() > 0.5f) colors.scrim.copy(alpha = 0.055f) else Color.Transparent
    // It grows out of the key: the foot stays where it is.
    val up = remember(popup.bounds) { Animatable(0.72f) }
    LaunchedEffect(popup.bounds) { up.animateTo(1f, spring(0.62f, 2_600f)) }
    Box(
        Modifier.offset { IntOffset(x, y) }.size(wide, high).zIndex(10f)
            .graphicsLayer { transformOrigin = TransformOrigin((at / size.width).coerceIn(0f, 1f), 1.2f); scaleX = 0.6f + 0.4f * up.value; scaleY = up.value }
            .drawBehind {
                val path = dropPath(size.width, size.height, at, minOf(popup.bounds.width / 2f - 1.dp.toPx(), size.width * 0.62f), down + 7.dp.toPx())
                if (shade.alpha > 0f) for (i in 1..3) translate(top = i * 1.3.dp.toPx()) { drawPath(path, shade) }
                drawPath(path, back)
            },
        contentAlignment = Alignment.Center
    ) { Text(popup.label, fontSize = 25.sp, fontWeight = FontWeight.SemiBold, color = if (popup.isAlt) colors.onPrimary else colors.onPrimaryContainer) }
}

/** Big digits, as on a phone, with what else the field takes down the side. */
@Composable
private fun NumberPad(registry: KeyRegistry, field: FieldInfo) {
    val caps = LocalKeyCaps.current
    Column(Modifier.fillMaxSize().padding(horizontal = 4.dp, vertical = 7.dp), verticalArrangement = Arrangement.spacedBy(caps.down)) {
        val sides = when (field.kind) {
            FieldKind.PHONE -> listOf('+', '-')
            FieldKind.DATE -> listOf('/', ':')
            FieldKind.DECIMAL -> listOf(if (field.isSigned) '-' else ',', '.')
            else -> listOf('-', '.')
        }
        listOf("123", "456", "789").forEachIndexed { i, row ->
            KeyRow {
                row.forEach { CharKey(registry, KeyboardPage.Numbers, it, upper = false, weight = 1.3f, big = true) }
                if (i == 0) BackspaceKey(registry) else CharKey(registry, KeyboardPage.Numbers, sides[i - 1], upper = false, weight = 1f, functional = true)
            }
        }
        KeyRow {
            LabelKey(registry, "page-toggle", KeyAction.Page(KeyboardPage.Symbols), "#+=", 1.3f)
            CharKey(registry, KeyboardPage.Numbers, '0', upper = false, weight = 1.3f, big = true)
            if (field.kind == FieldKind.PHONE) CharKey(registry, KeyboardPage.Numbers, '*', upper = false, weight = 1.3f, functional = true, altHint = "#")
            else Key(registry, "space", KeyAction.Space, 1.3f, MaterialTheme.colorScheme.secondaryContainer, MaterialTheme.colorScheme.primaryContainer, MaterialTheme.colorScheme.primary) {
                Icon(Icons.Rounded.SpaceBar, "Space", Modifier.size(21.dp), tint = functionInk())
            }
            EnterKey(registry, field.actionLabel, weight = 1f)
        }
    }
}
