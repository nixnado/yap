package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.paper
import com.yapdictate.android.ui.theme.carved
import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Forum
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.Found
import com.yapdictate.android.core.Hit
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.OneRoom
import com.yapdictate.android.core.SearchAll
import com.yapdictate.android.core.Searchable
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private val Found.icon: ImageVector
    get() = when (this) {
        Found.SAID -> Icons.Rounded.Hearing
        Found.DICTATED -> Icons.Rounded.Mic
        Found.NOTES -> Icons.AutoMirrored.Rounded.StickyNote2
        Found.PEOPLE -> Icons.Rounded.Forum
    }

/** Everything there is to search right now. Off the main thread: messages are read from sealed files. */
private suspend fun everything(app: YapApplication): List<Searchable> = withContext(Dispatchers.IO) {
    val settings = app.repository.settings.value
    if (settings.privacyLockEnabled) return@withContext emptyList()
    buildList {
        app.repository.who.value.named(OneRoom.of(app.repository.turns.value)).shown.forEach { add(Searchable(Found.SAID, it.id, it.text, it.timestampMillis, who = it.speaker)) }
        app.repository.history.value.forEach { add(Searchable(Found.DICTATED, it.id, it.formattedText, it.createdAtMillis)) }
        app.notes.notes.value.forEach { add(Searchable(Found.NOTES, it.id, it.text, it.updatedAtMillis, title = NoteText.title(it.text))) }
        if (settings.peopleChats) app.people.people.value.forEach { who ->
            app.people.messages(who.id).value.forEach { add(Searchable(Found.PEOPLE, who.id, it.text, it.atMillis, who = who.name)) }
        }
    }
}

/** One search over what Ambient heard, what you dictated, your notes and your messages. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun SearchScreen(activity: MainActivity, onClose: () -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    var query by rememberSaveable { mutableStateOf("") }
    var only by rememberSaveable { mutableStateOf<Found?>(null) }
    val field = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    BackHandler { if (only != null) only = null else onClose() }

    Surface(Modifier.fillMaxSize(), color = colors.surface) {
        Column(Modifier.fillMaxSize().paper().windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout).union(WindowInsets.ime))) {
            if (settings.privacyLockEnabled) {
                IconButton(onClose, Modifier.padding(8.dp)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Close search") }
                return@Column Quiet("Privacy Lock is on", "There's nothing to find until you turn it off in Settings.", lock = true)
            }
            val turns by app.repository.turns.collectAsState()
            val history by app.repository.history.collectAsState()
            val notes by app.notes.notes.collectAsState()
            val people by app.people.people.collectAsState()
            val all by produceState<List<Searchable>?>(null, turns, history, notes, people) { value = everything(app) }
            val found by produceState(emptyList(), all, query, only) {
                value = withContext(Dispatchers.Default) { SearchAll.search(query, all.orEmpty().asSequence(), System.currentTimeMillis(), only, each = if (only == null) 4 else 200) }
            }
            LaunchedEffect(Unit) { field.requestFocus() }

            TextField(
                query, { query = it },
                Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 8.dp).focusRequester(field),
                textStyle = MaterialTheme.typography.titleLarge,
                placeholder = { Text("Search everything", style = MaterialTheme.typography.titleLarge) },
                leadingIcon = { IconButton(onClose) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Close search") } },
                trailingIcon = { if (query.isNotEmpty()) IconButton({ app.haptics.keyTick(); query = "" }) { Icon(Icons.Rounded.Close, "Clear") } },
                singleLine = true, shape = CircleShape,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions { keyboard?.hide() },
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = colors.surfaceContainerHigh, unfocusedContainerColor = colors.surfaceContainerHigh,
                    focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent
                )
            )
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                (listOf<Found?>(null) + Found.entries.filter { it != Found.PEOPLE || settings.peopleChats }).forEach { where ->
                    Where(where, only == where) { app.haptics.keyTick(); only = where }
                }
            }

            if (query.isBlank() || found.isEmpty() && all != null) return@Column Nothing(query.isBlank(), Modifier.weight(1f))
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(start = 14.dp, end = 14.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                found.forEach { group ->
                    item(key = "h-${group.where}") {
                        Row(Modifier.fillMaxWidth().padding(start = 12.dp, top = 16.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(group.where.label, Modifier.weight(1f), style = MaterialTheme.typography.titleMediumEmphasized, color = colors.primary)
                            if (group.hits.size < group.total && only == null) Surface(
                                onClick = { app.haptics.lightClick(); keyboard?.hide(); only = group.where }, shape = CircleShape, color = colors.secondaryContainer, contentColor = colors.onSecondaryContainer
                            ) { Text("All ${group.total}", Modifier.padding(horizontal = 14.dp, vertical = 6.dp), style = MaterialTheme.typography.labelLargeEmphasized) }
                        }
                    }
                    itemsIndexed(group.hits, key = { i, hit -> "${group.where}-${hit.item.id}-${hit.item.atMillis}-$i" }) { i, hit ->
                        HitRow(hit, i, group.hits.size, Modifier.animateItem()) {
                            app.haptics.play(YapHaptic.THOCK)
                            keyboard?.hide()
                            activity.show(hit.item)
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Where(where: Found?, on: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val back by animateColorAsState(if (on) colors.primary else colors.surfaceContainerHigh, MaterialTheme.motionScheme.fastEffectsSpec(), label = "where")
    Surface(onClick, shape = if (on) CircleShape else carved(14.dp), color = back, contentColor = if (on) colors.onPrimary else colors.onSurface) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (where != null) Icon(where.icon, null, Modifier.size(18.dp))
            Text(where?.label?.substringBefore(" by") ?: "All", style = MaterialTheme.typography.labelLargeEmphasized)
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun HitRow(hit: Hit, index: Int, count: Int, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val (back, ink) = when (hit.item.where) {
        Found.SAID -> colors.primaryContainer to colors.onPrimaryContainer
        Found.DICTATED -> colors.secondaryContainer to colors.onSecondaryContainer
        Found.NOTES -> colors.tertiaryContainer to colors.onTertiaryContainer
        Found.PEOPLE -> colors.primary to colors.onPrimary
    }
    SegmentedListItem(
        onClick = onClick, shapes = ListItemDefaults.segmentedShapes(index, count), colors = yapSegmentedItemColors(), modifier = modifier,
        leadingContent = { Box(Modifier.size(40.dp).clip(carved(14.dp)).background(back), contentAlignment = Alignment.Center) { Icon(hit.item.where.icon, null, Modifier.size(20.dp), tint = ink) } },
        supportingContent = { Text(listOf(hit.item.who, timeOf(hit.item.atMillis)).filter { it.isNotEmpty() }.joinToString(" · "), maxLines = 1, overflow = TextOverflow.Ellipsis) }
    ) {
        Text(
            buildAnnotatedString {
                append(hit.shown)
                hit.marks.forEach { addStyle(SpanStyle(background = colors.tertiaryContainer, color = colors.onTertiaryContainer, fontWeight = FontWeight.Bold), it.first, minOf(it.last + 1, hit.shown.length)) }
            },
            style = MaterialTheme.typography.bodyLarge, maxLines = 4, overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun timeOf(millis: Long): String {
    val context = LocalContext.current
    return remember(millis) { android.text.format.DateUtils.getRelativeDateTimeString(context, millis, android.text.format.DateUtils.DAY_IN_MILLIS, 2 * android.text.format.DateUtils.DAY_IN_MILLIS, 0).toString() }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Nothing(blank: Boolean, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxWidth().padding(horizontal = 40.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Row(horizontalArrangement = Arrangement.spacedBy((-14).dp)) {
            val inks = listOf(colors.primaryContainer to colors.onPrimaryContainer, colors.secondaryContainer to colors.onSecondaryContainer, colors.tertiaryContainer to colors.onTertiaryContainer)
            Found.entries.take(3).forEachIndexed { i, where -> ShapeBadge(i * 3 + 2, inks[i].first, 72.dp) { Icon(where.icon, null, Modifier.size(28.dp), tint = inks[i].second) } }
        }
        Text(if (blank) "What are you looking for?" else "Nothing like that", Modifier.padding(top = 18.dp), style = MaterialTheme.typography.headlineSmallEmphasized, textAlign = TextAlign.Center)
        Text(
            if (blank) "What Ambient heard, what you dictated, your notes and your messages. It all stays on this phone." else "Try fewer words, or just how one begins.",
            Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, textAlign = TextAlign.Center
        )
    }
}
