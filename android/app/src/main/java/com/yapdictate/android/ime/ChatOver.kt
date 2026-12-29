package com.yapdictate.android.ime

import com.yapdictate.android.core.key
import com.yapdictate.android.people.UnderIt
import com.yapdictate.android.people.slant
import com.yapdictate.android.people.Preview
import com.yapdictate.android.people.Answered
import com.yapdictate.android.people.isAnEvent
import com.yapdictate.android.people.rememberDoing
import com.yapdictate.android.people.Unpictured
import com.yapdictate.android.people.rememberTalk
import com.yapdictate.android.service.NearNotice
import com.yapdictate.android.core.isId
import com.yapdictate.android.ui.theme.springy
import androidx.compose.ui.graphics.luminance
import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.translate
import com.yapdictate.android.ui.theme.carved
import kotlinx.coroutines.launch
import com.yapdictate.android.people.rememberAsks
import com.yapdictate.android.people.litUp
import com.yapdictate.android.core.AskKind
import androidx.compose.runtime.rememberCoroutineScope
import android.text.format.DateUtils
import android.view.inputmethod.EditorInfo
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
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
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ControlCamera
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.PhotoCamera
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
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.gestures.Ear
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.LiftToHear
import com.yapdictate.android.people.Saying
import com.yapdictate.android.people.PersonFace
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
/** This many of the last messages are in sight anyway. */
private const val IN_VIEW = 4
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
    LaunchedEffect(ime.chatLeaving) {
        if (!ime.chatLeaving) {
            rise.animateTo(1f, springy(dampingRatio = 0.76f, stiffness = 460f))
            return@LaunchedEffect
        }
        rise.animateTo(0f, tween(if (ime.hiding) 190 else 150))
        if (!ime.hiding) ime.chatGone()
    }
    // It gives way as you swipe back, and is there again if you think better of it.
    val lean by animateFloatAsState(ime.leaning, spring(stiffness = 900f), label = "lean")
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
            alpha = (rise.value * 1.4f).coerceIn(0f, 1f) * (1f - 0.35f * lean)
            translationY = (1f - rise.value).coerceAtLeast(0f) * 36.dp.toPx() + lean * 30.dp.toPx()
            transformOrigin = TransformOrigin(0.5f, 1f)
            scaleX = 1f - 0.06f * lean
            scaleY = scaleX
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
                    Modifier.align(Alignment.BottomCenter).onSizeChanged { bar = it.height }.graphicsLayer { translationY = (1f - rise.value * (1f - 0.3f * lean)) * size.height }
                )
            }
        }
    }
}

// ---------- the bubbles ----------

@Composable
private fun Bubbles(ime: YapInputMethodService, who: YapPerson, word: String?, onTall: (Int) -> Unit, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    val messages = rememberTalk(ime.yap, who.id)
    val nearby by ime.yap.near.chats.collectAsState()
    Unpictured(ime.window?.window, messages.any { it.near != null } && nearby[who.ids.firstOrNull()?.key?.let(ime.yap.near::idOf)]?.allowsScreenshots != true)
    val doing = rememberDoing(ime.yap, who)
    val list = remember(who.id) { LazyListState() }
    val since = remember(who.id) { System.currentTimeMillis() }
    val apps = remember(messages) { messages.distinctBy { it.app }.size > 1 }
    val settings by ime.yap.repository.settings.collectAsState()
    val look = settings.look
    val canLift = settings.raiseToTalk && ime.hasMicPermission() && ime.yap.earVoice.isPossible
    val asks by rememberAsks(who.id, messages, who.settled)
    // The last few are in front of you already.
    val open = remember(asks, messages) { messages.takeLast(IN_VIEW).toHashSet().let { near -> asks.filter { it.kind == AskKind.ASKED && !it.answered && it.from !in near } } }
    val scope = rememberCoroutineScope()
    /** The one you've been taken to. */
    var lit by remember(who.id) { mutableStateOf<YapMessage?>(null) }
    LaunchedEffect(lit) { if (lit != null) { delay(1_600); lit = null } }
    // Only slid over isn't read.
    var fresh by remember(who.id) { mutableStateOf<List<YapMessage>>(emptyList()) }
    LaunchedEffect(messages, who.id == ime.person?.id, ime.ear.phase) {
        if (who.id != ime.person?.id || ime.chatLeaving) return@LaunchedEffect
        // What went from alo to alo isn't read out: that would leave it on the phone as sound.
        val others = messages.filter { it.near == null }
        ime.yap.fresh.opened(who, others)
        ime.yap.people.seen(who.id)
        who.ids.firstOrNull()?.let { ime.yap.near.read(it.key); NearNotice.clear(ime, ime.yap.near.idOf(it.key)) }
        fresh = ime.yap.fresh.of(who.id, others)
        // Ready by the time it's at your ear.
        if (fresh.isNotEmpty() && canLift) ime.yap.earVoice.prepare(fresh.map { it.text })
    }
    LaunchedEffect(messages.size, ime.ear.phase is Ear.Going) { if (messages.isNotEmpty() && list.firstVisibleItemIndex < 3) list.animateScrollToItem(0) }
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
        if (who.id == ime.person?.id) item(key = "saying") { Saying(ime.ear) }
        item(key = "word") {
            val say = word ?: doing ?: if (messages.isEmpty()) "What ${who.name} writes from now on shows up here" else null
            if (say != null) Pill(say, Modifier.fillMaxWidth().padding(top = 8.dp))
            else if (canLift && fresh.isNotEmpty() && ime.ear.phase == Ear.Quiet) LiftToHear(fresh.size, Modifier.padding(top = 8.dp))
            else open.firstOrNull()?.let { ask ->
                Pill(if (open.size > 1) "${open.size} to answer: ${ask.text}" else "To answer: ${ask.text}", Modifier.fillMaxWidth().padding(top = 8.dp)) {
                    ime.yap.haptics.lightClick()
                    // The pill itself is the first.
                    scope.launch { list.animateScrollToItem((messages.size - messages.indexOf(ask.from)).coerceAtLeast(0)); lit = ask.from }
                }
            }
        }
        itemsIndexed(messages.asReversed(), key = { i, m -> "${m.atMillis}-${m.app}-${m.mine}-${messages.size - i}" }) { i, m ->
            val before = messages.getOrNull(messages.size - 2 - i)
            val next = messages.getOrNull(messages.size - i)
            val moved = apps && before?.app != m.app
            val paused = before == null || m.atMillis - before.atMillis > PAUSE_MS
            // One after another as it opens, and each new one as it comes. Not the old ones you scroll up to.
            val pop = remember { Animatable(if (System.currentTimeMillis() - since < 500 || m.atMillis >= since) 0f else 1f) }
            LaunchedEffect(Unit) {
                if (pop.value == 1f) return@LaunchedEffect
                if (m.atMillis < since) delay(minOf(i, 9) * 32L)
                pop.animateTo(1f, springy(dampingRatio = 0.62f, stiffness = 480f))
            }
            Column(Modifier.animateItem(fadeInSpec = null, fadeOutSpec = null)) {
                // Where you went on in another app, it says which.
                if (paused || moved) Pill(
                    listOfNotNull(whenSaid(m.atMillis).takeIf { paused }, appName(ime, m.app).takeIf { moved }).joinToString(" · "), Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp)
                )
                if (m.isAnEvent) Pill(m.text, Modifier.fillMaxWidth().padding(vertical = 6.dp))
                else Bubble(
                    ime, m, isNewest = i == 0 || messages.drop(messages.size - i).none { it.mine && it.near != null }, first = paused || before!!.mine != m.mine || before.app != m.app,
                    last = next == null || next.mine != m.mine || next.app != m.app || next.atMillis - m.atMillis > PAUSE_MS, who, look,
                    Modifier.litUp(lit != null && lit?.key == m.key && lit?.near?.id == m.near?.id).graphicsLayer {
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
private fun Pill(text: String, modifier: Modifier, onClick: (() -> Unit)? = null) {
    val colors = MaterialTheme.colorScheme
    Box(modifier, contentAlignment = Alignment.Center) {
        Surface(shape = carved(14.dp), color = colors.inverseSurface, contentColor = colors.inverseOnSurface, shadowElevation = 4.dp) {
            Text(
                text, (if (onClick == null) Modifier else Modifier.clickable(onClickLabel = "Show it", onClick = onClick)).padding(horizontal = 12.dp, vertical = if (onClick == null) 5.dp else 9.dp),
                style = MaterialTheme.typography.labelMedium, maxLines = if (onClick == null) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun Bubble(ime: YapInputMethodService, m: YapMessage, isNewest: Boolean, first: Boolean, last: Boolean, who: YapPerson, look: YapLook, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    val shape = if (m.mine) carved(22.dp, if (first) 22.dp else 7.dp, 7.dp, 22.dp) else carved(if (first) 22.dp else 7.dp, 22.dp, 22.dp, 7.dp)
    Row(
        modifier.fillMaxWidth().padding(top = if (first) 8.dp else 3.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, if (m.mine) Alignment.End else Alignment.Start), verticalAlignment = Alignment.Bottom
    ) {
        // Beside the last of what they wrote, like somebody saying it.
        if (!m.mine) Box(Modifier.width(30.dp)) { if (last) PersonFace(who, look, m.app, 30.dp) }
        Column(horizontalAlignment = if (m.mine) Alignment.End else Alignment.Start) { Surface(
            Modifier.widthIn(max = 280.dp), shape, if (m.mine) colors.primary else if (LocalFinish.current.isFlowing && colors.surface.luminance() > 0.5f) colors.surfaceContainer else colors.surfaceContainerHighest, if (m.mine) colors.onPrimary else colors.onSurface, shadowElevation = 6.dp
        ) {
            Column(Modifier.padding(horizontal = 15.dp, vertical = 9.dp)) { Answered(m, who.name); Preview(m); Text(m.text, style = MaterialTheme.typography.bodyLarge, fontStyle = m.slant) }
        }
            UnderIt(ime.yap, m, who, isNewest)
        }
    }
}

// ---------- the bar ----------

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MessageBar(ime: YapInputMethodService, who: YapPerson, curve: Float, sides: PaddingValues, onWord: (String) -> Unit, modifier: Modifier) {
    val app = ime.yap
    val colors = MaterialTheme.colorScheme
    val news by app.chats.news.collectAsState()
    val messages = rememberTalk(app, who.id)
    val here by app.repository.settings.collectAsState()
    val ways = who.ways(here.nearChats)
    var picked by remember(who.id) { mutableStateOf<ChatLink?>(null) }
    val chat = remember(news, messages.lastOrNull()?.app, picked, ways) { answerThrough(ways, messages, picked, app.chats::canReply) } ?: return
    val direct = remember(news, chat) { app.chats.canReply(chat) }
    LaunchedEffect(picked) { ime.earHost.picked = picked }
    val name = appName(ime, chat.app)
    val draft = remember(who.id) { ime.draftFor(who.id) }
    val ready = draft.text.isNotBlank()
    val focus = remember(who.id) { FocusRequester() }
    LaunchedEffect(who.id) {
        runCatching { focus.requestFocus() }
        snapshotFlow { draft.selection to draft.text.length }.collect { (at, _) -> ime.onNoteCursor(at.min, at.max) }
    }
    LaunchedEffect(chat, direct) {
        if (chat.isId) { if (picked != null && !app.near.isNear(chat.key)) onWord("It waits until ${who.name} is on the same Wi-Fi") }
        else if (!direct && messages.isNotEmpty()) onWord(
            if (app.chats.neverReplies(chat)) "$name has no reply button on ${who.name}'s messages, so Send opens it"
            else "Send opens $name. Once ${who.name} writes there, you can answer from here."
        )
    }

    val edge = boardShape(curve)
    val flows = LocalFinish.current.isFlowing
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
                translate { drawOutline(edge.createOutline(Size(size.width, size.height + EdgeRadius.toPx() * 2), layoutDirection, this), colors.surfaceContainer) }
                outwardCurve(colors.surfaceContainer, EdgeRadius.toPx() * (-curve).coerceIn(0f, 1f), flows = flows)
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
            .gleam(curve)
            .padding(sides).padding(start = 6.dp, end = 8.dp, top = 9.dp, bottom = 2.dp),
        verticalAlignment = Alignment.Bottom
    ) {
        Box(
            Modifier.size(44.dp).clip(CircleShape).clickable(enabled = ways.size > 1, onClickLabel = "Send through another app") {
                app.haptics.play(YapHaptic.DETENT)
                picked = ways[(ways.indexOf(chat) + 1) % ways.size]
            },
            contentAlignment = Alignment.Center
        ) {
            AnimatedContent(chat.app, transitionSpec = { (scaleIn(springy(0.55f, 700f), 0.4f) + fadeIn()) togetherWith (scaleOut(targetScale = 0.4f) + fadeOut()) }, label = "app") { AppIcon(it, 28.dp) }
        }
        BasicTextField(
            state = draft,
            modifier = Modifier.weight(1f).padding(horizontal = 4.dp).heightIn(min = 44.dp).focusRequester(focus),
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, autoCorrectEnabled = true),
            lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 4),
            decorator = { field ->
                Box(Modifier.background(colors.surfaceContainerHighest, carved(22.dp)), contentAlignment = Alignment.CenterStart) {
                    Box(Modifier.padding(start = 16.dp, end = if (draft.text.isEmpty() && !chat.isId) 44.dp else 16.dp, top = 10.dp, bottom = 10.dp), contentAlignment = Alignment.CenterStart) {
                        if (draft.text.isEmpty()) Text("Message ${who.name}", style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        field()
                    }
                    // Pictures don't go from alo to alo yet.
                    if (draft.text.isEmpty() && !chat.isId) Box(Modifier.align(Alignment.CenterEnd).size(44.dp).clip(CircleShape).clickable(role = Role.Button, onClick = ime::openCamera), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.PhotoCamera, "Camera", Modifier.size(22.dp), tint = colors.onSurfaceVariant)
                    }
                }
            }
        )
        val asked = messages.lastOrNull()?.takeIf { !it.mine }?.text
        val settings by app.repository.settings.collectAsState()
        val answering = ime.tricks.reply
        // What the pad says is in the bar as well, as you'd send it.
        LaunchedEffect(answering?.text) { if (answering != null && answering.inChat && answering.from?.id == who.id) draft.edit { replace(0, length, answering.text) } }
        if (settings.tricks.replyPad && asked != null && (draft.text.isEmpty() || answering != null)) Box(
            Modifier.size(44.dp).clip(CircleShape).clickable(onClickLabel = "Answer with one finger") {
                if (answering != null) ime.tricks.closeReply() else ime.tricks.answer(asked, who, inChat = true)
            },
            contentAlignment = Alignment.Center
        ) { Icon(if (answering != null) Icons.Rounded.Keyboard else Icons.Rounded.ControlCamera, if (answering != null) "Back to keys" else "Reply Pad", Modifier.size(24.dp), tint = colors.primary) }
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
