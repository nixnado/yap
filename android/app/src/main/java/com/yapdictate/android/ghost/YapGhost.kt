package com.yapdictate.android.ghost

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** What a recording does for somebody in Ghost Mode. On the main thread. */
interface GhostCapture {
    /**
     * Somebody near doesn't want to be recorded. The microphone goes off, what's being said right now
     * is thrown away, and so are [turns], which were written down and go on past [cutoff].
     */
    fun drop(cutoff: Long, turns: Set<String>)

    /** They've gone, or turned it off. */
    fun goOn()
}

data class GhostStatus(
    val isOn: Boolean,
    /** Null is until you turn it off. */
    val until: Long?,
    /** Bluetooth is starting, and it goes on once that's done. */
    val isTurningOn: Boolean,
    val reach: GhostReach,
    /** Others in Ghost Mode can be noticed. */
    val mayNotice: Boolean,
    /** Nothing is being recorded because of somebody near. Only ever for the screen, and never kept. */
    val isPaused: Boolean,
)

/**
 * Ghost Mode, both halves: the switch that asks people nearby who use Yap not to record you, and what
 * stops this phone's own recording when somebody else asks. On the main thread, but for [mayKeep]
 * and [wrote]. Nothing here is logged, as nobody should learn afterwards that somebody was near.
 */
class YapGhost(
    private val hardware: GhostHardware,
    private val scope: CoroutineScope,
    stored: GhostState?,
    save: (GhostState) -> Unit,
    /** The tokens of your own pairings. */
    private val tokens: () -> List<String>,
    isLocked: () -> Boolean,
    /** `SystemClock.elapsedRealtime`: it goes on while the phone sleeps, and nobody sets it. */
    private val uptime: () -> Long,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val radio = GhostRadio(hardware, isLocked, uptime)
    private val session = GhostSession(stored, radio, ::keyring, save, now)
    private val window = GhostWindow()
    private val quarantine = GhostQuarantine()
    private val recent = GhostRecent()
    private val held = MutableStateFlow(false)
    private var capture: GhostCapture? = null
    private var isPaused = false
    private var timer: Job? = null
    private var known: Pair<List<String>, GhostKeyring>? = null

    private val _status = MutableStateFlow(read())
    val status: StateFlow<GhostStatus> = _status.asStateFlow()

    init {
        radio.onReach = { session.reachChanged(); update() }
        radio.onSignal = ::hear
        session.onChange = ::update
        update()
    }

    // ---- the switch ----

    /** Returns whether it's on now. Allowed under Privacy Lock: it asks for less to be recorded, not more. */
    fun turnOn(duration: GhostDuration = GhostDuration.ONE_HOUR): Boolean = session.turnOn(duration).also { update() }

    fun turnOff() {
        session.turnOff()
        update()
    }

    /** Yap came to the front, you were asked for a permission, or Privacy Lock was switched. */
    fun refresh() {
        radio.refresh()
        tick()
    }

    // ---- the recording ----

    /** Something is being recorded from now on. Nobody is looked for the rest of the time. */
    fun startCapture(capture: GhostCapture) {
        if (this.capture != null) stopCapture()
        this.capture = capture
        radio.listen(true)
        update()
    }

    /** The recording ends. A beacon that wasn't read yet is taken for a stranger's, so this may still [GhostCapture.drop] something. */
    fun stopCapture() {
        if (capture == null) return
        apply(window.settleHold(now()))
        capture = null
        radio.listen(false)
        apply(window.stop())
        recent.clear()
        update()
    }

    /** It's being found out whose beacon is near: what's heard isn't shown, sent or kept until then. */
    val isHeld: Boolean get() = held.value

    /**
     * Whether what was said between these two moments, by the wall clock, may be kept. Waits while that's
     * being found out, a few seconds at most each time. On the main thread it stays true until you suspend.
     */
    suspend fun mayKeep(from: Long, to: Long): Boolean {
        while (held.value) held.first { !it }
        return !quarantine.contains(from, to)
    }

    /** What was said up to [to] has been written down as [turn], and may have to go again. */
    fun wrote(turn: String, to: Long) = recent.add(turn, to, uptime())

    // ---- inside ----

    private fun keyring(): GhostKeyring {
        val tokens = tokens()
        return known?.takeIf { it.first == tokens }?.second ?: GhostKeyring(tokens).also { known = tokens to it }
    }

    private fun hear(signal: GhostSignal) {
        if (capture == null) return
        when (signal) {
            is GhostSignal.Sighted -> apply(window.sighted(signal.beacon, signal.rssi, now()))
            is GhostSignal.Read -> {
                val reading = reading(signal.bytes)
                if (reading == GhostWindow.Reading.Own) radio.rest(signal.beacon)
                apply(window.read(signal.beacon, reading, now()))
            }
        }
        update()
    }

    private fun reading(bytes: ByteArray?): GhostWindow.Reading {
        val frame = bytes?.let(GhostFrame::parse) ?: return GhostWindow.Reading.Unreadable
        return if (keyring().recognises(frame)) GhostWindow.Reading.Own else GhostWindow.Reading.Other(frame.isActive)
    }

    private fun apply(effects: List<GhostWindow.Effect>) = effects.forEach { effect ->
        when (effect) {
            GhostWindow.Effect.Hold -> held.value = true
            GhostWindow.Effect.Release -> held.value = false
            is GhostWindow.Effect.Open -> {
                isPaused = true
                hardware.stayAwake(true)
                // Before what waited goes on, so that it finds out.
                quarantine.open(effect.cutoff, now())
                held.value = false
                capture?.drop(effect.cutoff, recent.take(effect.cutoff, uptime()))
            }
            GhostWindow.Effect.Close -> {
                isPaused = false
                hardware.stayAwake(false)
                capture?.goOn()
            }
        }
    }

    internal fun tick() {
        session.tick()
        apply(window.tick(now()))
        if (radio.nextTick?.let { it <= uptime() } == true) radio.tick()
        update()
    }

    private fun read() = GhostStatus(session.isOn, session.state.expiresAt, session.isTurningOn, radio.reach, radio.mayNotice, isPaused)

    private fun update() {
        _status.value = read()
        timer?.cancel()
        val wait = listOfNotNull(
            session.nextDeadline?.minus(now()), window.nextDeadline?.minus(now()), radio.nextTick?.minus(uptime()),
        ).minOrNull()
        timer = wait?.let {
            scope.launch {
                delay(it.coerceAtLeast(50))
                timer = null
                tick()
            }
        }
    }
}
