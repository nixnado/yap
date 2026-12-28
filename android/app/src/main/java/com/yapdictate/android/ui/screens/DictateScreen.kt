package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved
import android.content.Intent
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.input.pointer.pointerInput
import com.yapdictate.android.service.YapHaptic
import kotlin.math.abs
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.graphics.shapes.RoundedPolygon
import com.yapdictate.android.MainActivity
import com.yapdictate.android.SetupStatus
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.RewriteStyle
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.SyncActivity
import com.yapdictate.android.core.YapDictationItem
import com.yapdictate.android.core.YapDictationSource
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.service.SoundCue
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.OrbMode
import com.yapdictate.android.ui.components.YapActionPair
import com.yapdictate.android.ui.components.YapLiveWordmark
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.components.YapOrb
import com.yapdictate.android.ui.components.YapPolishSplitButton
import com.yapdictate.android.ui.components.YapReadAloudIconButton
import com.yapdictate.android.ui.components.YapWaveform
import com.yapdictate.android.ui.components.orbMode
import com.yapdictate.android.ui.components.scrollingPage
import com.yapdictate.android.widget.YapWidgets
import com.yapdictate.android.ui.screens.playground.PlaygroundDoor
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun DictateScreen(
    activity: MainActivity,
    setup: SetupStatus,
    onOpenHistory: () -> Unit = {},
) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val engine = activity.engine
    val state by engine.state.collectAsState()
    val level by engine.level.collectAsState()
    val onDevice by engine.onDevice.collectAsState()
    val onMac by engine.onMac.collectAsState()
    val history by app.repository.history.collectAsState()
    val sync by app.repository.syncState.collectAsState()
    val syncActivity by app.syncClient.activity.collectAsState()
    val speaking by app.tts.isSpeaking.collectAsState()
    var latestId by remember { mutableStateOf<String?>(null) }
    var rewriting by remember { mutableStateOf<RewriteStyle?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    val nano by YapNano.status.collectAsState()
    val scope = rememberCoroutineScope()
    val pullState = rememberPullToRefreshState()
    val room = LocalPageRoom.current

    LaunchedEffect(state) {
        when (val s = state) {
            is DictationState.Done -> {
                latestId = app.commitDictation(s.text, YapDictationSource.APP)?.id
                delay(900)
                engine.reset()
            }
            is DictationState.Error -> {
                app.haptics.errorPulse()
                delay(if (s.local != null) LOCAL_ONLY_SHOWN_MS else 1_800)
                engine.reset()
            }
            else -> Unit
        }
    }

    val settings by app.repository.settings.collectAsState()
    val locked = settings.privacyLockEnabled
    // Locked, only what you've just said yourself.
    val shown = history.firstOrNull { it.id == latestId } ?: history.firstOrNull().takeUnless { locked }
    val latest: @Composable (YapDictationItem) -> Unit = { said ->
        LatestCard(
            item = said,
            speaking = speaking,
            paired = sync.isPaired,
            onCopy = {
                app.copyToClipboard(said.formattedText)
                app.haptics.lightClick()
                app.emit("Copied")
            },
            onShare = {
                activity.startActivity(
                    Intent.createChooser(
                        Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, said.formattedText),
                        null,
                    )
                )
            },
            onSpeak = { app.tts.toggleSpeak(said.formattedText) },
            onMac = {
                app.scope.launch {
                    app.syncClient.pasteToMac(said)
                        .onSuccess { app.emit(if (it.pasted) "Pasted on your Mac" else "Copied on your Mac") }
                        .onFailure { app.emit(it.message ?: "Couldn't reach your Mac") }
                }
            },
            nanoReady = nano == NanoStatus.Ready,
            rewriting = rewriting,
            onRewrite = { style ->
                if (rewriting == null) {
                    rewriting = style
                    app.scope.launch {
                        val done = app.rewriteDictation(said.id, style)
                        rewriting = null
                        app.emit(if (done != null) "${style.label} version copied" else "Gemini Nano couldn't rewrite that")
                    }
                }
            },
        )
    }
    val flows = LocalFinish.current.isFlowing
    val streamingWords = when (val s = state) {
        is DictationState.Listening -> s.text
        is DictationState.Finishing -> s.text
        else -> ""
    }
    val wordmarkEnergy = when (state) {
        is DictationState.Listening -> if (flows) 0f else (0.25f + level * 0.75f).coerceIn(0f, 1f)
        is DictationState.Finishing -> 0.5f
        is DictationState.Done -> 0.85f
        else -> 0f
    }

    PullToRefreshBox(
        isRefreshing = refreshing || syncActivity == SyncActivity.Syncing,
        onRefresh = {
            app.haptics.lightClick()
            refreshing = true
            scope.launch {
                try {
                    if (sync.isPaired && activity.ensureLocalNetwork()) {
                        app.syncClient.syncNow()
                    } else {
                        delay(350)
                    }
                } finally {
                    refreshing = false
                }
            }
        },
        state = pullState,
        indicator = {
            PullToRefreshDefaults.LoadingIndicator(
                state = pullState,
                isRefreshing = refreshing || syncActivity == SyncActivity.Syncing,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = room.calculateTopPadding() + 4.dp),
            )
        },
        modifier = Modifier.fillMaxSize(),
    ) {
        if (flows) {
            HomeScreen(activity, setup, state, onDevice, onMac, shown, onOpenHistory, latest)
            return@PullToRefreshBox
        }
        Column(
            Modifier
                .fillMaxSize()
                .scrollingPage()
                .padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(12.dp))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                YapLiveWordmark(
                    text = "alo",
                    energy = wordmarkEnergy,
                    color = colors.primary,
                    style = MaterialTheme.typography.displayMediumEmphasized,
                )
                Spacer(Modifier.weight(1f))
                IconButton(onClick = { activity.openCamera() }) { Icon(Icons.Rounded.PhotoCamera, "Open the camera", tint = colors.onSurfaceVariant) }
                IconButton(onClick = { app.haptics.lightClick(); activity.searching = true }) { Icon(Icons.Rounded.Search, "Search everything", tint = colors.onSurfaceVariant) }
                // While your Mac reads along, the pill beside it says so.
                if (sync.isPaired && !onMac) {
                    Box(Modifier.size(32.dp).clip(CircleShape).background(colors.tertiaryContainer), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Laptop, "Paired with ${sync.macName ?: "your Mac"}", Modifier.size(16.dp), tint = colors.onTertiaryContainer)
                    }
                    Spacer(Modifier.size(6.dp))
                }
                StatusPill(
                    if (onMac) Icons.Rounded.Laptop else Icons.Rounded.Memory,
                    if (onMac) "On your Mac" else if (onDevice || state == DictationState.Idle) "On-device" else "Cloud",
                    colors.secondaryContainer, colors.onSecondaryContainer,
                )
            }

            AnimatedVisibility(
                visible = !setup.complete,
                enter = expandVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                exit = shrinkVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
            ) {
                SetupCard(activity, setup, Modifier.padding(top = 16.dp))
            }

            Spacer(Modifier.height(18.dp))
            var camera by rememberSaveable { mutableStateOf(false) }
            LaunchedEffect(state.orbMode()) { if (state.orbMode() == OrbMode.Listening) camera = false }
            YapOrb(
                mode = state.orbMode(),
                level = level,
                // Swiped to the right it's the camera's, and to the left it's for talking again.
                modifier = Modifier.pointerInput(Unit) {
                    var gone = 0f
                    detectHorizontalDragGestures(onDragStart = { gone = 0f }) { change, by ->
                        change.consume()
                        gone += by
                        if (abs(gone) > 48.dp.toPx() && camera != gone > 0 && !engine.isActive) { camera = gone > 0; app.haptics.play(YapHaptic.DETENT_MAJOR) }
                    }
                },
                size = 186.dp,
                icon = if (camera) Icons.Rounded.PhotoCamera else Icons.Rounded.Mic,
                start = if (camera) "Open the camera" else "Start dictation",
                onClick = {
                    if (camera && !engine.isActive) {
                        camera = false
                        activity.openCamera()
                        return@YapOrb
                    }
                    if (!setup.micGranted) {
                        activity.requestMic()
                        return@YapOrb
                    }
                    when (state.orbMode()) {
                        OrbMode.Listening -> engine.stop()
                        OrbMode.Thinking -> Unit
                        else -> {
                            app.haptics.startListening()
                            engine.reset()
                            engine.start(SoundCue.LATCH)
                        }
                    }
                },
            )
            YapWaveform(
                level = level,
                active = state is DictationState.Listening,
                color = colors.primary,
                modifier = Modifier.fillMaxWidth(0.58f).height(28.dp),
            )
            Spacer(Modifier.height(10.dp))

            val liveFade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
            AnimatedContent(
                targetState = streamingWords.isNotBlank(),
                transitionSpec = { fadeIn(liveFade) togetherWith fadeOut(liveFade) },
                label = "liveTranscript",
            ) { hasLiveWords ->
                if (hasLiveWords) {
                    LiveTranscriptBox(
                        text = streamingWords,
                        listening = state is DictationState.Listening,
                    )
                } else {
                    Text(
                        if (camera && state == DictationState.Idle) "Tap for the camera.\nSwipe back to talk." else headline(state),
                        style = if ((state as? DictationState.Error)?.local != null) MaterialTheme.typography.bodyLarge
                        else MaterialTheme.typography.headlineSmallEmphasized,
                        color = if (state is DictationState.Error) colors.error else colors.onSurface,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp),
                    )
                }
            }

            Box(
                Modifier.fillMaxWidth().height(54.dp),
                contentAlignment = Alignment.Center,
            ) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = engine.isActive,
                    enter = fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                    exit = fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
                ) {
                    YapActionPair(
                        leadingLabel = "Cancel",
                        leadingIcon = Icons.Rounded.Close,
                        onLeading = { engine.cancel(); app.haptics.lightClick() },
                        trailingLabel = "Done",
                        trailingIcon = Icons.Rounded.Check,
                        onTrailing = { engine.stop() },
                        trailingPrimary = true,
                        modifier = Modifier.fillMaxWidth(0.78f),
                    )
                }
            }

            val tricks = settings.tricks
            if (!tricks.seen && setup.complete) PlaygroundDoor(tricks.done.size, { app.haptics.lightClick(); activity.playing = true }, Modifier.padding(bottom = 14.dp))

            Spacer(Modifier.height(6.dp))
            StatsRow(
                wordsToday = YapWidgets.wordsToday(history),
                saved = history.size,
                onOpenHistory = onOpenHistory,
            )

            if (shown != null) {
                Spacer(Modifier.height(14.dp))
                latest(shown)
            }
            Spacer(Modifier.height(28.dp))
        }
    }
}

/** Time to read why Yap wouldn't use the cloud, and what to do about it. */
private const val LOCAL_ONLY_SHOWN_MS = 12_000L

@Composable
private fun LiveTranscriptBox(text: String, listening: Boolean) {
    val colors = MaterialTheme.colorScheme
    val blink = rememberInfiniteTransition(label = "caret")
    val caretAlpha by blink.animateFloat(
        initialValue = 1f,
        targetValue = 0.12f,
        animationSpec = infiniteRepeatable(tween(520), RepeatMode.Reverse),
        label = "caretAlpha",
    )
    Surface(
        modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp),
        shape = carved(24.dp),
        color = colors.surfaceContainerHigh,
    ) {
        Text(
            text = buildAnnotatedString {
                append(text)
                if (listening) {
                    withStyle(SpanStyle(color = colors.primary.copy(alpha = caretAlpha), fontWeight = FontWeight.Bold)) {
                        append(" ▎")
                    }
                }
            },
            style = MaterialTheme.typography.titleMedium,
            color = colors.onSurface,
            modifier = Modifier.padding(horizontal = 18.dp, vertical = 14.dp),
        )
    }
}

private fun headline(state: DictationState): String = when (state) {
    DictationState.Idle -> "Tap and talk.\nalo cleans it up."
    is DictationState.Listening -> if (state.ready) "Listening…" else "Starting mic…"
    is DictationState.Finishing -> "Polishing…"
    is DictationState.Done -> "Copied ✓"
    is DictationState.Error -> state.message
}

@Composable
private fun StatusPill(icon: ImageVector, label: String, bg: Color, fg: Color) {
    Row(
        Modifier
            .clip(RoundedCornerShape(50))
            .background(bg)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(14.dp), tint = fg)
        Spacer(Modifier.size(4.dp))
        Text(label, style = MaterialTheme.typography.labelMedium, color = fg, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun SetupCard(activity: MainActivity, setup: SetupStatus, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = carved(32.dp),
        color = colors.primaryContainer,
    ) {
        Column(Modifier.padding(20.dp)) {
            Text("Let's get you talking", style = MaterialTheme.typography.titleLargeEmphasized, color = colors.onPrimaryContainer)
            Spacer(Modifier.height(4.dp))
            Text(
                "Two quick steps and alo works everywhere you type.",
                style = MaterialTheme.typography.bodyMedium,
                color = colors.onPrimaryContainer.copy(alpha = 0.8f),
            )
            Spacer(Modifier.height(16.dp))
            SetupStep(
                number = 1,
                from = MaterialShapes.Cookie4Sided,
                to = MaterialShapes.Sunny,
                title = "Allow the microphone",
                done = setup.micGranted,
                action = "Allow",
                onAction = activity::requestMic,
            )
            Spacer(Modifier.height(10.dp))
            SetupStep(
                number = 2,
                from = MaterialShapes.Clover4Leaf,
                to = MaterialShapes.Sunny,
                title = "Turn on alo Keyboard",
                done = setup.keyboardEnabled,
                action = "Open",
                onAction = activity::openKeyboardSettings,
            )
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun SetupStep(
    number: Int,
    from: RoundedPolygon,
    to: RoundedPolygon,
    title: String,
    done: Boolean,
    action: String,
    onAction: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Row(verticalAlignment = Alignment.CenterVertically) {
        YapMorphBadge(
            from = from,
            to = to,
            morphed = done,
            containerColor = if (done) colors.primary else colors.surface,
            size = 42.dp,
            rotateDegrees = 36f,
        ) {
            Text(
                if (done) "✓" else "$number",
                style = MaterialTheme.typography.titleMediumEmphasized,
                color = if (done) colors.onPrimary else colors.onSurface,
            )
        }
        Spacer(Modifier.size(12.dp))
        Text(title, style = MaterialTheme.typography.titleMedium, color = colors.onPrimaryContainer, modifier = Modifier.weight(1f))
        if (!done) {
            Button(onClick = onAction, shapes = ButtonDefaults.shapes()) { Text(action) }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StatsRow(wordsToday: Int, saved: Int, onOpenHistory: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        StatTile(
            value = "$wordsToday",
            label = "words today",
            icon = Icons.Rounded.GraphicEq,
            from = MaterialShapes.Sunny,
            to = MaterialShapes.SoftBurst,
            bg = colors.secondaryContainer,
            fg = colors.onSecondaryContainer,
            onClick = onOpenHistory,
            modifier = Modifier.weight(1f),
        )
        StatTile(
            value = "$saved",
            label = "saved",
            icon = Icons.Rounded.History,
            from = MaterialShapes.Cookie9Sided,
            to = MaterialShapes.Clover8Leaf,
            bg = colors.tertiaryContainer,
            fg = colors.onTertiaryContainer,
            onClick = onOpenHistory,
            modifier = Modifier.weight(1f),
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StatTile(
    value: String,
    label: String,
    icon: ImageVector,
    from: RoundedPolygon,
    to: RoundedPolygon,
    bg: Color,
    fg: Color,
    onClick: () -> Unit,
    modifier: Modifier,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val flows = LocalFinish.current.isFlowing
    val colors = MaterialTheme.colorScheme
    val ink = if (flows) colors.onSurface else fg
    Surface(
        onClick = onClick,
        interactionSource = interaction,
        modifier = modifier,
        shape = carved(28.dp),
        color = if (flows) colors.surfaceContainerLow else bg,
    ) {
        Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            YapMorphBadge(
                from = from,
                to = to,
                morphed = pressed,
                containerColor = if (flows) colors.primaryContainer else fg.copy(alpha = 0.16f),
                size = 42.dp,
                rotateDegrees = 24f,
            ) {
                Icon(icon, null, Modifier.size(19.dp), tint = if (flows) colors.primary else fg)
            }
            Spacer(Modifier.size(12.dp))
            Column {
                Text(value, style = MaterialTheme.typography.headlineMediumEmphasized, color = ink)
                Text(label, style = MaterialTheme.typography.labelMedium, color = ink.copy(alpha = 0.8f))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LatestCard(
    item: YapDictationItem,
    speaking: Boolean,
    paired: Boolean,
    onCopy: () -> Unit,
    onShare: () -> Unit,
    onSpeak: () -> Unit,
    onMac: () -> Unit,
    nanoReady: Boolean,
    rewriting: RewriteStyle?,
    onRewrite: (RewriteStyle) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = carved(32.dp),
        color = colors.surfaceContainerHigh,
    ) {
        Column(Modifier.padding(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                StatusPill(
                    icon = if (item.source == YapDictationSource.KEYBOARD) Icons.Rounded.Keyboard else Icons.Rounded.Mic,
                    label = item.source.displayLabel,
                    bg = colors.surfaceContainerHighest,
                    fg = colors.onSurfaceVariant,
                )
                if (item.polished) {
                    Spacer(Modifier.size(6.dp))
                    StatusPill(
                        icon = Icons.Rounded.AutoAwesome,
                        label = "Gemini Nano",
                        bg = colors.tertiaryContainer,
                        fg = colors.onTertiaryContainer,
                    )
                }
                Spacer(Modifier.weight(1f))
                Text(relativeTime(item.createdAtMillis), style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
            }
            Spacer(Modifier.height(12.dp))
            val latestFade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
            AnimatedContent(
                targetState = item.formattedText,
                transitionSpec = { fadeIn(latestFade) togetherWith fadeOut(latestFade) },
                label = "latestText",
            ) { text ->
                Text(text, style = MaterialTheme.typography.bodyLarge, color = colors.onSurface)
            }
            Spacer(Modifier.height(16.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                FilledTonalButton(onClick = onCopy, shapes = ButtonDefaults.shapes()) {
                    Icon(Icons.Rounded.ContentCopy, null, Modifier.size(18.dp))
                    Spacer(Modifier.size(6.dp))
                    Text("Copy")
                }
                FilledTonalIconButton(onClick = onShare, shapes = IconButtonDefaults.shapes()) {
                    Icon(Icons.Rounded.Share, "Share")
                }
                YapReadAloudIconButton(speaking = speaking, onClick = onSpeak)
                if (paired) {
                    FilledTonalIconButton(onClick = onMac, shapes = IconButtonDefaults.shapes()) {
                        Icon(Icons.Rounded.Laptop, "Paste on Mac")
                    }
                }
            }
            if (nanoReady) {
                Spacer(Modifier.height(10.dp))
                YapPolishSplitButton(
                    rewriting = rewriting,
                    onRewrite = onRewrite,
                )
            }
        }
    }
}

fun relativeTime(millis: Long): String {
    val diff = (System.currentTimeMillis() - millis).coerceAtLeast(0)
    return when {
        diff < 60_000 -> "just now"
        diff < 3_600_000 -> "${diff / 60_000}m ago"
        diff < 86_400_000 -> "${diff / 3_600_000}h ago"
        else -> "${diff / 86_400_000}d ago"
    }
}
