package com.yapdictate.android.ghost

/**
 * What this phone heard and isn't to keep, because someone nearby was in Ghost Mode: for words that
 * are only made out later. By when it was said and nothing else, whoever said it. In memory only, as
 * nothing should say afterwards that there was somebody. Any thread.
 */
internal class GhostQuarantine {
    /** Nothing is taken in from [openedAt] until the window closes, so whatever began later was said after it. */
    private class Window(val cutoff: Long, val openedAt: Long)

    private val windows = ArrayDeque<Window>()

    @Synchronized
    fun open(cutoff: Long, now: Long) {
        windows += Window(cutoff, now)
        if (windows.size > LIMIT) windows.removeFirst()
    }

    /** Whether any of what was said between these two moments isn't to be kept. */
    @Synchronized
    fun contains(from: Long, to: Long): Boolean = windows.any { to > it.cutoff && from < it.openedAt }

    private companion object {
        const val LIMIT = 32
    }
}

/**
 * The lines that have just been written down, while a window can still reach them. Android's recognizer
 * can't read a sentence again up to the cutoff, so one that goes on past it goes altogether. Any thread.
 */
internal class GhostRecent {
    private class Line(val turn: String, val to: Long, val writtenAt: Long)

    private val lines = ArrayDeque<Line>()

    /** [to] is when it was said, on the wall clock, and [uptime] is now, on one that nobody sets. */
    @Synchronized
    fun add(turn: String, to: Long, uptime: Long) {
        expire(uptime)
        lines += Line(turn, to, uptime)
    }

    /** A window has opened. Returns the turns to delete, and all of this is done with. */
    @Synchronized
    fun take(cutoff: Long, uptime: Long): Set<String> {
        expire(uptime)
        return lines.filter { it.to > cutoff }.map { it.turn }.toSet().also { lines.clear() }
    }

    @Synchronized
    fun clear() = lines.clear()

    private fun expire(uptime: Long) {
        lines.removeAll { uptime - it.writtenAt > GhostWindow.REACH }
    }
}
