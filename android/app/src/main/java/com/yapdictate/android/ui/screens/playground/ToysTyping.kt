package com.yapdictate.android.ui.screens.playground

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.KeyboardTricks
import com.yapdictate.android.ime.BlindTap
import com.yapdictate.android.ime.EmojiGuess
import com.yapdictate.android.ime.Expansion
import com.yapdictate.android.ime.KeyAlternates
import com.yapdictate.android.ime.LetterLayout
import com.yapdictate.android.ime.SlideTray
import com.yapdictate.android.ime.Sums
import com.yapdictate.android.ime.Triggers
import com.yapdictate.android.ime.trayItem
import com.yapdictate.android.ime.TrayState
import com.yapdictate.android.ime.TypingFixes
import com.yapdictate.android.ime.YapWords
import com.yapdictate.android.service.YapHaptic
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.roundToInt

/** Keys you can hold: what they offer rolls out over them, and [onPick] gets what the finger ends on. */
@Composable
private fun HoldKeys(app: YapApplication, keys: List<String>, options: (String) -> List<String>, onPick: (String) -> Unit) {
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    var origin by remember { mutableStateOf(Offset.Zero) }
    var width by remember { mutableIntStateOf(1) }
    var tray by remember { mutableStateOf<TrayState?>(null) }
    val pick by rememberUpdatedState(onPick)
    Box(Modifier.fillMaxWidth().height(124.dp).onGloballyPositioned { origin = it.positionInRoot(); width = it.size.width }) {
        Row(Modifier.align(Alignment.BottomCenter).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            keys.forEach { k ->
                var down by remember { mutableStateOf(false) }
                var bounds by remember { mutableStateOf(Rect.Zero) }
                val scope = rememberCoroutineScope()
                ToyKey(
                    k, style, down,
                    Modifier.weight(1f).onGloballyPositioned { bounds = it.boundsInRoot() }.pointerInput(k) {
                        awaitEachGesture {
                            val first = awaitFirstDown()
                            first.consume()
                            down = true
                            app.haptics.keyPress()
                            val item = trayItem(options(k).size, width.toFloat(), density)
                            val opening = scope.launch {
                                delay(260)
                                // Its place is measured against the row it's in, as the tray's is.
                                tray = TrayState.over(bounds.translate(-origin.x, 0f), options(k), item, width.toFloat()).let { it.copy(key = bounds) }
                                app.haptics.keyTick()
                            }
                            while (true) {
                                val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                                change.consume()
                                if (!change.pressed) break
                                val open = tray ?: continue
                                val on = open.at(change.position.x - first.position.x, item)
                                if (on != open.selected) { tray = open.copy(selected = on); app.haptics.play(YapHaptic.DETENT) }
                            }
                            opening.cancel()
                            down = false
                            pick(tray?.let { it.options[it.selected] } ?: k)
                            tray = null
                        }
                    },
                    height = 62.dp, text = MaterialTheme.typography.headlineMedium
                )
            }
        }
        tray?.let { SlideTray(it, origin, width) }
    }
}

@Composable
internal fun AccentsToy(app: YapApplication) {
    var got by remember { mutableStateOf("é") }
    ToyFrame(top = { Hop(got, MaterialTheme.typography.displayLarge.copy(fontSize = 150.sp, lineHeight = 170.sp), color = MaterialTheme.colorScheme.primary) }) {
        Text("Hold one and slide", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        HoldKeys(app, listOf("e", "a", "n", "o", "u")
            , options = { k -> KeyAlternates.of(k[0]).filter { it[0].isLetter() } }) { got = it }
    }
}

@Composable
internal fun FieldKeysToy(app: YapApplication) {
    var text by remember { mutableStateOf("ana") }
    ToyFrame(top = { ToyField(text) }) {
        Text("Hold .com for other endings", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        HoldKeys(app, listOf("@", "example", ".com"), options = { k -> if (k == ".com") KeyAlternates.domains else listOf(k) }) { k -> text = if (text.length > 26 || text.substringAfterLast('@', "").contains('.')) (if (k == "@") "ana@" else k) else text + k }
    }
}

@Composable
internal fun EmojiToy(app: YapApplication) {
    var word by remember { mutableStateOf("pizza") }
    val found = remember(word) { EmojiGuess.after("$word ").ifEmpty { EmojiGuess.after(word) } }
    ToyFrame(top = {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            key(word) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    found.forEachIndexed { i, e ->
                        val pop = remember { Animatable(0f) }
                        LaunchedEffect(Unit) { delay(i * 90L); pop.animateTo(1f, springy(dampingRatio = 0.38f, stiffness = 420f)) }
                        Text(e, fontSize = if (i == 0) 96.sp else 58.sp, lineHeight = 110.sp, modifier = Modifier.align(Alignment.Bottom).graphicsLayer { scaleX = pop.value; scaleY = pop.value; rotationZ = (1f - pop.value) * -50f })
                    }
                }
            }
            Hop(word, MaterialTheme.typography.displaySmallEmphasized, color = MaterialTheme.colorScheme.primary)
        }
    }) {
        Picks { listOf("pizza", "coffee", "happy birthday", "beach", "dog", "good night", "party", "rain", "congrats", "flight").forEach { w -> Pick(w, w == word, { app.haptics.lightClick(); word = w }) } }
    }
}

@Composable
internal fun UndoToy(app: YapApplication) {
    val words = remember { "I wrote all of this and I'd like to keep it".split(' ') }
    var gone by remember { mutableIntStateOf(0) }
    var dragging by remember { mutableIntStateOf(0) }
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    ToyFrame(top = { ToyField(words.dropLast(gone).joinToString(" ").let { t -> if (dragging == 0) t else t }) }) {
        Box(Modifier.fillMaxWidth().height(48.dp), contentAlignment = Alignment.Center) {
            androidx.compose.animation.AnimatedVisibility(gone > 0 && dragging == 0, enter = scaleIn(springy(dampingRatio = 0.5f, stiffness = 600f)) + fadeIn(), exit = fadeOut(tween(80))) {
                Pick("Bring back “${words.takeLast(gone).joinToString(" ")}”", true, { app.haptics.play(YapHaptic.SPARKLE); gone = 0 })
            }
            if (gone == 0) Text("Drag left from delete", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            ToyKey("⌫", style, dragging > 0, Modifier.width(92.dp).pointerInput(Unit) {
                awaitEachGesture {
                    val first = awaitFirstDown()
                    first.consume()
                    dragging = 1
                    val was = gone
                    app.haptics.keyPress()
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                        val now = (was + ((first.position.x - change.position.x) / 30.dp.toPx()).toInt()).coerceIn(0, words.size)
                        if (now != gone) { gone = now; app.haptics.play(YapHaptic.THOCK) }
                    }
                    if (gone == was && gone < words.size) gone++
                    dragging = 0
                }
            }, back = MaterialTheme.colorScheme.secondaryContainer, ink = MaterialTheme.colorScheme.onSecondaryContainer, height = 60.dp)
        }
    }
}

/** A sentence whose words can be picked out. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Words(words: List<String>, on: Set<Int>, wavy: Set<Int> = emptySet(), onTap: (Int) -> Unit) {
    val colors = MaterialTheme.colorScheme
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        words.forEachIndexed { i, w ->
            val back by animateColorAsState(if (i in on) colors.primaryContainer else Color.Transparent, tween(120), label = "word")
            Box(Modifier.clip(carved(12.dp)).background(back).clickable { onTap(i) }.padding(horizontal = 7.dp, vertical = 5.dp)) {
                Hop(w, MaterialTheme.typography.headlineMedium.copy(textDecoration = if (i in wavy) TextDecoration.Underline else null), color = if (i in on) colors.onPrimaryContainer else colors.onSurface)
            }
        }
    }
}

@Composable
internal fun SelectionToy(app: YapApplication) {
    val start = remember { "meet me by the big clock".split(' ') }
    var words by remember { mutableStateOf(start) }
    var on by remember { mutableStateOf(setOf(4, 5)) }
    fun change(by: (String) -> String) {
        if (on.isEmpty()) return app.haptics.play(YapHaptic.WOBBLE)
        app.haptics.lightClick()
        val from = on.min()
        // Together, as a title or a quotation is, and apart again after.
        val part = by(on.sorted().joinToString(" ") { words[it] }).split(' ')
        words = words.mapIndexed { i, w -> if (i in on) part.getOrElse(on.sorted().indexOf(i)) { w } else w }
        if (from < 0) return
    }
    ToyFrame(top = { Words(words, on) { i -> app.haptics.keyTick(); on = if (i in on) on - i else on + i } }) {
        Text("Tap words, then a tool", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Picks {
            Pick("Aa", false, { change(TypingFixes::nextCase) })
            Pick("*Bold*", false, { change { TypingFixes.wrapped(it, "*") } })
            Pick("“Quote”", false, { change { TypingFixes.wrapped(it, "“", "”") } })
            Pick("Start over", false, { app.haptics.play(YapHaptic.UNDO); words = start; on = setOf(4, 5) })
        }
    }
}

@Composable
internal fun WordSwapToy(app: YapApplication) {
    var words by remember { mutableStateOf("I recieved you're adress yesterday".split(' ')) }
    var on by remember { mutableIntStateOf(3) }
    val others by produceState(emptyList<String>(), on, words) { value = withContext(Dispatchers.Default) { YapWords.load(app); YapWords.instead(words[on]) } }
    ToyFrame(top = { Words(words, setOf(on)) { i -> app.haptics.keyTick(); on = i } }) {
        Text("Tap a word to see what else it could be", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Picks(Modifier.height(110.dp)) { others.forEachIndexed { i, w -> Pick(w, i == 0, { app.haptics.play(YapHaptic.CLUNK); words = words.mapIndexed { n, old -> if (n == on) w else old } }) } }
    }
}

@Composable
internal fun NumberPadToy(app: YapApplication) {
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    val colors = MaterialTheme.colorScheme
    var number by remember { mutableStateOf("") }
    ToyFrame(top = { Hop(number.ifEmpty { "0" }, MaterialTheme.typography.displayMediumEmphasized, color = colors.primary) }) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("1 2 3", "4 5 6", "7 8 9", "+ 0 ⌫").forEach { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    row.split(' ').forEach { k ->
                        var down by remember { mutableStateOf(false) }
                        val sign = !k[0].isDigit()
                        ToyKey(
                            k, style, down,
                            Modifier.weight(1f).pointerInput(k) {
                                detectTapGestures(onPress = {
                                    down = true
                                    app.haptics.keyPress()
                                    number = if (k == "⌫") number.dropLast(1) else (number + k).takeLast(11)
                                    tryAwaitRelease()
                                    down = false
                                })
                            },
                            back = if (sign) colors.secondaryContainer else colors.surfaceContainerHighest, ink = if (sign) colors.onSecondaryContainer else colors.onSurface, height = 56.dp, text = MaterialTheme.typography.headlineMedium
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun BackToLettersToy(app: YapApplication) {
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    val colors = MaterialTheme.colorScheme
    var signs by remember { mutableStateOf(false) }
    var typed by remember { mutableStateOf(false) }
    var text by remember { mutableStateOf("See you at ") }
    val turn by animateFloatAsState(if (signs) 180f else 0f, springy(dampingRatio = 0.62f, stiffness = 260f), label = "turn")
    val keys = if (turn > 90f) listOf("5", "7", "9", "!", "?") else listOf("q", "w", "e", "r", "t")
    @Composable fun key(label: String, weight: Float, plain: Boolean, onTap: () -> Unit, row: androidx.compose.foundation.layout.RowScope) = with(row) {
        var down by remember { mutableStateOf(false) }
        val tap by rememberUpdatedState(onTap)
        ToyKey(
            label, style, down, Modifier.weight(weight).pointerInput(Unit) { detectTapGestures(onPress = { down = true; app.haptics.keyPress(); tap(); tryAwaitRelease(); down = false }) },
            back = if (plain) colors.surfaceContainerHighest else colors.secondaryContainer, ink = if (plain) colors.onSurface else colors.onSecondaryContainer, height = 60.dp
        )
    }
    ToyFrame(top = { ToyField(text) }) {
        Text(if (!signs) "Tap ?123" else if (!typed) "Now a number" else "Now a space", style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
        Column(Modifier.graphicsLayer { rotationX = if (turn > 90f) turn - 180f else turn; cameraDistance = 14f * density }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                keys.forEachIndexed { i, k -> key(i) { key(k, 1f, true, { text = (if (text.length > 24) "See you at " else text) + k; if (signs) typed = true }, this) } }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                key(if (signs) "ABC" else "?123", 1.3f, false, { signs = !signs; typed = false }, this)
                key("space", 3f, true, { text += " "; if (typed) { signs = false; typed = false; app.haptics.play(YapHaptic.THOCK) } }, this)
            }
        }
    }
}

@Composable
internal fun SlipsToy(app: YapApplication) {
    val all = listOf("THe", "HEllo", "WAs", "DOn't", "FRiday")
    var word by remember { mutableStateOf(all[0]) }
    var fixed by remember { mutableStateOf(false) }
    ToyFrame(top = { Hop(if (fixed) TypingFixes.capitals(word) ?: word else word, MaterialTheme.typography.displayLargeEmphasized, color = if (fixed) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface) }) {
        Pick(if (fixed) "Put right. One delete takes it back" else "Space", !fixed, { fixed = !fixed; app.haptics.play(if (fixed) YapHaptic.AUTOCORRECT else YapHaptic.UNDO) }, Modifier.fillMaxWidth(), 60.dp)
        Picks { all.forEach { w -> Pick(w, w == word, { app.haptics.lightClick(); word = w; fixed = false }) } }
    }
}

@Composable
internal fun FlickToy(app: YapApplication) {
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    val colors = MaterialTheme.colorScheme
    var got by remember { mutableStateOf("2") }
    ToyFrame(top = { Hop(got, MaterialTheme.typography.displayLarge.copy(fontSize = 150.sp, lineHeight = 170.sp), color = colors.primary) }) {
        Text("Flick one down", style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
        listOf("qwert", "asdfg").forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { k ->
                    var pulled by remember { mutableFloatStateOf(0f) }
                    var down by remember { mutableStateOf(false) }
                    val drop by animateFloatAsState(pulled, springy(dampingRatio = 0.45f, stiffness = if (down) 4_000f else 500f), label = "drop")
                    val sign = LetterLayout.QWERTY.flick(k)!!
                    Box(
                        Modifier.weight(1f).height(62.dp).pointerInput(k) {
                            awaitEachGesture {
                                val first = awaitFirstDown()
                                first.consume()
                                down = true
                                app.haptics.keyPress()
                                var ready = false
                                while (true) {
                                    val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                                    change.consume()
                                    if (!change.pressed) break
                                    pulled = ((change.position.y - first.position.y) / 30.dp.toPx()).coerceIn(0f, 1f)
                                    if ((pulled > 0.6f) != ready) { ready = pulled > 0.6f; if (ready) app.haptics.keyTick() }
                                }
                                got = if (ready) sign else k.toString()
                                pulled = 0f
                                down = false
                            }
                        }, contentAlignment = Alignment.Center
                    ) {
                        ToyKey("", style, down, Modifier.fillMaxWidth(), height = 62.dp)
                        Text(k.toString(), Modifier.graphicsLayer { translationY = drop * 26.dp.toPx(); alpha = 1f - drop }, style = MaterialTheme.typography.headlineSmall, color = colors.onSurface)
                        Text(sign, Modifier.graphicsLayer { translationY = (drop - 1f) * 20.dp.toPx(); val s = 0.55f + 0.6f * drop; scaleX = s; scaleY = s; alpha = 0.55f + 0.45f * drop }, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, color = if (drop > 0.5f) colors.primary else colors.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

/** The whole keyboard, small, as it would be. */
@Composable
internal fun SmallKeyboard(tricks: KeyboardTricks, modifier: Modifier = Modifier, scale: Float = 0.62f) {
    val colors = MaterialTheme.colorScheme
    val height by animateFloatAsState(tricks.height, springy(dampingRatio = 0.5f, stiffness = 420f), label = "height")
    val numbers by animateFloatAsState(if (tricks.numberRow) 1f else 0f, springy(dampingRatio = 0.6f, stiffness = 420f), label = "numbers")
    val tall = 52.dp * scale * height
    Column(modifier.fillMaxWidth().clip(carved(24.dp)).background(colors.surfaceContainer).padding(10.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        if (numbers > 0.02f) Row(Modifier.fillMaxWidth().height(tall * 0.78f * numbers), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            "1234567890".forEach { ToyKey(it.toString(), tricks.keyCaps, false, Modifier.weight(1f), height = tall * 0.78f, text = MaterialTheme.typography.labelMedium) }
        }
        tricks.layout.rows.forEachIndexed { r, row ->
            Row(Modifier.fillMaxWidth().padding(horizontal = if (r == 1) 14.dp else 0.dp), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                if (r == 2) ToyKey("⇧", tricks.keyCaps, false, Modifier.weight(1.45f), back = colors.secondaryContainer, ink = colors.onSecondaryContainer, height = tall, text = MaterialTheme.typography.labelLarge)
                row.forEach { ToyKey(it.toString(), tricks.keyCaps, false, Modifier.weight(1f), height = tall, text = MaterialTheme.typography.labelLarge) }
                if (r == 2) ToyKey("⌫", tricks.keyCaps, false, Modifier.weight(1.45f), back = colors.secondaryContainer, ink = colors.onSecondaryContainer, height = tall, text = MaterialTheme.typography.labelLarge)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            ToyKey("?123", tricks.keyCaps, false, Modifier.weight(1.45f), back = colors.secondaryContainer, ink = colors.onSecondaryContainer, height = tall, text = MaterialTheme.typography.labelSmall)
            ToyKey(",", tricks.keyCaps, false, Modifier.weight(0.95f), back = colors.secondaryContainer, ink = colors.onSecondaryContainer, height = tall, text = MaterialTheme.typography.labelLarge)
            ToyKey("alo", tricks.keyCaps, false, Modifier.weight(5.1f), ink = colors.onSurfaceVariant, height = tall, text = MaterialTheme.typography.labelSmall)
            ToyKey(".", tricks.keyCaps, false, Modifier.weight(0.95f), back = colors.secondaryContainer, ink = colors.onSecondaryContainer, height = tall, text = MaterialTheme.typography.labelLarge)
            ToyKey("⏎", tricks.keyCaps, false, Modifier.weight(1.5f), back = colors.primary, ink = colors.onPrimary, height = tall, text = MaterialTheme.typography.labelLarge)
        }
    }
}

/** A sum types itself out, and its answer lands over the keys. */
@Composable
internal fun SumsToy(app: YapApplication) {
    var sum by remember { mutableStateOf("12*9=") }
    var shown by remember { mutableIntStateOf(0) }
    var used by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val triggers = remember { Triggers(hours24 = android.text.format.DateFormat.is24HourFormat(context)) }
    val typed = sum.take(shown)
    val answer = if (shown < sum.length || used) null else (Sums.answer(typed) ?: triggers.before(typed)?.text)
    LaunchedEffect(sum) { shown = 0; used = false; while (shown < sum.length) { delay(110); shown++; app.haptics.keyTick() } }
    ToyFrame(top = { ToyField(if (!used) typed else if (typed.startsWith("/")) triggers.before(typed)?.text ?: typed else typed + (Sums.answer(typed) ?: "")) }) {
        Box(Modifier.fillMaxWidth().height(56.dp), contentAlignment = Alignment.Center) {
            androidx.compose.animation.AnimatedVisibility(answer != null, enter = scaleIn(springy(dampingRatio = 0.5f, stiffness = 600f)) + fadeIn(), exit = fadeOut(tween(80))) {
                Pick(answer.orEmpty().ifEmpty { "…" }, true, { app.haptics.dictationLanded(); used = true })
            }
        }
        Picks { listOf("12*9=", "15% of 240=", "(80+45)/5=", "/today", "/time").forEach { s -> Pick(s, s == sum, { app.haptics.play(YapHaptic.DETENT); if (s == sum) used = false else sum = s }) } }
    }
}

/** Every letter flies to where it lives now. */
@Composable
internal fun LayoutsToy(app: YapApplication) {
    val tricks = app.repository.settings.collectAsState().value.tricks
    val colors = MaterialTheme.colorScheme
    ToyFrame(top = {
        BoxWithConstraints(Modifier.fillMaxWidth().height(176.dp)) {
            val rows = tricks.layout.rows
            val most = rows.maxOf { it.length }
            val step = maxWidth / most
            rows.joinToString("").toSet().union(('a'..'z').toSet()).sorted().forEach { c ->
                val r = rows.indexOfFirst { c in it }
                val row = rows.getOrNull(r) ?: return@forEach
                val at = step * ((most - row.length) / 2f + row.indexOf(c))
                key(c) {
                    val x by animateDpAsState(at, springy(dampingRatio = 0.62f, stiffness = 180f + (c.code % 7) * 40f), label = "x")
                    val y by animateDpAsState(58.dp * r, springy(dampingRatio = 0.62f, stiffness = 180f + (c.code % 5) * 50f), label = "y")
                    ToyKey(c.uppercase(), tricks.keyCaps, false, Modifier.offset(x, y).width(step - 5.dp), back = if (c in "aeiou") colors.primaryContainer else colors.surfaceContainerHighest, ink = if (c in "aeiou") colors.onPrimaryContainer else colors.onSurface, height = 52.dp, text = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }) {
        Picks {
            LetterLayout.entries.forEach { l -> Pick(l.title, l == tricks.layout, { app.haptics.play(YapHaptic.CLUNK); app.repository.updateSettings { it.copy(tricks = it.tricks.copy(layout = l)) } }) }
        }
    }
}

@Composable
internal fun SizeToy(app: YapApplication) {
    val tricks = app.repository.settings.collectAsState().value.tricks
    var height by remember(tricks.height) { mutableFloatStateOf(tricks.height) }
    ToyFrame(top = { SmallKeyboard(tricks.copy(height = height)) }) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Height", style = MaterialTheme.typography.titleMedium)
            Slider(
                height, { val step = (it * 20).roundToInt() / 20f; if (step != height) { height = step; app.haptics.play(YapHaptic.DETENT) } }, Modifier.weight(1f),
                valueRange = KeyboardTricks.HEIGHTS, onValueChangeFinished = { app.repository.updateSettings { it.copy(tricks = it.tricks.copy(height = height)) } }
            )
            Text("${(height * 100).roundToInt()}%", style = MaterialTheme.typography.labelLargeEmphasized)
        }
        Picks {
            Pick("A row of numbers", tricks.numberRow, { app.haptics.play(YapHaptic.CLUNK); app.repository.updateSettings { it.copy(tricks = it.tricks.copy(numberRow = !it.tricks.numberRow)) } })
            Pick("As it was", false, { app.haptics.play(YapHaptic.UNDO); app.repository.updateSettings { it.copy(tricks = it.tricks.copy(height = 1f, numberRow = false)) } })
        }
    }
}

@Composable
internal fun ShorthandToy(app: YapApplication) {
    val all = listOf("cn u snd th rprt", "wht tm r u cmng tmrw", "thx fr th hlp", "lts mt fr lnch")
    var short by remember { mutableStateOf(all[0]) }
    var full by remember { mutableStateOf<Expansion?>(null) }
    var pulled by remember { mutableFloatStateOf(0f) }
    var down by remember { mutableStateOf(false) }
    val lift by animateFloatAsState(pulled, springy(dampingRatio = 0.4f, stiffness = if (down) 5_000f else 480f), label = "lift")
    val scope = rememberCoroutineScope()
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    ToyFrame(top = { Hop(full?.text ?: short, MaterialTheme.typography.displaySmallEmphasized, color = if (full == null) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.primary) }) {
        Text(if (full == null) "Flick the space bar up" else "Tap it to go back", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        ToyKey(
            if (full == null) "↑" else "↶", style, down,
            Modifier.fillMaxWidth(0.72f).graphicsLayer { translationY = -lift * 26.dp.toPx() }.pointerInput(short) {
                awaitEachGesture {
                    val first = awaitFirstDown()
                    first.consume()
                    down = true
                    app.haptics.keyPress()
                    var up = false
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                        pulled = ((first.position.y - change.position.y) / 40.dp.toPx()).coerceIn(0f, 1f)
                        if (pulled > 0.6f && !up) {
                            up = true
                            scope.launch { full = withContext(Dispatchers.Default) { YapWords.load(app); YapWords.shorthand()?.expand(short) }; if (full != null) app.haptics.dictationLanded() }
                        }
                    }
                    if (!up && full != null) { full = null; app.haptics.play(YapHaptic.UNDO) }
                    pulled = 0f
                    down = false
                }
            }, height = 62.dp
        )
        Picks { all.forEach { s -> Pick(s, s == short, { app.haptics.lightClick(); short = s; full = null }) } }
    }
}

private val rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
/** Every letter's middle, in key widths. */
private val middles: Map<Char, Offset> = buildMap { rows.forEachIndexed { r, row -> row.forEachIndexed { i, c -> put(c, Offset(i + 0.5f + if (r == 0) 0f else if (r == 1) 0.5f else 1.5f, r * 1.35f + 0.675f)) } } }

/** Letters with something shown on them, laid out as on the keyboard. */
@Composable
private fun LetterBoard(modifier: Modifier = Modifier, over: @Composable (Float) -> Unit = {}, key: @Composable (Char, Modifier) -> Unit) = androidx.compose.foundation.layout.BoxWithConstraints(modifier.fillMaxWidth()) {
    val unit = maxWidth / 10
    val px = with(LocalDensity.current) { unit.toPx() }
    Box(Modifier.fillMaxWidth().height(unit * 1.35f * 3)) {
        middles.forEach { (c, at) -> key(c, Modifier.offset { IntOffset(((at.x - 0.46f) * px).roundToInt(), ((at.y - 0.62f) * px).roundToInt()) }.width(unit * 0.92f)) }
        over(px)
    }
}

@Composable
internal fun BlindToy(app: YapApplication) {
    val lines = listOf("see you at the station tonight", "can you call me when you get home", "the keys are on the kitchen table")
    var line by remember { mutableStateOf(lines[0]) }
    var off by remember { mutableFloatStateOf(0.45f) }
    // The same trembling hand each time, so that it's only the slider that changes anything.
    val shake = remember(line) { val r = kotlin.random.Random(line.length); List(line.length) { Offset((r.nextFloat() - 0.5f) * 0.55f, (r.nextFloat() - 0.5f) * 0.5f) } }
    val taps = remember(line, off, shake) {
        line.mapIndexed { i, c ->
            val at = (middles[c] ?: Offset(5f, 4.7f)) + shake[i] * (0.4f + off) + Offset(off, off * 0.5f)
            BlindTap(at.x, at.y, space = c == ' ')
        }
    }
    val hit = remember(taps) { taps.joinToString("") { t -> if (t.space) " " else middles.minByOrNull { (_, m) -> (m - Offset(t.x, t.y)).let { it.x * it.x + it.y * it.y / 1.8f } }!!.key.toString() } }
    val read by produceState("", taps) { value = withContext(Dispatchers.Default) { YapWords.load(app); YapWords.blind()?.read(taps, middles, 1f)?.joinToString(" ") { it.text } }.orEmpty() }
    val colors = MaterialTheme.colorScheme
    ToyFrame(top = {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(hit, style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant.copy(alpha = 0.7f), textDecoration = TextDecoration.LineThrough)
            Hop(read, MaterialTheme.typography.headlineMediumEmphasized, color = colors.primary)
        }
    }) {
        LetterBoard(over = { px ->
            androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) { taps.forEach { if (!it.space) drawCircle(colors.tertiary.copy(alpha = 0.55f), 6.dp.toPx(), Offset(it.x * px, it.y * px)) } }
        }) { c, m -> ToyKey(c.toString(), com.yapdictate.android.core.KeyCapStyle.SOFT, false, m, height = 42.dp, text = MaterialTheme.typography.labelLarge, ink = colors.onSurface.copy(alpha = 0.35f)) }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Miss by", style = MaterialTheme.typography.titleMedium)
            Slider(off, { off = it }, Modifier.weight(1f), valueRange = 0f..0.65f)
        }
        Picks(most = 100.dp) { lines.forEachIndexed { i, l -> Pick("Line ${i + 1}", l == line, { app.haptics.lightClick(); line = l }) } }
    }
}

@Composable
internal fun SmartTouchToy(app: YapApplication) {
    var word by remember { mutableStateOf("th") }
    val next by produceState<Map<Char, Float>>(emptyMap(), word) {
        value = withContext(Dispatchers.Default) { YapWords.load(app); YapWords.nextLetters(word)?.let { n -> ('a'..'z').associateWith { (1f + n.of(it) / 5f).coerceIn(0f, 1f) } } }.orEmpty()
    }
    val colors = MaterialTheme.colorScheme
    ToyFrame(top = {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Hop(word.ifEmpty { "…" }, MaterialTheme.typography.displayLargeEmphasized, color = colors.primary)
        }
    }) {
        Text("Spell something. The likely letters get easier to hit", style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
        LetterBoard { c, m ->
            val likely = next[c] ?: 0f
            val swell by animateFloatAsState(likely, springy(dampingRatio = 0.42f, stiffness = 380f), label = "swell")
            val back by animateColorAsState(androidx.compose.ui.graphics.lerp(colors.surfaceContainerHighest, colors.primary, likely * 0.9f), tween(180), label = "back")
            ToyKey(
                c.toString(), com.yapdictate.android.core.KeyCapStyle.SOFT, false,
                m.graphicsLayer { val s = 0.9f + 0.24f * swell; scaleX = s; scaleY = s }.pointerInput(c) { detectTapGestures { app.haptics.keyPress(); word = if (word.length > 11) c.toString() else word + c } },
                back = back, ink = if (likely > 0.5f) colors.onPrimary else colors.onSurface, height = 46.dp, text = MaterialTheme.typography.titleMedium
            )
        }
        Picks { Pick("Start again", false, { app.haptics.play(YapHaptic.UNDO); word = "" }) }
    }
}
