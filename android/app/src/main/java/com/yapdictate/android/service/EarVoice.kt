package com.yapdictate.android.service

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import android.util.Log
import com.yapdictate.android.core.Spoken
import com.yapdictate.android.gestures.EarTalk
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * Reads messages to you through the earpiece and nothing else: wherever Android would rather have it
 * come from, a loudspeaker in the room for one, it isn't read at all. The voice is the phone's own, and
 * only one that needs no internet. Main thread only.
 */
class EarVoice(private val context: Context) : EarTalk.Voice {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val dir = File(context.cacheDir, "ear")
    private val waiting = ConcurrentHashMap<String, CompletableDeferred<Boolean>>()
    private var starting: CompletableDeferred<TextToSpeech?>? = null
    private var player: MediaPlayer? = null
    private val ready = HashMap<String, File>()
    private var count = 0

    private val sweep = CoroutineScope(Dispatchers.IO).launch { dir.listFiles()?.forEach { it.delete() } }
    private var generation = 0L

    /** Whether there's an earpiece to read them through at all. */
    val isPossible: Boolean by lazy { audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE } }

    private fun start(): CompletableDeferred<TextToSpeech?> = starting ?: CompletableDeferred<TextToSpeech?>().also { done ->
        starting = done
        var engine: TextToSpeech? = null
        engine = TextToSpeech(context.applicationContext) { status ->
            val e = engine
            if (status != TextToSpeech.SUCCESS || e == null) { starting = null; done.complete(null); return@TextToSpeech }
            e.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) = Unit
                override fun onDone(id: String?) { waiting.remove(id)?.complete(true) }
                @Deprecated("Deprecated in Java")
                override fun onError(id: String?) { waiting.remove(id)?.complete(false) }
                override fun onError(id: String?, code: Int) { waiting.remove(id)?.complete(false) }
                override fun onStop(id: String?, interrupted: Boolean) { waiting.remove(id)?.complete(false) }
            })
            done.complete(e)
        }
    }

    /** Has [lines] ready to be read, so there's no wait with the phone at your ear. */
    suspend fun prepare(lines: List<String>) { for (line in lines) recorded(line) }

    /** Nothing anybody wrote stays behind as sound. */
    fun forget() {
        generation++
        hush()
        ready.clear()
        dir.listFiles()?.forEach { it.delete() }
    }

    private suspend fun recorded(line: String): File? {
        val since = generation
        sweep.join()
        if (since != generation) return null
        ready[line]?.takeIf { it.exists() }?.let { return it }
        val words = Spoken.of(line) ?: return null
        val tts = withTimeoutOrNull(START_MS) { start().await() } ?: return null
        val voice = withContext(Dispatchers.IO) { voiceFor(tts, if (Spoken.isHindi(words)) Locale.forLanguageTag("hi-IN") else Locale.getDefault()) } ?: return null
        if (since != generation) return null
        val id = "ear-${count++}"
        val file = File(dir.apply { mkdirs() }, "$id.wav")
        val done = CompletableDeferred<Boolean>()
        waiting[id] = done
        tts.voice = voice
        try {
            val asked = withContext(Dispatchers.IO) { tts.synthesizeToFile(words, Bundle(), file, id) } == TextToSpeech.SUCCESS
            if (!asked || withTimeoutOrNull(MAKE_MS) { done.await() } != true || since != generation) return null
            return file.also { ready[line] = it }
        } finally {
            waiting.remove(id)
            if (ready[line] != file) file.delete()
        }
    }

    /** One that's on the phone: what somebody wrote to you isn't sent away to be spoken. */
    private fun voiceFor(tts: TextToSpeech, language: Locale): Voice? {
        fun fits(v: Voice) = !v.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in v.features.orEmpty()
        val all = runCatching { tts.voices }.getOrNull().orEmpty().filter(::fits)
        val same = all.filter { it.locale.language == language.language }
        return tts.defaultVoice?.takeIf { d -> fits(d) && d.locale.language == language.language }
            ?: same.filter { it.locale.country == language.country }.maxByOrNull { it.quality } ?: same.maxByOrNull { it.quality } ?: tts.defaultVoice?.takeIf(::fits)
    }

    override suspend fun read(lines: List<String>, onRead: (Int) -> Unit): Boolean {
        val ear = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE } ?: return false
        val speech = AudioAttributes.Builder().setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION).build()
        val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(speech).build()
        audio.requestAudioFocus(focus)
        try {
            for ((i, line) in lines.withIndex()) {
                if (i > 0) delay(BETWEEN_MS)
                // Nothing in it to be said, a lone emoji or so, isn't a reason to stop.
                if (Spoken.of(line) != null && !play(recorded(line) ?: return false, speech, ear)) return false
                onRead(i)
            }
            return true
        } finally {
            hush()
            audio.abandonAudioFocusRequest(focus)
        }
    }

    private suspend fun play(file: File, speech: AudioAttributes, ear: AudioDeviceInfo): Boolean {
        val over = CompletableDeferred<Boolean>()
        val p = MediaPlayer()
        hush()
        player = p
        return try {
            p.setAudioAttributes(speech)
            p.setDataSource(file.path)
            p.preferredDevice = ear
            p.setOnCompletionListener { over.complete(true) }
            p.setOnErrorListener { _, _, _ -> over.complete(false); true }
            // Where it comes out is only known once it does, so that much is silent.
            p.setVolume(0f, 0f)
            p.prepare()
            p.start()
            val there = withTimeoutOrNull(ROUTE_MS) { while (p.routedDevice == null) delay(8); true }
            if (there != true || p.routedDevice?.type != AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) {
                Log.w(TAG, "not the earpiece: ${p.routedDevice?.type}")
                return false
            }
            p.addOnRoutingChangedListener({ r -> if (r.routedDevice.let { it != null && it.type != AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }) { runCatching { p.setVolume(0f, 0f) }; over.complete(false) } }, null)
            p.seekTo(0)
            p.setVolume(1f, 1f)
            over.await()
        } catch (e: IOException) {
            false
        } catch (e: IllegalStateException) {
            // Hushed in the meantime.
            if (e is kotlin.coroutines.cancellation.CancellationException) throw e
            false
        }
    }

    override fun hush() {
        val p = player ?: return
        player = null
        runCatching { p.stop() }
        p.release()
    }

    private companion object {
        const val TAG = "EarVoice"
        const val START_MS = 4_000L
        const val MAKE_MS = 6_000L
        const val BETWEEN_MS = 280L
        const val ROUTE_MS = 600L
    }
}
