package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.FormatQuote
import androidx.compose.material.icons.rounded.QuestionMark
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.CatchUpKind
import com.yapdictate.android.core.CatchUpLine
import com.yapdictate.android.core.Reach
import com.yapdictate.android.core.Talk
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.core.YapQuickRecapEngine
import com.yapdictate.android.core.voice
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapReadAloudIconButton
import com.yapdictate.android.yap
import kotlinx.coroutines.launch

/** A talk to be caught up on, as it was when you asked, and how much of it. */
internal data class Asked(val talk: Talk, val reach: Reach)

/** What a Catch-Up says, and who wrote it. */
private class Told(val title: String?, val lines: List<CatchUpLine>, val fromMillis: Long, val byNano: Boolean)

/**
 * What you missed, over the page it's about. It grows out of the Catch-Up button and goes back
 * there. What was said shows at once, and Gemini Nano's words take its place when they're ready.
 * Every line leads to where it was said.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun CatchUpPanel(
    activity: MainActivity,
    asked: Asked,
    voices: Map<String, VoiceLook>,
    bottom: Dp,
    top: Dp,
    onReach: (Reach) -> Unit,
    onLine: (String) -> Unit,
    onClosed: () -> Unit,
) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val flows = LocalFinish.current.isFlowing
    val ink = if (flows) colors.onSurface else colors.onPrimaryContainer
    val scope = rememberCoroutineScope()
    val settings by app.repository.settings.collectAsState()
    val nano by YapNano.status.collectAsState()
    val speaking by app.tts.isSpeaking.collectAsState()

    val read = remember(asked) { YapQuickRecapEngine.toRead(asked.talk.last(asked.reach)) }
    var told by remember(asked) { mutableStateOf(Told(null, YapQuickRecapEngine.quotes(read), read.firstOrNull()?.timestampMillis ?: asked.talk.startMillis, false)) }
    val asksNano = nano == NanoStatus.Ready && settings.aiCatchUp && !YapQuickRecapEngine.isThin(read)
    var writing by remember(asked) { mutableStateOf(asksNano) }
    LaunchedEffect(asked, asksNano) {
        writing = asksNano
        if (!asksNano) return@LaunchedEffect
        try {
            YapNano.catchUp(read)?.let {
                told = Told(it.title, it.lines, it.from.timestampMillis, true)
                app.haptics.play(YapHaptic.REVEAL)
            }
        } finally {
            writing = false
        }
    }

    val open = remember { Animatable(0f) }
    LaunchedEffect(Unit) { open.animateTo(1f, springy(dampingRatio = 0.78f, stiffness = 420f)) }
    fun close(then: () -> Unit = {}) {
        if (speaking) app.tts.stop()
        scope.launch {
            open.animateTo(0f, tween(170))
            onClosed()
            then()
        }
    }
    BackHandler { close() }

    val title = told.title ?: when (asked.reach) {
        Reach.ALL -> "What was said"
        else -> "The last ${asked.reach.window!!.minutes} minutes"
    }
    val span = timeSpan(told.fromMillis, asked.talk.endMillis)
    fun asText() = buildString {
        appendLine(title)
        told.lines.forEach { appendLine("• ${if (it.kind == CatchUpKind.POINT) "" else it.kind.label + ": "}${it.text}") }
        append(span)
    }

    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier.fillMaxSize().graphicsLayer { alpha = open.value.coerceIn(0f, 1f) * 0.72f }.background(colors.surface)
                .clickable(remember { MutableInteractionSource() }, null, onClickLabel = "Close Catch-Up") { close() }
        )
        Surface(
            shape = carved(36.dp), color = if (flows) colors.surfaceContainerLow else colors.primaryContainer, contentColor = ink, shadowElevation = 16.dp,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(start = 10.dp, end = 10.dp, top = top, bottom = bottom)
                .graphicsLayer {
                    // Out of the button at the bottom left.
                    transformOrigin = TransformOrigin(0.18f, 1f)
                    val t = open.value
                    scaleX = 0.25f + 0.75f * t
                    scaleY = 0.12f + 0.88f * t
                    alpha = (t * 2.2f).coerceIn(0f, 1f)
                }
                .semantics { paneTitle = "Catch-Up" }
        ) {
            Column(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 12.dp)) {
                Row(Modifier.padding(start = 24.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(span, Modifier.weight(1f), style = MaterialTheme.typography.labelLargeEmphasized, color = ink.copy(alpha = 0.75f))
                    IconButton(onClick = { close() }) { Icon(Icons.Rounded.Close, "Close") }
                }
                AnimatedContent(told, Modifier.weight(1f, fill = false), transitionSpec = { fadeIn(tween(260)) togetherWith fadeOut(tween(140)) }, label = "told") { now ->
                    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp)) {
                        Text(if (now === told) title else now.title.orEmpty(), style = MaterialTheme.typography.headlineMediumEmphasized)
                        Spacer(Modifier.size(16.dp))
                        now.lines.forEach { line -> Point(line, voices) { app.haptics.lightClick(); close { onLine(line.from.id) } } }
                        if (now.byNano && now.fromMillis > (read.firstOrNull()?.timestampMillis ?: 0)) {
                            Text(
                                "This was a long one. It covers everything from ${clock(now.fromMillis)} on.", Modifier.padding(top = 4.dp, bottom = 6.dp),
                                style = MaterialTheme.typography.bodySmall, color = ink.copy(alpha = 0.75f)
                            )
                        }
                    }
                }
                Row(Modifier.padding(start = 24.dp, end = 16.dp, top = 6.dp).heightIn(min = 46.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (writing) LoadingIndicator(Modifier.padding(end = 6.dp).size(28.dp), color = colors.primary)
                    Text(
                        if (writing) "Gemini Nano is writing it up" else if (told.byNano) "By Gemini Nano, on this phone" else "In their own words",
                        Modifier.weight(1f), style = MaterialTheme.typography.labelMedium, color = ink.copy(alpha = 0.75f)
                    )
                    YapReadAloudIconButton(speaking, onClick = { app.tts.toggleSpeak(asText()) }, enabled = told.lines.isNotEmpty())
                    val quiet = IconButtonDefaults.iconButtonColors(contentColor = ink)
                    IconButton(onClick = {
                        val text = told.lines.joinToString("\n") { "• ${it.text}" }
                        app.notes.put(YapNote(text = "$title\n$text", titled = true, paper = app.notes.nextPaper()))
                        app.haptics.play(YapHaptic.LANDED)
                        app.emit("Saved to Notes")
                    }, colors = quiet, enabled = told.lines.isNotEmpty()) { Icon(Icons.AutoMirrored.Rounded.StickyNote2, "Save to Notes", Modifier.size(20.dp)) }
                    IconButton(onClick = { app.copyToClipboard(asText()); app.emit("Catch-Up copied") }, colors = quiet, enabled = told.lines.isNotEmpty()) {
                        Icon(Icons.Rounded.ContentCopy, "Copy", Modifier.size(20.dp))
                    }
                }
                YapConnectedButtonGroup(
                    Reach.entries, asked.reach, { app.haptics.play(YapHaptic.DETENT); onReach(it) },
                    Modifier.padding(horizontal = 14.dp, vertical = 4.dp), itemHeight = 48.dp, contentPadding = PaddingValues(horizontal = 4.dp)
                ) { Text(it.label, style = MaterialTheme.typography.labelLargeEmphasized, maxLines = 1) }
            }
        }
    }
}

/** One line of it, on a shape that says what kind it is. */
@Composable
private fun Point(line: CatchUpLine, voices: Map<String, VoiceLook>, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val flows = LocalFinish.current.isFlowing
    val ink = if (flows) colors.onSurface else colors.onPrimaryContainer
    val (shape, icon) = when (line.kind) {
        CatchUpKind.DECISION -> 0 to Icons.Rounded.Check
        CatchUpKind.ACTION -> 5 to Icons.AutoMirrored.Rounded.ArrowForward
        CatchUpKind.QUESTION -> 4 to Icons.Rounded.QuestionMark
        CatchUpKind.POINT -> 11 to Icons.Rounded.FormatQuote
    }
    Row(
        Modifier.fillMaxWidth().clickable(remember { MutableInteractionSource() }, null, onClickLabel = "Show where it was said", onClick = onClick).padding(bottom = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        ShapeBadge(shape, if (flows) colors.primaryContainer else colors.onPrimaryContainer, 38.dp) { Icon(icon, null, Modifier.size(19.dp), tint = if (flows) colors.primary else colors.primaryContainer) }
        Column(Modifier.weight(1f)) {
            Text(line.text, style = MaterialTheme.typography.titleMedium)
            Row(Modifier.padding(top = 5.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                voices[line.from.voice]?.let { VoiceBadge(it, 18.dp) }
                Text(
                    listOfNotNull(line.kind.label.takeIf { line.kind != CatchUpKind.POINT }, line.from.speaker, clock(line.from.timestampMillis)).joinToString(" · "),
                    style = MaterialTheme.typography.labelMedium, color = ink.copy(alpha = 0.75f)
                )
            }
        }
    }
}
