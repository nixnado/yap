package com.yapdictate.android.camera

import androidx.camera.compose.CameraXViewfinder
import androidx.camera.core.ImageCapture
import androidx.camera.core.SurfaceOrientedMeteringPointFactory
import androidx.camera.viewfinder.compose.MutableCoordinateTransformer
import androidx.camera.viewfinder.core.ImplementationMode
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Cameraswitch
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.FlashAuto
import androidx.compose.material.icons.rounded.FlashOff
import androidx.compose.material.icons.rounded.FlashOn
import androidx.compose.material.icons.rounded.Payments
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.TextFields
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialShapes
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.round
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.Code
import com.yapdictate.android.people.PersonFace
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.ribbon
import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.yap
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun CameraScreen(activity: CameraActivity) {
    val colors = MaterialTheme.colorScheme
    val who = activity.person
    val shot = activity.shot
    LaunchedEffect(activity.done) { if (activity.done != null) { delay(2_200); activity.done = null } }
    androidx.activity.compose.BackHandler(enabled = shot != null) { activity.again() }
    Box(Modifier.fillMaxSize().background(Color.Black).windowInsetsPadding(WindowInsets.safeDrawing)) {
        Column(Modifier.fillMaxSize().padding(bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth().height(56.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Round(Icons.Rounded.Close, "Close") { activity.yap.haptics.lightClick(); activity.finish() }
                Spacer(Modifier.weight(1f))
                if (who != null) Surface(shape = CircleShape, color = colors.surfaceContainerHigh, contentColor = colors.onSurface) {
                    Row(Modifier.padding(start = 6.dp, end = 14.dp, top = 5.dp, bottom = 5.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PersonFace(who, activity.yap.repository.settings.collectAsState().value.look, "", 28.dp)
                        Text("For ${who.name}", style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 200.dp))
                    }
                }
                Spacer(Modifier.weight(1f))
                Spacer(Modifier.size(48.dp))
            }
            Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
                when {
                    shot != null -> Image(shot.picture.asImageBitmap(), "What you took", Modifier.clip(carved(30.dp)), contentScale = ContentScale.Fit)
                    !activity.isAllowed -> Told(if (activity.isRefused) "alo may not use the camera" else "alo needs the camera for this", "Pictures stay on this phone until you send one.", if (activity.isRefused) "Open Android's settings" else null, activity::openSettings)
                    activity.eye.isBroken -> Told("The camera couldn't be opened", "Another app may be using it.", null) {}
                    else -> Finder(activity)
                }
            }
            AnimatedContent(shot, transitionSpec = { fadeIn(tween(180, delayMillis = 40)) togetherWith fadeOut(tween(90)) }, label = "below") { taken ->
                if (taken == null) Controls(activity) else After(activity)
            }
        }
        AnimatedVisibility(activity.done != null, Modifier.align(Alignment.TopCenter).padding(top = 68.dp), enter = fadeIn(tween(120)) + scaleIn(springy(0.6f, 600f), 0.8f), exit = fadeOut(tween(160))) {
            var said by remember { mutableStateOf("") }
            activity.done?.let { said = it }
            Surface(shape = carved(18.dp), color = colors.inverseSurface, contentColor = colors.inverseOnSurface) { Text(said, Modifier.padding(horizontal = 18.dp, vertical = 11.dp), style = MaterialTheme.typography.labelLarge) }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Told(title: String, about: String, action: String?, onAction: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleLargeEmphasized, color = colors.onSurface, textAlign = TextAlign.Center)
        Text(about, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
        if (action != null) Main(action, null, Modifier.padding(top = 14.dp).widthIn(max = 280.dp), onAction)
    }
}

/** What's in front of you. Tap to focus, pinch to get nearer, tap twice for the other side. */
@Composable
private fun Finder(activity: CameraActivity) {
    val eye = activity.eye
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    val request = eye.surface
    val there = remember { Animatable(0f) }
    LaunchedEffect(request != null) { if (request != null) there.animateTo(1f, tween(260)) }
    val map = remember { MutableCoordinateTransformer() }
    var touched by remember { mutableStateOf<Offset?>(null) }
    val ring = remember { Animatable(0f) }
    Box(Modifier.aspectRatio(3f / 4f).clip(carved(36.dp)).background(colors.surfaceContainerLow)) {
        if (request != null) CameraXViewfinder(
            request, Modifier.fillMaxSize().graphicsLayer { alpha = there.value }
                .pointerInput(eye) { detectTransformGestures { _, _, by, _ -> if (by != 1f) eye.zoom(eye.near * by) } }
                .pointerInput(eye, request) {
                    detectTapGestures(onDoubleTap = { if (eye.hasFront) { activity.yap.haptics.lightClick(); eye.turnRound() } }) { at ->
                        activity.yap.haptics.keyTick()
                        val on = with(map) { at.transform() }
                        eye.focus(SurfaceOrientedMeteringPointFactory(request.resolution.width.toFloat(), request.resolution.height.toFloat()).createPoint(on.x, on.y))
                        touched = at
                        scope.launch { ring.snapTo(1.35f); ring.animateTo(1f, springy(0.6f, 500f)); delay(500); touched = null }
                    }
                },
            implementationMode = ImplementationMode.EMBEDDED, coordinateTransformer = map, contentScale = ContentScale.Crop
        )
        touched?.let { at -> Box(Modifier.offset { at.round() - IntOffset(32.dp.roundToPx(), 32.dp.roundToPx()) }.size(64.dp).graphicsLayer { scaleX = ring.value; scaleY = ring.value }.border(2.dp, Color.White.copy(alpha = 0.9f), CircleShape)) }
        Column(Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            activity.code?.let { CodePill(activity, it) }
            Nearer(activity)
        }
    }
}

/** How near, as far as this side of the phone goes. */
@Composable
private fun Nearer(activity: CameraActivity) {
    val eye = activity.eye
    val steps = remember(eye.reach) { listOf(0.5f, 1f, 2f, 5f).filter { it in eye.reach.start - 0.04f..eye.reach.endInclusive || it == 1f } }
    if (steps.size < 2) return
    val at = steps.lastOrNull { eye.near >= it - 0.06f } ?: steps.first()
    Row(Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        steps.forEach { step ->
            val on = step == at
            val now = if (on) eye.near else step
            val said = if (abs(now - Math.round(now)) < 0.05f) "${Math.round(now)}" else "%.1f".format(now).removePrefix("0")
            Box(
                Modifier.size(38.dp).clip(CircleShape).background(if (on) Color.White.copy(alpha = 0.22f) else Color.Transparent)
                    .clickable(role = Role.Button) { activity.yap.haptics.play(YapHaptic.DETENT); eye.zoom(step) }.semantics { contentDescription = "Zoom $step times" }, contentAlignment = Alignment.Center
            ) { Text(if (on) "$said×" else said, style = MaterialTheme.typography.labelMedium, color = Color.White, maxLines = 1) }
        }
    }
}

@Composable
private fun CodePill(activity: CameraActivity, code: Code) {
    val colors = MaterialTheme.colorScheme
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Surface({ activity.open(code) }, shape = CircleShape, color = colors.inverseSurface, contentColor = colors.inverseOnSurface) {
            Row(Modifier.heightIn(min = 44.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(when (code) { is Code.Web -> Icons.Rounded.Public; is Code.Pay -> Icons.Rounded.Payments; is Code.Wifi -> Icons.Rounded.Wifi; is Code.Words -> Icons.Rounded.ContentCopy }, null, Modifier.size(18.dp))
                Text(code.label, Modifier.widthIn(max = 210.dp), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (activity.takesWords && code !is Code.Wifi && code !is Code.Pay) Surface({ activity.putInWords(code.raw) }, shape = CircleShape, color = colors.primary, contentColor = colors.onPrimary) {
            Box(Modifier.heightIn(min = 44.dp).padding(horizontal = 16.dp), contentAlignment = Alignment.Center) { Text(if (code is Code.Web) "Put the link in" else "Put it in", style = MaterialTheme.typography.labelLarge, maxLines = 1) }
        }
    }
}

@Composable
private fun Controls(activity: CameraActivity) {
    val eye = activity.eye
    Row(Modifier.fillMaxWidth().padding(horizontal = 36.dp, vertical = 22.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        if (eye.hasFront) Round(Icons.Rounded.Cameraswitch, if (eye.isFront) "The back camera" else "The front camera", 54) { activity.yap.haptics.lightClick(); eye.turnRound() } else Spacer(Modifier.size(54.dp))
        Shutter(activity)
        if (eye.hasFlash) Round(
            when (eye.flash) { ImageCapture.FLASH_MODE_ON -> Icons.Rounded.FlashOn; ImageCapture.FLASH_MODE_AUTO -> Icons.Rounded.FlashAuto; else -> Icons.Rounded.FlashOff },
            when (eye.flash) { ImageCapture.FLASH_MODE_ON -> "Flash is on"; ImageCapture.FLASH_MODE_AUTO -> "Flash when it's dark"; else -> "Flash is off" }, 54
        ) { activity.yap.haptics.lightClick(); eye.nextFlash() } else Spacer(Modifier.size(54.dp))
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Shutter(activity: CameraActivity) {
    val touch = remember { MutableInteractionSource() }
    val pressed by touch.collectIsPressedAsState()
    val ready = activity.isAllowed && activity.eye.surface != null
    Box(
        Modifier.size(92.dp).graphicsLayer { alpha = if (ready) 1f else 0.4f }.border(4.dp, Color.White, CircleShape)
            .clickable(touch, null, enabled = ready, role = Role.Button) { activity.take() }.semantics { contentDescription = "Take a picture" }, contentAlignment = Alignment.Center
    ) {
        YapMorphBadge(MaterialShapes.Circle, MaterialShapes.Cookie9Sided, pressed || activity.isTaking, MaterialTheme.colorScheme.primary, 74.dp, ribbon = true) {
            if (activity.isTaking) CircularProgressIndicator(Modifier.size(26.dp), color = Color.White, strokeWidth = 3.dp)
        }
    }
}

/** What you can do with it, the likeliest at the bottom, under your thumb. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun After(activity: CameraActivity) {
    val nano by YapNano.status.collectAsState()
    val locked = activity.yap.repository.settings.collectAsState().value.privacyLockEnabled
    val words = activity.words
    val who = activity.person
    Column(Modifier.fillMaxWidth().padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        activity.code?.let { Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CodePill(activity, it) } }
        val written = activity.line
        if (written != null) Said(activity, "Gemini Nano wrote", written, locked) else if (!words.isNullOrBlank()) Said(activity, "It says", words, locked)
        LazyRow(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
            item { Tool(Icons.Rounded.Refresh, "Again") { activity.yap.haptics.lightClick(); activity.again() } }
            item { Tool(Icons.Rounded.Download, "Save", onClick = activity::save) }
            item { Tool(Icons.Rounded.ContentCut, "Sticker", onClick = activity::sticker) }
            if (activity.takesWords && nano == NanoStatus.Ready && written == null) item { Tool(Icons.Rounded.AutoAwesome, "Describe", busy = activity.isWriting, onClick = activity::write) }
            if (activity.takesPicture || who != null) item { Tool(Icons.Rounded.Share, "Share", onClick = activity::share) }
        }
        val main = Modifier.padding(horizontal = 14.dp)
        if (activity.takesPicture) Main("Put the picture in", null, main, activity::putIn)
        else if (who != null && who.chats.isNotEmpty()) Main("Send to ${who.name}", null, main) { activity.sendTo(who) }
        else Main("Share", Icons.Rounded.Share, main, activity::share)
    }
}

/** Words that came with it, and where they can go. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Said(activity: CameraActivity, title: String, text: String, locked: Boolean) {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth().padding(horizontal = 14.dp), carved(26.dp), colors.surfaceContainerHigh, colors.onSurface) {
        Column(Modifier.padding(start = 18.dp, end = 12.dp, top = 12.dp, bottom = 10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(if (activity.line != null) Icons.Rounded.AutoAwesome else Icons.Rounded.TextFields, null, Modifier.size(16.dp), tint = colors.primary)
                Text(title, style = MaterialTheme.typography.labelLarge, color = colors.primary)
            }
            SelectionContainer { Text(text, Modifier.padding(top = 4.dp).heightIn(max = 92.dp).verticalScroll(rememberScrollState()), style = MaterialTheme.typography.bodyLarge) }
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (activity.takesWords) Small("Put it in", Icons.Rounded.TextFields, true) { activity.putInWords(text) }
                Small("Copy", Icons.Rounded.ContentCopy, !activity.takesWords) { activity.copy(text) }
                if (!locked) Small("Note", Icons.AutoMirrored.Rounded.StickyNote2, false) { activity.note(text) }
            }
        }
    }
}

@Composable
private fun Small(label: String, icon: ImageVector, leads: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(onClick, shape = CircleShape, color = if (leads) colors.primaryContainer else colors.surfaceContainerHighest, contentColor = if (leads) colors.onPrimaryContainer else colors.onSurface) {
        Row(Modifier.heightIn(min = 42.dp).padding(start = 12.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(icon, null, Modifier.size(17.dp))
            Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1)
        }
    }
}

@Composable
private fun Tool(icon: ImageVector, label: String, busy: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(onClick, enabled = !busy, shape = carved(20.dp), color = colors.surfaceContainerHigh, contentColor = colors.onSurface) {
        Column(Modifier.size(70.dp, 62.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.5.dp) else Icon(icon, null, Modifier.size(22.dp))
            Text(label, Modifier.padding(top = 4.dp), style = MaterialTheme.typography.labelMedium, maxLines = 1)
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Main(label: String, icon: ImageVector?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val ink = if (LocalFinish.current.isFlowing) LocalFinish.current.onRibbon else MaterialTheme.colorScheme.onPrimary
    Row(
        modifier.fillMaxWidth().height(58.dp).clip(CircleShape).ribbon(CircleShape, MaterialTheme.colorScheme.primary, forWords = true).clickable(role = Role.Button, onClick = onClick),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically
    ) {
        if (icon != null) Icon(icon, null, Modifier.padding(end = 10.dp).size(20.dp), tint = ink)
        Text(label, style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun Round(icon: ImageVector, label: String, size: Int = 48, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.size(size.dp).clip(CircleShape).background(colors.surfaceContainerHigh).clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) { Icon(icon, label, Modifier.size(24.dp), tint = colors.onSurface) }
}
