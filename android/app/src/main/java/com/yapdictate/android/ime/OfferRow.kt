package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import com.yapdictate.android.ui.theme.carvedAt
import androidx.compose.material.icons.rounded.Link
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.FormatListBulleted
import androidx.compose.material.icons.automirrored.rounded.Reply
import androidx.compose.material.icons.automirrored.rounded.ShortText
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Cached
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.FormatBold
import androidx.compose.material.icons.rounded.FormatQuote
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.RecordVoiceOver
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import kotlinx.coroutines.delay

/** Back to the tools, with whoever has written on its corner. */
@Composable
internal fun ControlsArrow(ime: YapInputMethodService, onShowControls: () -> Unit) {
    Box(
        Modifier.fillMaxHeight().width(30.dp).clip(carved(14.dp)).clickable(onClickLabel = "Show clipboard, snippets and settings", onClick = onShowControls),
        contentAlignment = Alignment.Center
    ) {
        Icon(Icons.Rounded.ChevronRight, "Keyboard controls", Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        WroteBadge(ime, 14.dp, Modifier.align(Alignment.TopCenter).offset(x = 5.dp, y = 4.dp))
    }
}

/** Lands a little late and a little too big, each a moment after the one before. */
@Composable
private fun Modifier.popsIn(i: Int, key: Any?): Modifier {
    val pop = remember(key) { Animatable(0f) }
    LaunchedEffect(key) {
        delay(i * 24L)
        pop.animateTo(1f, springy(dampingRatio = 0.58f, stiffness = 620f))
    }
    return graphicsLayer {
        val p = pop.value
        scaleX = 0.7f + 0.3f * p
        scaleY = scaleX
        translationY = (1f - p) * 10.dp.toPx()
        alpha = (p * 1.8f).coerceIn(0f, 1f)
    }
}

@Composable
private fun OfferChip(
    text: String, back: Color, ink: Color, modifier: Modifier = Modifier, icon: ImageVector? = null, wavy: Boolean = false, scrolls: Boolean = false, onClick: () -> Unit,
) {
    val touch = remember { MutableInteractionSource() }
    val down by touch.collectIsPressedAsState()
    val round = androidx.compose.animation.core.animateDpAsState(if (down) 9.dp else 18.dp, springy(dampingRatio = 0.6f, stiffness = 1_600f), label = "round").value
    Row(
        modifier.height(37.dp).clip(carvedAt(round)).background(back).clickable(touch, androidx.compose.material3.ripple(color = ink), onClick = onClick).padding(horizontal = 13.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (icon != null) Icon(icon, null, Modifier.padding(end = 7.dp).size(17.dp), tint = ink)
        Text(
            text.replace('\n', ' '), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelLarge, color = ink,
            // In a row that scrolls there's no end of room, and a share of that is nothing.
            modifier = (if (scrolls) Modifier.widthIn(max = 210.dp) else Modifier.weight(1f, fill = false)).then(if (!wavy) Modifier else Modifier.drawBehind {
                // It isn't sure of this one.
                val step = 3.dp.toPx()
                var x = 0f
                var up = true
                while (x < size.width) {
                    drawLine(ink.copy(alpha = 0.7f), Offset(x, size.height + if (up) 0f else 2.dp.toPx()), Offset(minOf(x + step, size.width), size.height + if (up) 2.dp.toPx() else 0f), 1.3.dp.toPx())
                    x += step; up = !up
                }
            })
        )
    }
}

/** Everything the bar offers that isn't a word. */
@Composable
internal fun OfferRow(ime: YapInputMethodService, strip: SuggestionStrip, onShowControls: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        ControlsArrow(ime, onShowControls)
        when (strip.kind) {
            StripKind.Undo -> strip.slots.firstOrNull()?.let { s ->
                OfferChip("Bring back “${s.text.trim()}”", colors.tertiaryContainer, colors.onTertiaryContainer, Modifier.popsIn(0, s.text), Icons.AutoMirrored.Rounded.Undo) { ime.pickSuggestion(s) }
            }
            StripKind.Draft -> strip.slots.firstOrNull()?.let { s ->
                OfferChip(s.text, colors.tertiaryContainer, colors.onTertiaryContainer, Modifier.popsIn(0, strip.key), Icons.Rounded.Inventory2) { ime.pickSuggestion(s) }
            }
            StripKind.Reply -> strip.slots.firstOrNull()?.let { s ->
                OfferChip("“${s.text}”", colors.primaryContainer, colors.onPrimaryContainer, Modifier.popsIn(0, s.text), Icons.AutoMirrored.Rounded.Reply) { ime.pickSuggestion(s) }
            }
            StripKind.Whose -> strip.slots.firstOrNull()?.let { s ->
                val who = ime.everyone.firstOrNull { it.id == strip.key }
                if (who != null) OfferChip("Link ${s.text} to ${who.name}", colors.primaryContainer, colors.onPrimaryContainer, Modifier.popsIn(0, strip.key), Icons.Rounded.Link) { ime.pickSuggestion(s) }
                else OfferChip("Linked to ${s.text}. Undo", colors.tertiaryContainer, colors.onTertiaryContainer, Modifier.popsIn(0, s.text), Icons.AutoMirrored.Rounded.Undo) { ime.pickSuggestion(s) }
            }
            StripKind.Answer -> Chips {
                strip.slots.filterNotNull().forEachIndexed { i, s ->
                    OfferChip(s.text, if (i == 0) colors.primary else colors.surfaceContainerHighest, if (i == 0) colors.onPrimary else colors.onSurface, Modifier.popsIn(i, s.text), scrolls = true) { ime.pickSuggestion(s) }
                }
            }
            StripKind.FollowUp -> Chips {
                strip.slots.filterNotNull().forEachIndexed { i, s ->
                    // Three hues, one each: they're three different things to say.
                    val (back, ink) = when (i) {
                        0 -> colors.primaryContainer to colors.onPrimaryContainer
                        1 -> colors.secondaryContainer to colors.onSecondaryContainer
                        else -> colors.tertiaryContainer to colors.onTertiaryContainer
                    }
                    OfferChip(s.text, back, ink, Modifier.popsIn(i, strip), scrolls = true) { ime.pickSuggestion(s) }
                }
            }
            StripKind.Sentence -> Sentence(ime, strip)
            StripKind.Written -> Chips {
                OfferChip("Undo", colors.surfaceContainerHighest, colors.onSurfaceVariant, icon = Icons.AutoMirrored.Rounded.Undo, scrolls = true) { ime.tricks.unwrite(); ime.refreshSuggestions() }
                strip.slots.filterNotNull().forEachIndexed { i, s ->
                    OfferChip(s.text, colors.tertiaryContainer, colors.onTertiaryContainer, Modifier.popsIn(i, i), wavy = true, scrolls = true) { ime.tricks.nextReading(i) }
                }
            }
            else -> Unit
        }
    }
}

@Composable
private fun RowScope.Chips(content: @Composable RowScope.() -> Unit) = Row(
    Modifier.weight(1f).horizontalScroll(rememberScrollState()).padding(end = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically, content = content
)

@Composable
private fun RowScope.Sentence(ime: YapInputMethodService, strip: SuggestionStrip) {
    val colors = MaterialTheme.colorScheme
    val all = strip.slots.filterNotNull()
    var at by remember(strip) { mutableIntStateOf(0) }
    val s = all.getOrNull(at)
    if (s == null) {
        Icon(Icons.AutoMirrored.Rounded.ShortText, null, Modifier.padding(horizontal = 6.dp).size(18.dp), tint = colors.onSurfaceVariant)
        Text("Nothing comes to mind. Swipe for words", Modifier.weight(1f), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        return
    }
    OfferChip(s.text, colors.primaryContainer, colors.onPrimaryContainer, Modifier.weight(1f).popsIn(0, s.text), Icons.AutoMirrored.Rounded.ShortText) { ime.pickSuggestion(s) }
    if (all.size > 1) Box(
        Modifier.size(38.dp).clip(carved(14.dp)).clickable(onClickLabel = "Another ending") { ime.yap.haptics.play(YapHaptic.DETENT); at = (at + 1) % all.size },
        contentAlignment = Alignment.Center
    ) { Icon(Icons.Rounded.Cached, "Another ending", Modifier.size(19.dp), tint = colors.onSurfaceVariant) }
}

private val SelectionTool.icon: ImageVector? get() = when (this) {
    SelectionTool.CUT -> Icons.Rounded.ContentCut
    SelectionTool.COPY -> Icons.Rounded.ContentCopy
    SelectionTool.CASE -> null
    SelectionTool.BOLD -> Icons.Rounded.FormatBold
    SelectionTool.LIST -> Icons.AutoMirrored.Rounded.FormatListBulleted
    SelectionTool.QUOTE -> Icons.Rounded.FormatQuote
    SelectionTool.SAY -> Icons.Rounded.RecordVoiceOver
    SelectionTool.LATER -> Icons.Rounded.Inventory2
}

/** For what you've selected: other words, if it's one, and what can be done to it. */
@Composable
internal fun SelectionRow(ime: YapInputMethodService) {
    val colors = MaterialTheme.colorScheme
    val tools = ime.tricks
    Row(
        Modifier.fillMaxSize().horizontalScroll(rememberScrollState()).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        tools.swaps.forEachIndexed { i, word ->
            OfferChip(word, if (i == 0) colors.primaryContainer else colors.surfaceContainerHighest, if (i == 0) colors.onPrimaryContainer else colors.onSurface, Modifier.padding(end = 6.dp).popsIn(i, word), scrolls = true) { tools.swap(word) }
        }
        SelectionTool.entries.forEachIndexed { i, tool ->
            if (tool == SelectionTool.SAY && ime.noteOpen) return@forEachIndexed
            Box(
                Modifier.size(41.dp, 44.dp).clip(carved(14.dp)).clickable(onClickLabel = tool.label) { tools.use(tool) }.semantics { contentDescription = tool.label }.popsIn(i, Unit),
                contentAlignment = Alignment.Center
            ) {
                val icon = tool.icon
                if (icon != null) Icon(icon, null, Modifier.size(21.dp), tint = colors.onSurfaceVariant)
                else Text("Aa", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.onSurfaceVariant)
            }
        }
    }
}

/** What's going on while you type without looking, and the way out. */
@Composable
internal fun BlindRow(ime: YapInputMethodService) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Bedtime, null, Modifier.padding(start = 10.dp, end = 8.dp).size(18.dp), tint = colors.primary)
        Text("Don't look. Just type", Modifier.weight(1f), style = MaterialTheme.typography.labelLarge, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        OfferChip("Read it", colors.primary, colors.onPrimary) { ime.tricks.readBlind(goOn = false) }
    }
}
