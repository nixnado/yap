package com.yapdictate.android.widget

import kotlinx.coroutines.flow.first
import com.yapdictate.android.core.Overheard
import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.Action
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.yapdictate.android.MainActivity
import com.yapdictate.android.QuickDictateActivity
import com.yapdictate.android.R
import com.yapdictate.android.core.DayCount
import com.yapdictate.android.core.Rhythm
import com.yapdictate.android.core.YapQuickRecapEngine
import com.yapdictate.android.service.ListenActivity
import com.yapdictate.android.yap

@Composable
private fun link(page: String): Action =
    actionStartActivity(Intent(Intent.ACTION_VIEW, "yap://$page".toUri(), LocalContext.current, MainActivity::class.java))

/** Everything Yap starts with, in a row: dictate, listen, a meeting, a note, and what you missed. */
class YapLaunchpadWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repo = context.yap.repository
        provideContent {
            val settings by repo.settings.collectAsState()
            val listening by repo.isAmbientListening.collectAsState()
            val meeting by repo.activeMeetingStartedAt.collectAsState()
            YapWidgetTheme(settings.look) { Pads(listening && meeting == null, listening && meeting != null) }
        }
    }

    @Composable
    private fun Pads(ambient: Boolean, meeting: Boolean) {
        val c = GlanceTheme.colors
        val context = LocalContext.current
        val pads: List<@Composable (GlanceModifier) -> Unit> = listOf(
            { m -> Pad(R.drawable.ic_yap_mic, "Dictate", c.primary, c.onPrimary, m, actionStartActivity<QuickDictateActivity>()) },
            { m ->
                Pad(
                    R.drawable.ic_yap_wave, if (ambient) "Stop" else "Listen", if (ambient) c.error else c.primaryContainer, if (ambient) c.onError else c.onPrimaryContainer, m,
                    if (ambient) actionRunCallback<ToggleAmbientAction>() else actionStartActivity(ListenActivity.intent(context, meeting = false))
                )
            },
            { m ->
                Pad(
                    R.drawable.ic_yap_people, if (meeting) "End" else "Meeting", if (meeting) c.error else c.secondaryContainer, if (meeting) c.onError else c.onSecondaryContainer, m,
                    if (meeting) actionRunCallback<ToggleAmbientAction>() else actionStartActivity(ListenActivity.intent(context, meeting = true))
                )
            },
            { m -> Pad(R.drawable.ic_yap_note, "Note", c.tertiaryContainer, c.onTertiaryContainer, m, link(MainActivity.NEW_NOTE)) },
            { m -> Pad(R.drawable.ic_yap_spark, "Catch up", c.secondary, c.onSecondary, m, link(MainActivity.TAB_CATCH_UP)) },
        )
        val size = LocalSize.current
        val box = GlanceModifier.fillMaxSize().background(c.surface).cornerRadius(28.dp).padding(6.dp)
        if (size.height < 120.dp) Row(box) { pads.take(if (size.width < 200.dp) 3 else 5).forEach { it(GlanceModifier.defaultWeight().fillMaxHeight()) } }
        else Column(box) {
            // Dictating is what it's mostly for.
            Row(GlanceModifier.fillMaxWidth().defaultWeight()) { pads.take(2).forEach { it(GlanceModifier.defaultWeight().fillMaxHeight()) } }
            Row(GlanceModifier.fillMaxWidth().defaultWeight()) { pads.drop(2).forEach { it(GlanceModifier.defaultWeight().fillMaxHeight()) } }
        }
    }

    @Composable
    private fun Pad(icon: Int, label: String, back: ColorProvider, ink: ColorProvider, modifier: GlanceModifier, onClick: Action) = Box(modifier.padding(3.dp)) {
        Column(
            GlanceModifier.fillMaxSize().background(back).cornerRadius(22.dp).clickable(onClick),
            verticalAlignment = Alignment.CenterVertically, horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Image(ImageProvider(icon), label, GlanceModifier.size(24.dp), colorFilter = ColorFilter.tint(ink))
            if (LocalSize.current.height >= 64.dp) Text(label, GlanceModifier.padding(top = 3.dp), TextStyle(ink, 12.sp, FontWeight.Medium), maxLines = 1)
        }
    }
}

/** What was said in the last few minutes, line by line. */
class YapCatchUpWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repo = context.yap.repository
        repo.heard.first { it !== Overheard.NOT_YET }
        provideContent {
            val settings by repo.settings.collectAsState()
            val turns = repo.heard.collectAsState().value.shown
            val listening by repo.isAmbientListening.collectAsState()
            val recap = YapQuickRecapEngine.summarize(turns, settings.defaultCatchUpWindow, privacyLockEnabled = settings.privacyLockEnabled)
            YapWidgetTheme(settings.look) {
                val c = GlanceTheme.colors
                val size = LocalSize.current
                Column(GlanceModifier.fillMaxSize().background(c.tertiaryContainer).cornerRadius(28.dp).padding(16.dp).clickable(link(MainActivity.TAB_CATCH_UP))) {
                    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(settings.defaultCatchUpWindow.displayTitle, style = TextStyle(c.onTertiaryContainer, 26.sp, FontWeight.Bold), maxLines = 1)
                        Spacer(GlanceModifier.defaultWeight())
                        val action = if (listening) actionRunCallback<ToggleAmbientAction>() else actionStartActivity(ListenActivity.intent(LocalContext.current, meeting = false))
                        Box(GlanceModifier.size(44.dp).background(if (listening) c.error else c.tertiary).cornerRadius(16.dp).clickable(action), Alignment.Center) {
                            Image(ImageProvider(R.drawable.ic_yap_wave), if (listening) "Stop listening" else "Start listening", GlanceModifier.size(22.dp), colorFilter = ColorFilter.tint(if (listening) c.onError else c.onTertiary))
                        }
                    }
                    val lines = if (recap.isPrivacyLocked) listOf("Privacy Lock is on") else recap.bullets.takeLast(((size.height.value - 84) / 40).toInt().coerceIn(1, 6)).ifEmpty { listOf(if (listening) "Nothing said yet" else "Tap the wave, and alo tells you what you missed") }
                    lines.forEach { Text(it, GlanceModifier.padding(top = 6.dp), TextStyle(c.onTertiaryContainer, 14.sp), maxLines = 2) }
                }
            }
        }
    }
}

/** How much you've said: today, the last seven days, and how many in a row. Numbers only. */
class YapRhythmWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repo = context.yap.repository
        provideContent {
            val settings by repo.settings.collectAsState()
            val days by repo.days.collectAsState()
            YapWidgetTheme(settings.look) {
                if (settings.privacyLockEnabled) Locked() else Week(days, Rhythm.dayOf(System.currentTimeMillis()))
            }
        }
    }

    @Composable
    private fun Locked() {
        val c = GlanceTheme.colors
        Box(GlanceModifier.fillMaxSize().background(c.secondaryContainer).cornerRadius(28.dp).padding(16.dp), Alignment.Center) { Text("Privacy Lock is on", style = TextStyle(c.onSecondaryContainer, 14.sp)) }
    }

    @Composable
    private fun Week(days: List<DayCount>, today: Long) {
        val c = GlanceTheme.colors
        val size = LocalSize.current
        val week = Rhythm.last(days, today, 7)
        val most = week.maxOf { it.words }.coerceAtLeast(1)
        val streak = Rhythm.streak(days, today)
        Column(GlanceModifier.fillMaxSize().background(c.secondaryContainer).cornerRadius(28.dp).padding(14.dp).clickable(actionStartActivity<MainActivity>())) {
            Text("${week.last().words}", style = TextStyle(c.onSecondaryContainer, 30.sp, FontWeight.Bold), maxLines = 1)
            Text(
                "words today" + if (streak > 1) " · $streak days in a row" else "", maxLines = if (size.width < 200.dp) 2 else 1, style = TextStyle(c.onSecondaryContainer, 12.sp)
            )
            val room: Dp = size.height - 28.dp - if (size.width < 200.dp && streak > 1) 92.dp else 76.dp
            if (room > 18.dp) Row(GlanceModifier.fillMaxWidth().defaultWeight(), verticalAlignment = Alignment.Bottom) {
                week.forEach { day ->
                    Column(GlanceModifier.defaultWeight().fillMaxHeight(), verticalAlignment = Alignment.Bottom, horizontalAlignment = Alignment.CenterHorizontally) {
                        val now = day.day == today
                        Box(GlanceModifier.width(14.dp).height((room.value * day.words / most).coerceAtLeast(6f).dp).background(if (now) c.primary else c.onSecondaryContainer).cornerRadius(7.dp)) {}
                        Text(Rhythm.initial(day.day), GlanceModifier.padding(top = 2.dp), TextStyle(c.onSecondaryContainer, 11.sp, if (now) FontWeight.Bold else FontWeight.Normal))
                    }
                }
            }
        }
    }
}

class YapLaunchpadWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = YapLaunchpadWidget()
}

class YapCatchUpWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = YapCatchUpWidget()
}

class YapRhythmWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = YapRhythmWidget()
}
