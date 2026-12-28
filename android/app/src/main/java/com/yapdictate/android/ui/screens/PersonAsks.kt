package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.theme.springy
import com.yapdictate.android.ui.theme.carved
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.QuestionMark
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.MainActivity
import com.yapdictate.android.core.Ask
import com.yapdictate.android.core.AskKind
import com.yapdictate.android.core.Aloud
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.key
import com.yapdictate.android.people.AppIcon
import com.yapdictate.android.people.ShapeBadge
import com.yapdictate.android.people.rememberBetween
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * What they asked you this week and what you promised them, over the conversation. Each leads to
 * where it was said, and can be ticked off.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun PersonAsks(activity: MainActivity, person: YapPerson, messages: List<YapMessage>, aloud: List<YapMessage>, onShow: (YapMessage) -> Unit) {
    val app = activity.yap
    val colors = MaterialTheme.colorScheme
    // Ticked off just now, they stay where they are, so you can change your mind.
    val before = remember(person.id) { person.settled }
    val between = rememberBetween(app, person, messages, before, aloud)
    if (between.asks.isEmpty()) return
    var open by rememberSaveable(person.id) { mutableStateOf(false) }
    val left = between.open.count { it.from.key !in person.settled }
    val turn by animateFloatAsState(if (open) 180f else 0f, springy(dampingRatio = 0.6f, stiffness = 500f), label = "open")

    Surface(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), carved(28.dp),
        if (left > 0) colors.primaryContainer else colors.surfaceContainerHigh, if (left > 0) colors.onPrimaryContainer else colors.onSurface
    ) {
        Column(Modifier.animateContentSize(springy(dampingRatio = 0.8f, stiffness = 500f))) {
            Row(
                Modifier.fillMaxWidth().clickable(onClickLabel = if (open) "Close" else "Show them") { app.haptics.lightClick(); open = !open }
                    .semantics { stateDescription = if (open) "Open" else "Closed" }.padding(start = 14.dp, end = 16.dp, top = 12.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                ShapeBadge(if (left > 0) 4 else 0, colors.primary, 42.dp) { Icon(if (left > 0) Icons.Rounded.QuestionMark else Icons.Rounded.Check, null, Modifier.size(21.dp), tint = colors.onPrimary) }
                Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                    Text(if (left > 0) "$left to answer" else "Nothing to answer", style = MaterialTheme.typography.titleMediumEmphasized)
                    Text(
                        if (open) "Asked and promised this week" else between.open.firstOrNull { it.from.key !in person.settled }?.text ?: "Asked and promised this week",
                        style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
                Icon(Icons.Rounded.ExpandMore, null, Modifier.size(24.dp).rotate(turn))
            }
            if (open) {
                Column(Modifier.heightIn(max = 300.dp).verticalScroll(rememberScrollState()).padding(horizontal = 8.dp)) {
                    between.asks.forEach { ask ->
                        val done = ask.from.key in person.settled
                        AskRow(ask, person, done, onShow = { app.haptics.lightClick(); open = false; onShow(ask.from) }) {
                            app.haptics.play(if (done) YapHaptic.UNDO else YapHaptic.CLUNK)
                            app.people.settle(person.id, ask.from, done = !done)
                        }
                    }
                }
                Row(Modifier.padding(start = 20.dp, end = 16.dp, bottom = 10.dp).heightIn(min = 30.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (between.reading) LoadingIndicator(Modifier.padding(end = 6.dp).size(24.dp), color = colors.primary)
                    Text(
                        if (between.reading) "Gemini Nano is reading along" else if (between.byNano) "Checked by Gemini Nano, on this phone" else "alo only sees answers you send with it",
                        style = MaterialTheme.typography.labelMedium, maxLines = 2
                    )
                }
            }
        }
    }
}

@Composable
private fun AskRow(ask: Ask, person: YapPerson, done: Boolean, onShow: () -> Unit, onDone: () -> Unit) {
    val quiet = done || ask.answered
    val ink = androidx.compose.material3.LocalContentColor.current.let { if (quiet) it.copy(alpha = 0.7f) else it }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).clickable(onClickLabel = "Show where it was said", onClick = onShow).padding(start = 10.dp, top = 8.dp, bottom = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Icon(if (ask.kind == AskKind.PROMISED) Icons.AutoMirrored.Rounded.ArrowForward else Icons.Rounded.QuestionMark, null, Modifier.padding(top = 3.dp).size(18.dp), tint = ink)
            Column {
                Text(ask.text, style = MaterialTheme.typography.bodyLarge, color = ink, textDecoration = if (done) TextDecoration.LineThrough else null, maxLines = 4, overflow = TextOverflow.Ellipsis)
                Row(Modifier.padding(top = 3.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    AppIcon(ask.from.app, 14.dp)
                    val who = if (ask.kind == AskKind.PROMISED) "You said you would${if (ask.from.app == Aloud.SAID) ", out loud" else ""}" else if (ask.from.app == Aloud.SAID) "${person.name} asked out loud" else "${person.name} asked"
                    Text(
                        listOfNotNull(who, whenAsked(ask.from.atMillis), "you've written since".takeIf { ask.answered && !done }).joinToString(" · "),
                        style = MaterialTheme.typography.labelMedium, color = ink, maxLines = 2
                    )
                }
            }
        }
        IconButton(onDone) { Icon(if (done) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, if (done) "Not dealt with after all" else "Dealt with", Modifier.size(24.dp)) }
    }
}

private fun whenAsked(at: Long): String {
    val time = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(at))
    return if (android.text.format.DateUtils.isToday(at)) time else SimpleDateFormat("EEEE", Locale.getDefault()).format(Date(at)) + ", " + time
}
