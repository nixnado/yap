package com.yapdictate.android.ui.screens.playground

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.EnterShape
import com.yapdictate.android.core.Trick
import com.yapdictate.android.ime.LetterLayout
import com.yapdictate.android.ime.TrailColors
import com.yapdictate.android.ime.TrailStyle
import com.yapdictate.android.ime.polygon
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

/** What you play with on the stage. */
@Composable
internal fun Toy(activity: MainActivity, trick: Trick, hue: Hue) {
    val app = activity.yap
    when (trick) {
        Trick.ACCENTS -> AccentsToy(app)
        Trick.NUMBER_PAD -> NumberPadToy(app)
        Trick.FIELD_KEYS -> FieldKeysToy(app)
        Trick.BACK_TO_LETTERS -> BackToLettersToy(app)
        Trick.UNDO -> UndoToy(app)
        Trick.EMOJI -> EmojiToy(app)
        Trick.SELECTION -> SelectionToy(app)
        Trick.SIZE -> SizeToy(app)
        Trick.SLIPS -> SlipsToy(app)
        Trick.FLICK -> FlickToy(app)
        Trick.SUMS -> SumsToy(app)
        Trick.LAYOUTS -> LayoutsToy(app)
        Trick.REPLY_PAD -> ReplyPadToy(app)
        Trick.FOLLOW_UPS -> FollowUpsToy(app)
        Trick.POCKET -> PocketToy(app)
        Trick.SENTENCES -> SentencesToy(app)
        Trick.PROOF -> ProofToy(app)
        Trick.TONE -> ToneToy(app)
        Trick.VOICE_KEYS -> VoiceKeysToy(app)
        Trick.SPEAK_TO_PICK -> SpeakToPickToy(app)
        Trick.SHORTHAND -> ShorthandToy(app)
        Trick.BLIND -> BlindToy(app)
        Trick.SMART_TOUCH -> SmartTouchToy(app)
        Trick.WORD_SWAP -> WordSwapToy(app)
        Trick.SOUNDS -> SoundsToy(app)
        Trick.TRAILS -> TrailsToy(app)
        Trick.KEY_CAPS -> KeyCapsToy(app)
        Trick.LENS -> LensToy(app)
        Trick.STICKERS -> StickersToy(app)
    }
}

// ---------- on the real keyboard ----------

/** A field of its own, with your keyboard under it, and something to do. It notices when you've done it. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun PracticeRoom(activity: MainActivity, act: Act, cheer: Cheer) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val p = act.practice
    var text by remember(act) { mutableStateOf(TextFieldValue(p.start, TextRange(p.start.length))) }
    val sent = remember(act) { mutableStateListOf<String>() }
    val focus = remember { FocusRequester() }
    val chat = p.message != null
    DisposableEffect(act) {
        app.practising = p.message
        onDispose { app.practising = null }
    }
    LaunchedEffect(act) { delay(260); runCatching { focus.requestFocus() } }
    fun send() {
        if (text.text.isBlank()) return
        sent += text.text.trim()
        app.practising = ""
        text = TextFieldValue("")
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(p.how, Modifier.weight(1f), style = MaterialTheme.typography.titleLargeEmphasized, color = colors.onSurface)
            if (cheer.times > 0) YapMorphBadge(MaterialShapes.Cookie9Sided, MaterialShapes.Cookie9Sided, false, colors.primary, 40.dp, Modifier.padding(start = 10.dp)) { Icon(Icons.Rounded.Check, "You did it", tint = colors.onPrimary) }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            p.message?.let { ToyBubble(it, mine = false) }
            sent.forEach { ToyBubble(it, mine = true) }
            if (cheer.times > 0) Text("That's it. Carry on, or go back for another.", Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
        }
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            BasicTextField(
                text, { text = it }, Modifier.weight(1f).focusRequester(focus), textStyle = MaterialTheme.typography.titleLarge.copy(color = colors.onSurface), cursorBrush = SolidColor(colors.primary),
                keyboardOptions = KeyboardOptions(capitalization = if (p.type == KeyboardType.Text) KeyboardCapitalization.Sentences else KeyboardCapitalization.None, keyboardType = p.type, imeAction = if (chat) ImeAction.Send else ImeAction.Default),
                keyboardActions = KeyboardActions(onSend = { send() }), singleLine = chat, maxLines = if (chat) 1 else 4,
                decorationBox = { field ->
                    Box(Modifier.fillMaxWidth().heightIn(min = 60.dp).clip(carved(28.dp)).background(colors.surfaceContainerHighest).padding(horizontal = 20.dp, vertical = 16.dp), contentAlignment = Alignment.CenterStart) {
                        if (text.text.isEmpty()) Text(p.hint, style = MaterialTheme.typography.titleLarge, color = colors.onSurfaceVariant.copy(alpha = 0.7f))
                        field()
                    }
                }
            )
            if (chat) FilledIconButton({ send() }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(60.dp)) { Icon(Icons.AutoMirrored.Rounded.Send, "Send") }
        }
    }
}

// ---------- on the wall ----------

/** 0, up to 1, and back, with a rest at each end. */
private fun breathe(t: Float): Float = ((sin((t - 0.25f) * 2 * PI.toFloat()) * 0.75f) + 0.5f).coerceIn(0f, 1f)

@Composable
private fun Big(text: String, ink: Color, size: Int = 46, modifier: Modifier = Modifier) = Hop(text, TextStyle(fontSize = size.sp, lineHeight = (size + 6).sp, fontWeight = FontWeight.Bold, fontFamily = MaterialTheme.typography.displaySmallEmphasized.fontFamily), modifier, ink)

@Composable
private fun Cap(text: String, ink: Color, back: Color, modifier: Modifier = Modifier, on: Boolean = false, size: Int = 40) {
    val s by animateFloatAsState(if (on) 1.18f else 1f, springy(dampingRatio = 0.4f, stiffness = 600f), label = "cap")
    Box(modifier.graphicsLayer { scaleX = s; scaleY = s }.heightIn(min = size.dp).clip(carved(if (on) (size / 2).dp else (size / 3.4f).dp)).background(if (on) ink else ink.copy(alpha = 0.16f)).padding(horizontal = (size / 3.2f).dp), contentAlignment = Alignment.Center) {
        Text(text, fontSize = (size * 0.46f).sp, fontWeight = FontWeight.SemiBold, color = if (on) back else ink, maxLines = 1)
    }
}

/** A few seconds of each trick, over and over, in two colours. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun Mini(trick: Trick, ink: Color, back: Color) {
    val gap = Arrangement.spacedBy(6.dp)
    when (trick) {
        Trick.ACCENTS -> { val n = beat(620) % 6; Row(horizontalArrangement = gap) { "eéèêëē".forEachIndexed { i, c -> Cap(c.toString(), ink, back, on = i == n, size = 44) } } }
        Trick.EMOJI -> { val n = beat(1_300); Big(listOf("🍕", "☕", "🎂", "🏖️", "🐶")[n % 5], ink, 62) }
        Trick.UNDO -> { val n = beat(700) % 7; Big("so long".dropLast(if (n < 4) n * 2 else 0), ink, 30) }
        Trick.SELECTION -> { val n = beat(1_000); Box(Modifier.clip(carved(12.dp)).background(ink.copy(alpha = 0.18f)).padding(horizontal = 10.dp)) { Big(listOf("clock", "Clock", "CLOCK", "*clock*")[n % 4], ink, 30) } }
        Trick.NUMBER_PAD -> { val n = beat(420) % 9; Column(verticalArrangement = Arrangement.spacedBy(4.dp)) { for (r in 0..2) Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { for (c in 0..2) Cap("${r * 3 + c + 1}", ink, back, Modifier.size(40.dp, 30.dp), on = (n * 5) % 9 == r * 3 + c, size = 30) } } }
        Trick.FIELD_KEYS -> { val n = beat(700) % 5; Row(horizontalArrangement = gap, verticalAlignment = Alignment.CenterVertically) { Big("ana" + listOf("", "@", "@mail", "@mail.com", "@mail.com")[n], ink, 24); Cap("@", ink, back, on = n == 1); Cap(".com", ink, back, on = n == 3) } }
        Trick.BACK_TO_LETTERS -> { val n = beat(900); val turn by animateFloatAsState(n * 180f, springy(dampingRatio = 0.6f, stiffness = 200f), label = "turn"); Box(Modifier.graphicsLayer { rotationY = turn; cameraDistance = 12 * density }) { Box(Modifier.graphicsLayer { rotationY = if ((turn / 180f + 0.5f).toInt() % 2 == 1) 180f else 0f }) { Cap(if ((turn / 180f + 0.5f).toInt() % 2 == 1) "?123" else "ABC", ink, back, size = 62) } } }
        Trick.SLIPS -> { val n = beat(1_100); Big(if (n % 2 == 0) "THe" else "The", ink) }
        Trick.FLICK -> {
            val t = looping(1_700); val p = breathe(t.value)
            Box(Modifier.size(66.dp).clip(carved(20.dp)).background(ink.copy(alpha = 0.16f)), contentAlignment = Alignment.Center) {
                Text("w", Modifier.offset(y = (p * 26).dp).graphicsLayer { alpha = 1f - p }, fontSize = 28.sp, fontWeight = FontWeight.SemiBold, color = ink)
                Text("2", Modifier.offset(y = ((p - 1f) * 24).dp).graphicsLayer { alpha = 0.3f + 0.7f * p; scaleX = 0.6f + 0.6f * p; scaleY = scaleX }, fontSize = 28.sp, fontWeight = FontWeight.Bold, color = ink)
            }
        }
        Trick.SUMS -> { val n = beat(1_200) % 4; Big(listOf("12*9=", "12*9=108", "/today", java.time.LocalDate.now().format(java.time.format.DateTimeFormatter.ofPattern("d MMM")))[n], ink, 30) }
        Trick.LAYOUTS -> { val n = beat(1_300); Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { LetterLayout.entries[n % LetterLayout.entries.size].rows[0].take(5).forEach { c -> Cap(c.toString(), ink, back, on = false, size = 38) } } }
        Trick.SIZE -> { val t = looping(1_500, back = true); Canvas(Modifier.size(104.dp, 84.dp)) { val h = size.height * (0.17f + 0.09f * breathe(t.value / 2 + 0.25f)); for (r in 0..2) for (c in 0..4) drawRoundRect(ink.copy(alpha = if (r == 0) 0.9f else 0.35f), Offset(c * size.width / 5, size.height - (3 - r) * (h + 5.dp.toPx())), Size(size.width / 5 - 4.dp.toPx(), h), CornerRadius(5.dp.toPx())) } }
        Trick.REPLY_PAD -> {
            val t = looping(4_200); val a = t.value * 2 * PI.toFloat(); val x = sin(a); val y = sin(a * 2) * 0.8f
            Box(Modifier.fillMaxSize().padding(horizontal = 26.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize()) { for (i in -1..1) for (j in -1..1) drawCircle(ink.copy(alpha = 0.25f), 3.dp.toPx(), Offset(center.x + i * size.width * 0.38f, center.y + j * size.height * 0.3f)) }
                YapMorphBadge(MaterialShapes.Cookie6Sided, MaterialShapes.SoftBurst, x > 0.2f, ink, 58.dp, Modifier.offset((x * 120).dp, (-y * 24).dp)) { Text(if (x < -0.35f) "no" else if (x > 0.35f) "yes!" else "hmm", color = back, fontWeight = FontWeight.Bold, fontSize = 14.sp) }
            }
        }
        Trick.FOLLOW_UPS -> { val n = beat(800) % 4; Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(5.dp)) { listOf("On my way", "See you soon!").take(if (n > 0) 2 else 1).forEachIndexed { i, s -> Cap(s, ink, back, on = i == 1, size = 32) } } }
        Trick.POCKET -> { val t = looping(2_200); val p = breathe(t.value); Box(Modifier.size(96.dp, 84.dp), contentAlignment = Alignment.BottomCenter) { Box(Modifier.offset(y = (-14 - 28 * p).dp).size(54.dp, 40.dp).clip(carved(10.dp)).background(ink.copy(alpha = 0.5f))); Canvas(Modifier.size(88.dp, 50.dp)) { drawRoundRect(ink, cornerRadius = CornerRadius(22.dp.toPx())); drawRect(ink, size = Size(size.width, size.height / 2)); val y = 9.dp.toPx(); var sx = 8.dp.toPx(); while (sx < size.width - 10.dp.toPx()) { drawRoundRect(back, Offset(sx, y), Size(6.dp.toPx(), 2.dp.toPx())); sx += 11.dp.toPx() } } } }
        Trick.SENTENCES -> { val n = beat(1_500); Big("Can you " + listOf("send it?", "call me?", "hear this?")[n % 3], ink, 28) }
        Trick.PROOF -> { val t = looping(2_400); val p = (t.value * 1.6f - 0.6f).coerceIn(0f, 1f); Box(Modifier.offset(y = (-p * p * 110).dp).graphicsLayer { alpha = 1f - p; rotationZ = -4f + 6f * p }.size(104.dp, 66.dp).clip(carved(18.dp)).background(ink), contentAlignment = Alignment.Center) { Text("“…”", color = back, fontSize = 24.sp, fontWeight = FontWeight.Bold) } }
        Trick.TONE -> { val n = beat(900) % 4; Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) { for (i in 0..3) Box(Modifier.size(if (i == n) 40.dp else 16.dp, 16.dp + if (i == n) 24.dp else 0.dp).clip(CircleShape).background(ink.copy(alpha = if (i == n) 1f else 0.3f))) } }
        Trick.VOICE_KEYS -> { val n = beat(1_300); Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) { Cap(listOf("12", "Aa", "{ }")[n % 3], ink, back, on = true, size = 48); Big(listOf("four one → 41", "the end → The End", "a dot b → a.b")[n % 3], ink, 22) } }
        Trick.SPEAK_TO_PICK -> { val n = beat(900) % 3; Row(horizontalArrangement = gap) { listOf("there", "their", "they're").forEachIndexed { i, s -> Cap(s, ink, back, on = i == n, size = 42) } } }
        Trick.SHORTHAND -> { val n = beat(1_400); Big(if (n % 2 == 0) "cn u cm ovr" else "Can you come over", ink, 28) }
        Trick.BLIND -> { val n = beat(420); Canvas(Modifier.size(120.dp, 76.dp)) { val r = kotlin.random.Random(7); for (i in 0 until 12) { val at = Offset(r.nextFloat() * size.width, r.nextFloat() * size.height); drawCircle(ink.copy(alpha = if (n % 12 == i) 1f else 0.2f), if (n % 12 == i) 10.dp.toPx() else 6.dp.toPx(), at) } } }
        Trick.SMART_TOUCH -> { val t = looping(1_600, back = true); val p = breathe(t.value / 2 + 0.25f); Row(horizontalArrangement = gap, verticalAlignment = Alignment.CenterVertically) { listOf("r", "t", "h").forEachIndexed { i, s -> Box(Modifier.graphicsLayer { val g = if (i == 2) 1f + 0.35f * p else 1f - 0.1f * p; scaleX = g; scaleY = g }) { Cap(s, ink, back, on = i == 2, size = 36) } } } }
        Trick.WORD_SWAP -> { val n = beat(1_300); Big(if (n % 2 == 0) "adress" else "address", ink, 40) }
        Trick.TRAILS -> { val n = beat(2_700); Box(Modifier.fillMaxSize()) { TrailBoard(TrailStyle.entries[(n * 5) % TrailStyle.entries.size], Modifier.fillMaxSize(), on = TrailColors(ink, MaterialTheme.colorScheme.primary, MaterialTheme.colorScheme.tertiary, back)) } }
        Trick.SOUNDS -> { val t = looping(1_100); Row(Modifier.height(64.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { for (i in 0..6) Box(Modifier.size(8.dp, (12 + 50 * abs(sin((t.value + i * 0.13f) * PI.toFloat()))).dp).clip(CircleShape).background(ink)) } }
        Trick.KEY_CAPS -> { val n = beat(1_200); val s = EnterShape.entries.drop(1); val turn by animateFloatAsState(n * 90f, springy(dampingRatio = 0.5f, stiffness = 180f), label = "cap"); YapMorphBadge(s[n % s.size].polygon!!, s[n % s.size].polygon!!, false, ink, 76.dp, Modifier.graphicsLayer { rotationZ = turn }) { Text("⏎", Modifier.graphicsLayer { rotationZ = -turn }, color = back, fontSize = 26.sp) } }
        Trick.LENS -> {
            val t = looping(3_600, back = true); val words = "words run past the cursor"
            val at = (t.value * (words.length - 8)).toInt() + 4
            Box(Modifier.fillMaxWidth().padding(horizontal = 22.dp).height(58.dp).clip(carved(22.dp)).background(ink.copy(alpha = 0.16f)), contentAlignment = Alignment.Center) {
                Text(words.substring((at - 8).coerceAtLeast(0), at).padStart(8) + "|" + words.substring(at, (at + 8).coerceAtMost(words.length)).padEnd(8), fontSize = 24.sp, fontWeight = FontWeight.Bold, color = ink, maxLines = 1)
            }
        }
        Trick.STICKERS -> { val t = looping(5_000); Row(horizontalArrangement = Arrangement.spacedBy((-8).dp)) { listOf(MaterialShapes.Heart, MaterialShapes.Clover4Leaf, MaterialShapes.Sunny, MaterialShapes.Ghostish).forEachIndexed { i, s -> YapMorphBadge(s, s, false, if (i % 2 == 0) ink else ink.copy(alpha = 0.55f), 62.dp, Modifier.graphicsLayer { rotationZ = sin((t.value + i * 0.25f) * 2 * PI.toFloat()) * 14f }) {} } } }
    }
}
