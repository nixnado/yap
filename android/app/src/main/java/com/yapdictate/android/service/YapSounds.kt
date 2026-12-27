package com.yapdictate.android.service

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.SystemClock
import android.util.Log
import com.yapdictate.android.speech.YapMic
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/**
 * The sounds Yap makes as it starts and stops listening. They sound as the phone's own clicks do:
 * over whatever is playing, at the ringer's volume, and not at all with the ringer off.
 *
 * None of them may end up in what you say. So a start is played before the microphone opens, and an
 * end once it has closed, and while a dictation has the microphone nothing plays at all:
 *
 *     val heard = sounds.play(SoundCue.LATCH) // comes back when it's quiet again
 *     speech.start()
 *     …the dictation is Done, or failed…
 *     if (heard) sounds.play(SoundCue.RELEASE)
 */
class YapSounds(context: Context, private val scope: CoroutineScope) {
    private val app = context.applicationContext
    private val audio = app.getSystemService(AudioManager::class.java)
    /** Sounds are made, loaded and played here, one thing at a time. */
    private val worker = Dispatchers.Default.limitedParallelism(1)

    @Volatile private var chosen: SoundPack? = null
    private var previewing: Job? = null

    // These are only touched on the worker.
    private var pool: SoundPool? = null
    private var loaded: SoundPack? = null
    private val sounds = IntArray(SoundCue.entries.size)
    /** In ms, with the silence they begin with. */
    private val lengths = LongArray(SoundCue.entries.size)

    val isOn: Boolean get() = chosen != null

    fun launch(work: suspend () -> Unit): Job = scope.launch { work() }

    /** The pack to play from now on, made ready in the background; null for silence. */
    fun use(pack: SoundPack?) {
        chosen = pack
        scope.launch(worker) { if (pack == chosen) load(pack) }
    }

    /**
     * Plays a cue and comes back when it's over; at once, and with false, when there's nothing to
     * hear. Called off halfway, the sound stops too.
     */
    suspend fun play(cue: SoundCue): Boolean {
        val pack = chosen ?: return false
        if (!mayPlay()) return false
        val asked = SystemClock.uptimeMillis()
        var stream = 0
        try {
            val length = withContext(worker) {
                load(pack)
                // One that comes late is worse than none.
                if (SystemClock.uptimeMillis() - asked <= LATE_MS) stream = start(cue)
                lengths[cue.ordinal]
            }
            if (stream == 0) return false
            delay(length + OUTPUT_MS)
            return true
        } catch (e: CancellationException) {
            scope.launch(worker) { attempt { if (stream != 0) pool?.stop(stream) } }
            throw e
        }
    }

    /** For Settings: how [pack] starts and stops. Another tap cuts the last one short. Main thread. */
    fun preview(pack: SoundPack) {
        previewing?.cancel()
        previewing = scope.launch {
            for (cue in listOf(SoundCue.PRESS, SoundCue.RELEASE)) {
                if (!mayPlay()) return@launch
                withContext(worker) {
                    load(pack)
                    // A pack that has only just been made takes the pool a moment to read.
                    var tries = 0
                    while (start(cue) == 0 && ++tries < LOAD_TRIES) delay(LOAD_WAIT_MS)
                }
                delay(PREVIEW_GAP_MS)
            }
        }
    }

    /** Ambient may hear a click, which is no word. A dictation may not. */
    private fun mayPlay(): Boolean {
        val listening = YapMic.owner.value
        return audio.ringerMode == AudioManager.RINGER_MODE_NORMAL && (listening == null || listening.tag == "ambient")
    }

    private fun load(pack: SoundPack?) {
        if (pack == loaded) return
        attempt { pool?.release() }
        pool = null
        loaded = null
        sounds.fill(0)
        if (pack == null) return
        val made = attempt {
            // One at a time: the next sound cuts off the last.
            SoundPool.Builder().setMaxStreams(1).setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            ).build()
        } ?: return
        pool = made
        loaded = pack
        for (cue in SoundCue.entries) attempt {
            val sound = cueFile(pack, cue)
            lengths[cue.ordinal] = sound.size / 2 * 1000L / PLAY_RATE + 1
            val file = File.createTempFile("cue", ".wav", app.cacheDir)
            // The pool keeps the file open for as long as it needs it, so nothing is left behind.
            try {
                file.writeBytes(sound)
                sounds[cue.ordinal] = made.load(file.path, 1)
            } finally {
                file.delete()
            }
        }
    }

    /** The stream it plays on, or 0: also what the pool answers for a sound it hasn't read yet. */
    private fun start(cue: SoundCue): Int {
        val sound = sounds[cue.ordinal]
        return if (sound == 0) 0 else attempt { pool?.play(sound, 1f, 1f, 1, 0, 1f) } ?: 0
    }

    /** Audio can fail in ways of its own (no output, no room for the file): then Yap is just silent. */
    private inline fun <T> attempt(block: () -> T): T? = try {
        block()
    } catch (e: Exception) {
        Log.w("YapSounds", "no sound: ${e.message}")
        null
    }

    private companion object {
        const val LATE_MS = 150L
        /** From asking for a sound to hearing it, once the speaker is awake. A guess with room to spare. */
        const val OUTPUT_MS = 60L
        const val PREVIEW_GAP_MS = 185L
        const val LOAD_TRIES = 50
        const val LOAD_WAIT_MS = 10L
    }
}
