package com.yapdictate.android.ghost

/** What Ghost Mode says. Never who, and never how many. */
object GhostWords {
    const val TITLE = "Ghost Mode"
    const val EXPLANATION = "alo on phones and Macs near you stops recording while you're around, and drops its last 20 seconds. " +
        "People learn that someone nearby asked, not who. Other recorders and older versions of alo don't know about it. Your own paired devices carry on."
    const val AMBIENT_PAUSED = "Ambient is paused. Someone nearby is in Ghost Mode"
    const val MEETING_PAUSED = "The meeting is paused. Someone nearby is in Ghost Mode"
    private const val ANNOUNCING = "Telling alo on devices near you"
    private const val WAITING = "Waiting for Bluetooth"

    /** Under the switch. It only says that others are told while they are. [time] writes a time of day. */
    fun status(status: GhostStatus, time: (Long) -> String): String = when {
        status.isTurningOn -> WAITING
        !status.isOn -> "Off"
        status.reach == GhostReach.READY -> status.until?.let { "$ANNOUNCING until ${time(it)}" } ?: ANNOUNCING
        status.reach == GhostReach.WAITING -> WAITING
        else -> "On, but nobody near you is told"
    }

    /** What's in the way of telling others, or null when nothing is. */
    fun obstacle(reach: GhostReach): String? = when (reach) {
        GhostReach.OFF -> "Bluetooth is off. Turn it on so alo on other devices can notice you"
        GhostReach.NOT_ALLOWED -> "Allow alo to find nearby devices, so others can notice you"
        GhostReach.READY, GhostReach.WAITING, GhostReach.UNSUPPORTED -> null
    }

    /** Only before Android 12, where nobody is found without it. */
    const val NEEDS_LOCATION = "To notice others in Ghost Mode, this version of Android needs location on and allowed. alo never looks at where you are"
}
