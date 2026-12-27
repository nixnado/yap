package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import kotlinx.coroutines.launch

/** Faces and signs made of ordinary characters, beside the emoji. */
@Composable
internal fun SignsDrawer(ime: YapInputMethodService, onEmoji: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val now by remember { derivedStateOf { KaomojiGroup.entries[list.firstVisibleItemIndex.coerceIn(KaomojiGroup.entries.indices)] } }
    Column(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), list, contentPadding = PaddingValues(horizontal = 8.dp)) {
            items(KaomojiGroup.entries, key = { it.name }) { group -> Signs(ime, group) }
        }
        Row(Modifier.fillMaxWidth().height(46.dp).padding(4.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            BarKey("ABC", "Back to letters", colors.secondaryContainer, colors.onSecondaryContainer) { ime.haptic(); ime.closeDrawer() }
            BarKey("☺", "Emoji", colors.primaryContainer, colors.onPrimaryContainer) { ime.yap.haptics.play(YapHaptic.THOCK); onEmoji() }
            Row(Modifier.weight(1f).fillMaxHeight().clip(carved(12.dp)).horizontalScroll(rememberScrollState()), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
                KaomojiGroup.entries.forEachIndexed { i, group ->
                    Box(
                        Modifier.fillMaxHeight().clip(carved(19.dp)).background(if (group == now) colors.primary else colors.surfaceContainer)
                            .clickable { ime.tick(); scope.launch { list.scrollToItem(i) } }.padding(horizontal = 12.dp),
                        contentAlignment = Alignment.Center
                    ) { Text(group.title, style = MaterialTheme.typography.labelLarge, color = if (group == now) colors.onPrimary else colors.onSurfaceVariant, maxLines = 1) }
                }
            }
            EmojiDelete(ime)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Signs(ime: YapInputMethodService, group: KaomojiGroup) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().padding(bottom = 6.dp)) {
        Text(group.title, Modifier.padding(start = 6.dp, top = 8.dp, bottom = 6.dp), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = colors.onSurfaceVariant)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Kaomojis.of(group).forEach { sign ->
                val pop = remember { Animatable(1f) }
                val scope = rememberCoroutineScope()
                fun put() {
                    ime.insertSign(sign.text)
                    scope.launch { pop.snapTo(0.78f); pop.animateTo(1f, springy(dampingRatio = 0.4f, stiffness = 900f)) }
                }
                Box(
                    Modifier.widthIn(min = if (group.isFace) 72.dp else 46.dp).height(44.dp).graphicsLayer { scaleX = pop.value; scaleY = pop.value }.clip(carved(16.dp))
                        .background(if (group.isFace) colors.secondaryContainer else colors.surfaceContainerHighest)
                        .clickable(remember { MutableInteractionSource() }, ripple()) { put() }.padding(horizontal = 12.dp)
                        .clearAndSetSemantics { contentDescription = sign.name; onClick { put(); true } },
                    contentAlignment = Alignment.Center
                ) { Text(sign.text, style = if (group.isFace) MaterialTheme.typography.bodyLarge else MaterialTheme.typography.titleLarge, color = if (group.isFace) colors.onSecondaryContainer else colors.onSurface, maxLines = 1) }
            }
        }
    }
}

@Composable
private fun BarKey(label: String, about: String, back: androidx.compose.ui.graphics.Color, ink: androidx.compose.ui.graphics.Color, onClick: () -> Unit) = Box(
    Modifier.widthIn(min = 52.dp).fillMaxHeight().clip(carved(12.dp)).background(back).clickable(onClickLabel = about, onClick = onClick),
    contentAlignment = Alignment.Center
) { Text(label, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = ink) }
