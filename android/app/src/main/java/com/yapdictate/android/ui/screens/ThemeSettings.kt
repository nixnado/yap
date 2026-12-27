package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.carvedAt
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapStyle
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.components.AloLettering
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.YapTheme
import com.yapdictate.android.ui.theme.paper
import com.yapdictate.android.ui.theme.ribbon
import androidx.compose.foundation.border
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Text
import androidx.compose.material3.carousel.CarouselDefaults
import androidx.compose.material3.carousel.HorizontalMultiBrowseCarousel
import androidx.compose.material3.carousel.rememberCarouselState
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.YapBrightness
import com.yapdictate.android.core.YapThemeGroup
import com.yapdictate.android.core.YapThemeMode
import com.yapdictate.android.ui.components.YapConnectedButtonGroup
import com.yapdictate.android.ui.components.YapMorphBadge
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme
import com.yapdictate.android.yap

/** Settings → Themes. First which of the two alo is cut from, and then its colours. Each card is drawn in what it stands for. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ThemeSettings(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val look = settings.look
    val dark = look.isDark()
    val context = LocalContext.current

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (style in YapStyle.entries) StyleCard(style, look.copy(mode = if (style == YapStyle.ORIGINALS) settings.ribbon else settings.themeMode, style = style), look.style == style) {
            if (look.style == style) return@StyleCard
            app.haptics.play(YapHaptic.SPARKLE)
            repo.updateSettings { it.copy(style = style) }
        }
    }

    YapSegmentedSection("Appearance") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 2),
            colors = yapSegmentedItemColors(),
        ) {
            YapConnectedButtonGroup(
                items = YapBrightness.entries,
                selected = look.brightness,
                onSelect = { b ->
                    app.haptics.lightClick()
                    repo.updateSettings { it.copy(brightness = b) }
                },
                modifier = Modifier.padding(vertical = 4.dp),
            ) { b ->
                Text(b.label, style = MaterialTheme.typography.labelLargeEmphasized)
            }
        }
        YapSegmentedSwitchRow(
            index = 1,
            count = 2,
            title = "True black",
            subtitle = if (look.brightness == YapBrightness.LIGHT) "Works with dark themes"
            else if (look.trueBlack && look.mode.group == YapThemeGroup.SOAKED) "Turn off to let ${look.mode.label} fill the whole screen"
            else "Black areas switch off on your AMOLED screen. Works with every theme",
            checked = look.trueBlack,
            enabled = look.brightness != YapBrightness.LIGHT,
            onCheckedChange = { v ->
                app.haptics.lightClick()
                repo.updateSettings { it.copy(trueBlack = v) }
            },
        )
    }

    if (look.style == YapStyle.ORIGINALS) return RibbonPicker(look, dark) { mode ->
        app.haptics.play(YapHaptic.CLUNK)
        repo.updateSettings { it.copy(ribbon = mode) }
    }

    for (group in YapThemeGroup.entries.filter { it != YapThemeGroup.RIBBON }) {
        val modes = remember(group) { YapThemeMode.entries.filter { it.group == group } }
        val initial = remember(group) { modes.indexOf(look.mode).coerceAtLeast(0) }
        val carouselState = rememberCarouselState(initialItem = initial) { modes.size }

        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.padding(horizontal = 8.dp)) {
                Text(
                    group.label,
                    style = MaterialTheme.typography.titleLargeEmphasized,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    if (group == YapThemeGroup.SOAKED && dark && look.trueBlack) "${group.about}, once True black is off" else group.about,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            HorizontalMultiBrowseCarousel(
                state = carouselState,
                preferredItemWidth = 196.dp,
                itemSpacing = 10.dp,
                minSmallItemWidth = 68.dp,
                maxSmallItemWidth = 112.dp,
                contentPadding = PaddingValues(horizontal = 2.dp),
                flingBehavior = CarouselDefaults.multiBrowseFlingBehavior(carouselState),
                modifier = Modifier.fillMaxWidth().height(178.dp),
            ) { i ->
                val mode = modes[i]
                val selected = look.mode == mode
                val scheme = remember(mode, look.trueBlack, dark) {
                    yapColorScheme(context, look.copy(mode = mode), dark)
                }
                val ringWidth by animateDpAsState(
                    if (selected) 3.dp else 1.dp,
                    MaterialTheme.motionScheme.fastSpatialSpec(),
                    label = "themeRing",
                )
                val ringColor by animateColorAsState(
                    if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.7f),
                    MaterialTheme.motionScheme.fastEffectsSpec(),
                    label = "themeRingColor",
                )
                val cardShape = carved(28.dp)
                ThemeCarouselCard(
                    mode = mode,
                    c = scheme,
                    selected = selected,
                    modifier = Modifier
                        .maskClip(cardShape)
                        .maskBorder(BorderStroke(ringWidth, ringColor), cardShape)
                        .selectable(selected = selected, role = Role.RadioButton) {
                            app.haptics.lightClick()
                            repo.updateSettings { it.copy(themeMode = mode) }
                        },
                )
            }
        }
    }

    Text(
        "Changes alo, alo Keyboard and your widgets together.",
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 8.dp),
    )
}

/** The theme's palette hero card: morphing M3 Expressive shapes over its own keyboard preview. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun ThemeCarouselCard(
    mode: YapThemeMode,
    c: ColorScheme,
    selected: Boolean,
    modifier: Modifier,
) {
    val turn by animateFloatAsState(
        targetValue = if (selected) 40f else 0f,
        animationSpec = MaterialTheme.motionScheme.defaultSpatialSpec(),
        label = "turn",
    )
    val day = c.surface.luminance() > 0.5f

    Column(
        modifier
            .fillMaxWidth()
            .height(178.dp)
            .background(c.surface),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Box(Modifier.fillMaxWidth().weight(1f)) {
            Box(
                Modifier
                    .align(Alignment.Center)
                    .offset(x = 34.dp, y = (-12).dp)
                    .size(44.dp)
                    .graphicsLayer { rotationZ = -turn }
                    .clip(MaterialShapes.Sunny.toShape())
                    .background(if (day) c.tertiaryContainer else c.tertiary)
            )
            Box(
                Modifier
                    .align(Alignment.Center)
                    .offset(x = 28.dp, y = 20.dp)
                    .size(width = 48.dp, height = 22.dp)
                    .clip(CircleShape)
                    .background(if (day) c.secondaryContainer else c.secondary)
            )
            YapMorphBadge(
                from = MaterialShapes.Cookie9Sided,
                to = MaterialShapes.SoftBurst,
                morphed = selected,
                containerColor = c.primary,
                size = 58.dp,
                rotateDegrees = 36f,
                modifier = Modifier.align(Alignment.Center).offset(x = (-22).dp, y = 4.dp),
            ) {
                if (selected) {
                    Icon(Icons.Rounded.Check, null, Modifier.size(26.dp), tint = c.onPrimary)
                }
            }
            Text(
                text = mode.label,
                style = MaterialTheme.typography.titleSmallEmphasized,
                color = c.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
            )
        }
        Row(
            Modifier
                .fillMaxWidth()
                .background(c.surfaceContainer)
                .padding(horizontal = 10.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            @Composable
            fun RowScope.Cap(colour: Color, weight: Float = 1f) =
                Box(Modifier.weight(weight).height(22.dp).clip(carved(8.dp)).background(colour))
            Cap(c.secondaryContainer)
            repeat(3) { Cap(c.surfaceContainerHighest) }
            Cap(c.primary, 1.6f)
        }
    }
}

/** alo Originals or Yap Tribute, as itself: its name as it's written there, and a few of its keys. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StyleCard(style: YapStyle, look: YapLook, chosen: Boolean, onClick: () -> Unit) {
    val ring = MaterialTheme.colorScheme.primary
    val wide by animateDpAsState(if (chosen) 3.dp else 0.dp, MaterialTheme.motionScheme.fastSpatialSpec(), label = "ring")
    YapTheme(look) {
        val colors = MaterialTheme.colorScheme
        val finish = LocalFinish.current
        val shape = carved(32.dp)
        Column(
            Modifier.fillMaxWidth().clip(shape).background(colors.surface).paper()
                .then(if (wide > 0.dp) Modifier.border(wide, ring, shape) else Modifier.border(1.dp, colors.outlineVariant.copy(alpha = 0.6f), shape))
                .selectable(chosen, role = Role.RadioButton, onClick = onClick)
        ) {
            Row(Modifier.padding(start = 22.dp, end = 18.dp, top = 20.dp, bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(style.label, style = MaterialTheme.typography.titleLargeEmphasized, color = colors.onSurface)
                    Text(style.about, Modifier.padding(top = 2.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
                if (finish.isFlowing) AloLettering(52.dp)
                else Text("yap", style = MaterialTheme.typography.displayMediumEmphasized, color = colors.primary)
            }
            YapTheme(look, keyboard = true) { FewKeys() }
        }
    }
}

/** The bottom of a keyboard. */
@Composable
private fun FewKeys() {
    val c = MaterialTheme.colorScheme
    val finish = LocalFinish.current
    val shape = carvedAt(if (finish.isFlowing) 10.dp else 8.dp)
    Column(Modifier.fillMaxWidth().background(c.surfaceContainer).padding(12.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        @Composable
        fun RowScope.Cap(text: String, back: Color, ink: Color, weight: Float = 1f, lit: Boolean = false) =
            Box(Modifier.weight(weight).height(38.dp).then(if (lit) Modifier.ribbon(shape, back) else Modifier.background(back, shape)), contentAlignment = Alignment.Center) { Text(text, style = MaterialTheme.typography.titleMedium, color = ink, maxLines = 1) }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Cap("⇧", c.secondaryContainer, c.onSecondaryContainer, 1.4f)
            "zxcvbn".forEach { Cap("$it", c.surfaceContainerHighest, c.onSurface) }
            Cap("⌫", c.secondaryContainer, c.onSecondaryContainer, 1.4f)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Cap("?123", c.secondaryContainer, c.onSecondaryContainer, 1.5f)
            Cap("", c.surfaceContainerHighest, c.onSurface, 4.6f)
            Cap("➔", c.primary, if (finish.isFlowing) finish.onRibbon else c.onPrimary, 1.5f, lit = true)
        }
    }
}

/** alo written in each of its ribbons, on the paper that goes with it. */
@Composable
private fun RibbonPicker(look: YapLook, dark: Boolean, onPick: (YapThemeMode) -> Unit) {
    val ring = MaterialTheme.colorScheme.primary
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Ribbon", Modifier.padding(horizontal = 8.dp), style = MaterialTheme.typography.titleLargeEmphasized, color = MaterialTheme.colorScheme.onSurface)
        YapThemeMode.of(YapStyle.ORIGINALS).chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                row.forEach { mode ->
                    val chosen = mode == look.mode
                    val wide by animateDpAsState(if (chosen) 3.dp else 1.dp, MaterialTheme.motionScheme.fastSpatialSpec(), label = "ring")
                    Box(Modifier.weight(1f)) {
                        YapTheme(look.copy(mode = mode)) {
                            val c = MaterialTheme.colorScheme
                            val shape = carved(24.dp)
                            Column(
                                Modifier.fillMaxWidth().clip(shape).background(c.surface).paper().border(wide, if (chosen) ring else c.outlineVariant, shape)
                                    .selectable(chosen, role = Role.RadioButton) { onPick(mode) }.padding(top = 18.dp, bottom = 12.dp),
                                horizontalAlignment = Alignment.CenterHorizontally
                            ) {
                                AloLettering(38.dp)
                                Text(mode.label, Modifier.padding(top = 10.dp), style = MaterialTheme.typography.labelLarge, color = c.onSurface, maxLines = 1)
                            }
                        }
                    }
                }
            }
        }
        Text(
            "Changes alo, alo Keyboard and your widgets together. People you've given a colour keep it, in a softer cut.", Modifier.padding(horizontal = 8.dp),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}
