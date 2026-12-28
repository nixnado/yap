package com.yapdictate.android.service

import android.Manifest
import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.yapdictate.android.MainActivity
import com.yapdictate.android.R
import com.yapdictate.android.core.CapturePass
import com.yapdictate.android.core.Hold
import com.yapdictate.android.core.WatchWords
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.speech.SpeechPolicy
import com.yapdictate.android.speech.YapSpeechEngine
import com.yapdictate.android.speech.YapMic
import com.yapdictate.android.speech.YapAudioFeed
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.speech.MicDirection
import com.yapdictate.android.gestures.KnockDetector
import com.yapdictate.android.gestures.YapGestures
import com.yapdictate.android.ghost.GhostCapture
import com.yapdictate.android.meeting.Heard
import android.util.Log
import java.util.TreeSet
import java.util.UUID
import com.yapdictate.android.widget.YapWidgets
import kotlinx.coroutines.flow.first
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/**
 * Ambient capture: keeps a speech session open in a microphone foreground service and writes
 * each finished utterance onto the Ambient page.
 */
class YapAmbientService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var engine: YapSpeechEngine? = null
    /** What this run of capture may still write down: nothing, once Privacy Lock has been on. */
    private var pass: CapturePass? = null
    /** One utterance at a time, in order. */
    private val speakerThread = Dispatchers.Default.limitedParallelism(1)
    private val holds = TreeSet<Hold>()
    private val paused get() = holds.isNotEmpty()
    private var meeting = false
    private var startedAt = 0L
    /** The moment was just marked, and the notification says so. */
    private var marked = false
    private var unmarking: Job? = null
    private val words = WatchWords()

    private val gestures = object : YapGestures.Target {
        override fun onFaceDown() = hold(Hold.FACE_DOWN, true)
        override fun onFaceUp() = hold(Hold.FACE_DOWN, false)
        override fun onMoved() { scope.launch(speakerThread) { YapSpeakers.forgetDirections() } }
    }

    /** Somebody near doesn't want to be recorded: what they may be in is thrown away, not only stopped. */
    private val forGhosts = object : GhostCapture {
        override fun drop(cutoff: Long, turns: Set<String>) {
            hold(Hold.GHOST, true)
            yap.repository.updateAmbientLive("", 0f)
            yap.repository.dropTurns(turns)
            val manager = getSystemService(NotificationManager::class.java)
            told.filterValues { it >= cutoff }.keys.forEach { manager.cancel(it, WORD_ID); told.remove(it) }
        }

        override fun goOn() = hold(Hold.GHOST, false)
    }
    /** The words you were told about, and when. */
    private val told = HashMap<String, Long>()

    /** The microphone is off while there's a reason for it to be, and comes back once the last one has gone. */
    private fun hold(why: Hold, on: Boolean) {
        val e = engine ?: return
        val was = paused
        if (!(if (on) holds.add(why) else holds.remove(why))) return
        yap.repository.setAmbientHold(holds.firstOrNull())
        show()
        if (paused == was) return
        yap.haptics.play(if (paused) YapHaptic.SETTLE else YapHaptic.LIFT_OFF)
        if (paused) {
            // Stopped, it would still hand over the last words.
            if (why == Hold.GHOST) e.cancel() else e.stop()
        } else scope.launch {
            e.state.first { it !is DictationState.Listening && it !is DictationState.Finishing }
            if (!paused && YapMic.isFree && pass?.isOpen == true) {
                e.reset()
                e.start()
            }
        }
    }

    private fun mark(at: Long = System.currentTimeMillis()) {
        if (pass?.keep { yap.repository.addBookmark(now = at) } == null) return
        yap.haptics.play(YapHaptic.LANDED)
        marked = true
        show()
        unmarking?.cancel()
        unmarking = scope.launch {
            delay(2_500)
            marked = false
            show()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> stopSelf()
            ACTION_PAUSE -> hold(Hold.YOU, true)
            ACTION_GO_ON -> hold(Hold.YOU, false)
            ACTION_MARK -> mark()
            else -> return capture(intent)
        }
        // Tapped on a notification that outlived what it was about.
        if (engine == null) stopSelf()
        return START_NOT_STICKY
    }

    private fun capture(intent: Intent?): Int {
        meeting = intent?.getBooleanExtra(EXTRA_MEETING, false) == true
        ensureChannel()
        if (engine == null) startedAt = System.currentTimeMillis()
        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, buildNotification(),
                if (Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0
            )
        } catch (e: RuntimeException) {
            if (!isStartRefusal(e)) throw e
            Log.w(TAG, "Android won't let capture have the microphone from here", e)
            if (engine == null) {
                stopSelf()
                startFromApp(this)
            }
            return START_NOT_STICKY
        }
        if (engine == null) {
            // Turned on between the tap and now. Android wanted to see the notification either way.
            val opened = yap.repository.openCapture()
            if (opened == null) stopSelf() else startCapture(meeting, opened)
        }
        return START_NOT_STICKY
    }

    /**
     * Privacy Lock came on: the microphone goes off now, not when Android gets round to stopping
     * the service, and what was heard but not yet written down is dropped.
     */
    private fun lockDown() {
        yap.ghost.stopCapture()
        pass?.end()
        engine?.destroy()
        engine = null
        yap.repository.setAmbientState(false, null)
        yap.repository.updateAmbientLive("", 0f)
        stopSelf()
    }

    private fun startCapture(meeting: Boolean, pass: CapturePass) {
        val repo = yap.repository
        this.pass = pass
        repo.setAmbientState(true, if (meeting) startedAt else null)
        getSystemService(NotificationManager::class.java).cancel(NOTICE_ID)
        scope.launch { YapWidgets.refresh(this@YapAmbientService) }
        // Who said it: Yap records the audio itself, and each recognized utterance is matched to a
        // voice on a background thread before it lands in the timeline.
        val feed = YapAudioFeed(stereo = repo.settings.value.speakerDirection)
        YapSpeakers.init(this)
        YapSpeakers.newSession()
        var lastCut = -1L
        val e = YapSpeechEngine(
            context = this,
            policy = { SpeechPolicy.of(repo.settings.value) },
            onSegment = heard@{ text, range ->
                if (!pass.isOpen) return@heard
                val at = System.currentTimeMillis()
                if (!feed.isRunning) scope.launch {
                    // Without the recording there's no telling when it began.
                    if (!yap.ghost.mayKeep(at - UNTIMED_MS, at)) return@launch
                    pass.keep { repo.addTurn(text, timestampMillis = at) }?.let { yap.ghost.wrote(it.id, at); watch(text) }
                } else {
                    val now = feed.now()
                    // Exact utterance audio when our VAD cut it; otherwise "since the last result".
                    val from = range?.first ?: if (lastCut < 0) now - YapAudioFeed.SAMPLE_RATE * 6L else maxOf(lastCut, now - YapAudioFeed.SAMPLE_RATE * 20L)
                    val to = range?.let { it.last + 1 } ?: now
                    lastCut = to
                    val pcm = feed.slice(from, to)
                    val second = feed.sliceSecond(from, to)
                    val endMs = at - (now - to) * 1000 / YapAudioFeed.SAMPLE_RATE
                    val startMs = endMs - (to - from) * 1000 / YapAudioFeed.SAMPLE_RATE
                    scope.launch(speakerThread) {
                        // Before anything is made of the voice.
                        if (!pass.isOpen || !yap.ghost.mayKeep(startMs, endMs)) return@launch
                        val bearing = second?.let { MicDirection.estimate(pcm, it) }
                        Log.d("YapDirection", "lag=${bearing?.lag} confidence=${bearing?.confidence} second=${second != null}")
                        val result = YapSpeakers.identify(pcm, bearing, pass)
                        val loudness = YapSpeakers.loudness(pcm)
                        launch(Dispatchers.Main) {
                            val who = result?.match
                            val label = who?.label ?: YapSpeakers.OWNER
                            if (!yap.ghost.mayKeep(startMs, endMs)) return@launch
                            pass.keep {
                                if (yap.meetingLink.isSharing) {
                                    val owner = who?.label == YapSpeakers.OWNER
                                    val heard = Heard(
                                        id = UUID.randomUUID().toString(), text = text, startMs = startMs, endMs = endMs, loudness = loudness,
                                        speaker = label.takeUnless { owner || it.startsWith("Speaker ") || who == null }, owner = owner,
                                    )
                                    yap.meetingLink.localTurn(heard, label, who?.key)
                                } else {
                                    yap.ghost.wrote(repo.addTurn(text, speaker = label, timestampMillis = at, speakerKey = who?.key).id, endMs)
                                }
                                if (who != null && result.merged.isNotEmpty()) repo.mergeSpeakers(result.merged, who.key, who.label)
                                // You know when you've said your own name.
                                if (who?.label != YapSpeakers.OWNER) watch(text)
                            }
                        }
                    }
                }
            },
            tag = "ambient",
            audioFeed = feed,
            streamToRecognizer = true,
        )
        engine = e
        var refusals = 0
        yap.sounds.launch { yap.sounds.play(SoundCue.PRESS) }
        e.start()
        yap.ghost.startCapture(forGhosts)
        scope.launch {
            combine(repo.settings, repo.ambientHold, yap.inFront) { s, hold, front ->
                KnockDetector.mayListen(s.knockToMark, recording = true, paused = hold != null, inFront = front, locked = s.privacyLockEnabled)
            }.distinctUntilChanged().collect { on -> yap.knocks.listen(if (on) ::mark else null) }
        }
        scope.launch {
            repo.settings.map { it.privacyLockEnabled }.distinctUntilChanged().collect { locked -> if (locked) lockDown() }
        }
        yap.gestures.attach(gestures, YapGestures.PRIORITY_CAPTURE)
        scope.launch {
            e.state.collectLatest { st ->
                when (st) {
                    is DictationState.Listening -> {
                        // Not shown until it's known whether it may be.
                        if (!pass.isOpen || yap.ghost.isHeld) return@collectLatest
                        if (st.text.isNotBlank()) refusals = 0
                        repo.updateAmbientLive(st.text.takeLast(160), e.level.value)
                    }
                    is DictationState.Error, is DictationState.Done, DictationState.Idle -> {
                        if (st == DictationState.Idle && !e.wasPreempted) return@collectLatest
                        // This phone can't read speech itself and mustn't send it away: trying for
                        // ever would only look like listening.
                        val local = (st as? DictationState.Error)?.local
                        if (local != null && (local.lasting || ++refusals >= MAX_REFUSALS)) {
                            tell("Ambient stopped listening", st.message)
                            yap.emit(st.message)
                            stopSelf()
                            return@collectLatest
                        }
                        // Someone is dictating: wait until they're done with the mic, then resume.
                        YapMic.owner.first { it == null }
                        delay(1_200)
                        if (YapMic.isFree && !paused && pass.isOpen) {
                            e.reset()
                            e.start()
                        }
                    }
                    else -> Unit
                }
            }
        }
        scope.launch {
            e.level.collectLatest { lvl -> if (pass.isOpen) repo.updateAmbientLive(repo.ambientLiveText.value, lvl) }
        }
    }

    override fun onDestroy() {
        ending = true
        yap.gestures.detach(gestures)
        yap.knocks.listen(null)
        // First: it may still have something thrown away.
        yap.ghost.stopCapture()
        if (engine != null) yap.sounds.launch { yap.sounds.play(SoundCue.RELEASE) }
        pass?.end()
        engine?.destroy()
        engine = null
        yap.repository.setAmbientHold(null)
        yap.repository.setAmbientState(false, null)
        yap.repository.updateAmbientLive("", 0f)
        yap.scope.launch { YapWidgets.refresh(applicationContext) }
        scope.cancel()
        super.onDestroy()
    }

    private var ending = false

    private fun show() {
        // Android has taken the notification down by the time it says it's over: another would stay for good.
        if (engine != null && !ending) getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification())
    }

    /** Says that a word you're waiting for was said, unless you're reading along anyway. */
    private fun watch(text: String) {
        val settings = yap.repository.settings.value
        if (!settings.mentionAlerts || yap.reading.value) return
        val word = words.heard(text, WatchWords.parse(settings.watchWords)) ?: return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(WORDS_CHANNEL) == null) {
            manager.createNotificationChannel(NotificationChannel(WORDS_CHANNEL, "Words you're waiting for", NotificationManager.IMPORTANCE_HIGH))
        }
        fun notice(title: String, about: String?) = NotificationCompat.Builder(this, WORDS_CHANNEL)
            .setSmallIcon(R.drawable.ic_yap_wave).setContentTitle(title).setContentText(about).setContentIntent(openAmbient()).setAutoCancel(true)
        val quote = WatchWords.quote(text)
        told[word.lowercase()] = System.currentTimeMillis()
        manager.notify(
            word.lowercase(), WORD_ID,
            notice("“$word” was said", quote).setStyle(NotificationCompat.BigTextStyle().bigText(quote)).setCategory(NotificationCompat.CATEGORY_REMINDER)
                // What a lock screen may show of it, if that hides what's sensitive.
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(notice("A word you're waiting for was said", null).build()).build()
        )
    }

    private fun openAmbient() = PendingIntent.getActivity(
        this, 1, Intent(this, MainActivity::class.java).putExtra(MainActivity.TabKey.name, MainActivity.TAB_AMBIENT),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    /**
     * What Yap is doing, live in the status bar where Android has room for it. It never has a word of
     * what was said: anyone can see a status bar.
     */
    private fun buildNotification(): Notification {
        fun action(label: String, action: String, id: Int) = NotificationCompat.Action(
            0, label, PendingIntent.getService(this, id, Intent(this, YapAmbientService::class.java).setAction(action), PendingIntent.FLAG_IMMUTABLE)
        )
        val hold = holds.firstOrNull()
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_yap_wave)
            .setContentTitle(if (hold != null) "Paused" else if (meeting) "alo is capturing this meeting" else "alo is listening")
            .setContentText(
                when {
                    marked -> "Marked. You'll find it on the Ambient page"
                    hold == Hold.GHOST -> "Someone nearby is in Ghost Mode. alo goes on once they've gone"
                    hold == Hold.YOU -> "Nothing is heard until you go on"
                    hold == Hold.FACE_DOWN -> "Turn the phone face up to go on"
                    else -> "Tap to read along or catch up"
                }
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setRequestPromotedOngoing(true)
            // Beside the clock: how long it's been going, or the one word that matters more.
            .apply {
                val word = if (marked) "Marked" else if (hold != null) "Paused" else null
                if (word != null) setShortCriticalText(word).setShowWhen(false)
                else if (startedAt > 0) setWhen(startedAt).setShowWhen(true).setUsesChronometer(true)
            }
            .setContentIntent(openAmbient())
            .addAction(if (hold == Hold.YOU) action("Go on", ACTION_GO_ON, 4) else action("Pause", ACTION_PAUSE, 5))
            .addAction(action("Mark", ACTION_MARK, 6))
            .addAction(action("Stop", ACTION_STOP, 2))
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        private const val CHANNEL = "yap_ambient"
        private const val NOTIFICATION_ID = 42
        private const val ACTION_STOP = "com.yapdictate.android.STOP_AMBIENT"
        private const val ACTION_PAUSE = "com.yapdictate.android.PAUSE_AMBIENT"
        private const val ACTION_GO_ON = "com.yapdictate.android.GO_ON_AMBIENT"
        private const val ACTION_MARK = "com.yapdictate.android.MARK_AMBIENT"
        private const val WORDS_CHANNEL = "yap_words"
        private const val WORD_ID = 44
        private const val EXTRA_MEETING = "meeting"
        private const val TAG = "YapAmbient"
        private const val NOTICE_ID = 43
        /** How long a stretch of words may have taken to say, where that isn't known. */
        private const val UNTIMED_MS = 15_000L
        /** How often on-device recognition may fail in a row before capture gives up. */
        private const val MAX_REFUSALS = 5

        /**
         * Android only lets an app open the microphone for the background while it's in front of
         * you. From a widget it may say no, now or when the service comes up; then this opens Yap,
         * where one tap starts it. False if it couldn't be started from here.
         */
        fun start(context: Context, meeting: Boolean): Boolean {
            if (context.yap.repository.settings.value.privacyLockEnabled) {
                context.yap.emit("Turn off Privacy Lock in Settings first")
                return false
            }
            if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                val open = openApp(context, Intent().putExtra(MainActivity.EXTRA_REQUEST_MIC, true))
                context.tell("alo needs the microphone", "Tap here and allow it, then tap the ear.", open)
                return false
            }
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, YapAmbientService::class.java).putExtra(EXTRA_MEETING, meeting)
                )
                true
            } catch (e: RuntimeException) {
                if (!isStartRefusal(e)) throw e
                Log.w(TAG, "Android won't start capture from here", e)
                startFromApp(context)
                false
            }
        }

        /** A foreground service start turned down for where it came from, rather than something broken. */
        private fun isStartRefusal(e: RuntimeException): Boolean =
            // Since Android 14, a microphone service that may not have the microphone.
            e is SecurityException ||
                Build.VERSION.SDK_INT >= 31 && e is ForegroundServiceStartNotAllowedException

        private fun startFromApp(context: Context) {
            // Opening Yap may be refused as well, and then silently, so the notification says it too.
            val open = openApp(context, Intent().putExtra(MainActivity.EXTRA_CAPTURE_REFUSED, true))
            context.tell("Open alo to start listening", "Android only allows the microphone while alo is on screen. Tap here, then tap the ear.", open)
        }

        /** Brings Yap up on Ambient. Capture itself waits for a tap there: any app can send this. */
        private fun openApp(context: Context, extras: Intent): Intent {
            val open = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(MainActivity.TabKey.name, MainActivity.TAB_AMBIENT)
                .putExtras(extras)
            runCatching { context.startActivity(open) }.onFailure { Log.w(TAG, "couldn't open alo", it) }
            return open
        }

        /** A notification that stays until it's read. */
        private fun Context.tell(title: String, text: String, open: Intent = Intent(this, MainActivity::class.java)) {
            ensureChannel()
            val tap = PendingIntent.getActivity(this, 3, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val notice = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_yap_wave)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build()
            runCatching { getSystemService(NotificationManager::class.java).notify(NOTICE_ID, notice) }
        }

        private fun Context.ensureChannel() {
            val nm = getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, "Ambient capture", NotificationManager.IMPORTANCE_LOW))
            }
        }

        /** Goes on after you paused it. */
        fun goOn(context: Context) {
            if (context.yap.repository.isAmbientListening.value) context.startService(Intent(context, YapAmbientService::class.java).setAction(ACTION_GO_ON))
        }

        /** Locked, nothing that was said stays up, not even what you were told about earlier. */
        fun hideWords(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.activeNotifications.filter { it.notification.channelId == WORDS_CHANNEL }.forEach { manager.cancel(it.tag, it.id) }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, YapAmbientService::class.java))
        }
    }
}
