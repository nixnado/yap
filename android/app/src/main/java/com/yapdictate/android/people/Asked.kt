package com.yapdictate.android.people

import com.yapdictate.android.ui.theme.springy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Modifier
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.yapdictate.android.YapApplication
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.Ask
import com.yapdictate.android.core.AskKind
import com.yapdictate.android.core.Asks
import com.yapdictate.android.core.Aloud
import com.yapdictate.android.core.OutLoud
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.service.YapHaptic
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What's between you and somebody, and whether Gemini Nano is still reading or has read it. */
internal data class Between(val asks: List<Ask> = emptyList(), val reading: Boolean = false, val byNano: Boolean = false) {
    /** They're waiting to hear from you. */
    val open: List<Ask> get() = asks.filter { it.kind == AskKind.ASKED && !it.answered }
}

/** What Gemini Nano made of each conversation, and of how much of it. Only for as long as Yap runs, and gone with the lock. */
private class Written(val upTo: List<YapMessage>, val asks: List<Ask>)
private val readBefore = mutableStateMapOf<String, Written>()
internal fun forgetWhatWasRead() = readBefore.clear()

/** From the words, at once, and from what Gemini Nano has found in them before. */
@Composable
internal fun rememberAsks(person: String, messages: List<YapMessage>, settled: Set<String>, aloud: List<YapMessage> = emptyList()): State<List<Ask>> {
    val before = readBefore[person]
    return produceState(emptyList(), messages, settled, before, aloud) {
        value = withContext(Dispatchers.Default) {
            val now = System.currentTimeMillis()
            Asks.both(
                Asks.together(Asks.find(messages, now, settled), before?.asks.orEmpty(), messages, settled),
                Asks.aloud(aloud, messages.lastOrNull { it.mine }?.atMillis ?: Long.MIN_VALUE, now, settled)
            )
        }
    }
}

/** From the words, and then from Gemini Nano too, where you let it write up what was said. Nothing of this is written down. */
@Composable
internal fun rememberBetween(app: YapApplication, person: YapPerson, messages: List<YapMessage>, settled: Set<String>, aloud: List<YapMessage> = emptyList()): Between {
    val settings by app.repository.settings.collectAsState()
    val nano by YapNano.status.collectAsState()
    val all by rememberAsks(person.id, messages, settled, aloud)
    var reading by remember(person.id) { mutableStateOf(false) }
    val may = nano == NanoStatus.Ready && settings.aiCatchUp && !settings.privacyLockEnabled
    LaunchedEffect(person.id, messages, may) {
        if (!may) { readBefore.remove(person.id); return@LaunchedEffect }
        // Nothing has been said since.
        if (readBefore[person.id]?.upTo == messages) return@LaunchedEffect
        val now = System.currentTimeMillis()
        val lately = messages.filter { now - it.atMillis < Asks.WEEK_MS }
        reading = lately.any { !it.mine }
        try {
            if (reading) YapNano.asks(person.name, lately)?.let {
                if (person.id !in readBefore && it.isNotEmpty()) app.haptics.play(YapHaptic.REVEAL)
                readBefore[person.id] = Written(messages, it)
            }
        } finally {
            reading = false
        }
    }
    return Between(all, reading, person.id in readBefore)
}

/** Every talk [person] said something in, the latest first. */
@Composable
internal fun rememberOutLoud(app: YapApplication, person: String): State<List<OutLoud>> {
    val talks by app.talks.collectAsState()
    return produceState(emptyList(), talks, person) { value = withContext(Dispatchers.Default) { Aloud.of(person, talks) } }
}

/** What you and [person] said to each other this week with nobody else talking. */
@Composable
internal fun rememberSaidBetween(app: YapApplication, person: String): State<List<YapMessage>> {
    val talks by app.talks.collectAsState()
    return produceState(emptyList(), talks, person) { value = withContext(Dispatchers.Default) { Aloud.between(person, talks, System.currentTimeMillis()) } }
}

/** Swells for a moment, so you see which one you were taken to. */
@Composable
internal fun Modifier.litUp(on: Boolean): Modifier {
    val swell by animateFloatAsState(if (on) 1f else 0f, springy(dampingRatio = 0.35f, stiffness = 380f), label = "lit")
    return graphicsLayer {
        scaleX = 1f + 0.05f * swell
        scaleY = scaleX
    }
}
