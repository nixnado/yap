package com.yapdictate.android.ui.components

import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MediumFlexibleTopAppBar
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.TopAppBarScrollBehavior
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.pageBar
import com.yapdictate.android.ui.theme.pageBarScrolled
import com.yapdictate.android.ui.theme.paperEdge

/**
 * What a page is called, and what there is on it. In alo Originals that's one line right under the
 * clock, and the page begins below it. In Yap Tribute it's a tall bar that folds up as you read on.
 *
 * [count] says something you'd want to know, like how many there are, and [about] only what the page is
 * for: there's no room for that in alo Originals. [onBack] is for a page within another.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun PageBar(title: String, scroll: TopAppBarScrollBehavior, count: String? = null, about: String? = null, onBack: (() -> Unit)? = null) {
    val room = LocalPageRoom.current
    if (!LocalFinish.current.isFlowing) {
        val colours = TopAppBarDefaults.topAppBarColors(containerColor = pageBar(), scrolledContainerColor = pageBarScrolled())
        val insets = WindowInsets(top = room.calculateTopPadding())
        val under = count ?: about
        if (onBack == null) LargeFlexibleTopAppBar(title = { Text(title) }, subtitle = { Text(under.orEmpty()) }, windowInsets = insets, colors = colours, scrollBehavior = scroll)
        else MediumFlexibleTopAppBar(
            title = { Text(title) }, subtitle = if (!under.isNullOrBlank()) ({ Text(under) }) else null,
            navigationIcon = { FilledTonalIconButton(onBack, shapes = IconButtonDefaults.shapes(), modifier = Modifier.padding(start = 8.dp)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") } },
            windowInsets = insets, colors = colours, scrollBehavior = scroll
        )
        return
    }
    val colors = MaterialTheme.colorScheme
    val way = LocalLayoutDirection.current
    Row(
        Modifier.fillMaxWidth().padding(start = room.calculateStartPadding(way) + if (onBack == null) 20.dp else 12.dp, end = room.calculateEndPadding(way) + 16.dp, top = room.calculateTopPadding() + 6.dp, bottom = 4.dp),
        verticalAlignment = if (onBack == null) Alignment.Bottom else Alignment.CenterVertically
    ) {
        if (onBack != null) FilledTonalIconButton(onBack, shapes = IconButtonDefaults.shapes()) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") }
        Text(
            title, Modifier.padding(start = if (onBack == null) 0.dp else 12.dp), style = if (onBack == null) MaterialTheme.typography.displaySmallEmphasized else MaterialTheme.typography.headlineSmallEmphasized,
            color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis
        )
        if (count != null) Column(Modifier.weight(1f).padding(start = 12.dp, bottom = 7.dp)) { Text(count, style = MaterialTheme.typography.titleSmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    }
}

/** For the page around a [PageBar]: folds it up as you read on, where it does that. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Modifier.folds(scroll: TopAppBarScrollBehavior): Modifier = if (LocalFinish.current.isFlowing) this else nestedScroll(scroll.nestedScrollConnection)

/** The room above the first thing below a [PageBar]: clear of where it thins out, or [tall] in Yap Tribute. */
@Composable
fun belowBar(tall: Dp): Dp = if (LocalFinish.current.isFlowing) 14.dp else tall

/** For what scrolls below a [PageBar]: it thins out as it gets to it, instead of being cut off. */
@Composable
fun Modifier.underBar(): Modifier = paperEdge(14.dp)
