package com.yapdictate.android.ui.components

import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonGroup
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.CircularWavyProgressIndicator
import androidx.compose.material3.DropdownMenuGroup
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenuPopup
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItemColors
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SplitButtonDefaults
import androidx.compose.material3.SplitButtonLayout
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.ToggleButtonShapes
import androidx.compose.material3.toPath
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.graphics.shapes.Morph
import androidx.graphics.shapes.RoundedPolygon
import com.yapdictate.android.ai.RewriteStyle
import com.yapdictate.android.ui.theme.YapLiveFlexRamp
import kotlin.math.roundToInt

/**
 * Connected Material 3 Expressive toggle group using the real [ButtonGroup] measure policy:
 * pressing any segment physically expands it and squishes its siblings on an expressive spring.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun <T> YapConnectedButtonGroup(
    items: List<T>,
    selected: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    itemHeight: Dp = 46.dp,
    contentPadding: PaddingValues = ButtonDefaults.ContentPadding,
    label: @Composable RowScope.(T) -> Unit,
) {
    ButtonGroup(
        overflowIndicator = {},
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
    ) {
        items.forEachIndexed { index, item ->
            customItem(
                buttonGroupContent = {
                    val interaction = remember { MutableInteractionSource() }
                    ToggleButton(
                        checked = item == selected,
                        onCheckedChange = { onSelect(item) },
                        shapes = when {
                            items.size == 1 -> ToggleButtonShapes(
                                shape = RoundedCornerShape(50),
                                pressedShape = carved(14.dp),
                                checkedShape = carved(14.dp),
                            )
                            index == 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                            index == items.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                            else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                        },
                        interactionSource = interaction,
                        contentPadding = contentPadding,
                        modifier = Modifier
                            .weight(1f)
                            .animateWidth(interaction)
                            .height(itemHeight),
                        content = { label(item) },
                    )
                },
                menuContent = {}
            )
        }
    }
}

/**
 * Expressive pair/trio of action buttons in a [ButtonGroup] so pressing one action expands it
 * smoothly while gently compressing its neighbor.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapActionPair(
    leadingLabel: String,
    leadingIcon: ImageVector?,
    onLeading: () -> Unit,
    trailingLabel: String,
    trailingIcon: ImageVector?,
    onTrailing: () -> Unit,
    modifier: Modifier = Modifier,
    trailingPrimary: Boolean = true,
    leadingWeight: Float = 1f,
    trailingWeight: Float = 1f,
    leadingEnabled: Boolean = true,
    trailingEnabled: Boolean = true,
) {
    ButtonGroup(
        overflowIndicator = {},
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        customItem(
            buttonGroupContent = {
                val interaction = remember { MutableInteractionSource() }
                val mod = Modifier.weight(leadingWeight).animateWidth(interaction)
                if (trailingPrimary) {
                    FilledTonalButton(
                        onClick = onLeading,
                        enabled = leadingEnabled,
                        shapes = ButtonDefaults.shapes(),
                        interactionSource = interaction,
                        modifier = mod,
                    ) {
                        if (leadingIcon != null) {
                            Icon(leadingIcon, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(leadingLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                } else {
                    Button(
                        onClick = onLeading,
                        enabled = leadingEnabled,
                        shapes = ButtonDefaults.shapes(),
                        interactionSource = interaction,
                        modifier = mod,
                    ) {
                        if (leadingIcon != null) {
                            Icon(leadingIcon, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(leadingLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            },
            menuContent = {}
        )
        customItem(
            buttonGroupContent = {
                val interaction = remember { MutableInteractionSource() }
                val mod = Modifier.weight(trailingWeight).animateWidth(interaction)
                if (trailingPrimary) {
                    Button(
                        onClick = onTrailing,
                        enabled = trailingEnabled,
                        shapes = ButtonDefaults.shapes(),
                        interactionSource = interaction,
                        modifier = mod,
                    ) {
                        if (trailingIcon != null) {
                            Icon(trailingIcon, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(trailingLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                } else {
                    FilledTonalButton(
                        onClick = onTrailing,
                        enabled = trailingEnabled,
                        shapes = ButtonDefaults.shapes(),
                        interactionSource = interaction,
                        modifier = mod,
                    ) {
                        if (trailingIcon != null) {
                            Icon(trailingIcon, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(trailingLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            },
            menuContent = {}
        )
    }
}

/**
 * Android 17 / Material 3 Expressive segmented settings section: emphasized primary label above a
 * tight [ListItemDefaults.SegmentedGap] stack of independently-shaped [SegmentedListItem] rows.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapSegmentedSection(
    title: String? = null,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier.fillMaxWidth()) {
        if (title != null) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmallEmphasized,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 14.dp, bottom = 8.dp),
            )
        }
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap),
            content = content,
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun yapSegmentedItemColors(containerColor: Color = MaterialTheme.colorScheme.surfaceContainerLow): ListItemColors =
    ListItemDefaults.segmentedColors(containerColor = containerColor)

/** Expressive segmented navigation row with rounded tonal icon tile and press-morphing corners. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapSegmentedNavRow(
    index: Int,
    count: Int,
    icon: ImageVector,
    iconBg: Color,
    iconFg: Color,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    SegmentedListItem(
        onClick = onClick,
        shapes = ListItemDefaults.segmentedShapes(index = index, count = count),
        colors = yapSegmentedItemColors(),
        leadingContent = {
            Box(
                Modifier
                    .size(40.dp)
                    .clip(carved(14.dp))
                    .background(if (LocalFinish.current.isFlowing) MaterialTheme.colorScheme.primaryContainer else iconBg),
                contentAlignment = Alignment.Center,
            ) {
                Icon(icon, null, Modifier.size(20.dp), tint = if (LocalFinish.current.isFlowing) MaterialTheme.colorScheme.primary else iconFg)
            }
        },
        supportingContent = { Text(subtitle, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        trailingContent = {
            Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        },
        modifier = modifier,
    ) {
        Text(title, style = MaterialTheme.typography.titleMediumEmphasized)
    }
}

/** Expressive segmented switch row whose shape morphs smoothly on tap & toggle. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapSegmentedSwitchRow(
    index: Int,
    count: Int,
    title: String,
    subtitle: String?,
    checked: Boolean,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    onCheckedChange: (Boolean) -> Unit,
) {
    SegmentedListItem(
        checked = checked,
        onCheckedChange = onCheckedChange,
        enabled = enabled,
        shapes = ListItemDefaults.segmentedShapes(index = index, count = count),
        colors = yapSegmentedItemColors(),
        supportingContent = subtitle?.let { { Text(it) } },
        trailingContent = { Switch(checked = checked, onCheckedChange = null, enabled = enabled) },
        modifier = modifier,
    ) {
        Text(title, style = MaterialTheme.typography.titleSmallEmphasized)
    }
}

/** Expressive segmented action row with a morphing pill CTA on the right. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapSegmentedActionRow(
    index: Int,
    count: Int,
    title: String,
    subtitle: String,
    action: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    SegmentedListItem(
        onClick = onClick,
        shapes = ListItemDefaults.segmentedShapes(index = index, count = count),
        colors = yapSegmentedItemColors(),
        supportingContent = { Text(subtitle) },
        trailingContent = {
            FilledTonalButton(onClick = onClick, shapes = ButtonDefaults.shapes()) { Text(action) }
        },
        modifier = modifier,
    ) {
        Text(title, style = MaterialTheme.typography.titleSmallEmphasized)
    }
}

/**
 * Interactive Material 3 Expressive polygon badge that morphs smoothly between [from] and [to]
 * on [MaterialTheme.motionScheme]'s spatial spring, with subtle counter-rotation on state change.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapMorphBadge(
    from: RoundedPolygon,
    to: RoundedPolygon,
    morphed: Boolean,
    containerColor: Color,
    size: Dp,
    modifier: Modifier = Modifier,
    rotateDegrees: Float = 28f,
    /** Has the ribbon in alo Originals, whatever [containerColor] is. */
    ribbon: Boolean = false,
    content: @Composable () -> Unit,
) {
    val finish = LocalFinish.current
    val morph = remember(from, to) { Morph(from, to) }
    val progress by animateFloatAsState(
        targetValue = if (morphed) 1f else 0f,
        animationSpec = MaterialTheme.motionScheme.defaultSpatialSpec(),
        label = "badgeMorph",
    )
    val rotation by animateFloatAsState(
        targetValue = if (morphed) rotateDegrees else 0f,
        animationSpec = MaterialTheme.motionScheme.defaultSpatialSpec(),
        label = "badgeRot",
    )
    val bg by animateColorAsState(
        targetValue = containerColor,
        animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
        label = "badgeBg",
    )
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val path = morph.toPath(progress.coerceIn(0f, 1f), Path())
            val m = Matrix().apply {
                translate(center.x, center.y)
                rotateZ(rotation)
                scale(this@Canvas.size.minDimension, this@Canvas.size.minDimension)
                translate(-0.5f, -0.5f)
            }
            path.transform(m)
            if (ribbon && finish.isFlowing) drawPath(path, finish.ribbonOver(this.size)) else drawPath(path, bg)
        }
        content()
    }
}

/**
 * Sleek Material 3 Expressive [SplitButtonLayout] for Gemini Nano rewriting:
 * tap the leading side for instant Polish (or your last-picked tone), or tap the rotating chevron
 * to open an expressive [DropdownMenuPopup] + [DropdownMenuGroup] of all rewrite tones.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapPolishSplitButton(
    rewriting: RewriteStyle?,
    onRewrite: (RewriteStyle) -> Unit,
    modifier: Modifier = Modifier,
) {
    var expanded by remember { mutableStateOf(false) }
    var lastStyle by remember { mutableStateOf(RewriteStyle.FRIENDLY) }
    val chevronRotation by animateFloatAsState(
        targetValue = if (expanded) 180f else 0f,
        animationSpec = MaterialTheme.motionScheme.fastSpatialSpec(),
        label = "polishChevron",
    )
    val busy = rewriting != null

    Box(modifier) {
        SplitButtonLayout(
            leadingButton = {
                SplitButtonDefaults.TonalLeadingButton(
                    onClick = { onRewrite(lastStyle) },
                    enabled = !busy,
                ) {
                    if (busy) {
                        LoadingIndicator(Modifier.size(SplitButtonDefaults.LeadingIconSize))
                    } else {
                        Icon(Icons.Rounded.AutoAwesome, null, Modifier.size(SplitButtonDefaults.LeadingIconSize))
                    }
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = rewriting?.label ?: lastStyle.label,
                        style = MaterialTheme.typography.labelLargeEmphasized,
                        maxLines = 1,
                    )
                }
            },
            trailingButton = {
                SplitButtonDefaults.TonalTrailingButton(
                    checked = expanded,
                    onCheckedChange = { expanded = it },
                    enabled = !busy,
                ) {
                    Icon(
                        Icons.Rounded.KeyboardArrowDown,
                        contentDescription = "Choose rewrite tone",
                        modifier = Modifier
                            .size(SplitButtonDefaults.TrailingIconSize)
                            .graphicsLayer { rotationZ = chevronRotation },
                    )
                }
            },
        )
        DropdownMenuPopup(
            expanded = expanded,
            onDismissRequest = { expanded = false },
        ) {
            val styles = RewriteStyle.entries
            DropdownMenuGroup(
                shapes = MenuDefaults.groupShape(index = 0, count = 1),
                containerColor = MenuDefaults.groupVibrantContainerColor,
            ) {
                styles.forEachIndexed { index, style ->
                    DropdownMenuItem(
                        onClick = {
                            expanded = false
                            lastStyle = style
                            onRewrite(style)
                        },
                        text = {
                            Text(
                                style.label,
                                style = if (style == lastStyle) MaterialTheme.typography.labelLargeEmphasized
                                else MaterialTheme.typography.labelLarge,
                            )
                        },
                        leadingIcon = {
                            Icon(Icons.Rounded.AutoAwesome, null, Modifier.size(18.dp))
                        },
                        shape = MenuDefaults.itemShape(index = index, count = styles.size).shape,
                        colors = MenuDefaults.itemVibrantColors(),
                    )
                }
            }
        }
    }
}

/**
 * Expressive Read-Aloud icon button ringed by a live [CircularWavyProgressIndicator] while Yap
 * is speaking aloud.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapReadAloudIconButton(
    speaking: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val colors = MaterialTheme.colorScheme
    Box(modifier.size(46.dp), contentAlignment = Alignment.Center) {
        AnimatedVisibility(
            visible = speaking,
            enter = scaleIn(MaterialTheme.motionScheme.fastSpatialSpec()) + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
            exit = scaleOut(MaterialTheme.motionScheme.fastSpatialSpec()) + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec()),
        ) {
            CircularWavyProgressIndicator(
                modifier = Modifier.size(46.dp),
                color = colors.primary,
                trackColor = colors.primaryContainer.copy(alpha = 0.5f),
            )
        }
        FilledTonalIconButton(
            onClick = onClick,
            enabled = enabled,
            shapes = IconButtonDefaults.shapes(),
            colors = if (speaking) IconButtonDefaults.filledTonalIconButtonColors(
                containerColor = colors.primaryContainer,
                contentColor = colors.onPrimaryContainer,
            ) else IconButtonDefaults.filledTonalIconButtonColors(),
            modifier = Modifier.size(38.dp),
        ) {
            Icon(
                if (speaking) Icons.Rounded.Stop else Icons.AutoMirrored.Rounded.VolumeUp,
                contentDescription = if (speaking) "Stop reading" else "Read aloud",
                modifier = Modifier.size(19.dp),
            )
        }
    }
}

/**
 * Voice-reactive variable-font display wordmark: widens and bolds smoothly across Google Sans Flex
 * width/weight axes as [energy] rises.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun YapLiveWordmark(
    text: String,
    energy: Float,
    color: Color,
    style: TextStyle = MaterialTheme.typography.displayMedium,
    modifier: Modifier = Modifier,
) {
    if (LocalFinish.current.isFlowing && text == "alo") return AloLettering(46.dp, modifier)
    val smoothEnergy by animateFloatAsState(
        targetValue = energy.coerceIn(0f, 1f),
        animationSpec = MaterialTheme.motionScheme.fastSpatialSpec(),
        label = "wordmarkEnergy",
    )
    val idx = (smoothEnergy * (YapLiveFlexRamp.lastIndex)).roundToInt().coerceIn(0, YapLiveFlexRamp.lastIndex)
    Text(
        text = text,
        style = style.copy(fontFamily = YapLiveFlexRamp[idx]),
        color = color,
        modifier = modifier,
    )
}
