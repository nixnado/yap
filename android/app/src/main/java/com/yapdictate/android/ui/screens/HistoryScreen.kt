package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.components.belowBar
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.components.PageBar
import com.yapdictate.android.ui.components.folds
import com.yapdictate.android.ui.components.underBar
import android.content.Intent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SearchBarDefaults
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.material3.rememberSwipeToDismissBoxState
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.RewriteStyle
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.SyncActivity
import com.yapdictate.android.core.YapDictationItem
import com.yapdictate.android.core.YapDictationSource
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.components.YapPolishSplitButton
import com.yapdictate.android.ui.components.YapReadAloudIconButton
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.widget.YapWidgets
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Calendar
import java.util.Date

private enum class HistoryFilter(val label: String) {
    ALL("All"),
    KEYBOARD("Keys"),
    APP("alo"),
    MAC("Mac"),
    POLISHED("AI"),
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun HistoryScreen(activity: MainActivity, snackbar: SnackbarHostState? = null) {
    val app = activity.yap
    if (app.repository.settings.collectAsState().value.privacyLockEnabled) return Quiet("Privacy Lock is on", "You can still dictate. What you've said is hidden until you turn it off in Settings.", lock = true)
    val colors = MaterialTheme.colorScheme
    val history by app.repository.history.collectAsState()
    val sync by app.repository.syncState.collectAsState()
    val syncActivity by app.syncClient.activity.collectAsState()
    val speaking by app.tts.isSpeaking.collectAsState()
    val nano by YapNano.status.collectAsState()
    val scope = rememberCoroutineScope()
    val room = LocalPageRoom.current
    val dir = LocalLayoutDirection.current
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    val pullState = rememberPullToRefreshState()

    var query by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf(HistoryFilter.ALL) }
    var expandedId by remember { mutableStateOf<String?>(null) }
    var rewritingKey by remember { mutableStateOf<String?>(null) }
    var refreshing by remember { mutableStateOf(false) }

    val filtered = remember(history, query, filter) {
        history.filter { item ->
            val matchesQuery = query.isBlank() || item.formattedText.contains(query, ignoreCase = true)
            val matchesFilter = when (filter) {
                HistoryFilter.ALL -> true
                HistoryFilter.KEYBOARD -> item.source == YapDictationSource.KEYBOARD
                HistoryFilter.APP -> item.source == YapDictationSource.APP || item.source == YapDictationSource.WIDGET || item.source == YapDictationSource.TILE
                HistoryFilter.MAC -> item.source == YapDictationSource.MAC
                HistoryFilter.POLISHED -> item.polished
            }
            matchesQuery && matchesFilter
        }
    }
    val grouped = remember(filtered) { filtered.groupBy { dayLabel(it.createdAtMillis) } }
    val list = rememberLazyListState()
    // Led here by a search: that one, open, wherever it is.
    LaunchedEffect(activity.openDictation) {
        val id = activity.openDictation ?: return@LaunchedEffect
        activity.openDictation = null
        query = ""
        filter = HistoryFilter.ALL
        expandedId = id
        var at = 1
        for (items in history.groupBy { dayLabel(it.createdAtMillis) }.values) {
            val i = items.indexOfFirst { it.id == id }
            if (i >= 0) { list.scrollToItem(at + i); break }
            at += items.size + 1
        }
    }
    val wordsToday = remember(history) { YapWidgets.wordsToday(history) }
    val flows = LocalFinish.current.isFlowing

    Column(
        Modifier
            .fillMaxSize()
            .folds(scrollBehavior)
    ) {
        PageBar(
            "History", scrollBehavior,
            count = if (query.isBlank() && filter == HistoryFilter.ALL) "${history.size} saved · $wordsToday words today".takeIf { !flows || history.isNotEmpty() }
            else "${filtered.size} match${if (filtered.size == 1) "" else "es"}"
        )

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
                    modifier = Modifier.align(Alignment.TopCenter),
                )
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                Modifier.fillMaxSize().underBar().imePadding(), list,
                contentPadding = PaddingValues(
                    start = room.calculateStartPadding(dir) + 16.dp,
                    end = room.calculateEndPadding(dir) + 16.dp,
                    top = belowBar(6.dp),
                    bottom = room.calculateBottomPadding() + 18.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap),
            ) {
                if (flows && history.isEmpty()) item(key = "first") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        FirstWords()
                        Offer(Icons.Rounded.Mic, "Say something", "Everything you say is kept here, from the app, the keyboard and your widgets.") { app.haptics.lightClick(); activity.showTalk() }
                    }
                } else item(key = "controls") {
                    Column(Modifier.padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Surface(
                            shape = CircleShape,
                            color = colors.surfaceContainerHigh,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            SearchBarDefaults.InputField(
                                query = query,
                                onQueryChange = { query = it },
                                onSearch = {},
                                expanded = false,
                                onExpandedChange = {},
                                placeholder = { Text("Search what you said") },
                                leadingIcon = { Icon(Icons.Rounded.Search, null) },
                                trailingIcon = {
                                    if (query.isNotEmpty()) {
                                        IconButton(onClick = { query = "" }) {
                                            Icon(Icons.Rounded.Close, "Clear search")
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        YapConnectedButtonGroup(
                            items = HistoryFilter.entries,
                            selected = filter,
                            onSelect = { f ->
                                app.haptics.keyTick()
                                filter = f
                            },
                            itemHeight = 42.dp,
                            contentPadding = PaddingValues(horizontal = 4.dp),
                        ) { f ->
                            Text(f.label, style = MaterialTheme.typography.labelMediumEmphasized, maxLines = 1)
                        }
                    }
                }

                if (filtered.isEmpty() && !(flows && history.isEmpty())) {
                    item(key = "empty") {
                        Column(
                            Modifier.fillMaxWidth().padding(top = if (flows) 20.dp else 56.dp, start = 24.dp, end = 24.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            YapMorphBadge(
                                from = MaterialShapes.Ghostish,
                                to = MaterialShapes.Cookie9Sided,
                                morphed = query.isNotBlank() || filter != HistoryFilter.ALL,
                                containerColor = colors.secondaryContainer,
                                size = 124.dp,
                            ) {
                                Icon(Icons.Rounded.Mic, null, Modifier.size(44.dp), tint = colors.onSecondaryContainer)
                            }
                            Spacer(Modifier.height(20.dp))
                            Text(
                                if (query.isBlank() && filter == HistoryFilter.ALL) "Nothing here yet" else "No matches",
                                style = MaterialTheme.typography.headlineSmallEmphasized,
                                color = colors.onSurface,
                            )
                            Spacer(Modifier.height(4.dp))
                            Text(
                                "Every dictation from the app, keyboard and widgets lands here.",
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.onSurfaceVariant,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                }

                grouped.forEach { (day, items) ->
                    item(key = "h-$day") {
                        Text(
                            day,
                            style = MaterialTheme.typography.titleSmallEmphasized,
                            color = colors.primary,
                            modifier = Modifier.padding(start = 12.dp, top = 14.dp, bottom = 6.dp),
                        )
                    }
                    itemsIndexed(items, key = { _, it -> it.id }) { index, item ->
                        HistoryRow(
                            item = item,
                            index = index,
                            count = items.size,
                            expanded = expandedId == item.id,
                            paired = sync.isPaired,
                            speaking = speaking,
                            nanoReady = nano == NanoStatus.Ready,
                            rewritingStyle = if (rewritingKey?.startsWith(item.id) == true) {
                                RewriteStyle.entries.firstOrNull { rewritingKey == "${item.id}-${it.name}" }
                            } else null,
                            modifier = Modifier.animateItem(),
                            onToggleExpand = {
                                app.haptics.keyTick()
                                expandedId = if (expandedId == item.id) null else item.id
                            },
                            onCopy = {
                                app.copyToClipboard(item.formattedText)
                                app.haptics.lightClick()
                                app.emit("Copied")
                            },
                            onShare = {
                                activity.startActivity(
                                    Intent.createChooser(
                                        Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, item.formattedText),
                                        null,
                                    )
                                )
                            },
                            onSpeak = { app.tts.toggleSpeak(item.formattedText) },
                            onMac = {
                                app.scope.launch {
                                    app.syncClient.pasteToMac(item)
                                        .onSuccess { app.emit(if (it.pasted) "Pasted on your Mac" else "Copied on your Mac") }
                                        .onFailure { app.emit(it.message ?: "Couldn't reach your Mac") }
                                }
                            },
                            onRewrite = { style ->
                                if (rewritingKey == null) {
                                    rewritingKey = "${item.id}-${style.name}"
                                    app.scope.launch {
                                        val done = app.rewriteDictation(item.id, style)
                                        rewritingKey = null
                                        app.emit(if (done != null) "${style.label} version copied" else "Gemini Nano couldn't rewrite that")
                                    }
                                }
                            },
                            onDelete = {
                                app.repository.deleteDictation(item.id)
                                app.haptics.lightClick()
                                if (snackbar != null) {
                                    scope.launch {
                                        val res = snackbar.showSnackbar(
                                            message = "Dictation deleted",
                                            actionLabel = "Undo",
                                            duration = SnackbarDuration.Short,
                                        )
                                        if (res == SnackbarResult.ActionPerformed) {
                                            app.repository.restoreDictation(item)
                                        }
                                    }
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun HistoryRow(
    item: YapDictationItem,
    index: Int,
    count: Int,
    expanded: Boolean,
    paired: Boolean,
    speaking: Boolean,
    nanoReady: Boolean,
    rewritingStyle: RewriteStyle?,
    modifier: Modifier,
    onToggleExpand: () -> Unit,
    onCopy: () -> Unit,
    onShare: () -> Unit,
    onSpeak: () -> Unit,
    onMac: () -> Unit,
    onRewrite: (RewriteStyle) -> Unit,
    onDelete: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val dismiss = rememberSwipeToDismissBoxState()
    val segShapes = ListItemDefaults.segmentedShapes(index = index, count = count)
    val rowBg by animateColorAsState(
        targetValue = if (expanded) colors.surfaceContainerHigh else colors.surfaceContainerLow,
        animationSpec = MaterialTheme.motionScheme.fastEffectsSpec(),
        label = "histRowBg",
    )

    SwipeToDismissBox(
        state = dismiss,
        modifier = modifier,
        enableDismissFromStartToEnd = false,
        onDismiss = { if (it == SwipeToDismissBoxValue.EndToStart) onDelete() },
        backgroundContent = {
            val bg by animateColorAsState(
                targetValue = if (dismiss.targetValue == SwipeToDismissBoxValue.EndToStart) colors.errorContainer else colors.surfaceContainer,
                animationSpec = MaterialTheme.motionScheme.fastEffectsSpec(),
                label = "swipeBg",
            )
            Box(
                Modifier.fillMaxSize().clip(segShapes.shape).background(bg).padding(horizontal = 24.dp),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Icon(Icons.Rounded.Delete, "Delete", tint = colors.onErrorContainer)
            }
        },
    ) {
        SegmentedListItem(
            onClick = onToggleExpand,
            shapes = segShapes,
            colors = yapSegmentedItemColors(containerColor = rowBg),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    Text(
                        item.formattedText,
                        style = MaterialTheme.typography.bodyLarge,
                        color = colors.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(6.dp))
                    IconButton(onClick = onCopy, modifier = Modifier.size(34.dp)) {
                        Icon(Icons.Rounded.ContentCopy, "Copy", Modifier.size(18.dp), tint = colors.onSurfaceVariant)
                    }
                }
                Spacer(Modifier.height(6.dp))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        item.source.displayLabel,
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSecondaryContainer,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(colors.secondaryContainer)
                            .padding(horizontal = 8.dp, vertical = 2.dp),
                    )
                    if (item.polished) {
                        Text(
                            "\u2728 Polished",
                            style = MaterialTheme.typography.labelMedium,
                            color = colors.onTertiaryContainer,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .background(colors.tertiaryContainer)
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        )
                    }
                    Text(
                        "${DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(item.createdAtMillis))} · ${item.wordCount}w",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.onSurfaceVariant,
                    )
                }

                AnimatedVisibility(
                    visible = expanded,
                    enter = expandVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                    exit = shrinkVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
                ) {
                    Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            FilledTonalButton(onClick = onCopy, shapes = ButtonDefaults.shapes()) {
                                Icon(Icons.Rounded.ContentCopy, null, Modifier.size(16.dp))
                                Spacer(Modifier.width(6.dp))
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
                            YapPolishSplitButton(
                                rewriting = rewritingStyle,
                                onRewrite = onRewrite,
                            )
                        }
                    }
                }
            }
        }
    }
}

private fun dayLabel(millis: Long): String {
    val day = Calendar.getInstance().apply { timeInMillis = millis }
    val today = Calendar.getInstance()
    val sameYear = day.get(Calendar.YEAR) == today.get(Calendar.YEAR)
    val dayDiff = today.get(Calendar.DAY_OF_YEAR) - day.get(Calendar.DAY_OF_YEAR)
    return when {
        sameYear && dayDiff == 0 -> "Today"
        sameYear && dayDiff == 1 -> "Yesterday"
        else -> DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(millis))
    }
}
