package com.yapdictate.android.gestures

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.speech.DictationState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Where a conversation at your ear has got to. */
sealed interface Ear {
    data object Quiet : Ear
    /** What [who] wrote is being read to you. */
    data class Reading(val who: YapPerson) : Ear
    data class YourTurn(val who: YapPerson) : Ear
    /** The phone is down again, and what you said is being written out. */
    data class Settling(val who: YapPerson) : Ear
    /** [text] goes to [who] unless you touch it first. */
    data class Going(val who: YapPerson, val text: String, val sinceMillis: Long) : Ear
}

/**
 * With somebody's conversation up, the phone at your ear is a call of sorts: it reads you what they
 * wrote, listens to your answer, and sends that once you've had a moment to see it. Nothing goes out
 * that you couldn't have stopped, and nothing you've said is lost: what isn't sent waits in the bar.
 *
 * Main thread only.
 */
class EarTalk(
    private val scope: CoroutineScope,
    private val mic: Mic,
    private val voice: Voice,
    private val host: Host,
    private val clock: () -> Long = SystemClock::uptimeMillis,
) {
    interface Mic {
        val isActive: Boolean
        fun start()
        fun stop()
        fun cancel()
        fun reset()
    }

    interface Voice {
        /** Reads [lines] to you and nobody else, and says as it gets to the end of each. False if it couldn't. */
        suspend fun read(lines: List<String>, onRead: (Int) -> Unit): Boolean
        fun hush()
    }

    interface Host {
        /** What's new from them, and that you've now heard [messages] of it. */
        fun fresh(who: YapPerson): List<YapMessage>
        fun heard(who: YapPerson, messages: List<YapMessage>)
        /** Buzzes the way they do. Returns how long that takes. */
        fun buzz(who: YapPerson): Long
        fun written(raw: String): String
        /** An answer can go straight out, and you want it to. */
        fun sendsItself(who: YapPerson): Boolean
        fun send(who: YapPerson, text: String): Boolean
        /** [text] waits in the bar, for you to change or send. */
        fun leave(who: YapPerson, text: String)
        fun say(what: String)
    }

    var phase by mutableStateOf<Ear>(Ear.Quiet)
        private set
    val isReading: Boolean get() = phase is Ear.Reading
    /** The phone is at your ear, or has only just left it. */
    val isUp: Boolean get() = isReading || isListening
    /** Its microphone, for now: what's heard is nobody else's business. */
    private val isListening get() = phase is Ear.YourTurn || phase is Ear.Settling

    private var job: Job? = null
    /** What you're saying, as you say it. */
    var live by mutableStateOf("")
        private set
    private var began = false
    /** The conversation has gone from the screen, so nothing is sent by itself any more. */
    private var isAway = false
    /** What was about to go as you lifted the phone again, to say it better. */
    private var before: String? = null

    /** The phone is at your ear, with [who]'s conversation up. */
    fun raised(who: YapPerson): Boolean {
        val now = phase
        if (mic.isActive || now is Ear.Reading || isListening) return false
        job?.cancel()
        before = null
        if (now is Ear.Going) if (now.who.id == who.id) before = now.text else host.leave(now.who, now.text)
        isAway = false
        if (host.fresh(who).isEmpty() || before != null) {
            turn(who)
            return true
        }
        phase = Ear.Reading(who)
        job = scope.launch {
            delay(host.buzz(who) + AFTER_BUZZ_MS)
            while (true) {
                // One more may have come in the meantime.
                val next = host.fresh(who).ifEmpty { null } ?: break
                // Lowered halfway, it goes on from there the next time.
                if (!voice.read(next.map { it.text }) { host.heard(who, listOf(next[it])) }) break
            }
            turn(who)
        }
        return true
    }

    private fun turn(who: YapPerson) {
        live = ""
        began = false
        phase = Ear.YourTurn(who)
        mic.start()
    }

    /** It's down again. [heardNothing]: you were quiet for so long that it's no answer. */
    fun lowered(heardNothing: Boolean) {
        when (val now = phase) {
            is Ear.Reading -> { job?.cancel(); voice.hush(); phase = Ear.Quiet }
            is Ear.YourTurn -> if (heardNothing || !mic.isActive) drop(now.who) else {
                phase = Ear.Settling(now.who)
                mic.stop()
            }
            else -> Unit
        }
    }

    private fun drop(who: YapPerson) {
        phase = Ear.Quiet
        mic.cancel()
        before?.let { host.leave(who, it) }
        before = null
    }

    /** What the microphone made of it. False if that's for somebody else. */
    fun hears(state: DictationState): Boolean {
        if (!isListening) return false
        val who = (phase as? Ear.YourTurn)?.who ?: (phase as Ear.Settling).who
        when (state) {
            is DictationState.Listening -> { began = true; live = state.text }
            is DictationState.Finishing -> { began = true; live = state.text.ifBlank { live } }
            is DictationState.Done -> over(who, host.written(state.text), sent = phase is Ear.Settling)
            is DictationState.Error -> {
                // Saying nothing isn't an error. There's just nothing to send.
                if (state.local != null) host.say(state.message)
                over(who, host.written(live), sent = false)
            }
            // Something else took the microphone away.
            DictationState.Idle -> if (began) over(who, host.written(live), sent = false)
        }
        return true
    }

    private fun over(who: YapPerson, text: String, sent: Boolean) {
        phase = Ear.Quiet
        mic.reset()
        val words = text.trim().ifEmpty { null }
        // Said again, it's instead of the first time. Not said again, the first time still counts.
        val answer = words ?: before
        before = null
        live = ""
        if (answer == null) return
        if (words == null || !sent || isAway || !host.sendsItself(who)) return host.leave(who, answer)
        phase = Ear.Going(who, answer, clock())
        job = scope.launch {
            delay(MOMENT_MS)
            phase = Ear.Quiet
            if (!host.send(who, answer)) host.leave(who, answer)
        }
    }

    /** Privacy Lock teardown. Drops all in-flight audio without placing anything in the message bar. */
    fun cancel() {
        phase = Ear.Quiet
        job?.cancel()
        job = null
        voice.hush()
        mic.cancel()
        before = null
        live = ""
        began = false
        isAway = false
    }

    /** You touched it: it's yours to change. */
    fun hold() {
        val going = phase as? Ear.Going ?: return
        job?.cancel()
        phase = Ear.Quiet
        host.leave(going.who, going.text)
    }

    /** Their conversation is no longer in front of you. What you saw going, goes. */
    fun away() {
        isAway = true
        when (val now = phase) {
            is Ear.Reading -> lowered(heardNothing = false)
            is Ear.YourTurn -> {
                val said = host.written(live).trim()
                phase = Ear.Quiet
                mic.cancel()
                (said.ifEmpty { null } ?: before)?.let { host.leave(now.who, it) }
                before = null
            }
            else -> Unit
        }
    }

    /** You've said something, or it's still reading: no reason to give up on you. */
    val isBusy: Boolean get() = isReading || live.isNotBlank()

    companion object {
        /** How long you have to stop it. */
        const val MOMENT_MS = 3_000L
        private const val AFTER_BUZZ_MS = 160L
    }
}
