package com.yapdictate.android.people

import com.yapdictate.android.ui.theme.LocalFinish
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Badge
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.toPath
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.graphics.shapes.Morph
import androidx.graphics.shapes.RoundedPolygon
import com.yapdictate.android.core.YapLook
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme

/** What a person's badge can look like. The order is saved with them: only ever add to the end. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
internal val personShapes: List<RoundedPolygon> by lazy {
    listOf(
        MaterialShapes.Cookie9Sided, MaterialShapes.Clover4Leaf, MaterialShapes.SoftBurst, MaterialShapes.Pentagon,
        MaterialShapes.Flower, MaterialShapes.Cookie4Sided, MaterialShapes.Sunny, MaterialShapes.Gem,
        MaterialShapes.Clover8Leaf, MaterialShapes.Heart, MaterialShapes.Cookie12Sided, MaterialShapes.Circle,
    )
}

/** Outlines in a 1 by 1 box, ready to be drawn at any size. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
private val outlines by lazy { personShapes.map { Morph(it, it).toPath(0f, Path()) } }
internal fun personOutline(shape: Int): Path = outlines[shape.mod(outlines.size)]

/** The colours that go with [person]: their theme, or yours if they have none. */
@Composable
internal fun personColors(person: YapPerson, look: YapLook): ColorScheme {
    val theme = person.theme ?: return MaterialTheme.colorScheme
    val context = LocalContext.current
    val dark = look.isDark()
    return remember(theme, look, dark) { yapColorScheme(context, look.copy(mode = theme), dark) }
}

/** Their initial, or [text], on a shape and in colours of their own. */
@Composable
fun PersonBadge(person: YapPerson, look: YapLook, size: Dp, modifier: Modifier = Modifier, text: String? = null) {
    val colors = personColors(person, look)
    ShapeBadge(person.shape, colors.primary, size, modifier) {
        // A letter keeps its place in the shape whatever size you read at.
        val px = with(LocalDensity.current) { (size * if (size < 20.dp) 0.6f else 0.44f).toSp() }
        Text(text ?: person.initial, style = MaterialTheme.typography.titleMedium.copy(fontSize = px, lineHeight = px), fontWeight = FontWeight.ExtraBold, color = colors.onPrimary, maxLines = 1)
    }
}

/** How much someone has written that you haven't seen, as a dot with a number in it. */
@Composable
internal fun CountBadge(count: Int, modifier: Modifier = Modifier) {
    if (count <= 0) return
    val colors = MaterialTheme.colorScheme
    // What the flick is for.
    val finish = LocalFinish.current
    Badge(modifier, containerColor = if (finish.isFlowing) finish.flick else colors.error, contentColor = if (finish.isFlowing) finish.onFlick else colors.onError) { Text(if (count > 99) "99+" else "$count") }
}

@Composable
internal fun ShapeBadge(shape: Int, colour: Color, size: Dp, modifier: Modifier = Modifier, content: @Composable () -> Unit = {}) {
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            scale(this.size.minDimension, this.size.minDimension, androidx.compose.ui.geometry.Offset.Zero) { drawPath(personOutline(shape), colour) }
        }
        content()
    }
}
