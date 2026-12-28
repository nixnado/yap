package com.yapdictate.android.ghost

/** Does as it's told, and writes down what that was. */
internal class FakeHardware : GhostHardware {
    override var power = GhostPower.ON
    override var mayAnnounce = true
    override var mayListen = true
    override var canAnnounce = true
    override var onEvent: ((GhostEvent) -> Unit)? = null
    override var onRequest: ((reader: String, offset: Int) -> ByteArray?)? = null
    val reading = mutableListOf<String>()
    var kept = emptySet<String>()
    var isAwake = false
    private val steps = mutableListOf<String>()

    override fun publish() { steps += "publish" }
    override fun unpublish() { steps += "unpublish" }
    override fun scan(eager: Boolean) { steps += if (eager) "scan hard" else "scan" }
    override fun stopScanning() { steps += "stop scanning" }
    override fun read(beacon: String) { reading += beacon }
    override fun cancel(beacon: String) { reading -= beacon }
    override fun keepOnly(beacons: Set<String>) { kept = beacons }
    override fun release() { steps += "release"; reading.clear() }
    override fun stayAwake(on: Boolean) { isAwake = on }

    fun say(event: GhostEvent) = onEvent!!(event)
    fun turn(next: GhostPower) { power = next; say(GhostEvent.Power(next)) }
    fun see(beacon: String, rssi: Int = -50, isSure: Boolean = true) = say(GhostEvent.Sighted(beacon, rssi, isSure))
    fun answer(beacon: String, bytes: ByteArray?) { reading -= beacon; say(GhostEvent.Frame(beacon, bytes)) }
    fun lose(beacon: String) { reading -= beacon; say(GhostEvent.Lost(beacon)) }
    fun ask(reader: String, offset: Int = 0) = onRequest!!(reader, offset)
    /** What was done since this was last asked. */
    fun since() = steps.toList().also { steps.clear() }
}
