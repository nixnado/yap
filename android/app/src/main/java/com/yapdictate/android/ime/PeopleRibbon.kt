package com.yapdictate.android.ime

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.lerp
import androidx.compose.ui.zIndex
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.people.personOutline
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.ui.theme.yapColorScheme
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp

/** Something that rolls out along the bar for as long as its button is held. */
internal interface HeldRow {
    val isHeld: Boolean
    fun rollOut(over: Rect, at: Float): Boolean
    fun move(to: Offset)
    fun lift(cancelled: Boolean)
}

private val SlotWidth = 48.dp
private const val RISEN = 1.6f

/**
 * The people you write to, rolled out over the bar. Slide to one and let go, and the keyboard is
 * theirs. The one it's for already has a cross on it: let go there to have it back.
 */
@Stable
class PeopleRibbon internal constructor(private val ime: YapInputMethodService, private val scope: CoroutineScope, private val density: Density) : HeldRow {
    internal var row by mutableStateOf<Rect?>(null)
        private set
    internal var people by mutableStateOf<List<YapPerson?>>(emptyList())
        private set
    internal var anchor = 0
        private set
    internal var slot by mutableIntStateOf(-1)
        private set
    internal var finger by mutableFloatStateOf(0f)
        private set
    internal val unroll = Animatable(0f)
    internal val land = Animatable(0f)
    internal val leave = Animatable(0f)
    private var moving: Job? = null
    override var isHeld = false
        private set

    override fun rollOut(over: Rect, at: Float): Boolean {
        val all = ime.everyone
        if (all.isEmpty()) return false
        val slots = (over.width / with(density) { SlotWidth.toPx() }).toInt().coerceIn(5, 14)
        anchor = ((at - over.left) / (over.width / slots)).toInt().coerceIn(0, slots - 1)
        people = ribbonSlots(slots, anchor, all)
        finger = at
        slot = anchor
        isHeld = true
        row = over
        moving?.cancel()
        moving = scope.launch {
            leave.snapTo(0f)
            unroll.snapTo(0f)
            land.snapTo(0f)
            launch { unroll.animateTo(1f, spring(dampingRatio = 0.72f, stiffness = 520f)) }
            launch { land.animateTo(1f, tween(360, easing = LinearEasing)) }
        }
        ime.yap.haptics.play(YapHaptic.SPARKLE)
        return true
    }

    override fun move(to: Offset) {
        val over = row ?: return
        if (!isHeld) return
        finger = to.x
        val reach = with(density) { 84.dp.toPx() }
        val each = over.width / people.size
        val now = if (to.y < over.top - reach || to.y > over.bottom + reach) -1 else ((to.x - over.left) / each).toInt().coerceIn(people.indices)
        if (now == slot) return
        slot = now
        ime.yap.haptics.play(YapHaptic.DETENT)
        // The keys are theirs already, for as long as you're on them.
        ime.trying = people.getOrNull(now)?.let { p -> YapInputMethodService.Trying(p.takeIf { it.id != ime.person?.id }) }
    }

    override fun lift(cancelled: Boolean) {
        if (!isHeld) return
        isHeld = false
        ime.trying = null
        val on = slot
        val person = people.getOrNull(on)
        moving?.cancel()
        moving = scope.launch {
            leave.animateTo(1f, tween(170))
            row = null
            slot = -1
        }
        if (cancelled) return
        if (person != null) ime.pickPerson(person.takeIf { it.id != ime.person?.id }) else if (on == anchor) ime.toggleDrawer(KeyboardDrawer.People)
    }
}

@Composable
internal fun rememberPeopleRibbon(ime: YapInputMethodService): PeopleRibbon {
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    return remember(ime, density) { PeopleRibbon(ime, scope, density) }
}

@Composable
internal fun PeopleRibbonRow(ribbon: PeopleRibbon, ime: YapInputMethodService, origin: Offset) {
    val row = ribbon.row ?: return
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val settings by ime.yap.repository.settings.collectAsState()
    val dark = settings.look.isDark()
    val theirs: List<ColorScheme?> = remember(ribbon.people, settings.look, dark) {
        ribbon.people.map { p -> p?.let { yapColorScheme(context, settings.look.copy(mode = it.theme ?: settings.themeMode), dark) } }
    }
    val group = rememberVectorPainter(Icons.Rounded.Group)
    val cross = rememberVectorPainter(Icons.Rounded.Close)
    val density = LocalDensity.current
    val paint = remember(density) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textAlign = Paint.Align.CENTER
            textSize = with(density) { 15.dp.toPx() }
            typeface = Typeface.create("google-sans-flex", Typeface.BOLD)
        }
    }
    Canvas(Modifier.fillMaxSize().zIndex(14f)) {
        val top = row.top - origin.y
        val left = row.left - origin.x
        val count = ribbon.people.size
        val slot = row.width / count
        val middle = top + row.height / 2
        val leave = ribbon.leave.value
        val home = left + slot * (ribbon.anchor + 0.5f)
        val reach = ribbon.unroll.value * (1f - leave)
        val tall = minOf(row.height, 48.dp.toPx())
        val from = lerp(home - slot / 2, left, reach).coerceAtLeast(left - 2.dp.toPx())
        val to = lerp(home + slot / 2, left + row.width, reach).coerceAtMost(left + row.width + 2.dp.toPx())
        drawRoundRect(colors.surfaceContainerHighest, Offset(from, middle - tall / 2), Size(to - from, tall), CornerRadius(tall / 2), alpha = 1f - leave * leave)

        val badge = 34.dp.toPx()
        val lift = minOf(44.dp.toPx(), middle - badge / 2 * RISEN - 1.dp.toPx())
        val finger = ribbon.finger - origin.x

        fun one(i: Int) {
            val rest = left + slot * (i + 0.5f)
            val p = ((ribbon.land.value - abs(i - ribbon.anchor) * 0.055f) / 0.5f).coerceIn(0f, 1f)
            val grown = overshoot(p)
            val u = (rest - finger) / slot
            val person = ribbon.people[i]
            val near = if (person == null || ribbon.slot < 0) 0f else (1f - leave) * exp(-u * u * 1.1f)
            val side = badge / 2 * (1f + (RISEN - 1f) * near)
            val x = (lerp(home, rest, grown) + (home - rest) * leave * 0.6f).coerceIn(left + side, left + row.width - side)
            val alpha = (1f - leave) * (p * 3f).coerceAtMost(1f)
            if (alpha <= 0f) return
            val centre = Offset(x, middle - lift * near)
            val size = badge * (0.3f + 0.7f * grown) * (1f + (RISEN - 1f) * near) * (1f - 0.6f * leave)
            if (person == null) {
                if (i != ribbon.anchor) return
                val icon = 23.dp.toPx()
                translate(centre.x - icon / 2, centre.y - icon / 2) {
                    with(group) { draw(Size(icon, icon), alpha, ColorFilter.tint(if (ribbon.slot == i) colors.primary else colors.onSurfaceVariant)) }
                }
                return
            }
            val scheme = theirs[i] ?: return
            if (near > 0.3f) {
                val under = Offset(centre.x, centre.y + size * 0.16f)
                drawCircle(Brush.radialGradient(listOf(Color.Black.copy(alpha = 0.34f * near * alpha), Color.Transparent), under, size * 0.68f), size * 0.68f, under)
            }
            translate(centre.x - size / 2, centre.y - size / 2) { scale(size, size, Offset.Zero) { drawPath(personOutline(person.shape), scheme.primary, alpha) } }
            if (person.id == ime.person?.id) {
                val mark = size * 0.5f
                translate(centre.x - mark / 2, centre.y - mark / 2) { with(cross) { draw(Size(mark, mark), alpha, ColorFilter.tint(scheme.onPrimary)) } }
            } else {
                paint.color = scheme.onPrimary.toArgb()
                paint.alpha = (alpha * 255).toInt()
                scale(size / badge, centre) {
                    drawIntoCanvas { it.nativeCanvas.drawText(person.initial, centre.x, centre.y - (paint.descent() + paint.ascent()) / 2, paint) }
                }
            }
        }
        for (i in 0 until count) if (i != ribbon.slot) one(i)
        if (ribbon.slot >= 0) one(ribbon.slot)
    }
}
