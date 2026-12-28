package com.yapdictate.android.gestures

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock

/** Listens for two knocks on the back of the phone, while there's a moment they could mark. */
class KnockListener(context: Context, private val isLocked: () -> Boolean) : SensorEventListener {
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val motion = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val knocks = KnockDetector()
    private var onKnock: ((Long) -> Unit)? = null

    /** [heard] is told when the first of the two came, by the wall clock. Null stops listening. */
    fun listen(heard: ((Long) -> Unit)?) {
        val was = onKnock != null
        onKnock = heard
        if (motion == null || was == (heard != null)) return
        if (heard != null) sensors.registerListener(this, motion, KnockDetector.SAMPLE_PERIOD_US) else sensors.unregisterListener(this)
    }

    /** A finger on Yap's screen, or Yap's own buzz: for [forMs] from now, whatever is felt is no knock. */
    fun ignore(forMs: Long) {
        if (onKnock != null) knocks.ignoreUntil(SystemClock.elapsedRealtimeNanos() + forMs * 1_000_000)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    override fun onSensorChanged(e: SensorEvent) {
        val at = knocks.sample(e.values[0], e.values[1], e.values[2], e.timestamp, isLocked()) ?: return
        onKnock?.invoke(System.currentTimeMillis() - (SystemClock.elapsedRealtimeNanos() - at) / 1_000_000)
    }
}
