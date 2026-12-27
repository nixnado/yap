package com.yapdictate.android.ui.screens.playground

import androidx.compose.runtime.mutableFloatStateOf
import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.ribbon
import androidx.compose.ui.graphics.RectangleShape
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.carvedAt
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Toys
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.SetupStatus
import com.yapdictate.android.core.KeyboardTricks
import com.yapdictate.android.core.Trick
import com.yapdictate.android.ime.EmojiCatalog
import com.yapdictate.android.ime.YapWords
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.yap
import kotlinx.coroutines.launch
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random

/** Everything the keyboard can do, each acting itself out on a wall. Tap one to play with it. */
@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
fun Playground(activity: MainActivity, setup: SetupStatus, onClose: () -> Unit) {
    val app = activity.yap
    var open by rememberSaveable { mutableStateOf(activity.playFirst) }
    LaunchedEffect(activity.playFirst) { activity.playFirst?.let { open = it; activity.playFirst = null } }
    val wall = rememberLazyGridState()
    LaunchedEffect(Unit) {
        if (!app.repository.settings.value.tricks.seen) app.repository.updateSettings { it.copy(tricks = it.tricks.copy(seen = true)) }
        launch { YapWords.load(app) }
        EmojiCatalog.load(app)
    }
    BackHandler { if (open != null) open = null else onClose() }

    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
        SharedTransitionLayout {
            AnimatedContent(
                open != null, transitionSpec = { fadeIn(tween(220, delayMillis = 60)) togetherWith fadeOut(tween(160)) }, label = "playground"
            ) { staged ->
                if (!staged) Wall(activity, wall, this@SharedTransitionLayout, this, onOpen = { app.haptics.play(YapHaptic.THOCK); open = it }, onClose = onClose)
                else Stage(activity, setup, open ?: remember { acts.first().trick }, this@SharedTransitionLayout, this, onTurn = { open = it }, onClose = { app.haptics.lightClick(); open = null })
            }
        }
    }
}

/** The tile and the stage it grows into are one and the same. */
@OptIn(ExperimentalSharedTransitionApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Modifier.grows(trick: Trick, shared: SharedTransitionScope, scope: AnimatedContentScope, corner: androidx.compose.ui.unit.Dp): Modifier = with(shared) {
    val spring = MaterialTheme.motionScheme.defaultSpatialSpec<androidx.compose.ui.geometry.Rect>()
    sharedBounds(
        rememberSharedContentState(trick), scope, enter = fadeIn(tween(160)), exit = fadeOut(tween(160)), boundsTransform = { _, _ -> spring },
        resizeMode = SharedTransitionScope.ResizeMode.RemeasureToBounds, clipInOverlayDuringTransition = OverlayClip(carvedAt(corner))
    )
}

@OptIn(ExperimentalSharedTransitionApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Wall(activity: MainActivity, state: LazyGridState, shared: SharedTransitionScope, scope: AnimatedContentScope, onOpen: (Trick) -> Unit, onClose: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val settings by activity.yap.repository.settings.collectAsState()
    val edges = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
    val way = LocalLayoutDirection.current
    // Room for twice as many, held sideways.
    val across = if (LocalConfiguration.current.screenWidthDp >= 600) 4 else 2
    Box(Modifier.fillMaxSize()) {
        LazyVerticalGrid(
            GridCells.Fixed(across), Modifier.fillMaxSize(), state,
            contentPadding = PaddingValues(
                start = edges.calculateStartPadding(way) + 14.dp, end = edges.calculateEndPadding(way) + 14.dp, top = edges.calculateTopPadding() + 14.dp, bottom = edges.calculateBottomPadding() + 28.dp
            ),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            item(span = { GridItemSpan(across) }, key = "top") {
                Column(Modifier.padding(start = 6.dp, top = 56.dp, bottom = 6.dp)) {
                    Text("Playground", style = MaterialTheme.typography.displayMediumEmphasized, color = colors.primary)
                    val done = acts.count { it.trick.name in settings.tricks.done }
                    Text(
                        if (done == 0) "${acts.size} things your keyboard can do. Go on, poke them." else "$done of ${acts.size} pulled off",
                        style = MaterialTheme.typography.titleMedium, color = colors.onSurfaceVariant
                    )
                }
            }
            for (chapter in Chapter.entries) {
                item(span = { GridItemSpan(across) }, key = chapter.name) {
                    Row(Modifier.padding(start = 6.dp, top = 20.dp, bottom = 2.dp), verticalAlignment = Alignment.Bottom) {
                        Text(chapter.title, style = MaterialTheme.typography.headlineSmallEmphasized, color = colors.onSurface)
                        Text(chapter.about, Modifier.padding(start = 10.dp, bottom = 3.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, maxLines = 1)
                    }
                }
                items(acts.filter { it.chapter == chapter }, key = { it.trick.name }, span = { GridItemSpan(if (it.wide) 2 else 1) }) { act ->
                    Tile(act, settings.tricks, Modifier.grows(act.trick, shared, scope, 30.dp)) { onOpen(act.trick) }
                }
            }
        }
        // What goes by under the clock thins out, and the way out keeps a colour no tile has.
        Box(Modifier.fillMaxWidth().height(edges.calculateTopPadding() + 10.dp).background(Brush.verticalGradient(0f to colors.surface.copy(alpha = 0.95f), 0.6f to colors.surface.copy(alpha = 0.7f), 1f to colors.surface.copy(alpha = 0f))))
        FilledIconButton(
            onClose, shapes = IconButtonDefaults.shapes(), colors = IconButtonDefaults.filledIconButtonColors(containerColor = colors.inverseSurface, contentColor = colors.inverseOnSurface),
            modifier = Modifier.padding(start = edges.calculateStartPadding(way) + 14.dp, top = edges.calculateTopPadding() + 8.dp).size(46.dp)
        ) { Icon(Icons.Rounded.Close, "Close the Playground") }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Tile(act: Act, tricks: KeyboardTricks, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val on = act.trick.isOn(tricks)
    val back = act.hue.back(colors)
    val ink = act.hue.ink(colors)
    val touch = remember { MutableInteractionSource() }
    val down by touch.collectIsPressedAsState()
    val squash by animateFloatAsState(if (down) 0.95f else 1f, springy(dampingRatio = 0.45f, stiffness = 700f), label = "squash")
    val corner by animateDpAsState(if (down) 44.dp else 30.dp, springy(dampingRatio = 0.5f, stiffness = 600f), label = "corner")
    Box(
        Modifier.graphicsLayer { scaleX = squash; scaleY = squash }.then(modifier).fillMaxWidth().height(if (act.wide) 158.dp else 178.dp)
            .clip(carvedAt(corner)).background(back).clickable(touch, null, role = Role.Button, onClickLabel = act.line, onClick = onClick)
    ) {
        Box(Modifier.fillMaxSize().padding(top = if (act.wide) 34.dp else 44.dp).graphicsLayer { alpha = if (on) 1f else 0.45f }, contentAlignment = Alignment.Center) { Mini(act.trick, ink, back) }
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 14.dp, top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(act.title, Modifier.weight(1f), style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 2)
            if (act.trick.name in tricks.done) YapMorphBadge(MaterialShapes.Cookie9Sided, MaterialShapes.Cookie9Sided, false, ink, 22.dp) { Icon(Icons.Rounded.Check, "Done", Modifier.size(14.dp), tint = back) }
            else if (!on) Text("Off", style = MaterialTheme.typography.labelMedium, color = ink.copy(alpha = 0.7f))
        }
    }
}

@OptIn(ExperimentalSharedTransitionApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Stage(activity: MainActivity, setup: SetupStatus, open: Trick, shared: SharedTransitionScope, scope: AnimatedContentScope, onTurn: (Trick) -> Unit, onClose: () -> Unit) {
    val app = activity.yap
    val pages = rememberPagerState(acts.indexOfFirst { it.trick == open }.coerceAtLeast(0)) { acts.size }
    val now = acts[pages.settledPage]
    LaunchedEffect(pages.settledPage) { onTurn(now.trick) }
    // Asked for another one from outside.
    LaunchedEffect(open) { val at = acts.indexOfFirst { it.trick == open }; if (at >= 0 && at != pages.settledPage && !pages.isScrollInProgress) pages.scrollToPage(at) }
    var practising by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(pages.currentPage) { practising = false; if (pages.isScrollInProgress) app.haptics.play(YapHaptic.DETENT) }
    BackHandler(practising) { practising = false }
    HorizontalPager(pages, Modifier.fillMaxSize(), beyondViewportPageCount = 0, userScrollEnabled = !practising, key = { acts[it].trick.name }) { page ->
        val act = acts[page]
        StagePage(activity, setup, act, practising && page == pages.currentPage, { practising = it }, onClose, if (act == now) Modifier.grows(act.trick, shared, scope, 0.dp) else Modifier, "${page + 1} of ${acts.size}")
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StagePage(activity: MainActivity, setup: SetupStatus, act: Act, practising: Boolean, onPractise: (Boolean) -> Unit, onClose: () -> Unit, modifier: Modifier, place: String) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    val settings by app.repository.settings.collectAsState()
    val back = act.hue.back(colors)
    val ink = act.hue.ink(colors)
    val edges = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
    val way = LocalLayoutDirection.current
    val typing = WindowInsets.ime.asPaddingValues().calculateBottomPadding()
    val cheer = remember { Cheer() }
    LaunchedEffect(act) { app.tricks.collect { if (it == act.trick) cheer.go() } }

    val screen = LocalConfiguration.current
    // Held sideways, what it's called goes beside it.
    val sideways = screen.screenWidthDp > screen.screenHeightDp
    val title: @Composable (Modifier) -> Unit = { m ->
        Column(m) {
            Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 22.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(46.dp).clip(CircleShape).background(ink.copy(alpha = 0.14f)).clickable(onClickLabel = "Back to the wall", onClick = onClose), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Close, "Back to the wall", tint = ink)
                }
                Spacer(Modifier.weight(1f))
                Text(place, style = MaterialTheme.typography.labelLargeEmphasized, color = ink.copy(alpha = 0.75f))
            }
            AnimatedVisibility(!practising || sideways) {
                Column(Modifier.padding(horizontal = 24.dp, vertical = 12.dp)) {
                    Text(act.title, style = MaterialTheme.typography.displaySmallEmphasized, color = ink)
                    Text(act.line, Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyLarge, color = ink.copy(alpha = 0.86f))
                }
            }
        }
    }
    Box(modifier.fillMaxSize().background(back)) {
        Row(Modifier.fillMaxSize().padding(start = edges.calculateStartPadding(way), end = if (sideways) 0.dp else edges.calculateEndPadding(way), top = edges.calculateTopPadding())) {
        if (sideways) title(Modifier.weight(0.6f))
        Column(Modifier.weight(1f).fillMaxHeight()) {
            if (!sideways) title(Modifier)
            if (practising && !sideways) Spacer(Modifier.height(10.dp))
            Surface(Modifier.fillMaxWidth().weight(1f), shape = if (sideways) carved(topStart = 38.dp, bottomStart = 38.dp) else carved(topStart = 38.dp, topEnd = 38.dp), color = colors.surface, contentColor = colors.onSurface) {
                Column(Modifier.fillMaxSize().padding(end = if (sideways) edges.calculateEndPadding(way) else 0.dp, bottom = maxOf(edges.calculateBottomPadding() + 10.dp, typing + 8.dp))) {
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        AnimatedContent(practising, transitionSpec = { (fadeIn(tween(200)) + scaleIn(springy(dampingRatio = 0.75f, stiffness = 500f), 0.94f)) togetherWith fadeOut(tween(100)) }, label = "stage") { real ->
                            if (real) PracticeRoom(activity, act, cheer) else Toy(activity, act.trick, act.hue)
                        }
                    }
                    AnimatedVisibility(!practising) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            val on = act.trick.isOn(settings.tricks)
                            if (act.trick.switched(settings.tricks, true) != null) OnOff(on) { want ->
                                app.haptics.play(if (want) YapHaptic.CLUNK else YapHaptic.UNDO)
                                app.repository.updateSettings { it.copy(tricks = act.trick.switched(it.tricks, want) ?: it.tricks) }
                            }
                            Button(
                                onClick = {
                                    app.haptics.lightClick()
                                    if (!setup.keyboardEnabled) activity.openKeyboardSettings()
                                    else if (!setup.keyboardSelected) activity.showKeyboardPicker()
                                    else {
                                        // There'd be nothing to see with it off.
                                        if (!on) app.repository.updateSettings { it.copy(tricks = act.trick.switched(it.tricks, true) ?: it.tricks) }
                                        onPractise(true)
                                    }
                                },
                                shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1f).height(60.dp),
                                colors = ButtonDefaults.buttonColors(containerColor = if (act.hue == Hue.FIRST || act.hue == Hue.FIRST_SOFT) colors.primary else if (act.hue == Hue.SECOND || act.hue == Hue.SECOND_SOFT) colors.secondary else colors.tertiary, contentColor = if (act.hue == Hue.FIRST || act.hue == Hue.FIRST_SOFT) colors.onPrimary else if (act.hue == Hue.SECOND || act.hue == Hue.SECOND_SOFT) colors.onSecondary else colors.onTertiary)
                            ) {
                                Icon(Icons.Rounded.Keyboard, null, Modifier.padding(end = 8.dp).size(22.dp))
                                Text(if (!setup.keyboardEnabled) "Turn alo Keyboard on" else if (!setup.keyboardSelected) "Switch to alo" else "Try it for real", style = MaterialTheme.typography.titleMediumEmphasized, maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(minFontSize = 11.sp, maxFontSize = 16.sp))
                            }
                        }
                    }
                }
            }
        }
        }
        CheerOver(cheer, listOf(colors.primary, colors.tertiary, colors.secondary, back))
    }
}

/** A switch big enough to enjoy. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun OnOff(on: Boolean, onChange: (Boolean) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val back by animateColorAsState(if (on) colors.primaryContainer else colors.surfaceContainerHighest, tween(200), label = "back")
    val corner by animateDpAsState(if (on) 20.dp else 30.dp, springy(dampingRatio = 0.5f, stiffness = 500f), label = "corner")
    Row(
        Modifier.height(60.dp).clip(carvedAt(corner)).background(back).clickable(role = Role.Switch) { onChange(!on) }.padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Switch(on, onCheckedChange = null, thumbContent = if (on) { { Icon(Icons.Rounded.Check, null, Modifier.size(16.dp)) } } else null)
        Text(if (on) "On" else "Off", style = MaterialTheme.typography.titleMediumEmphasized, color = if (on) colors.onPrimaryContainer else colors.onSurfaceVariant)
    }
}

// ---------- you did it ----------

/** Something to throw in the air. */
internal class Cheer {
    val flight = Animatable(1f)
    var times by mutableIntStateOf(0)
        private set
    fun go() { times++ }
}

@Composable
private fun CheerOver(cheer: Cheer, hues: List<Color>) {
    if (cheer.times == 0) return
    LaunchedEffect(cheer.times) { cheer.flight.snapTo(0f); cheer.flight.animateTo(1f, tween(1_500, easing = LinearEasing)) }
    val bits = remember(cheer.times) { val r = Random(cheer.times * 31); List(46) { floatArrayOf(r.nextFloat(), r.nextFloat(), r.nextFloat(), r.nextFloat(), r.nextFloat()) } }
    Canvas(Modifier.fillMaxSize()) {
        val t = cheer.flight.value
        if (t >= 1f) return@Canvas
        val from = Offset(size.width / 2, size.height * 0.36f)
        bits.forEachIndexed { i, (a, b, c, d, e) ->
            val angle = a * 6.2832f
            val far = (0.25f + 0.75f * b) * size.width * 0.72f
            val out = 1f - (1f - t) * (1f - t) * (1f - t)
            val x = from.x + cos(angle) * far * out
            val y = from.y + sin(angle) * far * out * 0.8f + t * t * size.height * 0.34f
            val big = (5f + 9f * c) * density * (1f - t * t)
            val hue = hues[i % hues.size].copy(alpha = (1.6f - 1.6f * t).coerceIn(0f, 1f))
            if (d < 0.5f) drawCircle(hue, big * 0.6f, Offset(x, y))
            else rotateAround(e * 360f + t * 540f * (d - 0.3f), Offset(x, y)) { drawRoundRect(hue, Offset(x - big / 2, y - big / 4), androidx.compose.ui.geometry.Size(big, big / 2), androidx.compose.ui.geometry.CornerRadius(big / 6)) }
        }
    }
}

private inline fun androidx.compose.ui.graphics.drawscope.DrawScope.rotateAround(degrees: Float, pivot: Offset, crossinline block: androidx.compose.ui.graphics.drawscope.DrawScope.() -> Unit) {
    drawContext.canvas.save()
    drawContext.transform.rotate(degrees, pivot)
    block()
    drawContext.canvas.restore()
}

/** The way in, on the Yap page until you've been, and over the keyboard's settings. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun PlaygroundDoor(done: Int, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val finish = LocalFinish.current
    val ink = if (finish.isFlowing) finish.onRibbon else colors.onTertiary
    Row(
        modifier.fillMaxWidth().clip(carved(32.dp)).ribbon(RectangleShape, colors.tertiary, forWords = true).clickable(onClickLabel = "Open the Playground", onClick = onOpen).padding(start = 22.dp, end = 16.dp, top = 16.dp, bottom = 16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f).padding(end = if (finish.isFlowing) 14.dp else 0.dp)) {
            Text("Playground", style = MaterialTheme.typography.headlineSmallEmphasized, color = ink)
            Text(
                if (done == 0) "${acts.size} new things on your keyboard, all there to be poked" else "$done of ${acts.size} pulled off",
                style = MaterialTheme.typography.bodyMedium, color = ink.copy(alpha = if (finish.isFlowing) 0.94f else 0.85f)
            )
        }
        // It lies still on quiet paper.
        val turn = if (finish.isFlowing) remember { mutableFloatStateOf(0f) } else looping(9_000)
        YapMorphBadge(MaterialShapes.Sunny, MaterialShapes.Sunny, false, if (finish.isFlowing) ink.copy(alpha = 0.2f) else ink, 62.dp, Modifier.graphicsLayer { rotationZ = turn.value * 360f }) {
            Icon(Icons.Rounded.Toys, null, Modifier.size(28.dp).graphicsLayer { rotationZ = -turn.value * 360f }, tint = if (finish.isFlowing) ink else colors.tertiary)
        }
    }
}
