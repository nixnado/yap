package com.yapdictate.android.ime

import android.text.format.DateUtils
import android.view.inputmethod.EditorInfo
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.InterceptPlatformTextInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.PlatformTextInputInterceptor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.answerThrough
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.appName
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlin.math.abs

/** Room kept over the keyboard for a conversation: its bubbles, and the bar you write in. */
internal val ChatSpace = 500.dp
/** This long without a word, and the next one says when it was. */
private const val PAUSE_MS = 60 * 60_000L
/** About as much as fits in the bar without scrolling. */
private const val LONG = 120

/**
 * What you and [YapInputMethodService.person] have said, floating over whatever app you're in. The
 * bubbles have nothing behind them. What you write goes in a bar that's part of the keyboard, over
 * its suggestions, and out through the chat app's own notification.
 *
 * Drawn behind the keyboard, which the bar comes up out of. [bottom] is where the keyboard begins.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun ChatOver(ime: YapInputMethodService, bottom: Dp, curve: Float, sides: PaddingValues) {
    val who = ime.person?.takeIf(ime::canChat)
    LaunchedEffect(who == null) { if (who == null) ime.chatGone() }
    if (who == null) return
    val density = LocalDensity.current
    val rise = remember { Animatable(0f) }
    LaunchedEffect(Unit) { rise.animateTo(1f, spring(dampingRatio = 0.76f, stiffness = 460f)) }
    LaunchedEffect(ime.chatLeaving) {
        if (!ime.chatLeaving) return@LaunchedEffect
        rise.animateTo(0f, tween(150))
        ime.chatGone()
    }
    var bar by remember { mutableIntStateOf(0) }
    var bubbles by remember { mutableIntStateOf(0) }
    // Everything over the bubbles is still the app's to be touched.
    LaunchedEffect(bar, bubbles) { ime.chatReaches(bar + bubbles) }
    // Something to tell you, for a moment.
    var word by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(word) { if (word != null) { delay(3_600); word = null } }

    Box(Modifier.fillMaxWidth().height(bottom)) {
        // Slide along everybody, and it's each one's conversation in turn.
        val shown = ime.dressedFor?.takeIf(ime::canChat) ?: who
        Bubbles(ime, shown, word, onTall = { bubbles = it }, Modifier.fillMaxSize().padding(sides).padding(bottom = with(density) { bar.toDp() }).graphicsLayer {
            alpha = (rise.value * 1.4f).coerceIn(0f, 1f)
            translationY = (1f - rise.value).coerceAtLeast(0f) * 36.dp.toPx()
        })
        CompositionLocalProvider(LocalWindowInfo provides Focused) {
            val keys = remember(ime) {
                PlatformTextInputInterceptor { request, _ ->
                    val info = EditorInfo()
                    val connection = request.createInputConnection(info)
                    ime.writeInNote(connection, info)
                    try {
                        awaitCancellation()
                    } finally {
                        ime.leaveNote(connection)
                    }
                }
            }
            InterceptPlatformTextInput(keys) {
                MessageBar(
                    ime, who, curve, sides, onWord = { word = it },
                    Modifier.align(Alignment.BottomCenter).onSizeChanged { bar = it.height }.graphicsLayer { translationY = (1f - rise.value) * size.height }
                )
            }
        }
    }
}

// ---------- the bubbles ----------

@Composable
private fun Bubbles(ime: YapInputMethodService, who: YapPerson, word: String?, onTall: (Int) -> Unit, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    val messages by remember(who.id) { ime.yap.people.messages(who.id) }.collectAsState()
    val list = remember(who.id) { LazyListState() }
    val since = remember(who.id) { System.currentTimeMillis() }
    val apps = remember(messages) { messages.distinctBy { it.app }.size > 1 }
    LaunchedEffect(messages.size) { if (messages.isNotEmpty() && list.firstVisibleItemIndex < 3) list.animateScrollToItem(0) }
    LaunchedEffect(list) {
        snapshotFlow {
            val now = list.layoutInfo
            minOf(now.viewportSize.height, now.visibleItemsInfo.sumOf { it.size } + now.beforeContentPadding + now.afterContentPadding)
        }.distinctUntilChanged().collect { onTall(it) }
    }
    LazyColumn(
        modifier
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                drawContent()
                // Where there's more above, it thins out into the app instead of being cut through.
                val edge = if (list.canScrollForward) minOf(56.dp.toPx(), size.height * 0.16f) else 0f
                if (edge > 0f) drawRect(Brush.verticalGradient(listOf(Color.Transparent, Color.Black), endY = edge), size = Size(size.width, edge), blendMode = BlendMode.DstIn)
            },
        list, reverseLayout = true, contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 30.dp, bottom = 12.dp)
    ) {
        item(key = "word") {
            val say = word ?: if (messages.isEmpty()) "What ${who.name} writes from now on shows up here" else null
            if (say != null) Pill(say, Modifier.fillMaxWidth().padding(top = 8.dp))
        }
        itemsIndexed(messages.asReversed(), key = { i, m -> "${m.atMillis}-${m.app}-${m.mine}-${messages.size - i}" }) { i, m ->
            val before = messages.getOrNull(messages.size - 2 - i)
            val paused = before == null || m.atMillis - before.atMillis > PAUSE_MS
            // One after another as it opens, and each new one as it comes. Not the old ones you scroll up to.
            val pop = remember { Animatable(if (System.currentTimeMillis() - since < 500 || m.atMillis >= since) 0f else 1f) }
            LaunchedEffect(Unit) {
                if (pop.value == 1f) return@LaunchedEffect
                if (m.atMillis < since) delay(minOf(i, 9) * 32L)
                pop.animateTo(1f, spring(dampingRatio = 0.62f, stiffness = 480f))
            }
            Column(Modifier.animateItem(fadeInSpec = null, fadeOutSpec = null)) {
                if (paused) Pill(whenSaid(m.atMillis), Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp))
                Bubble(
                    m, first = paused || before!!.mine != m.mine || before.app != m.app, showApp = apps,
                    Modifier.graphicsLayer {
                        val p = pop.value
                        transformOrigin = TransformOrigin(if (m.mine) 1f else 0f, 1f)
                        scaleX = 0.5f + 0.5f * p
                        scaleY = scaleX
                        translationY = (1f - p) * 28.dp.toPx()
                        alpha = (p * 2f).coerceIn(0f, 1f)
                    }
                )
            }
        }
    }
}

private fun whenSaid(at: Long): String {
    val time = java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(java.util.Date(at))
    if (DateUtils.isToday(at)) return time
    val week = System.currentTimeMillis() - at < 6 * DateUtils.DAY_IN_MILLIS
    return java.text.SimpleDateFormat(if (week) "EEEE" else "d MMMM", java.util.Locale.getDefault()).format(java.util.Date(at)) + ", " + time
}

@Composable
private fun Pill(text: String, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Box(modifier, contentAlignment = Alignment.Center) {
        Surface(shape = RoundedCornerShape(14.dp), color = colors.inverseSurface, contentColor = colors.inverseOnSurface, shadowElevation = 4.dp) {
            Text(text, Modifier.padding(horizontal = 12.dp, vertical = 5.dp), style = MaterialTheme.typography.labelMedium)
        }
    }
}

@Composable
private fun Bubble(m: YapMessage, first: Boolean, showApp: Boolean, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    val shape = if (m.mine) RoundedCornerShape(22.dp, if (first) 22.dp else 7.dp, 7.dp, 22.dp) else RoundedCornerShape(if (first) 22.dp else 7.dp, 22.dp, 22.dp, 7.dp)
    Row(
        modifier.fillMaxWidth().padding(top = if (first) 8.dp else 3.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, if (m.mine) Alignment.End else Alignment.Start), verticalAlignment = Alignment.Bottom
    ) {
        if (showApp && !m.mine) Box(Modifier.width(20.dp)) { if (first) AppIcon(m.app, 20.dp) }
        Surface(
            Modifier.widthIn(max = 280.dp), shape, if (m.mine) colors.primary else colors.surfaceContainerHighest, if (m.mine) colors.onPrimary else colors.onSurface, shadowElevation = 6.dp
        ) { Text(m.text, Modifier.padding(horizontal = 15.dp, vertical = 9.dp), style = MaterialTheme.typography.bodyLarge) }
        if (showApp && m.mine) Box(Modifier.width(20.dp)) { if (first) AppIcon(m.app, 20.dp) }
    }
}

// ---------- the bar ----------

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MessageBar(ime: YapInputMethodService, who: YapPerson, curve: Float, sides: PaddingValues, onWord: (String) -> Unit, modifier: Modifier) {
    val app = ime.yap
    val colors = MaterialTheme.colorScheme
    val news by app.chats.news.collectAsState()
    val messages by remember(who.id) { app.people.messages(who.id) }.collectAsState()
    var picked by remember(who.id) { mutableStateOf<ChatLink?>(null) }
    val chat = remember(news, messages.lastOrNull()?.app, picked, who.chats) { answerThrough(who.chats, messages, picked, app.chats::canReply) } ?: return
    val direct = remember(news, chat) { app.chats.canReply(chat) }
    val name = appName(ime, chat.app)
    val draft = remember(who.id) { ime.draftFor(who.id) }
    val ready = draft.text.isNotBlank()
    val focus = remember(who.id) { FocusRequester() }
    LaunchedEffect(who.id) {
        runCatching { focus.requestFocus() }
        snapshotFlow { draft.selection to draft.text.length }.collect { (at, _) -> ime.onNoteCursor(at.min, at.max) }
    }
    LaunchedEffect(chat, direct) { if (!direct && messages.isNotEmpty()) onWord("Send opens $name. Once ${who.name} writes there, you can answer from here.") }

    fun send() {
        when (ime.sendInChat(who, chat)) {
            YapInputMethodService.Sent.YES, YapInputMethodService.Sent.NOTHING -> Unit
            YapInputMethodService.Sent.REFUSED -> onWord("$name didn't take it. Send again to open the chat.")
            YapInputMethodService.Sent.IN_APP -> Unit
        }
    }

    Row(
        modifier
            .fillMaxWidth()
            .drawBehind {
                // On under the keyboard's own corners, so the two are one.
                val round = (EdgeRadius * curve.coerceIn(0f, 1.25f)).toPx()
                drawRoundRect(colors.surfaceContainer, size = Size(size.width, size.height + EdgeRadius.toPx() * 2), cornerRadius = CornerRadius(round))
                outwardCurve(colors.surfaceContainer, EdgeRadius.toPx() * (-curve).coerceIn(0f, 1f))
            }
            // Pulled down, it goes back where it came from. It gets to see the finger before the text
            // does, which would take the pull for itself; only a long message has a use for one.
            .pointerInput(who.id) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    if (draft.text.length > LONG) return@awaitEachGesture
                    var pulling = false
                    while (true) {
                        val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed) { if (pulling) change.consume(); break }
                        val moved = change.position - down.position
                        if (!pulling && moved.getDistance() > viewConfiguration.touchSlop) {
                            if (moved.y < abs(moved.x) * 1.4f) break
                            pulling = true
                        }
                        if (!pulling) continue
                        change.consume()
                        if (moved.y > 30.dp.toPx()) { ime.closeChat(); break }
                    }
                }
            }
            .padding(sides).padding(start = 6.dp, end = 8.dp, top = 9.dp, bottom = 2.dp),
        verticalAlignment = Alignment.Bottom
    ) {
        Box(
            Modifier.size(44.dp).clip(CircleShape).clickable(enabled = who.chats.size > 1, onClickLabel = "Send through another app") {
                app.haptics.play(YapHaptic.DETENT)
                picked = who.chats[(who.chats.indexOf(chat) + 1) % who.chats.size]
            },
            contentAlignment = Alignment.Center
        ) {
            AnimatedContent(chat.app, transitionSpec = { (scaleIn(spring(0.55f, 700f), 0.4f) + fadeIn()) togetherWith (scaleOut(targetScale = 0.4f) + fadeOut()) }, label = "app") { AppIcon(it, 28.dp) }
        }
        BasicTextField(
            state = draft,
            modifier = Modifier.weight(1f).padding(horizontal = 4.dp).heightIn(min = 44.dp).focusRequester(focus),
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, autoCorrectEnabled = true),
            lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 4),
            decorator = { field ->
                Box(Modifier.background(colors.surfaceContainerHighest, RoundedCornerShape(22.dp)).padding(horizontal = 16.dp, vertical = 10.dp), contentAlignment = Alignment.CenterStart) {
                    if (draft.text.isEmpty()) Text("Message ${who.name}", style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    field()
                }
            }
        )
        val on by animateColorAsState(if (ready) colors.primary else colors.surfaceContainerHighest, tween(140), label = "send")
        Box(
            Modifier.size(44.dp).clickable(remember { MutableInteractionSource() }, null, enabled = ready || !direct, role = Role.Button, onClick = ::send),
            contentAlignment = Alignment.Center
        ) {
            YapMorphBadge(from = MaterialShapes.Circle, to = MaterialShapes.Cookie9Sided, morphed = ready, containerColor = on, size = 44.dp, rotateDegrees = 40f) {
                Icon(
                    if (direct) Icons.AutoMirrored.Rounded.Send else Icons.AutoMirrored.Rounded.OpenInNew, if (direct) "Send through $name" else "Open $name",
                    Modifier.size(20.dp), tint = if (ready) colors.onPrimary else colors.onSurfaceVariant
                )
            }
        }
    }
}
