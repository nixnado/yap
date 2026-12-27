package com.yapdictate.android.ghost

import com.yapdictate.android.ghost.GhostWindow.Standing.Ended
import com.yapdictate.android.ghost.GhostWindow.Standing.Ghost
import com.yapdictate.android.ghost.GhostWindow.Standing.Own
import com.yapdictate.android.ghost.GhostWindow.Standing.Unread

/**
 * When this phone stops recording because someone nearby is in Ghost Mode, from when on what it
 * recorded goes, and when it goes on.
 *
 *   Hold     A beacon is close enough. What's heard from here on waits in memory until its frame
 *            has been read, for [HOLD_LIMIT] at most.
 *   Release  It was one of your own devices. Nothing is lost.
 *   Open     It wasn't, or it couldn't be read in time. What was recorded since the cutoff goes.
 *   Close    It said that it's ending, or hasn't been seen for a while.
 *
 * It knows the time and nothing else: not who is talking, what was said, or who anybody is. Times
 * are milliseconds of the wall clock, like those of what was heard.
 */
internal class GhostWindow {
    /** What came of reading a beacon's frame. */
    sealed interface Reading {
        data object Own : Reading
        data class Other(val isActive: Boolean) : Reading
        /** No frame, or none that this version can read. */
        data object Unreadable : Reading
    }

    sealed interface Effect {
        data object Hold : Effect
        data object Release : Effect
        data class Open(val cutoff: Long) : Effect
        data object Close : Effect
    }

    /** What's known of a beacon. */
    internal sealed interface Standing {
        data class Unread(val since: Long) : Standing
        data object Own : Standing
        data object Ghost : Standing
        data class Ended(val at: Long) : Standing
    }

    private class Source(var standing: Standing, var lastSeen: Long)

    private val sources = HashMap<String, Source>()
    private var isOpen = false
    private var settledAt = 0L

    private val hasUnread get() = sources.values.any { it.standing is Unread }

    /** A beacon was seen. [source] is its address for now, and says nothing else. */
    fun sighted(source: String, rssi: Int, now: Long): List<Effect> {
        val effects = tick(now).toMutableList()
        val known = sources[source]
        if (known != null) {
            if (rssi in EXIT_RSSI until NO_RSSI) known.lastSeen = now
        } else if (rssi in ENTER_RSSI until NO_RSSI) {
            val crowdedOut = makeRoom()
            val isFirst = !hasUnread
            sources[source] = Source(Unread(now), now)
            if (crowdedOut != null) effects += settle(crowdedOut, wasHolding = false, now)
            if (!isOpen && isFirst) effects += Effect.Hold
        }
        return effects
    }

    /** A beacon's frame was read, or couldn't be. One that was never seen counts as seen now. */
    fun read(source: String, reading: Reading, now: Long): List<Effect> {
        val effects = tick(now)
        val before = sources[source]?.standing
        val crowdedOut = if (before == null) makeRoom() else null
        val next = when (reading) {
            Reading.Own -> Own
            is Reading.Other -> if (reading.isActive) Ghost else before as? Ended ?: Ended(now)
            // One that has ended may have been turned on again. The others are known already.
            Reading.Unreadable -> if (before == Own || before == Ghost) before else Ghost
        }
        if (reading != Reading.Unreadable || next != before) sources[source] = Source(next, now)
        val opens = when (next) {
            is Unread, Own -> false
            Ghost -> reading != Reading.Unreadable || before != Ghost
            is Ended -> before !is Ended && before != Ghost
        }
        val opener = if (opens) (before as? Unread)?.since ?: now else null
        return effects + settle(listOfNotNull(opener, crowdedOut).minOrNull(), wasHolding = before is Unread, now)
    }

    /** Time has passed. Called whenever [nextDeadline] has come, and by the other two. */
    fun tick(now: Long): List<Effect> {
        for (source in sources.values) {
            // A clock that was set back makes nothing last longer.
            source.lastSeen = minOf(source.lastSeen, now)
            when (val standing = source.standing) {
                is Unread -> source.standing = Unread(minOf(standing.since, now))
                is Ended -> source.standing = Ended(minOf(standing.at, now))
                Own, Ghost -> Unit
            }
        }
        return settle(giveUpOn { now - it.since >= HOLD_LIMIT }, wasHolding = false, now)
    }

    /** The recording is about to end: there's no time left to find out whose beacon it is, so it isn't taken for your own. */
    fun settleHold(now: Long): List<Effect> = tick(now) + settle(giveUpOn { true }, wasHolding = false, now)

    /** Nobody is listening for beacons any more. */
    fun stop(): List<Effect> {
        val effects = if (isOpen) listOf(Effect.Close) else if (hasUnread) listOf(Effect.Release) else emptyList()
        sources.clear()
        isOpen = false
        return effects
    }

    /** When [tick] has something to do next. */
    val nextDeadline: Long?
        get() = sources.values.mapNotNull { source ->
            when (val standing = source.standing) {
                is Unread -> standing.since + HOLD_LIMIT
                Ghost -> source.lastSeen + SIGHTING_GRACE
                // Once that has passed, somebody else is keeping the window open.
                is Ended -> (standing.at + ENDING_GRACE).takeIf { isOpen && it > settledAt }
                Own -> null
            }
        }.minOrNull()

    /** Takes these for strangers'. Returns when the first of them was seen. */
    private fun giveUpOn(which: (Unread) -> Boolean): Long? {
        var opener: Long? = null
        for (source in sources.values) {
            val unread = source.standing as? Unread ?: continue
            if (!which(unread)) continue
            source.standing = Ghost
            opener = minOf(opener ?: unread.since, unread.since)
        }
        return opener
    }

    /** [opener] is when a beacon that turns out to stop this phone was first seen. */
    private fun settle(opener: Long?, wasHolding: Boolean, now: Long): List<Effect> {
        settledAt = now
        sources.values.removeAll { source ->
            when (val standing = source.standing) {
                is Unread -> false
                Ghost -> now - source.lastSeen >= SIGHTING_GRACE
                Own -> now - source.lastSeen >= OWN_MEMORY
                is Ended -> now - standing.at >= ENDED_MEMORY
            }
        }
        val effects = mutableListOf<Effect>()
        if (!isOpen && opener != null) {
            isOpen = true
            effects += Effect.Open(cutoff(opener, now))
        } else if (!isOpen && wasHolding && !hasUnread) {
            effects += Effect.Release
        }
        // Also right after opening: Yap may not have run for a while, and then nobody is left whose going would close it.
        val isStillThere = sources.values.any { source ->
            when (val standing = source.standing) {
                is Unread, Ghost -> true
                is Ended -> now - standing.at < ENDING_GRACE
                Own -> false
            }
        }
        if (isOpen && !isStillThere) {
            isOpen = false
            effects += Effect.Close
        }
        return effects
    }

    /**
     * Anyone could make up any number of beacons. The ones that hold nothing go first. When all of
     * them are unread, forgetting one would only begin its wait again: they're all taken for
     * strangers'. Returns when the first of those was seen.
     */
    private fun makeRoom(): Long? {
        if (sources.size < SOURCE_LIMIT) return null
        val opener = if (sources.values.all { it.standing is Unread }) giveUpOn { true } else null
        val order = compareBy<Map.Entry<String, Source>>(
            { when (it.value.standing) { is Ended -> 0; Own -> 1; Ghost -> 2; is Unread -> 3 } },
            { it.value.lastSeen },
        )
        sources.entries.minWithOrNull(order)?.let { sources.remove(it.key) }
        return opener
    }

    companion object {
        const val HOLD_LIMIT = 2_500L
        /** How far before the first sighting it reaches: somebody was there before their beacon was heard. */
        const val PRE_ROLL = 20_000L
        /** The furthest back from now it ever reaches, whatever happened in between. */
        const val REACH = 30_000L
        const val ENDING_GRACE = 5_000L
        const val SIGHTING_GRACE = 20_000L
        /** Starting points in dBm, the iPhone's. To be measured with real phones. */
        const val ENTER_RSSI = -72
        const val EXIT_RSSI = -82
        /** Nobody is that near: from here on it means "not known". */
        const val NO_RSSI = 20
        /** Longer than it goes on saying that it's ending, and less than [PRE_ROLL], so nothing said meanwhile is out of reach. */
        const val ENDED_MEMORY = 15_000L
        private const val OWN_MEMORY = 60_000L
        private const val SOURCE_LIMIT = 64

        fun cutoff(firstSighting: Long, now: Long): Long = maxOf(firstSighting - PRE_ROLL, now - REACH)
    }
}
