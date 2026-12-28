package com.yapdictate.android.ghost

import java.util.UUID

/** What goes on the air besides the frame: the same for every device with Yap, and nothing about this one. */
object GhostBeacon {
    val SERVICE: UUID = UUID.fromString("09BAD1D0-B6F1-424D-AF3B-1B95AB4029BB")
    val FRAME: UUID = UUID.fromString("0A2BB260-3742-4C52-A5D8-ACEA0FA5E7C9")

    /**
     * An iPhone that's locked, or has Yap in the background, doesn't name its services. It sets one bit
     * of 128 for each, in data of Apple's own, and [SERVICE] is this one. Other services share the bit,
     * so whoever has it set is only somebody to ask.
     */
    const val APPLE = 0x004C
    val BACKGROUND_IPHONE: ByteArray = ByteArray(17).also { it[0] = 1; it[10] = 0x40 }
    val BACKGROUND_IPHONE_MASK: ByteArray = BACKGROUND_IPHONE.copyOf().also { it[0] = -1 }
}

/** Whether anybody can be told that you're in Ghost Mode. */
enum class GhostReach {
    READY,
    /** Bluetooth is starting, or couldn't announce it just now. */
    WAITING,
    OFF,
    NOT_ALLOWED,
    /** This phone can't announce anything, so there's no switch. */
    UNSUPPORTED,
}

enum class GhostPower { ON, CHANGING, OFF, NONE }

sealed interface GhostEvent {
    data class Power(val power: GhostPower) : GhostEvent
    /** Being on the air was asked for, and began or couldn't. */
    data class Published(val worked: Boolean) : GhostEvent
    /** [isSure] unless all there is to go by is the bit of a [GhostBeacon.BACKGROUND_IPHONE]. */
    data class Sighted(val beacon: String, val rssi: Int, val isSure: Boolean = true) : GhostEvent
    /** A beacon answered. Null when it has no frame to read. */
    class Frame(val beacon: String, val bytes: ByteArray?) : GhostEvent
    /** It couldn't be reached, or was gone before it had answered. */
    data class Lost(val beacon: String) : GhostEvent
    data object ScanFailed : GhostEvent
    /** Android said no after all. */
    data object Refused : GhostEvent
}

/** Bluetooth, as far as Ghost Mode needs it. It does as it's told and decides nothing. All of it on the main thread. */
interface GhostHardware {
    val power: GhostPower
    /** Allowed to be found, and to look for others. Before Android 12, looking needs location and the other doesn't. */
    val mayAnnounce: Boolean
    val mayListen: Boolean
    /** Only known while Bluetooth is on. */
    val canAnnounce: Boolean
    var onEvent: ((GhostEvent) -> Unit)?
    /** Somebody reads this phone's frame, from the byte given on. */
    var onRequest: ((reader: String, offset: Int) -> ByteArray?)?

    fun publish()
    fun unpublish()
    /** [eager] hears more and costs more. Called again, it begins anew. */
    fun scan(eager: Boolean)
    fun stopScanning()
    fun read(beacon: String)
    fun cancel(beacon: String)
    /** Forgets every beacon but these. */
    fun keepOnly(beacons: Set<String>)
    /** Bluetooth went, and everything that was open on it. */
    fun release()
    /** With the microphone off nothing else keeps the phone awake, and it wouldn't notice that somebody has gone. */
    fun stayAwake(on: Boolean)
}

internal sealed interface GhostSignal {
    data class Sighted(val beacon: String, val rssi: Int) : GhostSignal
    /** The frame a beacon served, or null when it had none. */
    class Read(val beacon: String, val bytes: ByteArray?) : GhostSignal
}

/**
 * Ghost Mode over Bluetooth, but for Bluetooth itself: when to be on the air, how hard to look, whom
 * to read and how often. The rules of `YapGhostRadio` on iPhone, with Android's own for scanning.
 *
 * The advertisement is one service, everyone's. The frame is read from its one characteristic, and made
 * for that reading. Addresses are the system's, which changes them every quarter of an hour or so.
 *
 * Privacy Lock is read anew before either half begins, and one that can't be read counts as on. Under
 * it nothing is kept of a device that has gone, nor of a frame half read. It takes neither half off the
 * air, as on iPhone: people would record you whom nobody had asked not to.
 */
internal class GhostRadio(
    private val hardware: GhostHardware,
    private val isLocked: () -> Boolean,
    /** Milliseconds that only ever go up. */
    private val uptime: () -> Long,
) {
    private class Beacon(var rssi: Int, var lastSeen: Long, var isSure: Boolean) {
        /** When the reading under way began. */
        var askedAt: Long? = null
        var readAt: Long? = null
        var notBefore = 0L
        var failures = 0
    }

    private class Served(val frame: ByteArray, val at: Long)

    var onReach: (() -> Unit)? = null
    var onSignal: ((GhostSignal) -> Unit)? = null

    private var power = hardware.power
    /** Android turned a call down although it had said that Yap may. Until somebody looks again. */
    private var isRefused = false
    private var memory = MEMORY

    private var serve: (() -> ByteArray)? = null
    private val served = HashMap<String, Served>()
    private var isPublished = false
    private var couldNotPublish = false
    /** When the system was asked to go on the air, until it has answered. */
    private var publishingSince: Long? = null
    private var publishFailures = 0
    private var publishAgainAt = 0L

    private var isListening = false
    /** When it began to look, after it hadn't or couldn't. */
    private var lookingSince = 0L
    /** How the scan that's running looks, or null when none is. */
    private var isScanEager: Boolean? = null
    private var scannedAt = 0L
    private var scanAgainAt = 0L
    private val scanStarts = ArrayDeque<Long>()
    private val beacons = HashMap<String, Beacon>()
    private var tickedAt = 0L

    var reach = findReach()
        private set
    /** Somebody could be noticed while something is recorded: Bluetooth may be turned on at any moment. */
    var mayNotice = findMayNotice()
        private set

    init {
        hardware.onEvent = ::handle
        hardware.onRequest = ::answer
    }

    private fun findReach() = when {
        power == GhostPower.NONE -> GhostReach.UNSUPPORTED
        !hardware.mayAnnounce || isRefused -> GhostReach.NOT_ALLOWED
        power == GhostPower.OFF -> GhostReach.OFF
        power == GhostPower.CHANGING -> GhostReach.WAITING
        !hardware.canAnnounce -> GhostReach.UNSUPPORTED
        couldNotPublish -> GhostReach.WAITING
        else -> GhostReach.READY
    }

    private fun findMayNotice() = power != GhostPower.NONE && hardware.mayListen && !isRefused

    private fun updateReach() {
        val before = reach to mayNotice
        reach = findReach()
        mayNotice = findMayNotice()
        if (before != reach to mayNotice) onReach?.invoke()
    }

    // ---- what's asked of it ----

    /** [serve] makes one frame, and is called again for every reader. Null stops announcing. */
    fun announce(serve: (() -> ByteArray)?) {
        this.serve = serve
        served.clear()
        heedLock()
        if (serve == null) {
            if (power == GhostPower.ON && (isPublished || couldNotPublish || publishingSince != null)) hardware.unpublish()
            clearPublishing()
        } else {
            publishIfDue()
        }
        updateReach()
    }

    fun listen(on: Boolean) {
        if (on == isListening) return
        heedLock()
        isListening = on
        if (on) {
            scanIfDue()
        } else {
            clearBeacons()
            if (isScanEager != null) hardware.stopScanning()
            isScanEager = null
        }
    }

    /** This beacon is one of your own: it needn't be read again for a while. */
    fun rest(beacon: String) {
        beacons[beacon]?.notBefore = uptime() + REST
    }

    /** Yap came to the front, you were asked for a permission, or Privacy Lock was switched. */
    fun refresh() {
        isRefused = false
        val next = hardware.power
        if (next != power) return powerChanged(next)
        heedLock()
        tend()
        updateReach()
    }

    // ---- what comes of it ----

    private fun handle(event: GhostEvent) {
        when (event) {
            is GhostEvent.Power -> powerChanged(event.power)
            is GhostEvent.Published -> published(event.worked)
            is GhostEvent.Sighted -> sighted(event)
            is GhostEvent.Frame -> answered(event.beacon, event.bytes)
            is GhostEvent.Lost -> lost(event.beacon)
            GhostEvent.ScanFailed -> if (isScanEager != null) {
                isScanEager = null
                scanAgainAt = uptime() + SCAN_AGAIN
            }
            // Letting go of it all may be turned down as well.
            GhostEvent.Refused -> if (!isRefused) {
                isRefused = true
                letGo()
                updateReach()
            }
        }
    }

    private fun powerChanged(next: GhostPower) {
        val wasOn = power == GhostPower.ON
        power = next
        if (next != GhostPower.ON) {
            letGo()
        } else if (!wasOn) {
            heedLock()
            scanAgainAt = 0
            tend()
        }
        updateReach()
    }

    /** All of it ended with the radio. What was wanted of it still is. */
    private fun letGo() {
        clearPublishing()
        served.clear()
        clearBeacons()
        isScanEager = null
        hardware.release()
    }

    private fun tend() {
        publishIfDue()
        scanIfDue()
    }

    /** Whoever is near is still noted under the lock, or nothing would stop for them. */
    private fun heedLock() {
        val locked = runCatching(isLocked).getOrDefault(true)
        memory = if (locked) 0 else MEMORY
        if (locked) served.clear()
        clearWhoeverHasGone()
    }

    // ---- being found ----

    private val isToPublish
        get() = serve != null && !isPublished && !isRefused && power == GhostPower.ON && hardware.mayAnnounce && hardware.canAnnounce

    private fun publishIfDue() {
        if (!isToPublish) return
        val now = uptime()
        val since = publishingSince
        if (since != null) {
            if (now - since >= PUBLISH_LIMIT) published(false)
        } else if (now >= publishAgainAt) {
            publishingSince = now
            hardware.publish()
        }
    }

    private fun published(worked: Boolean) {
        // It ended meanwhile, or took too long and was given up on already.
        if (serve == null || power != GhostPower.ON || !worked && publishingSince == null && !isPublished) return
        publishingSince = null
        isPublished = worked
        couldNotPublish = !worked
        publishFailures = if (worked) 0 else publishFailures + 1
        publishAgainAt = uptime() + publishAgain(publishFailures)
        updateReach()
    }

    private fun clearPublishing() {
        isPublished = false
        couldNotPublish = false
        publishingSince = null
        publishFailures = 0
        publishAgainAt = 0
    }

    /** A frame is read in one go or in a few: whoever began one gets the rest of the same. */
    private fun answer(reader: String, offset: Int): ByteArray? {
        val now = uptime()
        served.values.removeAll { now - it.at >= SERVING_LIMIT }
        val last = served[reader]
        if (offset != 0) return last?.frame?.takeIf { offset in 0..it.size }?.let { it.copyOfRange(offset, it.size) }
        // Making one takes work, and a stranger could have this phone do nothing else.
        if (last != null && now - last.at < FRESH_FRAME_AFTER) return last.frame
        val frame = serve?.invoke() ?: return null
        if (last == null && served.size >= READER_LIMIT) served.remove(served.minBy { it.value.at }.key)
        served[reader] = Served(frame, now)
        return frame
    }

    // ---- looking for others ----

    /**
     * Hard at first and while somebody is near, and lightly the rest of the time: what was said before
     * they were noticed goes as well. Android turns a sixth start within half a minute down, and slows a
     * scan that has run for ten minutes, so there's a limit to both.
     */
    private fun scanIfDue() {
        if (!isListening || power != GhostPower.ON || !hardware.mayListen || isRefused) return
        val now = uptime()
        val running = isScanEager
        val eager = running == null || now - lookingSince < EAGER_AT_FIRST || beacons.values.any { it.isSure && it.notBefore <= now + READ_AGAIN }
        scanStarts.removeAll { now - it >= SCAN_QUOTA_WINDOW }
        val isDue = if (running == null) now >= scanAgainAt && scanStarts.size < SCAN_QUOTA
        // Some are left over for when it has to begin again.
        else (running != eager || now - scannedAt >= SCAN_LASTS) && scanStarts.size < SCAN_QUOTA / 2
        if (!isDue) return
        if (running == null) lookingSince = now
        isScanEager = eager
        scannedAt = now
        scanStarts += now
        hardware.scan(eager)
    }

    private fun clearBeacons() {
        beacons.forEach { (id, beacon) -> if (beacon.askedAt != null) hardware.cancel(id) }
        beacons.clear()
        hardware.keepOnly(emptySet())
    }

    private fun clearWhoeverHasGone() {
        val now = uptime()
        beacons.values.removeAll { it.askedAt == null && now - it.lastSeen >= maxOf(GhostWindow.SIGHTING_GRACE, memory) }
        hardware.keepOnly(beacons.keys.toSet())
    }

    private fun sighted(event: GhostEvent.Sighted) {
        if (!isListening) return
        val (id, rssi) = event
        val known = beacons[id]
        if (known != null && rssi < GhostWindow.NO_RSSI) {
            known.rssi = rssi
            if (event.isSure && !known.isSure) {
                known.isSure = true
                known.notBefore = 0
            }
            if (rssi >= GhostWindow.EXIT_RSSI) known.lastSeen = uptime()
        } else if (rssi in GhostWindow.ENTER_RSSI until GhostWindow.NO_RSSI && beacons.size < BEACON_LIMIT) {
            beacons[id] = Beacon(rssi, uptime(), event.isSure)
        }
        if (beacons[id]?.isSure ?: event.isSure) onSignal?.invoke(GhostSignal.Sighted(id, rssi))
        readWhatIsDue()
    }

    private fun answered(id: String, bytes: ByteArray?) {
        val beacon = beacons[id]
        if (!isListening || beacon?.askedAt == null) return
        val isFirst = beacon.readAt == null
        beacon.askedAt = null
        beacon.readAt = uptime()
        beacon.failures = 0
        beacon.notBefore = uptime() + if (bytes == null && !beacon.isSure) REST else READ_AGAIN
        // Somebody who has walked away can be read for a good while longer, and isn't near for that.
        val isNear = isFirst || beacon.rssi >= GhostWindow.EXIT_RSSI
        if (bytes != null && !beacon.isSure) {
            // An iPhone in the background, and it is Yap.
            beacon.isSure = true
            if (isNear) onSignal?.invoke(GhostSignal.Sighted(id, beacon.rssi))
        }
        if (beacon.isSure && isNear) onSignal?.invoke(GhostSignal.Read(id, bytes))
        readWhatIsDue()
    }

    /** Nobody is told: one that can't be read in time is taken for a stranger's by [GhostWindow]. */
    private fun lost(id: String) {
        val beacon = beacons[id]
        if (beacon?.askedAt == null) return
        beacon.askedAt = null
        if (++beacon.failures >= TRIES_IN_A_ROW) {
            beacon.failures = 0
            beacon.notBefore = uptime() + if (beacon.isSure) READ_AGAIN else UNSURE_AGAIN
        }
        readWhatIsDue()
    }

    /** The ones nobody knows anything of yet go first. */
    private fun readWhatIsDue() {
        if (!isListening || power != GhostPower.ON || isRefused) return
        val now = uptime()
        val free = READS_AT_ONCE - beacons.values.count { it.askedAt != null }
        if (free <= 0) return
        beacons.entries.filter { it.value.askedAt == null && it.value.notBefore <= now }
            .sortedWith(compareBy({ it.value.readAt ?: -1L }, { it.value.lastSeen }))
            .take(free)
            .forEach { (id, beacon) ->
                beacon.askedAt = now
                hardware.read(id)
            }
    }

    // ---- the clock ----

    /** When [tick] is due: once a second while something is looked for, or is to go on the air and hasn't. */
    val nextTick: Long?
        get() = if (isListening && power == GhostPower.ON && !isRefused || isToPublish) tickedAt + TICK else null

    fun tick() {
        val now = uptime()
        tickedAt = now
        if (isListening && power == GhostPower.ON) {
            for ((id, beacon) in beacons.toMap()) {
                val asked = beacon.askedAt ?: continue
                if (now - asked < READ_LIMIT) continue
                hardware.cancel(id)
                lost(id)
            }
            clearWhoeverHasGone()
            readWhatIsDue()
        }
        tend()
    }

    companion object {
        private const val TICK = 1_000L
        /** Often enough to hear that somebody's Ghost Mode is ending, which is said for [GhostSession.ENDING_SERVE]. */
        const val READ_AGAIN = 5_000L
        const val UNSURE_AGAIN = 15_000L
        /** One of your own, or an iPhone that turned out to have nothing to do with Yap. */
        const val REST = 300_000L
        const val READ_LIMIT = 4_000L
        const val READS_AT_ONCE = 4
        const val BEACON_LIMIT = 64
        private const val TRIES_IN_A_ROW = 3
        /** How long somebody who has gone is looked for. Under Privacy Lock no longer than they count. */
        private const val MEMORY = 30_000L

        const val PUBLISH_LIMIT = 10_000L
        const val FRESH_FRAME_AFTER = 250L
        private const val SERVING_LIMIT = 5_000L
        private const val READER_LIMIT = 16

        const val EAGER_AT_FIRST = 10_000L
        const val SCAN_LASTS = 300_000L
        const val SCAN_AGAIN = 10_000L
        const val SCAN_QUOTA = 4
        const val SCAN_QUOTA_WINDOW = 31_000L

        /** 2, 4 and 8 seconds, and 15 from then on. */
        fun publishAgain(failures: Int): Long = if (failures < 1) 0 else minOf(15_000L, 1_000L shl minOf(failures, 4))
    }
}
