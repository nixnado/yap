package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Mood
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.people.PersonBadge
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.roundToInt

/** What the bar offers before you type: three either side of the microphone. */
internal enum class DockTool(val label: String, val icon: ImageVector) {
    Emoji("Emoji", Icons.Rounded.Mood),
    Clipboard("Clipboard", Icons.Rounded.ContentPaste),
    Notes("Notes", Icons.AutoMirrored.Rounded.StickyNote2),
    People("People", Icons.Rounded.Group),
    CatchUp("Catch-Up", Icons.Rounded.AutoAwesome),
    Settings("Settings", Icons.Rounded.Tune),
    /** In place of Settings while there are suggestions to go back to. */
    Words("Back to words", Icons.Rounded.ChevronLeft),
}

private const val SLOTS = 7
private const val MIC = SLOTS / 2
private val OffBar = 40.dp
/** From the microphone to the camera, for a finger. */
private val SWIPE = 40.dp
/** How long to hold the emoji button for your favourites, or People for everyone. */
internal const val HOLD_FOR_RIBBON_MS = 260L

/** The tool's name, over the bar at [x] in root coordinates. */
data class DockLabel(val text: String, val x: Float)

/** Where a finger is on the bar, shared with the microphone so it swells along with the rest. */
@Stable
internal class DockTouch {
    var x by mutableFloatStateOf(0f)
    var slot by mutableIntStateOf(-1)
}

/**
 * Tap a tool, or slide along the bar and let go on one: they swell under the finger, with their
 * names over it. Every slot is as wide as the others, so the row rests level over the keys with
 * the microphone, which is drawn by the toolbar, in the middle.
 */
@Composable
internal fun Dock(
    ime: YapInputMethodService,
    touch: DockTouch,
    hasWords: Boolean,
    onWords: () -> Unit,
    onLabel: (DockLabel?) -> Unit,
    ribbon: EmojiRibbon,
    people: PeopleRibbon,
) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val tools = remember(hasWords) {
        listOf(
            DockTool.Emoji, DockTool.Clipboard, DockTool.Notes, null,
            DockTool.People, DockTool.CatchUp, if (hasWords) DockTool.Words else DockTool.Settings
        )
    }
    // They come out from behind the microphone each time the bar does.
    val land = remember { Animatable(0f) }
    LaunchedEffect(ime.timesShown) {
        land.snapTo(0f)
        land.animateTo(1f, tween(460, easing = LinearEasing))
    }
    val lift = remember { Animatable(0f) }
    var origin by remember { mutableStateOf(Offset.Zero) }
    var width by remember { mutableIntStateOf(1) }
    val shown by rememberUpdatedState(tools)
    val back by rememberUpdatedState(onWords)
    fun rowOf(slot: Int): HeldRow? = when (shown.getOrNull(slot)) {
        DockTool.Emoji -> ribbon
        DockTool.People -> people.takeIf { ime.everyone.isNotEmpty() }
        else -> null
    }

    fun use(slot: Int) {
        when (shown.getOrNull(slot)) {
            DockTool.Emoji -> ime.toggleDrawer(KeyboardDrawer.Emoji)
            DockTool.Clipboard -> ime.toggleDrawer(KeyboardDrawer.Clipboard)
            DockTool.Notes -> ime.toggleNote()
            DockTool.People -> ime.tapPeople()
            DockTool.CatchUp -> ime.toggleDrawer(KeyboardDrawer.CatchUp)
            DockTool.Settings -> { ime.yap.haptics.lightClick(); ime.openApp() }
            DockTool.Words -> { ime.yap.haptics.lightClick(); back() }
            null -> if (slot == MIC) ime.startVoice()
        }
    }

    Row(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { origin = it.positionInRoot() }
            .onSizeChanged { width = it.width.coerceAtLeast(1) }
            .pointerInput(ime) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    fun slotAt(x: Float) = (x / size.width * SLOTS).toInt().coerceIn(0, SLOTS - 1)
                    var held: HeldRow? = null
                    fun name(slot: Int) = onLabel(
                        DockLabel(ime.wrote(shown[slot])?.let { "Answer ${it.name}" } ?: ime.unknown(shown[slot])?.let { "Who is $it?" } ?: shown[slot]?.label ?: "Talk", origin.x + size.width / SLOTS.toFloat() * (slot + 0.5f))
                    )
                    touch.x = down.position.x
                    touch.slot = slotAt(down.position.x)
                    ime.haptic()
                    val rise = scope.launch { lift.animateTo(1f, springy(dampingRatio = 0.6f, stiffness = 1_100f)) }
                    // Held still, it tells you its name. Emoji and People have something better.
                    val telling = scope.launch {
                        val row = rowOf(touch.slot)
                        if (row == null) {
                            delay(350)
                            name(touch.slot)
                            return@launch
                        }
                        delay(HOLD_FOR_RIBBON_MS)
                        val bar = Rect(origin, Size(size.width.toFloat(), size.height.toFloat()))
                        if (row.rollOut(bar, origin.x + size.width / SLOTS.toFloat() * (touch.slot + 0.5f))) {
                            held = row
                            touch.slot = -1
                        }
                    }
                    var sliding = false
                    var chosen = false
                    try {
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            val row = held?.takeIf { it.isHeld }
                            if (row != null) {
                                if (change.pressed) row.move(origin + change.position) else row.lift(cancelled = change.isConsumed)
                                change.consume()
                                if (change.pressed) continue else break
                            }
                            val moved = change.position - down.position
                            if (!sliding && abs(moved.y) > viewConfiguration.touchSlop && abs(moved.y) > abs(moved.x)) break // Pulled down to hide the keyboard.
                            if (!change.pressed) { chosen = !change.isConsumed; change.consume(); break }
                            if (!sliding && abs(moved.x) > viewConfiguration.touchSlop) {
                                sliding = true
                                // Already on its way somewhere: this isn't a hold.
                                if (rowOf(touch.slot) != null) telling.cancel()
                            }
                            if (!sliding) continue
                            change.consume()
                            touch.x = change.position.x
                            // Well off the bar is a change of mind.
                            val off = change.position.y < -OffBar.toPx() || change.position.y > size.height + OffBar.toPx()
                            val slot = if (off) -1 else slotAt(change.position.x)
                            if (slot != touch.slot) {
                                touch.slot = slot
                                telling.cancel()
                                if (off) onLabel(null) else {
                                    ime.yap.haptics.play(YapHaptic.DETENT)
                                    name(slot)
                                }
                            }
                        }
                    } finally {
                        // However it ended, even with the bar gone from under the finger.
                        telling.cancel()
                        held?.lift(cancelled = true)
                    }
                    rise.cancel()
                    onLabel(null)
                    val slot = touch.slot
                    scope.launch {
                        lift.animateTo(0f, tween(130))
                        touch.slot = -1
                    }
                    if (chosen && slot >= 0) use(slot)
                }
            },
        verticalAlignment = Alignment.CenterVertically
    ) {
        tools.forEachIndexed { slot, tool ->
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .then(
                        if (tool == null) Modifier.clearAndSetSemantics { }
                        else Modifier.clearAndSetSemantics {
                            contentDescription = ime.wrote(tool)?.let { "${tool.label}, ${it.name} has written" } ?: ime.unknown(tool)?.let { "Who is $it?" } ?: tool.label
                            onClick { use(slot); true }
                        }
                    ),
                contentAlignment = Alignment.Center
            ) {
                if (tool == null) return@Box
                // The one you'd get lights up; nothing's drawn round it for it to outgrow.
                val on = touch.slot == slot || tool == DockTool.Notes && ime.noteOpen
                val ink by animateColorAsState(if (on) colors.primary else colors.onSurfaceVariant, tween(90), label = "tool")
                val moves = Modifier.graphicsLayer {
                    val slotWidth = width / SLOTS.toFloat()
                    // The nearest go first, and each overshoots a touch.
                    val p = ((land.value - (abs(slot - MIC) - 1) * 0.13f) / 0.62f).coerceIn(0f, 1f)
                    val out = overshoot(p)
                    val near = lift.value * nearness(touch.x, slotWidth * (slot + 0.5f), slotWidth)
                    translationX = (MIC - slot) * slotWidth * (1f - out)
                    translationY = -7.dp.toPx() * near
                    // While everyone's out, their button is what they came from.
                    alpha = (p * 2.4f).coerceAtMost(1f) * if (tool == DockTool.People && people.row != null) people.leave.value else 1f
                    val s = (0.5f + 0.5f * out) * (1f + 0.55f * near)
                    scaleX = s
                    scaleY = s
                }
                val who = if (tool == DockTool.People) ime.person ?: ime.asking else null
                // Bigger than what's in it, so that nothing's cut off while it fades.
                Box(Modifier.size(44.dp).then(moves), contentAlignment = Alignment.Center) {
                    val stranger = ime.stranger.takeIf { tool == DockTool.People }
                    if (who == null && stranger != null) Box(Modifier.nods(stranger.key, true, faint = false)) { StrangerBadge(stranger, 28.dp) }
                    else if (who == null) Icon(tool.icon, null, Modifier.size(22.dp), tint = ink)
                    else WhoBadge(ime, who, asking = ime.person == null, Modifier)
                    if (tool == DockTool.People) WroteBadge(ime, 17.dp, Modifier.align(Alignment.TopEnd).offset(x = (-1).dp, y = 1.dp))
                }
            }
        }
    }
}

/** Whose keyboard it is, in place of the People button. While it's only a guess it nods at you: tap it if it's right. */
@Composable
private fun WhoBadge(ime: YapInputMethodService, who: YapPerson, asking: Boolean, modifier: Modifier) {
    val settings by ime.yap.repository.settings.collectAsState()
    PersonBadge(who, settings.look, 28.dp, modifier.nods(who.id, asking))
}

/** Moves a little, three times, to be noticed. */
@Composable
private fun Modifier.nods(who: String, asking: Boolean, faint: Boolean = asking): Modifier {
    val nod = remember { Animatable(0f) }
    LaunchedEffect(who, asking) {
        if (!asking) return@LaunchedEffect
        repeat(3) {
            nod.animateTo(1f, tween(260))
            nod.animateTo(0f, springy(dampingRatio = 0.35f, stiffness = 500f))
            delay(500)
        }
    }
    return graphicsLayer {
        scaleX = 1f + 0.16f * nod.value
        scaleY = scaleX
        rotationZ = -14f * nod.value
        alpha = if (faint) 0.72f + 0.28f * nod.value else 1f
    }
}

/** Who the chat is with that's nobody's yet. */
private fun YapInputMethodService.unknown(tool: DockTool?): String? = if (tool == DockTool.People && person == null && asking == null) stranger?.title else null

private fun YapInputMethodService.wrote(tool: DockTool?): YapPerson? = if (tool == DockTool.People) waiting.firstOrNull() else null

/**
 * Whoever has written since you last looked, small, on the corner of the button that takes you to
 * them. It knocks again each time they write. On their own badge it says how much there is instead.
 */
@Composable
internal fun WroteBadge(ime: YapInputMethodService, size: Dp, modifier: Modifier = Modifier) {
    val settings by ime.yap.repository.settings.collectAsState()
    val now = ime.waiting.firstOrNull()
    // Held on to while it goes.
    var shown by remember { mutableStateOf(now) }
    val pop = remember { Animatable(0f) }
    LaunchedEffect(now?.id, now?.wroteAtMillis) {
        if (now == null) {
            pop.animateTo(0f, tween(130))
            shown = null
            return@LaunchedEffect
        }
        if (shown?.id != now.id) pop.snapTo(0f)
        shown = now
        if (pop.value > 0.5f) pop.animateTo(1.45f, tween(110))
        pop.animateTo(1f, springy(dampingRatio = 0.42f, stiffness = 480f))
    }
    val who = (now ?: shown) ?: return
    Box(
        modifier.graphicsLayer {
            scaleX = pop.value
            scaleY = pop.value
            rotationZ = (1f - pop.value) * 40f
        },
        contentAlignment = Alignment.Center
    ) {
        ShapeBadge(who.shape, MaterialTheme.colorScheme.surfaceContainer, size + 4.dp)
        PersonBadge(who, settings.look, size, text = who.waiting.takeIf { who.id == (ime.person ?: ime.asking)?.id && it > 0 }?.let { if (it > 9) "9+" else "$it" })
    }
}

/** 1 right under the finger, falling off over the slots beside it. */
internal fun nearness(finger: Float, centre: Float, slot: Float): Float {
    val d = (finger - centre) / slot
    return exp(-d * d * 1.3f)
}

internal fun overshoot(p: Float): Float {
    val q = p - 1f
    return 1f + 2.4f * q * q * q + 1.4f * q * q
}

/**
 * Tap to talk hands-free, or hold and let go to insert. In the middle of the bar when nothing is
 * typed, and out of the words' way at its right when something is. Swiped to the right it's the
 * camera's button, and to the left the microphone's again.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun MicButton(ime: YapInputMethodService, centred: Boolean, touch: DockTouch, onLabel: (DockLabel?) -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val speechState by ime.speech.state.collectAsState()
    val activeVoice = speechState is DictationState.Listening || speechState is DictationState.Finishing
    var pressed by remember { mutableStateOf(false) }
    val lit = pressed || activeVoice || (centred && touch.slot == MIC)
    // In alo Originals one key has the ribbon: Enter where it does something, and otherwise this one.
    val finish = LocalFinish.current
    val leads = finish.isFlowing && ime.field.actionLabel == EnterAction.Newline
    val scale by animateFloatAsState(if (lit) 1.16f else 1f, MaterialTheme.motionScheme.fastSpatialSpec(), label = "mic")
    val size by animateDpAsState(if (centred) 44.dp else 40.dp, MaterialTheme.motionScheme.fastSpatialSpec(), label = "micSize")
    val back by animateColorAsState(
        if (lit) colors.primary else if (centred) colors.primaryContainer else colors.secondaryContainer,
        MaterialTheme.motionScheme.fastEffectsSpec(),
        label = "micBack",
    )
    val ink by animateColorAsState(
        if (lit) (if (finish.isFlowing) finish.onRibbon else colors.onPrimary) else if (leads) finish.onRibbon else if (finish.isFlowing) colors.primary else if (centred) colors.onPrimaryContainer else colors.onSecondaryContainer,
        MaterialTheme.motionScheme.fastEffectsSpec(),
        label = "micInk",
    )
    val locked = ime.yap.repository.settings.collectAsState().value.privacyLockEnabled
    val lockedNow by rememberUpdatedState(locked)
    /** 0 is the microphone, 1 the camera, and in between it's on its way. */
    val turn = remember { Animatable(if (!locked && ime.micIsCamera) 1f else 0f) }
    LaunchedEffect(locked) { if (locked && ime.micIsCamera) ime.micIsCamera = false }
    LaunchedEffect(ime.micIsCamera, locked) { turn.animateTo(if (!locked && ime.micIsCamera) 1f else 0f, springy(dampingRatio = 0.7f, stiffness = 620f)) }
    var origin by remember { mutableStateOf(Offset.Zero) }
    Box(
        modifier
            .size(48.dp)
            .onGloballyPositioned { origin = it.positionInRoot() }
            .semantics {
                if (!locked) {
                    customActions = listOf(CustomAccessibilityAction(if (ime.micIsCamera) "Make it the microphone" else "Make it the camera") { ime.micIsCamera = !ime.micIsCamera; true })
                }
            }
            .pointerInput(ime) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    down.consume()
                    pressed = true
                    val was = !lockedNow && ime.micIsCamera
                    var holding = false
                    val hold = scope.launch {
                        delay(320)
                        if (was) return@launch
                        holding = true
                        ime.startVoice()
                    }
                    var swiping = false
                    var willBe = was
                    var lifted = false
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        // Pulled down, it was the keyboard you meant.
                        if (change.isConsumed) break
                        if (!change.pressed) { lifted = true; break }
                        val moved = change.position - down.position
                        if (holding || lockedNow) continue
                        if (!swiping) {
                            if (abs(moved.y) > viewConfiguration.touchSlop && abs(moved.y) > abs(moved.x)) break
                            if (abs(moved.x) < viewConfiguration.touchSlop) continue
                            swiping = true
                            hold.cancel()
                        }
                        change.consume()
                        val far = ((if (was) 1f else 0f) + moved.x / SWIPE.toPx()).coerceIn(0f, 1f)
                        scope.launch { turn.snapTo(far) }
                        if (far > 0.5f != willBe) {
                            willBe = far > 0.5f
                            ime.yap.haptics.play(YapHaptic.DETENT_MAJOR)
                        }
                        onLabel(DockLabel(if (willBe) "Camera" else "Talk", origin.x + 24.dp.toPx()))
                    }
                    pressed = false
                    hold.cancel()
                    if (swiping && !lockedNow) {
                        onLabel(null)
                        ime.micIsCamera = willBe
                        // Back where it started, there's no change to bring it there.
                        if (willBe == was) scope.launch { turn.animateTo(if (was) 1f else 0f, springy(dampingRatio = 0.7f, stiffness = 620f)) }
                    } else if (holding) ime.stopVoice() else if (lifted) if (was && !lockedNow) ime.openCamera() else ime.startVoice()
                }
            },
        contentAlignment = Alignment.Center
    ) {
        YapMorphBadge(
            from = MaterialShapes.Circle,
            to = if (LocalFinish.current.isFlowing) MaterialShapes.Cookie9Sided else MaterialShapes.SoftBurst,
            morphed = lit,
            ribbon = lit || leads,
            containerColor = back,
            size = size,
            rotateDegrees = 32f,
            modifier = Modifier.graphicsLayer { scaleX = scale; scaleY = scale },
        ) {
            val step = size
            Box(Modifier.size(size).clip(CircleShape), contentAlignment = Alignment.Center) {
                val drawn = Modifier.size(if (centred) 22.dp else 20.dp)
                Icon(Icons.Rounded.Mic, if (ime.micIsCamera) null else "Dictate (tap or hold), swipe right for the camera", drawn.graphicsLayer { translationX = turn.value * step.toPx() * 0.8f; alpha = 1f - turn.value }, tint = ink)
                Icon(Icons.Rounded.PhotoCamera, if (ime.micIsCamera) "Open the camera" else null, drawn.graphicsLayer { translationX = (turn.value - 1f) * step.toPx() * 0.8f; alpha = turn.value }, tint = ink)
            }
        }
    }
}

/** A tool's name, in the clear space over the keyboard. */
@Composable
internal fun DockLabelBubble(label: DockLabel, origin: Offset, top: androidx.compose.ui.unit.Dp) {
    val colors = MaterialTheme.colorScheme
    var width by remember(label.text) { mutableIntStateOf(0) }
    Box(
        Modifier
            .offset { IntOffset((label.x - origin.x - width / 2f).roundToInt().coerceAtLeast(6.dp.roundToPx()), top.roundToPx()) }
            .onSizeChanged { width = it.width }
            .graphicsLayer { alpha = if (width == 0) 0f else 1f }
            .zIndex(12f)
            .height(23.dp)
            .clip(CircleShape)
            .background(colors.inverseSurface)
            .padding(horizontal = 11.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(label.text, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = colors.inverseOnSurface, maxLines = 1)
    }
}
