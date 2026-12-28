package com.yapdictate.android.ghost

import kotlinx.serialization.Serializable

/** How long Ghost Mode stays on. */
enum class GhostDuration(val label: String, val millis: Long?) {
    ONE_HOUR("1 hour", 3_600_000),
    TWO_HOURS("2 hours", 7_200_000),
    UNTIL_OFF("Until you turn it off", null),
}

/** All that's ever saved of Ghost Mode: no key, no frame, and nothing about anybody nearby. */
@Serializable
data class GhostState(
    val active: Boolean = false,
    /** Null is until you turn it off. */
    val expiresAt: Long? = null,
) {
    fun isOn(now: Long): Boolean = active && (expiresAt == null || expiresAt > now)
}

/** Ghost Mode on this phone: on, off, and off by itself. */
internal class GhostSession(
    stored: GhostState?,
    private val radio: GhostRadio,
    private val keyring: () -> GhostKeyring,
    private val save: (GhostState) -> Unit,
    private val now: () -> Long,
) {
    private class Wanted(val duration: GhostDuration, val until: Long)

    var state = GhostState()
        private set
    /** It was turned on while Bluetooth was starting. */
    private var wanted: Wanted? = null
    private var endsServingAt: Long? = null
    /** It may also end because somebody read it. */
    var onChange: (() -> Unit)? = null

    val isTurningOn get() = wanted != null
    val isOn get() = state.isOn(now())

    init {
        if (stored?.active == true) {
            if (stored.isOn(now())) {
                state = stored
                announce()
            } else {
                save(state)
            }
        }
    }

    /** Returns whether it's on. It isn't while nobody can be told: that would be a promise nobody around has heard of. */
    fun turnOn(duration: GhostDuration): Boolean {
        wanted = null
        // On already, it only ends at another time, whether or not anybody can be reached right now.
        if (radio.reach != GhostReach.READY && !isOn) {
            if (radio.reach == GhostReach.WAITING) wanted = Wanted(duration, now() + WAIT_LIMIT)
            return false
        }
        endsServingAt = null
        change(GhostState(true, duration.millis?.let { now() + it }))
        announce()
        return true
    }

    fun turnOff() {
        wanted = null
        if (!state.active) return
        endsServingAt = now() + ENDING_SERVE
        change(GhostState())
    }

    fun reachChanged() {
        val waiting = wanted ?: return
        if (radio.reach == GhostReach.WAITING) return
        wanted = null
        if (waiting.until > now()) turnOn(waiting.duration)
    }

    /** Called whenever [nextDeadline] has come. */
    fun tick() {
        val now = now()
        if (wanted?.let { it.until <= now } == true) wanted = null
        if (state.active && !state.isOn(now)) turnOff()
        if (endsServingAt?.let { it <= now } == true) {
            endsServingAt = null
            radio.announce(null)
        }
    }

    val nextDeadline: Long? get() = listOfNotNull(state.expiresAt, endsServingAt, wanted?.until).minOrNull()

    private fun change(next: GhostState) {
        state = next
        save(next)
        onChange?.invoke()
    }

    private fun announce() = radio.announce {
        // A phone that was asleep had no tick, and is only woken for this.
        tick()
        keyring().frame(isOn).bytes
    }

    companion object {
        /** "Ending" is said this long after it was turned off, so whoever is near needn't wait until it hasn't been seen for a while. */
        const val ENDING_SERVE = 12_000L
        /** How long Bluetooth may take to start. After that it isn't turned on any more. */
        const val WAIT_LIMIT = 60_000L
    }
}
