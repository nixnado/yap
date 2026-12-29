package com.yapdictate.android.people

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.YapApplication
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.mesh.MeshBody
import com.yapdictate.android.mesh.MeshLive
import com.yapdictate.android.mesh.MeshMessage
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.theme.carved

// What there is to a message that went from alo to alo, besides its words. The same in the app and over the keyboard.

private val REACTIONS = listOf("👍", "❤️", "😂", "😮", "😢", "🙏")

/** It's a line of the chat itself, not something somebody said. */
internal val YapMessage.isAnEvent: Boolean get() = near?.body is MeshBody.Event

/** What a list says of it. A chat that doesn't allow screenshots isn't quoted in places that do. */
internal fun YapMessage.inAList(app: YapApplication, id: String?): String = when {
    near == null || app.near.chats.value[id?.let(app.near::idOf)]?.allowsScreenshots == true -> if (mine) "You: $text" else text
    mine -> "You wrote in alo"
    else -> "A message in alo"
}

/** What it answers, over the words. */
@Composable
internal fun Answered(m: YapMessage, name: String) {
    val quote = m.near?.quote ?: return
    val ink = MaterialTheme.colorScheme.let { if (m.mine) it.onPrimaryContainer else it.onSurface }
    Row(Modifier.padding(bottom = 6.dp).height(IntrinsicSize.Min)) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(ink.copy(alpha = 0.45f), CircleShape))
        Column(Modifier.padding(start = 8.dp)) {
            Text(if (quote.isMine) "You" else name, style = MaterialTheme.typography.labelMediumEmphasized, maxLines = 1)
            Text(quote.body?.let { NearChats.words(it, quote.isMine) } ?: "Not here any more", style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 230.dp))
        }
    }
}

/** The small picture that comes with a photo or a video. */
@Composable
internal fun Preview(m: YapMessage) {
    val small = (m.near?.body as? MeshBody.Media)?.media?.thumbnail?.takeIf { it.size > 0 } ?: return
    val image = remember(small) { runCatching { BitmapFactory.decodeByteArray(small.raw, 0, small.size)?.asImageBitmap() }.getOrNull() } ?: return
    Image(image, null, Modifier.padding(bottom = 6.dp).widthIn(min = 160.dp, max = 230.dp).clip(carved(14.dp)), contentScale = androidx.compose.ui.layout.ContentScale.FillWidth)
}

/** What's left of it isn't what anybody said. */
internal val YapMessage.isGone: Boolean get() = near?.body.let { it is MeshBody.Removed || it is MeshBody.Unsupported }
internal val YapMessage.slant: FontStyle? get() = if (isGone) FontStyle.Italic else null

/** Under a bubble: what the two of you made of it, and how far one of yours has got. */
@Composable
internal fun UnderIt(app: YapApplication, m: YapMessage, who: YapPerson, isLast: Boolean, modifier: Modifier = Modifier, onReact: ((String?) -> Unit)? = null) {
    val near = m.near ?: return
    val status by app.near.status.collectAsState()
    val isNear = remember(status.near, who.ids) { who.ids.firstOrNull()?.let { app.near.isNear(it.key) } == true }
    val tick = if (m.mine && isLast) NearChats.tick(near.state, isNear, who.name) else null
    val edited = if (near.editedAtMillis != null && !m.isGone) "Edited" else null
    if (near.reactions.isEmpty() && tick == null && edited == null) return
    val colors = MaterialTheme.colorScheme
    Row(modifier.padding(top = 3.dp, start = 4.dp, end = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        near.reactions.groupBy { it.emoji }.forEach { (emoji, all) ->
            val mine = all.any { it.isMine }
            Surface(
                (if (onReact == null) Modifier else Modifier.clip(carved(12.dp)).clickable(role = Role.Button, onClickLabel = if (mine) "Take it back" else "Say the same") { onReact(if (mine) null else emoji) }),
                carved(12.dp), if (mine) colors.primaryContainer else colors.surfaceContainerHighest,
            ) { Text(if (all.size > 1) "$emoji ${all.size}" else emoji, Modifier.padding(horizontal = 8.dp, vertical = 3.dp), style = MaterialTheme.typography.bodyMedium) }
        }
        listOfNotNull(edited, tick).joinToString(" · ").takeIf { it.isNotEmpty() }?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant) }
    }
}

/** Holding a message brings up what you can do with it. */
@Composable
internal fun NearMenu(app: YapApplication, m: MeshMessage?, id: String?, onDismiss: () -> Unit, onAnswer: (MeshMessage) -> Unit, onEdit: (MeshMessage) -> Unit) {
    if (m == null || id == null) return
    val isHere = m.body is MeshBody.Text || m.body is MeshBody.Media
    fun done(what: () -> Unit) { app.haptics.lightClick(); what(); onDismiss() }
    DropdownMenu(true, onDismiss) {
        if (isHere) Row(Modifier.padding(horizontal = 8.dp)) {
            for (emoji in REACTIONS) {
                val mine = m.reactions.any { it.isMine && it.emoji == emoji }
                Box(
                    Modifier.size(44.dp).clip(CircleShape).background(if (mine) MaterialTheme.colorScheme.primaryContainer else androidx.compose.ui.graphics.Color.Transparent)
                        .clickable(role = Role.Button, onClickLabel = if (mine) "Take it back" else "React") { app.haptics.play(YapHaptic.CLUNK); app.near.react(id, m.id, emoji.takeIf { !mine }); onDismiss() },
                    contentAlignment = Alignment.Center,
                ) { Text(emoji, style = MaterialTheme.typography.titleLarge) }
            }
        }
        val text = (m.body as? MeshBody.Text)?.text
        if (isHere) DropdownMenuItem(text = { Text("Answer this") }, onClick = { done { onAnswer(m) } })
        if (text != null) DropdownMenuItem(text = { Text("Copy") }, onClick = { done { app.copyToClipboard(text) } })
        if (text != null && m.isMine) DropdownMenuItem(text = { Text("Edit") }, onClick = { done { onEdit(m) } })
        if (isHere && m.isMine) DropdownMenuItem(text = { Text("Delete for both of you") }, onClick = { done { app.near.delete(id, m.id, forEverybody = true) } })
        DropdownMenuItem(text = { Text("Delete for you") }, onClick = { done { app.near.delete(id, m.id, forEverybody = false) } })
    }
}

/** Over the bar you write in: which message this answers, or that you're changing one. */
@Composable
internal fun Regarding(title: String, text: String, onStop: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth().padding(horizontal = 14.dp), carved(18.dp), colors.surfaceContainerHigh, colors.onSurface) {
        Row(Modifier.padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                Text(title, style = MaterialTheme.typography.labelLargeEmphasized, color = colors.primary)
                Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            IconButton(onStop) { Icon(Icons.Rounded.Close, "Never mind") }
        }
    }
}

/** "Ana is writing", while they are. */
@Composable
internal fun rememberDoing(app: YapApplication, who: YapPerson): String? {
    val status by app.near.status.collectAsState()
    val id = who.ids.firstOrNull()?.key ?: return null
    return when (status.live[app.near.idOf(id)]) { MeshLive.TYPING -> "${who.name} is writing"; MeshLive.RECORDING -> "${who.name} is recording"; else -> null }
}

/** A line about the chat, between the bubbles. */
@Composable
internal fun EventLine(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(vertical = 8.dp), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
}

/** For as long as it's up, no picture can be taken of it, unless the two of you have said that's fine. */
@Composable
internal fun Unpictured(window: android.view.Window?, isIt: Boolean) {
    DisposableEffect(window, isIt) {
        val secure = android.view.WindowManager.LayoutParams.FLAG_SECURE
        if (isIt) window?.addFlags(secure)
        onDispose { if (isIt) window?.clearFlags(secure) }
    }
}
