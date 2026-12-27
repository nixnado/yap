package com.yapdictate.android.ime

import com.yapdictate.android.ui.theme.springy
import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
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

/** As far apart as they get, and as close together. */
private val Apart = 62.dp
private val Close = 46.dp
private const val RISEN = 1.6f

/** Places for [count] things side by side, in the middle of a row that starts at [left]. */
internal class Spots(private val left: Float, private val width: Float, val count: Int, widest: Float) {
    val each: Float = if (count == 0) widest else minOf(widest, width / count)
    fun at(i: Int): Float = left + width / 2 + (i - (count - 1) / 2f) * each
    /** The one at [x], or -1 off either end. */
    fun under(x: Float): Int = kotlin.math.floor((x - at(0)) / each + 0.5f).toInt().let { if (it in 0 until count) it else -1 }
}

/**
 * The people you write to, rolled out in the middle of the bar. Slide to one and let go, and the
 * keyboard is theirs. The one it's for already has a cross on it: let go there to have it back.
 * Everyone keeps their place from one time to the next, so your thumb gets to know where they are.
 */
@Stable
class PeopleRibbon internal constructor(private val ime: YapInputMethodService, private val scope: CoroutineScope, private val density: Density) : HeldRow {
    internal var row by mutableStateOf<Rect?>(null)
        private set
    internal var people by mutableStateOf<List<YapPerson>>(emptyList())
        private set
    internal var spots = Spots(0f, 1f, 0, 1f)
        private set
    /** Where the button is that they come out of. */
    internal var home = 0f
        private set
    /** Someone may well be under the finger already: they only count once it has moved. */
    private var hasMoved = false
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
        val fit = (over.width / with(density) { Close.toPx() }).toInt().coerceAtLeast(1)
        // The ones you wrote to last, if there isn't room for all, but in an order that doesn't change.
        people = all.take(fit).sortedWith(compareBy({ it.createdAtMillis }, { it.id }))
        spots = Spots(over.left, over.width, people.size, with(density) { Apart.toPx() })
        home = at
        hasMoved = false
        finger = at
        slot = -1
        isHeld = true
        row = over
        moving?.cancel()
        moving = scope.launch {
            leave.snapTo(0f)
            unroll.snapTo(0f)
            land.snapTo(0f)
            launch { unroll.animateTo(1f, springy(dampingRatio = 0.72f, stiffness = 520f)) }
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
        if (!hasMoved && abs(to.x - home) < with(density) { 10.dp.toPx() }) return
        hasMoved = true
        val now = if (to.y < over.top - reach || to.y > over.bottom + reach) -1 else spots.under(to.x)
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
        if (person != null) ime.pickPerson(person.takeIf { it.id != ime.person?.id }) else if (!hasMoved) ime.toggleDrawer(KeyboardDrawer.People)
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
    val theirs: List<ColorScheme> = remember(ribbon.people, settings.look, dark) {
        ribbon.people.map { yapColorScheme(context, settings.look.copy(mode = it.theme ?: settings.look.mode), dark) }
    }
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
        val spots = ribbon.spots
        val middle = top + row.height / 2
        val leave = ribbon.leave.value
        val home = ribbon.home - origin.x
        val button = 44.dp.toPx()
        val reach = ribbon.unroll.value * (1f - leave)
        val tall = minOf(row.height, 48.dp.toPx())
        val from = lerp(home - button / 2, left, reach).coerceAtLeast(left - 2.dp.toPx())
        val to = lerp(home + button / 2, left + row.width, reach).coerceAtMost(left + row.width + 2.dp.toPx())
        drawRoundRect(colors.surfaceContainerHighest, Offset(from, middle - tall / 2), Size(to - from, tall), CornerRadius(tall / 2), alpha = 1f - leave * leave)

        val badge = 36.dp.toPx()
        val lift = minOf(44.dp.toPx(), middle - badge / 2 * RISEN - 1.dp.toPx())
        val finger = ribbon.finger - origin.x

        fun one(i: Int) {
            val rest = spots.at(i) - origin.x
            // The nearest to the button first.
            val p = ((ribbon.land.value - (abs(rest - home) / row.width).coerceAtMost(1f) * 0.4f) / 0.5f).coerceIn(0f, 1f)
            val grown = overshoot(p)
            val u = (rest - finger) / spots.each
            val person = ribbon.people[i]
            val near = if (ribbon.slot < 0) 0f else (1f - leave) * exp(-u * u * 1.1f)
            val side = badge / 2 * (1f + (RISEN - 1f) * near)
            val x = (lerp(home, rest, grown) + (home - rest) * leave * 0.6f).coerceIn(left + side, left + row.width - side)
            val alpha = (1f - leave) * (p * 3f).coerceAtMost(1f)
            if (alpha <= 0f) return
            val centre = Offset(x, middle - lift * near)
            val size = badge * (0.3f + 0.7f * grown) * (1f + (RISEN - 1f) * near) * (1f - 0.6f * leave)
            val scheme = theirs[i]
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
            if (person.waiting > 0) {
                val dot = Offset(centre.x + size * 0.38f, centre.y - size * 0.38f)
                drawCircle(colors.surfaceContainerHighest, 6.5.dp.toPx() * grown, dot, alpha)
                drawCircle(colors.error, 4.5.dp.toPx() * grown, dot, alpha)
            }
        }
        for (i in 0 until spots.count) if (i != ribbon.slot) one(i)
        if (ribbon.slot >= 0) one(ribbon.slot)
    }
}
