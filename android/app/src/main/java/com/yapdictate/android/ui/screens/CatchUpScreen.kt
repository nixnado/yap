package com.yapdictate.android.ui.screens

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Science
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ContainedLoadingIndicator
import androidx.compose.material3.DropdownMenuGroup
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenuPopup
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SplitButtonDefaults
import androidx.compose.material3.SplitButtonLayout
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.YapCatchUpSummary
import com.yapdictate.android.core.YapCatchUpWindow
import com.yapdictate.android.core.YapMomentBookmark
import com.yapdictate.android.core.YapQuickRecapEngine
import com.yapdictate.android.core.YapSoundTag
import com.yapdictate.android.core.YapTranscriptTurn
import com.yapdictate.android.core.YapTurnSource
import com.yapdictate.android.service.YapAmbientService
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapActionPair
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.components.YapReadAloudIconButton
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import java.text.DateFormat
import java.util.Date

private enum class CatchUpMode(val label: String) { Summary("Summary"), Transcript("Transcript") }

private sealed interface TimelineItem {
    val timeMillis: Long
    data class Turn(val turn: YapTranscriptTurn) : TimelineItem {
        override val timeMillis: Long get() = turn.timestampMillis
    }
    data class Bookmark(val bookmark: YapMomentBookmark) : TimelineItem {
        override val timeMillis: Long get() = bookmark.timestampMillis
    }
}

private data class SpeakerStat(
    val name: String,
    val turnCount: Int,
    val key: String?,
)

private data class ParsedBullet(
    val tag: String?,
    val speaker: String?,
    val body: String,
)

private val taggedBulletRegex = Regex("""^(Decision|Action|Open Q)\s*\(([^)]+)\):\s*(.+)$""")
private val speakerBulletRegex = Regex("""^([^:]{1,28}):\s+(.+)$""")

private fun parseBullet(raw: String): ParsedBullet {
    taggedBulletRegex.matchEntire(raw)?.let { m ->
        return ParsedBullet(tag = m.groupValues[1], speaker = m.groupValues[2].trim(), body = m.groupValues[3].trim())
    }
    speakerBulletRegex.matchEntire(raw)?.let { m ->
        return ParsedBullet(tag = null, speaker = m.groupValues[1].trim(), body = m.groupValues[2].trim())
    }
    return ParsedBullet(tag = null, speaker = null, body = raw.trim())
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun CatchUpScreen(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val colors = MaterialTheme.colorScheme
    val settings by repo.settings.collectAsState()
    val turns by repo.turns.collectAsState()
    val bookmarks by repo.bookmarks.collectAsState()
    val listening by repo.isAmbientListening.collectAsState()
    val meetingStart by repo.activeMeetingStartedAt.collectAsState()
    val capturePaused by repo.isAmbientPaused.collectAsState()
    val liveText by repo.ambientLiveText.collectAsState()
    val liveLevel by repo.ambientAudioLevel.collectAsState()
    val speaking by app.tts.isSpeaking.collectAsState()
    val window = settings.defaultCatchUpWindow
    val room = LocalPageRoom.current
    val dir = LocalLayoutDirection.current
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()

    var viewMode by rememberSaveable { mutableStateOf(CatchUpMode.Summary) }
    var showAllSpeakers by remember { mutableStateOf(false) }
    var startMenuExpanded by remember { mutableStateOf(false) }
    var sharedSheetOpen by remember { mutableStateOf(false) }

    val extractive = remember(turns, window, settings.privacyLockEnabled) {
        YapQuickRecapEngine.summarize(turns, window, privacyLockEnabled = settings.privacyLockEnabled)
    }
    val nano by YapNano.status.collectAsState()
    var aiSummary by remember { mutableStateOf<YapCatchUpSummary?>(null) }
    var aiBusy by remember { mutableStateOf(false) }
    val aiKey = "${window.name}-${turns.size}-${turns.lastOrNull()?.id}-${settings.aiCatchUp}-${settings.privacyLockEnabled}-$nano"
    LaunchedEffect(aiKey) {
        aiSummary = null
        if (nano != NanoStatus.Ready || !settings.aiCatchUp || settings.privacyLockEnabled || extractive.isEmpty) return@LaunchedEffect
        delay(400)
        aiBusy = true
        try {
            aiSummary = YapNano.catchUp(turns, window)
            if (aiSummary != null) app.haptics.play(YapHaptic.REVEAL)
        } finally {
            aiBusy = false
        }
    }
    val summary = aiSummary ?: extractive

    val speakerStats = remember(turns, window, summary.speakers) {
        val cutoff = System.currentTimeMillis() - window.millis
        val windowTurns = turns.filter { it.timestampMillis >= cutoff }
        val byName = windowTurns.groupBy { it.speaker }
        summary.speakers.map { name ->
            val group = byName[name].orEmpty()
            SpeakerStat(
                name = name,
                turnCount = group.size,
                key = group.lastOrNull { it.speakerKey != null }?.speakerKey,
            )
        }.sortedWith(
            compareBy<SpeakerStat> { it.name.startsWith("Speaker ") }
                .thenByDescending { it.turnCount }
        )
    }

    var renaming by remember { mutableStateOf<Pair<String?, String>?>(null) }
    renaming?.let { (explicitKey, oldLabel) ->
        RenameSpeakerDialog(
            current = oldLabel,
            onDismiss = { renaming = null },
            onSave = { name ->
                val key = explicitKey ?: YapSpeakers.session.value.firstOrNull { it.label == oldLabel }?.key
                if (key != null) YapSpeakers.rename(key, name)
                repo.renameSpeaker(key, oldLabel, name)
                app.haptics.play(YapHaptic.LANDED)
                app.emit(if (key != null) "Got it — Yap will recognise $name's voice" else "Renamed to $name")
                renaming = null
            },
        )
    }

    if (sharedSheetOpen) {
        SharedMeetingSheet(activity) { sharedSheetOpen = false }
    }

    if (showAllSpeakers) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showAllSpeakers = false },
            sheetState = sheetState,
            containerColor = colors.surfaceContainerHigh,
        ) {
            Column(Modifier.fillMaxWidth().padding(bottom = 24.dp)) {
                Text(
                    "Voices in this window (${speakerStats.size})",
                    style = MaterialTheme.typography.titleLargeEmphasized,
                    color = colors.onSurface,
                    modifier = Modifier.padding(horizontal = 24.dp, vertical = 4.dp),
                )
                Text(
                    "Tap any voice to name it — Yap remembers named voices locally.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 24.dp, vertical = 4.dp),
                )
                Spacer(Modifier.height(10.dp))
                LazyColumn(
                    Modifier.fillMaxWidth().height(340.dp).padding(horizontal = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap),
                ) {
                    itemsIndexed(speakerStats, key = { _, it -> it.name }) { idx, stat ->
                        val (chipBg, chipFg) = speakerChipColors(stat.name)
                        SegmentedListItem(
                            onClick = {
                                showAllSpeakers = false
                                renaming = stat.key to stat.name
                            },
                            shapes = ListItemDefaults.segmentedShapes(idx, speakerStats.size),
                            colors = yapSegmentedItemColors(containerColor = colors.surfaceContainerLow),
                            leadingContent = {
                                Box(
                                    Modifier.size(36.dp).clip(CircleShape).background(chipBg),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        stat.name.firstOrNull()?.uppercaseChar()?.toString() ?: "?",
                                        style = MaterialTheme.typography.titleSmallEmphasized,
                                        color = chipFg,
                                    )
                                }
                            },
                            supportingContent = { Text("${stat.turnCount} turn${if (stat.turnCount == 1) "" else "s"}") },
                            trailingContent = {
                                Icon(Icons.Rounded.Edit, "Rename", Modifier.size(18.dp), tint = colors.onSurfaceVariant)
                            },
                        ) { Text(stat.name, style = MaterialTheme.typography.titleSmallEmphasized) }
                    }
                }
            }
        }
    }

    val timeline = remember(turns, bookmarks) {
        (turns.map { TimelineItem.Turn(it) } + bookmarks.map { TimelineItem.Bookmark(it) })
            .sortedByDescending { it.timeMillis }
    }

    fun startCapture(meeting: Boolean) {
        if (settings.privacyLockEnabled) {
            app.emit("Turn off Privacy Lock in Settings first")
        } else {
            activity.requestNotifications()
            YapAmbientService.start(activity, meeting = meeting)
        }
    }

    Column(
        Modifier
            .fillMaxSize()
            .nestedScroll(scrollBehavior.nestedScrollConnection)
    ) {
        LargeFlexibleTopAppBar(
            title = { Text("Catch-Up") },
            subtitle = { Text("Ambient & meeting notes, on-device.") },
            actions = {
                if (listening) {
                    Row(
                        Modifier
                            .padding(end = 12.dp)
                            .clip(CircleShape)
                            .background(colors.primaryContainer)
                            .padding(horizontal = 11.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.size(7.dp).clip(CircleShape).background(colors.primary))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            if (capturePaused) "Paused · face down" else if (meetingStart != null) "Meeting live" else "Listening",
                            style = MaterialTheme.typography.labelMediumEmphasized,
                            color = colors.onPrimaryContainer,
                        )
                    }
                }
            },
            windowInsets = WindowInsets(top = room.calculateTopPadding()),
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = colors.surface,
                scrolledContainerColor = colors.surfaceContainer,
            ),
            scrollBehavior = scrollBehavior,
        )

        Column(
            Modifier
                .fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(
                    start = room.calculateStartPadding(dir) + 18.dp,
                    end = room.calculateEndPadding(dir) + 18.dp,
                    top = 6.dp,
                    bottom = room.calculateBottomPadding() + 24.dp,
                )
        ) {
            val cardBg by animateColorAsState(
                targetValue = if (listening) colors.primaryContainer else colors.surfaceContainerHigh,
                animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
                label = "captureCardBg",
            )
            Surface(
                shape = RoundedCornerShape(30.dp),
                color = cardBg,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(Modifier.padding(16.dp)) {
                    if (listening) {
                        YapActionPair(
                            leadingLabel = "Stop capture",
                            leadingIcon = Icons.Rounded.Stop,
                            onLeading = { YapAmbientService.stop(activity) },
                            trailingLabel = "Mark",
                            trailingIcon = Icons.Rounded.BookmarkAdd,
                            onTrailing = {
                                repo.addBookmark()
                                app.haptics.lightClick()
                                app.emit("Moment bookmarked")
                            },
                            trailingPrimary = false,
                            leadingWeight = 1.45f,
                            trailingWeight = 1f,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    } else {
                        val chevronRot by animateFloatAsState(
                            targetValue = if (startMenuExpanded) 180f else 0f,
                            animationSpec = MaterialTheme.motionScheme.fastSpatialSpec(),
                            label = "startMenuChevron",
                        )
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
                            SplitButtonLayout(
                                leadingButton = {
                                    SplitButtonDefaults.LeadingButton(
                                        onClick = { startCapture(meeting = false) },
                                    ) {
                                        Icon(Icons.Rounded.Hearing, null, Modifier.size(SplitButtonDefaults.LeadingIconSize))
                                        Spacer(Modifier.width(8.dp))
                                        Text("Start listening", style = MaterialTheme.typography.labelLargeEmphasized)
                                    }
                                },
                                trailingButton = {
                                    SplitButtonDefaults.TrailingButton(
                                        checked = startMenuExpanded,
                                        onCheckedChange = { startMenuExpanded = it },
                                    ) {
                                        Icon(
                                            Icons.Rounded.KeyboardArrowDown,
                                            contentDescription = "Capture modes",
                                            modifier = Modifier
                                                .size(SplitButtonDefaults.TrailingIconSize)
                                                .graphicsLayer { rotationZ = chevronRot },
                                        )
                                    }
                                },
                            )
                            DropdownMenuPopup(
                                expanded = startMenuExpanded,
                                onDismissRequest = { startMenuExpanded = false },
                            ) {
                                DropdownMenuGroup(
                                    shapes = MenuDefaults.groupShape(0, 1),
                                    containerColor = MenuDefaults.groupVibrantContainerColor,
                                ) {
                                    DropdownMenuItem(
                                        onClick = {
                                            startMenuExpanded = false
                                            startCapture(meeting = true)
                                        },
                                        text = { Text("Start meeting", style = MaterialTheme.typography.labelLargeEmphasized) },
                                        leadingIcon = { Icon(Icons.Rounded.Groups, null, Modifier.size(18.dp)) },
                                        shape = MenuDefaults.itemShape(0, 3).shape,
                                        colors = MenuDefaults.itemVibrantColors(),
                                    )
                                    DropdownMenuItem(
                                        onClick = {
                                            startMenuExpanded = false
                                            sharedSheetOpen = true
                                        },
                                        text = { Text("Share with another phone", style = MaterialTheme.typography.labelLarge) },
                                        leadingIcon = { Icon(Icons.Rounded.Smartphone, null, Modifier.size(18.dp)) },
                                        shape = MenuDefaults.itemShape(1, 3).shape,
                                        colors = MenuDefaults.itemVibrantColors(),
                                    )
                                    if (turns.isEmpty()) {
                                        DropdownMenuItem(
                                            onClick = {
                                                startMenuExpanded = false
                                                repo.seedSampleConversation()
                                            },
                                            text = { Text("Load sample conversation", style = MaterialTheme.typography.labelLarge) },
                                            leadingIcon = { Icon(Icons.Rounded.Science, null, Modifier.size(18.dp)) },
                                            shape = MenuDefaults.itemShape(2, 3).shape,
                                            colors = MenuDefaults.itemVibrantColors(),
                                        )
                                    } else {
                                        DropdownMenuItem(
                                            onClick = {
                                                startMenuExpanded = false
                                                repo.clearTimeline()
                                            },
                                            text = { Text("Clear timeline (${turns.size})", style = MaterialTheme.typography.labelLarge) },
                                            leadingIcon = { Icon(Icons.Rounded.DeleteOutline, null, Modifier.size(18.dp)) },
                                            shape = MenuDefaults.itemShape(2, 3).shape,
                                            colors = MenuDefaults.itemVibrantColors(),
                                        )
                                    }
                                }
                            }
                        }
                    }

                    SharedMeetingRow(activity)

                    AnimatedVisibility(
                        visible = listening,
                        enter = expandVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                        exit = shrinkVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
                    ) {
                        val liveAmp by animateFloatAsState(
                            targetValue = if (capturePaused) 0f else (0.35f + liveLevel * 0.65f).coerceIn(0f, 1f),
                            animationSpec = MaterialTheme.motionScheme.fastSpatialSpec(),
                            label = "ambientWaveAmp",
                        )
                        Column {
                            Spacer(Modifier.height(12.dp))
                            LinearWavyProgressIndicator(
                                progress = { 1f },
                                color = colors.primary,
                                trackColor = colors.onPrimaryContainer.copy(alpha = 0.14f),
                                amplitude = { liveAmp },
                                wavelength = 24.dp,
                                stopSize = 0.dp,
                                modifier = Modifier.fillMaxWidth().height(12.dp),
                            )
                            if (liveText.isNotBlank() && !capturePaused) {
                                Spacer(Modifier.height(8.dp))
                                Text(
                                    "…$liveText",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.onPrimaryContainer,
                                    maxLines = 2,
                                )
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(14.dp))

            // Real ButtonGroup Summary | Transcript switch with squish physics
            YapConnectedButtonGroup(
                items = CatchUpMode.entries,
                selected = viewMode,
                onSelect = { m ->
                    app.haptics.keyTick()
                    viewMode = m
                },
            ) { mode ->
                Text(
                    if (mode == CatchUpMode.Transcript && turns.isNotEmpty()) "Transcript (${turns.size})" else mode.label,
                    style = MaterialTheme.typography.titleSmallEmphasized,
                )
            }

            Spacer(Modifier.height(14.dp))

            val modeFade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
            AnimatedContent(
                targetState = viewMode,
                transitionSpec = { fadeIn(modeFade) togetherWith fadeOut(modeFade) },
                label = "catchUpMode",
            ) { mode ->
                if (mode == CatchUpMode.Summary) {
                    Column {
                        // Real ButtonGroup 5 / 10 / 15 minute window selector
                        YapConnectedButtonGroup(
                            items = YapCatchUpWindow.entries,
                            selected = window,
                            onSelect = { w ->
                                app.haptics.lightClick()
                                repo.updateSettings { it.copy(defaultCatchUpWindow = w) }
                            },
                            itemHeight = 44.dp,
                        ) { w ->
                            Text(w.displayTitle, style = MaterialTheme.typography.labelLargeEmphasized)
                        }

                        Spacer(Modifier.height(14.dp))

                        Surface(shape = RoundedCornerShape(30.dp), color = colors.surfaceContainerHigh, modifier = Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(20.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    if (aiBusy) {
                                        ContainedLoadingIndicator(Modifier.size(44.dp))
                                    } else {
                                        YapMorphBadge(
                                            from = MaterialShapes.SoftBurst,
                                            to = MaterialShapes.Sunny,
                                            morphed = listening,
                                            containerColor = colors.primaryContainer,
                                            size = 44.dp,
                                            rotateDegrees = 32f,
                                        ) {
                                            Icon(
                                                if (summary.isPrivacyLocked) Icons.Rounded.Lock else Icons.Rounded.Groups,
                                                null,
                                                Modifier.size(20.dp),
                                                tint = colors.onPrimaryContainer,
                                            )
                                        }
                                    }
                                    Spacer(Modifier.width(12.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            text = when {
                                                summary.isPrivacyLocked -> "Privacy Lock active"
                                                summary.isEmpty -> "Quiet last ${window.displayTitle}"
                                                else -> "${summary.turnCount} turns · ${summary.speakerCount} voice${if (summary.speakerCount == 1) "" else "s"}"
                                            },
                                            style = MaterialTheme.typography.titleMediumEmphasized,
                                            color = colors.onSurface,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Text(
                                                summary.timeSpanDescription,
                                                style = MaterialTheme.typography.labelMedium,
                                                color = colors.onSurfaceVariant,
                                            )
                                            if (!summary.isPrivacyLocked && !summary.isEmpty) {
                                                Text(" · ", style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
                                                Text(
                                                    if (aiBusy) "Summarizing…" else if (aiSummary != null) "\u2728 Gemini Nano" else "On-device",
                                                    style = MaterialTheme.typography.labelMediumEmphasized,
                                                    color = if (aiBusy || aiSummary != null) colors.primary else colors.onSurfaceVariant,
                                                )
                                            }
                                        }
                                    }
                                }

                                if (speakerStats.isNotEmpty()) {
                                    Spacer(Modifier.height(14.dp))
                                    val shownSpeakers = speakerStats.take(3)
                                    val hiddenCount = (speakerStats.size - shownSpeakers.size).coerceAtLeast(0)
                                    Row(
                                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        shownSpeakers.forEach { stat ->
                                            CompactSpeakerPill(
                                                name = stat.name,
                                                onClick = { renaming = stat.key to stat.name },
                                            )
                                        }
                                        if (hiddenCount > 0) {
                                            Box(
                                                Modifier
                                                    .clip(RoundedCornerShape(50))
                                                    .background(colors.secondaryContainer)
                                                    .clickable { showAllSpeakers = true }
                                                    .padding(horizontal = 11.dp, vertical = 6.dp)
                                            ) {
                                                Text(
                                                    "+$hiddenCount more",
                                                    style = MaterialTheme.typography.labelMediumEmphasized,
                                                    color = colors.onSecondaryContainer,
                                                )
                                            }
                                        }
                                    }
                                }

                                Spacer(Modifier.height(16.dp))

                                if (summary.bullets.isEmpty()) {
                                    Text(
                                        if (summary.isPrivacyLocked) "Turn off Privacy Lock in Settings to see summaries."
                                        else "Nothing captured in the last ${window.displayTitle}. Tap Start listening above, or sync from your Mac.",
                                        style = MaterialTheme.typography.bodyLarge,
                                        color = colors.onSurfaceVariant,
                                    )
                                } else {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        summary.bullets.forEachIndexed { idx, raw ->
                                            if (idx > 0) {
                                                HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.35f))
                                            }
                                            EditorialBullet(raw)
                                        }
                                    }
                                }

                                Spacer(Modifier.height(18.dp))
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                    YapReadAloudIconButton(
                                        speaking = speaking,
                                        enabled = !summary.isEmpty,
                                        onClick = { app.tts.toggleSpeak(summary.shareableText) },
                                    )
                                    Text(
                                        if (speaking) "Reading aloud…" else "Read aloud",
                                        style = MaterialTheme.typography.labelLargeEmphasized,
                                        color = if (summary.isEmpty) colors.onSurfaceVariant.copy(alpha = 0.5f) else colors.onSurface,
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .clickable(enabled = !summary.isEmpty) { app.tts.toggleSpeak(summary.shareableText) }
                                            .padding(horizontal = 6.dp, vertical = 4.dp),
                                    )
                                    Spacer(Modifier.weight(1f))
                                    FilledTonalIconButton(
                                        onClick = {
                                            app.copyToClipboard(summary.shareableText)
                                            app.emit("Catch-Up copied")
                                        },
                                        enabled = !summary.isEmpty,
                                        shapes = IconButtonDefaults.shapes(),
                                    ) { Icon(Icons.Rounded.ContentCopy, "Copy") }
                                }
                            }
                        }
                    }
                } else {
                    if (timeline.isEmpty()) {
                        Surface(shape = RoundedCornerShape(30.dp), color = colors.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
                            Column(
                                Modifier.fillMaxWidth().padding(28.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text("No transcript yet", style = MaterialTheme.typography.titleMediumEmphasized, color = colors.onSurface)
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    "Start listening above to see speaker-labeled turns arrive live.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.onSurfaceVariant,
                                )
                            }
                        }
                    } else {
                        val visibleItems = remember(timeline) { timeline.take(80) }
                        Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                            visibleItems.forEachIndexed { idx, entry ->
                                when (entry) {
                                    is TimelineItem.Bookmark -> BookmarkRow(entry.bookmark, idx, visibleItems.size)
                                    is TimelineItem.Turn -> TranscriptTurnRow(
                                        turn = entry.turn,
                                        index = idx,
                                        count = visibleItems.size,
                                        onRenameSpeaker = { renaming = entry.turn.speakerKey to entry.turn.speaker },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactSpeakerPill(name: String, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val unnamed = name.startsWith("Speaker ")
    Row(
        Modifier
            .clip(RoundedCornerShape(50))
            .background(colors.surfaceContainerHighest)
            .clickable(onClick = onClick)
            .padding(start = 6.dp, end = 10.dp, top = 5.dp, bottom = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val (dotBg, dotFg) = speakerChipColors(name)
        Box(
            Modifier.size(20.dp).clip(CircleShape).background(dotBg),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                name.firstOrNull()?.uppercaseChar()?.toString() ?: "?",
                style = MaterialTheme.typography.labelSmall,
                color = dotFg,
            )
        }
        Spacer(Modifier.width(6.dp))
        Text(
            name,
            style = MaterialTheme.typography.labelMedium,
            color = colors.onSurface,
            maxLines = 1,
        )
        if (unnamed) {
            Spacer(Modifier.width(4.dp))
            Icon(Icons.Rounded.Edit, "Rename", Modifier.size(12.dp), tint = colors.onSurfaceVariant)
        }
    }
}

@Composable
private fun EditorialBullet(raw: String) {
    val colors = MaterialTheme.colorScheme
    val parsed = remember(raw) { parseBullet(raw) }
    val tagColors: Pair<Color, Color>? = when (parsed.tag) {
        "Decision" -> colors.primaryContainer to colors.onPrimaryContainer
        "Action" -> colors.secondaryContainer to colors.onSecondaryContainer
        "Open Q" -> colors.tertiaryContainer to colors.onTertiaryContainer
        else -> null
    }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        if (parsed.tag != null || parsed.speaker != null) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (parsed.tag != null && tagColors != null) {
                    Text(
                        if (parsed.tag == "Open Q") "Question" else parsed.tag,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = tagColors.second,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(tagColors.first)
                            .padding(horizontal = 7.dp, vertical = 2.dp),
                    )
                }
                if (parsed.speaker != null) {
                    Text(
                        parsed.speaker,
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSurfaceVariant,
                    )
                }
            }
        }
        Text(
            parsed.body,
            style = MaterialTheme.typography.bodyLarge,
            color = colors.onSurface,
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun TranscriptTurnRow(turn: YapTranscriptTurn, index: Int, count: Int, onRenameSpeaker: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val time = remember(turn.timestampMillis) {
        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(turn.timestampMillis))
    }
    SegmentedListItem(
        shapes = ListItemDefaults.segmentedShapes(index = index, count = count),
        colors = yapSegmentedItemColors(),
    ) {
        Column(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CompactSpeakerPill(name = turn.speaker, onClick = onRenameSpeaker)
                Spacer(Modifier.weight(1f))
                Text(
                    "${if (turn.source == YapTurnSource.MEETING) "Meeting" else "Ambient"} · $time",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.onSurfaceVariant,
                )
            }
            Spacer(Modifier.height(8.dp))
            Text(turn.text, style = MaterialTheme.typography.bodyLarge, color = colors.onSurface)
            if (turn.soundTags.isNotEmpty()) {
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    turn.soundTags.forEach { tag ->
                        val (bg, fg) = when (tag) {
                            YapSoundTag.DECISION -> colors.primaryContainer to colors.onPrimaryContainer
                            YapSoundTag.ACTION_ITEM -> colors.secondaryContainer to colors.onSecondaryContainer
                            YapSoundTag.QUESTION -> colors.tertiaryContainer to colors.onTertiaryContainer
                            YapSoundTag.FOCUS -> colors.surfaceContainerHighest to colors.onSurfaceVariant
                        }
                        Text(
                            tag.label,
                            style = MaterialTheme.typography.labelSmall,
                            color = fg,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(bg)
                                .padding(horizontal = 7.dp, vertical = 2.dp),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun BookmarkRow(bookmark: YapMomentBookmark, index: Int, count: Int) {
    val colors = MaterialTheme.colorScheme
    val time = remember(bookmark.timestampMillis) {
        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(bookmark.timestampMillis))
    }
    SegmentedListItem(
        shapes = ListItemDefaults.segmentedShapes(index = index, count = count),
        colors = yapSegmentedItemColors(containerColor = colors.secondaryContainer.copy(alpha = 0.65f)),
        leadingContent = {
            Icon(Icons.Rounded.Bookmark, null, Modifier.size(18.dp), tint = colors.onSecondaryContainer)
        },
        trailingContent = {
            Text(time, style = MaterialTheme.typography.labelSmall, color = colors.onSecondaryContainer.copy(alpha = 0.8f))
        },
    ) {
        Text(
            "Moment marked · ${bookmark.offsetLabel}",
            style = MaterialTheme.typography.labelLargeEmphasized,
            color = colors.onSecondaryContainer,
        )
    }
}

@Composable
private fun speakerChipColors(speaker: String): Pair<Color, Color> {
    val c = MaterialTheme.colorScheme
    return when (Math.abs(speaker.lowercase().hashCode()) % 3) {
        0 -> c.primaryContainer to c.onPrimaryContainer
        1 -> c.secondaryContainer to c.onSecondaryContainer
        else -> c.tertiaryContainer to c.onTertiaryContainer
    }
}

@Composable
private fun RenameSpeakerDialog(current: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var name by remember { mutableStateOf(if (current.startsWith("Speaker ")) "" else current) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Who is $current?") },
        text = {
            Column {
                Text(
                    "Yap learns this voice and labels it automatically from now on.",
                    style = MaterialTheme.typography.bodyMedium,
                )
                Spacer(Modifier.height(12.dp))
                OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true)
            }
        },
        confirmButton = {
            TextButton(onClick = { onSave(name.trim()) }, enabled = name.isNotBlank()) { Text("Save") }
        },
        dismissButton = {
            TextButton(onClick = { onSave("You") }) { Text("That's me") }
        },
    )
}
