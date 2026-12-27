package com.yapdictate.android.ui.screens.playground

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import android.os.SystemClock
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.rounded.AddPhotoAlternate
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.EnterShape
import com.yapdictate.android.core.KeyCapStyle
import com.yapdictate.android.core.KeyboardTricks
import com.yapdictate.android.ime.KeySoundPack
import com.yapdictate.android.ime.KeySounds
import com.yapdictate.android.ime.KeyZone
import com.yapdictate.android.ime.LensCard
import com.yapdictate.android.ime.LensGear
import com.yapdictate.android.ime.LensSteps
import com.yapdictate.android.ime.LensView
import com.yapdictate.android.ime.Sticker
import com.yapdictate.android.ime.TrailColors
import com.yapdictate.android.ime.TrailPainter
import com.yapdictate.android.ime.TrailPoint
import com.yapdictate.android.ime.TrailStyle
import com.yapdictate.android.ime.polygon
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.cos
import kotlin.math.sin

private fun YapApplication.change(by: (KeyboardTricks) -> KeyboardTricks) = repository.updateSettings { it.copy(tricks = by(it.tricks)) }

@Composable
internal fun TrailsToy(app: YapApplication) {
    val style = app.repository.settings.collectAsState().value.tricks.trail
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        TrailBoard(style, Modifier.weight(1f).fillMaxWidth().padding(horizontal = 18.dp), onCross = { app.haptics.play(YapHaptic.GLIDE_KEY) })
        Text(style.about, Modifier.fillMaxWidth(), style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TrailStyle.entries.chunked(2).forEach { two ->
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) { two.forEach { s -> Pick(s.label, s == style, { app.haptics.lightClick(); app.change { it.copy(trail = s) } }) } }
            }
        }
    }
}

/** Draw on it. Until you do, it draws itself. */
@Composable
internal fun TrailBoard(style: TrailStyle, modifier: Modifier = Modifier, on: TrailColors? = null, onCross: () -> Unit = {}) {
    val colors = MaterialTheme.colorScheme
    // On a tile it brings its colours along, and there's nothing to draw on.
    val plain = on != null
    val painter = remember { TrailPainter() }
    val hues = remember(colors, on) { on ?: TrailColors(colors.primary, colors.tertiary, colors.secondary, colors.surfaceContainerHighest) }
    val points = remember { mutableStateListOf<TrailPoint>() }
    val fade = remember { Animatable(1f) }
    val scope = rememberCoroutineScope()
    var now by remember { mutableLongStateOf(0L) }
    var mine by remember { mutableStateOf(false) }
    var size by remember { mutableStateOf(androidx.compose.ui.geometry.Size.Zero) }
    LaunchedEffect(Unit) { while (true) withFrameNanos { now = SystemClock.uptimeMillis() } }
    LaunchedEffect(style, mine) {
        if (mine) { delay(5_000); mine = false; return@LaunchedEffect }
        while (true) {
            points.clear()
            fade.snapTo(1f)
            val from = SystemClock.uptimeMillis()
            while (true) {
                val t = (SystemClock.uptimeMillis() - from) / 1_500f
                if (t >= 1f || size.width == 0f) { if (t >= 1f) break else { delay(16); continue } }
                val a = t * 6.2832f
                // Round and back through the middle, slower in the bends.
                points += TrailPoint(size.width * (0.5f + 0.37f * sin(a)), size.height * (0.5f + 0.3f * sin(2 * a) * cos(a * 0.3f)), SystemClock.uptimeMillis())
                withFrameNanos { }
            }
            fade.animateTo(0f, tween(620))
            points.clear()
            delay(500)
        }
    }
    Box(
        modifier.clip(carved(30.dp)).background(if (plain) androidx.compose.ui.graphics.Color.Transparent else colors.surfaceContainerHighest).then(
            if (plain) Modifier else Modifier.pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    mine = true
                    points.clear()
                    scope.launch { fade.snapTo(1f) }
                    points += TrailPoint(down.position.x, down.position.y, down.uptimeMillis)
                    var last = down.position
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                        change.historical.forEach { points += TrailPoint(it.position.x, it.position.y, it.uptimeMillis) }
                        points += TrailPoint(change.position.x, change.position.y, change.uptimeMillis)
                        if ((change.position - last).getDistance() > 40.dp.toPx()) { last = change.position; onCross() }
                    }
                    scope.launch { fade.animateTo(0f, tween(620)) }
                }
            }
        )
    ) {
        Canvas(Modifier.fillMaxSize()) {
            size = this.size
            if (points.size > 1 && fade.value > 0f) with(painter) { draw(style, points, hues, fade.value, now, 38.dp.toPx()) }
        }
        if (!plain && !mine) Text("Draw here", Modifier.align(Alignment.BottomCenter).padding(16.dp), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant.copy(alpha = 0.6f))
    }
}

@Composable
internal fun SoundsToy(app: YapApplication) {
    val tricks = app.repository.settings.collectAsState().value.tricks
    val colors = MaterialTheme.colorScheme
    val player = remember { KeySounds(app) }
    DisposableEffect(player) { onDispose { player.close() } }
    var volume by remember(tricks.soundVolume) { mutableFloatStateOf(tricks.soundVolume) }
    val scope = rememberCoroutineScope()
    var hit by remember { mutableIntStateOf(0) }
    LaunchedEffect(tricks.sounds) { player.use(tricks.sounds) }
    player.volume = volume
    /** A few letters and a space, the way they'd come from your thumbs. */
    fun tryOut(pack: KeySoundPack) {
        player.use(pack)
        scope.launch {
            delay(260)
            for ((zone, pan, gap) in listOf(Triple(KeyZone.LETTER, -0.6f, 105L), Triple(KeyZone.LETTER, 0.4f, 120L), Triple(KeyZone.LETTER, 0.1f, 100L), Triple(KeyZone.SPACE, 0f, 190L), Triple(KeyZone.ENTER, 0.9f, 0L))) {
                player.press(zone, pan); hit++
                delay(45); player.release(zone, pan)
                delay(gap)
            }
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        LazyVerticalGrid(GridCells.Fixed(3), Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(KeySoundPack.entries) { pack ->
                val on = tricks.sounds == pack
                val back by animateColorAsState(if (on) colors.primary else colors.surfaceContainerHighest, tween(140), label = "pack")
                // It jumps with each key.
                val jump = remember { Animatable(0f) }
                LaunchedEffect(hit) { if (on && hit > 0) { jump.snapTo(1f); jump.animateTo(0f, springy(dampingRatio = 0.35f, stiffness = 900f)) } }
                Column(
                    Modifier.fillMaxWidth().height(86.dp).graphicsLayer { val s = 1f - 0.07f * jump.value; scaleX = s; scaleY = s }.clip(carved(if (on) 18.dp else 28.dp)).background(back)
                        .clickable { app.haptics.keyPress(); app.change { it.copy(sounds = pack) }; tryOut(pack) }.padding(horizontal = 10.dp),
                    verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Text(pack.label, style = MaterialTheme.typography.titleSmallEmphasized, color = if (on) colors.onPrimary else colors.onSurface, maxLines = 1)
                    Text(pack.feel, style = MaterialTheme.typography.labelSmall, color = (if (on) colors.onPrimary else colors.onSurfaceVariant).copy(alpha = 0.8f), maxLines = 3, textAlign = TextAlign.Center)
                }
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Pick("Silent", tricks.sounds == null, { app.haptics.play(YapHaptic.UNDO); app.change { it.copy(sounds = null) } })
            Slider(volume, { volume = it }, Modifier.weight(1f), onValueChangeFinished = { app.change { it.copy(soundVolume = volume) }; tricks.sounds?.let(::tryOut) })
        }
        Text("Quiet while your phone is on silent or vibrate", style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun KeyCapsToy(app: YapApplication) {
    val tricks = app.repository.settings.collectAsState().value.tricks
    val colors = MaterialTheme.colorScheme
    val tall = if (androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < 480) 50.dp else 84.dp
    ToyFrame(top = {
        Column(Modifier.fillMaxWidth().clip(carved(30.dp)).background(colors.surfaceContainer).padding(16.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            listOf("alo", "hi!").forEachIndexed { r, row ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    row.forEach { c ->
                        var down by remember { mutableStateOf(false) }
                        ToyKey(
                            c.toString(), tricks.keyCaps, down, Modifier.weight(1f).pointerInput(Unit) { detectTapGestures(onPress = { down = true; app.haptics.keyPress(); tryAwaitRelease(); down = false }) },
                            height = tall, text = MaterialTheme.typography.headlineLarge
                        )
                    }
                    if (r == 1) {
                        var down by remember { mutableStateOf(false) }
                        val press = Modifier.pointerInput(Unit) { detectTapGestures(onPress = { down = true; app.haptics.keyPress(); tryAwaitRelease(); down = false }) }
                        val cut = tricks.enterShape.polygon
                        Box(Modifier.weight(1.25f).height(tall).then(press), contentAlignment = Alignment.Center) {
                            if (cut != null) YapMorphBadge(cut, MaterialShapes.Circle, down, if (down) colors.primaryContainer else colors.primary, tall - 2.dp, rotateDegrees = 70f) { Icon(Icons.AutoMirrored.Rounded.KeyboardReturn, "Enter", Modifier.size(28.dp), tint = if (down) colors.onPrimaryContainer else colors.onPrimary) }
                            else ToyKey("⏎", tricks.keyCaps, down, Modifier.fillMaxWidth(), back = colors.primary, ink = colors.onPrimary, height = tall, text = MaterialTheme.typography.headlineMedium)
                        }
                    }
                }
            }
        }
    }) {
        Text(tricks.keyCaps.about, style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            KeyCapStyle.entries.forEach { s -> Pick(s.label, s == tricks.keyCaps, { app.haptics.lightClick(); app.change { it.copy(keyCaps = s) } }) }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            EnterShape.entries.forEach { e ->
                val on = e == tricks.enterShape
                val grown by animateFloatAsState(if (on) 1.18f else 1f, springy(dampingRatio = 0.42f, stiffness = 600f), label = "enter")
                Box(
                    Modifier.size(44.dp).graphicsLayer { scaleX = grown; scaleY = grown; rotationZ = (grown - 1f) * 120f }.clip(CircleShape).clickable(onClickLabel = "Enter as a ${e.label.lowercase()}") { app.haptics.play(YapHaptic.DETENT); app.change { it.copy(enterShape = e) } },
                    contentAlignment = Alignment.Center
                ) {
                    val hue = if (on) colors.primary else colors.surfaceContainerHighest
                    e.polygon?.let { YapMorphBadge(it, it, false, hue, 38.dp) {} } ?: Box(Modifier.size(38.dp, 30.dp).background(hue, carved(9.dp)))
                }
            }
        }
    }
}

@Composable
internal fun LensToy(app: YapApplication) {
    val text = "Your words run past, and the cursor stays where you can see it. Handy, isn't it? Go on, slide along."
    var lens by remember { mutableStateOf(LensView(text, 24, LensGear.LETTER)) }
    var down by remember { mutableStateOf(false) }
    val style = app.repository.settings.collectAsState().value.tricks.keyCaps
    ToyFrame(top = {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            LensCard(lens)
            Text(
                androidx.compose.ui.text.buildAnnotatedString { append(text.take(lens.at)); pushStyle(androidx.compose.ui.text.SpanStyle(color = MaterialTheme.colorScheme.primary)); append("|"); pop(); append(text.drop(lens.at)) },
                Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }) {
        Text(if (down) "Now higher" else "Slide along the space bar", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Box(Modifier.height(130.dp).fillMaxWidth(), contentAlignment = Alignment.BottomCenter) {
            ToyKey("space", style, down, Modifier.fillMaxWidth().pointerInput(Unit) {
                awaitEachGesture {
                    val first = awaitFirstDown()
                    first.consume()
                    down = true
                    var done = 0
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == first.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                        val gear = LensSteps.gear(first.position.y - change.position.y, density, lens.gear)
                        if (gear != lens.gear) app.haptics.play(YapHaptic.THOCK)
                        val steps = ((change.position.x - first.position.x) / 12.dp.toPx()).toInt()
                        val stride = if (gear == LensGear.LETTER) 1 else 3
                        val go = (steps - done) / stride
                        val to = LensSteps.move(text, lens.at, go, gear)
                        if (go != 0) { done += go * stride; app.haptics.cursorDetent(to) }
                        lens = lens.copy(at = to, gear = gear)
                    }
                    lens = lens.copy(gear = LensGear.LETTER)
                    down = false
                }
            }, height = 62.dp, text = MaterialTheme.typography.titleMedium)
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun StickersToy(app: YapApplication) {
    val all by app.stickers.all.collectAsState()
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    var cutting by remember { mutableStateOf(false) }
    var newest by remember { mutableStateOf<String?>(null) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        cutting = true
        scope.launch {
            val made = app.stickers.add(app, uri)
            cutting = false
            if (made == null) { app.haptics.play(YapHaptic.WOBBLE); app.emit("That picture couldn't be opened") }
            else { newest = made.name; app.haptics.play(YapHaptic.SPARKLE) }
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            if (all.isEmpty() && !cutting) Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                val turn = looping(14_000)
                YapMorphBadge(MaterialShapes.Cookie12Sided, MaterialShapes.Cookie12Sided, false, colors.tertiary, 150.dp, Modifier.graphicsLayer { rotationZ = turn.value * 360f }) {
                    Icon(Icons.Rounded.AddPhotoAlternate, null, Modifier.size(58.dp).graphicsLayer { rotationZ = -turn.value * 360f }, tint = colors.onTertiary)
                }
                Text("A pet, a friend, your lunch", style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant)
            }
            else LazyVerticalGrid(GridCells.Fixed(3), Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(all, key = { it.name }) { file ->
                    val pop = remember { Animatable(if (file.name == newest) 0f else 1f) }
                    LaunchedEffect(Unit) { pop.animateTo(1f, springy(dampingRatio = 0.4f, stiffness = 300f)) }
                    Box(Modifier.fillMaxWidth().height(116.dp).animateItem().graphicsLayer { scaleX = pop.value; scaleY = pop.value; rotationZ = (1f - pop.value) * -30f }, contentAlignment = Alignment.Center) {
                        Sticker(file, Modifier.fillMaxSize().padding(4.dp))
                        Box(Modifier.align(Alignment.TopEnd).size(30.dp).clip(CircleShape).background(colors.surfaceContainerHighest).clickable(onClickLabel = "Throw this one away") { app.haptics.play(YapHaptic.UNDO); app.stickers.remove(file) }, contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.Close, "Throw this one away", Modifier.size(16.dp), tint = colors.onSurfaceVariant)
                        }
                    }
                }
            }
            if (cutting) Column(Modifier.clip(carved(28.dp)).background(colors.surfaceContainerHighest).padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                LoadingIndicator(Modifier.size(64.dp))
                Text("Cutting it out", Modifier.padding(top = 8.dp), style = MaterialTheme.typography.titleMedium)
            }
        }
        Button({ app.haptics.lightClick(); pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, shapes = ButtonDefaults.shapes(), enabled = !cutting, modifier = Modifier.fillMaxWidth().height(54.dp)) {
            Icon(Icons.Rounded.AddPhotoAlternate, null, Modifier.padding(end = 8.dp).size(20.dp)); Text("Make one from a photo", style = MaterialTheme.typography.titleMediumEmphasized)
        }
    }
}
