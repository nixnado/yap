package com.yapdictate.android

import com.yapdictate.android.ui.theme.carved
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.IntentCompat
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.distinctUntilChanged
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.Shared
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.ime.LinkCleaner
import com.yapdictate.android.notes.notePaper
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.theme.YapTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** What you share with Yap from another app: words and links go into a note, a picture becomes a sticker. */
class ShareActivity : ComponentActivity() {
    private var cutting: Job? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (yap.repository.isPrivacyLocked()) { finish(); return }
        lifecycleScope.launch {
            yap.repository.settings.map { it.privacyLockEnabled }.distinctUntilChanged().collect { locked ->
                if (locked) {
                    cutting?.cancel()
                    finish()
                }
            }
        }
        val picture = if (intent.type?.startsWith("image/") == true) IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java) else null
        val text = (intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT) ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT))?.toString()
        val shared = if (picture == null) Shared.of(text, intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: intent.getStringExtra(Intent.EXTRA_TITLE)) { if (yap.repository.settings.value.tricks.cleanLinks) LinkCleaner.clean(it) else it } else null
        if (picture == null && shared == null) return finish()
        setContent {
            val settings by yap.repository.settings.collectAsState()
            YapTheme(settings.look) { Sheet(shared, picture, settings.privacyLockEnabled) }
        }
    }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun Sheet(shared: Shared?, picture: Uri?, locked: Boolean) {
        val colors = MaterialTheme.colorScheme
        val visible = remember { MutableTransitionState(false).apply { targetState = true } }
        /** What became of it, once something has. */
        var done by rememberSaveable { mutableStateOf<String?>(null) }
        LaunchedEffect(done) { if (done != null) { delay(1_300); visible.targetState = false } }
        LaunchedEffect(visible.isIdle, visible.currentState) { if (visible.isIdle && !visible.targetState) finish() }
        Box(
            Modifier.fillMaxSize().clickable(remember { MutableInteractionSource() }, null) { visible.targetState = false }.imePadding().navigationBarsPadding(),
            contentAlignment = Alignment.BottomCenter
        ) {
            AnimatedVisibility(
                visible, enter = slideInVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) { it } + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                exit = slideOutVertically(MaterialTheme.motionScheme.fastSpatialSpec()) { it } + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec())
            ) {
                Surface(
                    Modifier.padding(12.dp).widthIn(max = 520.dp).fillMaxWidth().clickable(remember { MutableInteractionSource() }, null) {},
                    carved(36.dp), colors.surfaceContainerHigh
                ) {
                    val fade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
                    AnimatedContent(done ?: if (locked) LOCKED else "", transitionSpec = { fadeIn(fade) togetherWith fadeOut(fade) }, label = "share") { now ->
                        when {
                            now == LOCKED -> Said(Icons.Rounded.Lock, "Privacy Lock is on", "alo keeps nothing until you turn it off.", colors.secondaryContainer, colors.onSecondaryContainer)
                            now.isNotEmpty() -> Said(Icons.Rounded.Check, now, null, colors.primary, colors.onPrimary)
                            picture != null -> Picture(picture) { done = it }
                            shared != null -> Words(shared) { done = it }
                        }
                    }
                }
            }
        }
    }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun Said(icon: ImageVector, title: String, about: String?, back: Color, ink: Color) =
        Column(Modifier.fillMaxWidth().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            var turned by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { turned = true }
            YapMorphBadge(MaterialShapes.Circle, MaterialShapes.Cookie9Sided, turned, back, 84.dp) { Icon(icon, null, Modifier.size(36.dp), tint = ink) }
            Text(title, Modifier.padding(top = 14.dp), style = MaterialTheme.typography.titleLargeEmphasized, textAlign = TextAlign.Center)
            if (about != null) Text(about, Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun Words(shared: Shared, onDone: (String) -> Unit) {
        val colors = MaterialTheme.colorScheme
        val notes by yap.notes.notes.collectAsState()
        var line by rememberSaveable { mutableStateOf("") }
        val fresh = remember { yap.notes.nextPaper() }
        Column(Modifier.padding(vertical = 18.dp)) {
            Column(Modifier.padding(horizontal = 18.dp)) {
                val paper = notePaper(fresh)
                Surface(Modifier.fillMaxWidth(), carved(26.dp), paper.sheet) {
                    Column(Modifier.padding(18.dp)) {
                        Text(shared.title, style = MaterialTheme.typography.titleLargeEmphasized, color = paper.ink.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (shared.body.isNotEmpty()) Text(shared.body, Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyMedium, color = paper.ink.text.copy(alpha = 0.8f), maxLines = 5, overflow = TextOverflow.Ellipsis)
                        TextField(
                            line, { line = it }, Modifier.fillMaxWidth().padding(top = 8.dp), placeholder = { Text("Add a line", color = paper.ink.text.copy(alpha = 0.55f)) },
                            maxLines = 3, shape = carved(18.dp), textStyle = MaterialTheme.typography.bodyLarge.copy(color = paper.ink.text),
                            colors = TextFieldDefaults.colors(
                                focusedContainerColor = paper.ink.text.copy(alpha = 0.08f), unfocusedContainerColor = paper.ink.text.copy(alpha = 0.08f), cursorColor = paper.ink.text,
                                focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent
                            )
                        )
                    }
                }
                Button(
                    onClick = {
                        if (!yap.repository.isPrivacyLocked()) {
                            yap.notes.put(YapNote(text = shared.note(line), titled = true, paper = fresh))
                            yap.notes.flush()
                            yap.haptics.play(YapHaptic.LANDED)
                            onDone("Kept as a new note")
                        }
                    },
                    shapes = ButtonDefaults.shapes(), modifier = Modifier.fillMaxWidth().padding(top = 12.dp).heightIn(min = 56.dp)
                ) {
                    Icon(Icons.AutoMirrored.Rounded.StickyNote2, null, Modifier.size(20.dp))
                    Text("New note", Modifier.padding(start = 8.dp), style = MaterialTheme.typography.titleMediumEmphasized)
                }
            }
            if (notes.isNotEmpty()) {
                Text("Or add it to", Modifier.padding(start = 30.dp, top = 16.dp, bottom = 8.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = colors.primary)
                LazyRow(contentPadding = PaddingValues(horizontal = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(notes.take(12), key = { it.id }) { note ->
                        val paper = notePaper(note.paper)
                        Surface(
                            onClick = {
                                if (!yap.repository.isPrivacyLocked()) {
                                    // As it is now: it may be open in the keyboard as well.
                                    yap.notes.find(note.id)?.let { yap.notes.put(it.copy(text = it.text.trimEnd() + "\n\n" + shared.added(line), updatedAtMillis = System.currentTimeMillis())) }
                                    yap.notes.flush()
                                    yap.haptics.play(YapHaptic.LANDED)
                                    onDone("Added to your note")
                                }
                            },
                            shape = carved(20.dp), color = paper.sheet, modifier = Modifier.width(138.dp).heightIn(min = 76.dp)
                        ) { Text(NoteText.title(note.text).ifEmpty { "Empty note" }, Modifier.padding(14.dp), style = MaterialTheme.typography.titleSmallEmphasized, color = paper.ink.text, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                    }
                }
            }
        }
    }

    @OptIn(ExperimentalMaterial3ExpressiveApi::class)
    @Composable
    private fun Picture(picture: Uri, onDone: (String) -> Unit) {
        var working by remember { mutableStateOf(false) }
        var sticker by remember { mutableStateOf<File?>(null) }
        val shown by produceState<ImageBitmap?>(null, sticker) {
            if (yap.repository.isPrivacyLocked()) return@produceState
            val decoded = withContext(Dispatchers.IO) {
                runCatching {
                    sticker?.let { BitmapFactory.decodeFile(it.path) } ?: ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, picture)) { decoder, info, _ ->
                        val most = maxOf(info.size.width, info.size.height)
                        if (most > 1_000) decoder.setTargetSize((info.size.width * 1_000 / most).coerceAtLeast(1), (info.size.height * 1_000 / most).coerceAtLeast(1))
                    }
                }.getOrNull()?.asImageBitmap()
            }
            if (!yap.repository.isPrivacyLocked()) value = decoded
        }
        Column(Modifier.fillMaxWidth().padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.heightIn(min = 160.dp, max = 260.dp), contentAlignment = Alignment.Center) {
                shown?.let { Image(it, null, Modifier.padding(6.dp).then(if (sticker == null) Modifier.clip(carved(24.dp)) else Modifier)) }
                if (working) LoadingIndicator(Modifier.size(72.dp))
            }
            Text(if (working) "Cutting it out" else "Make it a sticker?", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLargeEmphasized)
            Text("alo cuts out what stands out. You'll find it with the emoji on your keyboard.", Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Button(
                onClick = {
                    if (!yap.repository.isPrivacyLocked()) {
                        working = true
                        cutting = lifecycleScope.launch {
                            val made = yap.stickers.add(this@ShareActivity, picture)
                            if (yap.repository.isPrivacyLocked()) { working = false; return@launch }
                            working = false
                            sticker = made
                            yap.haptics.play(if (made != null) YapHaptic.SPARKLE else YapHaptic.WOBBLE)
                            if (made != null) delay(900)
                            if (yap.repository.isPrivacyLocked()) return@launch
                            onDone(if (made != null) "It's with your stickers" else "alo couldn't open that picture")
                        }
                    }
                },
                enabled = !working && sticker == null, shapes = ButtonDefaults.shapes(), modifier = Modifier.fillMaxWidth().padding(top = 14.dp).heightIn(min = 56.dp)
            ) {
                Icon(Icons.Rounded.ContentCut, null, Modifier.size(20.dp))
                Text("Cut it out", Modifier.padding(start = 8.dp), style = MaterialTheme.typography.titleMediumEmphasized)
            }
        }
    }

    private companion object {
        const val LOCKED = "\u0000locked"
    }
}
