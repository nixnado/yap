package com.yapdictate.android

import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.thinOut
import com.yapdictate.android.ui.theme.paper
import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.StickyNote2
import androidx.compose.material.icons.automirrored.rounded.StickyNote2
import androidx.compose.material.icons.outlined.Hearing
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.glance.action.ActionParameters
import com.yapdictate.android.camera.CameraActivity
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.gestures.EarTalk
import com.yapdictate.android.people.EarHost
import com.yapdictate.android.service.SoundCue
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.speech.SpeechPolicy
import com.yapdictate.android.speech.YapSpeechEngine
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.core.LOCAL_NETWORK_PERMISSION
import com.yapdictate.android.core.Found
import com.yapdictate.android.core.Searchable
import com.yapdictate.android.core.Trick
import com.yapdictate.android.core.YapMacCompute
import com.yapdictate.android.ui.components.DockRoom
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.PageDock
import com.yapdictate.android.ui.components.rememberPageDockState
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.Lifecycle
import com.yapdictate.android.gestures.YapGestures
import kotlinx.coroutines.CompletableDeferred
import com.yapdictate.android.ui.screens.AmbientScreen
import com.yapdictate.android.ui.screens.DictateScreen
import com.yapdictate.android.ui.screens.HistoryScreen
import com.yapdictate.android.ui.screens.NotesScreen
import com.yapdictate.android.ui.screens.PeopleScreen
import com.yapdictate.android.ui.screens.SearchScreen
import com.yapdictate.android.ui.screens.SettingsScreen
import com.yapdictate.android.ui.screens.freshNote
import com.yapdictate.android.service.YapAmbientService
import com.yapdictate.android.ui.screens.playground.Playground
import com.yapdictate.android.ui.theme.YapTheme
import com.yapdictate.android.ui.theme.isDark

enum class YapTab(val label: String, val icon: ImageVector, val selectedIcon: ImageVector) {
    Dictate("alo", Icons.Outlined.Mic, Icons.Rounded.Mic),
    People("People", Icons.Outlined.Group, Icons.Rounded.Group),
    Notes("Notes", Icons.AutoMirrored.Outlined.StickyNote2, Icons.AutoMirrored.Rounded.StickyNote2),
    History("History", Icons.Outlined.History, Icons.Rounded.History),
    Ambient("Ambient", Icons.Outlined.Hearing, Icons.Rounded.Hearing),
    Settings("Settings", Icons.Outlined.Tune, Icons.Rounded.Tune),
}

/** Snapshot of the one-time setup steps, refreshed every time the app resumes. */
data class SetupStatus(
    val micGranted: Boolean,
    val keyboardEnabled: Boolean,
    val keyboardSelected: Boolean,
) {
    val complete: Boolean get() = micGranted && keyboardEnabled
}

class MainActivity : ComponentActivity() {

    companion object {
        val TabKey = ActionParameters.Key<String>("yap.tab")
        /** The Ambient page, and the same with Catch-Up open on it. */
        const val TAB_AMBIENT = "ambient"
        const val TAB_CATCH_UP = "catchup"
        const val PLAYGROUND = "playground"
        const val SEARCH = "search"
        const val PEOPLE = "people"
        /** yap://settings/privacy, say. */
        const val SETTINGS = "settings"
        const val NEW_NOTE = "newnote"
        const val CAMERA = "camera"
        /** yap://card is your own, yap://id/... somebody's. */
        const val CARD = "card"
        const val EXTRA_REQUEST_MIC = "yap.requestMic"
        const val EXTRA_NOTE = "yap.note"
        /** Someone's id, or empty for everybody. */
        const val EXTRA_PERSON = "yap.person"
        const val EXTRA_CAPTURE_REFUSED = "yap.captureRefused"
    }

    lateinit var engine: YapSpeechEngine
        private set

    private var tab by mutableStateOf(YapTab.Dictate)
    private var setup by mutableStateOf(SetupStatus(false, false, false))
    private var resumeTick by mutableIntStateOf(0)

    private val micPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        refreshSetup()
    }
    private val notificationPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        engine = YapSpeechEngine(this, policy = { SpeechPolicy.of(yap.repository.settings.value) }, tag = "app", mac = yap.macCompute, sounds = yap.sounds)
        lifecycleScope.launch { engine.state.collect { ear.hears(it) } }
        lifecycleScope.launch {
            yap.repository.settings.map { it.privacyLockEnabled }.distinctUntilChanged().collect { if (it) ear.cancel() }
        }
        // Turned round, it's the same intent as before: already dealt with.
        if (savedInstanceState == null) handleIntent(intent)
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    yap.macCompute.check()
                    delay(YapMacCompute.KEEP_FRESH_MS)
                }
            }
        }

        setContent {
            val settings by yap.repository.settings.collectAsState()
            YapTheme(settings.look) {
                val dark = settings.look.isDark()
                val backdrop = MaterialTheme.colorScheme.surface
                // Status and navigation icons follow Yap's brightness, not just the system's.
                LaunchedEffect(dark, backdrop) {
                    val style = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
                    enableEdgeToEdge(style, style)
                    window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(backdrop.toArgb()))
                }
                YapRoot(
                    tab = tab,
                    onTab = {
                        if (it != tab) yap.haptics.lightClick()
                        tab = it
                    },
                    setup = setup,
                    resumeTick = resumeTick,
                    activity = this
                )
            }
        }
    }

    /** Turning the phone keeps you where you were. */
    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString("tab", tab.name)
        outState.putBoolean("playing", playing)
        outState.putBoolean("searching", searching)
        outState.putString("note", openNote)
        outState.putString("person", openPerson)
        outState.putBoolean("card", openCard)
    }

    override fun onRestoreInstanceState(savedInstanceState: Bundle) {
        super.onRestoreInstanceState(savedInstanceState)
        savedInstanceState.getString("tab")?.let { name -> tab = YapTab.entries.firstOrNull { it.name == name } ?: tab }
        playing = savedInstanceState.getBoolean("playing")
        searching = savedInstanceState.getBoolean("searching")
        openNote = savedInstanceState.getString("note")
        openPerson = savedInstanceState.getString("person")
        openCard = savedInstanceState.getBoolean("card")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    /** Raise to talk while Yap is open: dictate on the Yap tab, finish when lowered. */
    private val gestures = object : YapGestures.Target {
        override fun onRaised(): Boolean {
            if (!setup.micGranted || engine.isActive || yap.repository.isPrivacyLocked()) return false
            // On somebody's page it's them you're lifting it for.
            val who = yap.talkingWith?.takeIf { tab == YapTab.People }?.let(yap.people::find)
            if (who != null && yap.earVoice.isPossible) return ear.raised(who)
            tab = YapTab.Dictate
            yap.haptics.startListening()
            engine.reset()
            engine.start()
            return true
        }
        override fun onLowered(heardNothing: Boolean) { if (ear.isUp) ear.lowered(heardNothing) else if (heardNothing) engine.cancel() else engine.stop() }
        override fun isReading(): Boolean = ear.isReading
        override fun heardAnything(): Boolean = if (ear.isUp) ear.isBusy else (engine.state.value as? DictationState.Listening)?.text?.isNotBlank() ?: true
        override fun onFaceDown() { if (engine.isActive) engine.stop() }
    }

    /** There's something in the message bar of whoever's page is open. */
    var isWriting = false

    internal val earHost by lazy {
        object : EarHost(yap) {
            override fun hasDraft(who: YapPerson) = isWriting || !yap.unsent[who.id].isNullOrBlank()
            override fun send(who: YapPerson, text: String) = !yap.repository.isPrivacyLocked() && super.send(who, text)
            override fun leave(who: YapPerson, text: String) {
                if (yap.repository.isPrivacyLocked()) return
                yap.unsent[who.id] = listOfNotNull(yap.unsent[who.id]?.trimEnd()?.takeIf { it.isNotEmpty() }, text).joinToString(" ")
            }
            override fun say(what: String) = yap.emit(what)
        }
    }
    /** Somebody's messages at your ear, and your answer. It outlives the page, so that what you saw going still goes. */
    val ear by lazy {
        EarTalk(yap.scope, object : EarTalk.Mic {
            override val isActive get() = engine.isActive
            override fun start() { if (yap.repository.isPrivacyLocked()) return; yap.haptics.startListening(); engine.reset(); engine.start(SoundCue.LATCH) }
            override fun stop() = engine.stop()
            override fun cancel() = engine.cancel()
            override fun reset() = engine.reset()
        }, yap.earVoice, earHost)
    }

    fun openCamera(person: String? = null) {
        if (yap.repository.isPrivacyLocked()) return
        yap.haptics.play(YapHaptic.THOCK)
        startActivity(CameraActivity.intent(this, person))
    }

    /** To scan [person]'s alo ID, or anybody's. */
    fun scanId(person: String? = null) {
        if (yap.repository.isPrivacyLocked()) return
        yap.haptics.play(YapHaptic.THOCK)
        startActivity(CameraActivity.forId(this, person))
    }

    private var pendingPermissions: CompletableDeferred<Boolean>? = null
    private val permissionRequest = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        pendingPermissions?.complete(result.values.all { it })
    }

    /** Ask for whatever is missing from [permissions]; true once they're all granted. */
    suspend fun ensurePermissions(permissions: List<String>): Boolean {
        val missing = permissions.filter { ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) return true
        val answer = CompletableDeferred<Boolean>()
        pendingPermissions = answer
        permissionRequest.launch(missing.toTypedArray())
        return answer.await()
    }

    private var pendingBluetooth: CompletableDeferred<Boolean>? = null
    private val bluetoothRequest = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        pendingBluetooth?.complete(result.resultCode == RESULT_OK)
    }

    /** Android's own question. True once Bluetooth is on, or on its way. Needs the permission to connect. */
    suspend fun turnOnBluetooth(): Boolean {
        val answer = CompletableDeferred<Boolean>()
        pendingBluetooth = answer
        val asked = runCatching { bluetoothRequest.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) }.isSuccess
        return asked && answer.await()
    }

    suspend fun ensureLocalNetwork(): Boolean =
        android.os.Build.VERSION.SDK_INT < 37 || ensurePermissions(listOf(LOCAL_NETWORK_PERMISSION))

    /** Chats from alo to alo: Android wants to be asked before anything is said on the Wi-Fi, and before you're told of anything. */
    fun turnOnNearChats() {
        lifecycleScope.launch {
            if (!ensureLocalNetwork()) return@launch yap.emit("Android has to let alo find devices on your Wi-Fi first")
            yap.askedForNetwork()
            yap.repository.updateSettings { it.copy(nearChats = true) }
            yap.haptics.play(YapHaptic.SPARKLE)
            requestNotifications()
        }
    }

    fun openAppSettings() {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.fromParts("package", packageName, null)))
    }

    /** A finger on the screen is no knock on the back. */
    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean {
        yap.knocks.ignore(400)
        return super.dispatchTouchEvent(ev)
    }

    override fun onPause() {
        yap.inFront.value = false
        yap.gestures.detach(gestures)
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        yap.gestures.attach(gestures, YapGestures.PRIORITY_APP)
        refreshSetup()
        resumeTick++
        yap.inFront.value = true
        yap.askedForNetwork()
        takeBrought()
        // Bluetooth or a permission may have changed while you were away.
        yap.ghost.refresh()
        listenOnOpen()
    }

    /** What the camera has for somebody's message bar. */
    private fun takeBrought() {
        val got = yap.brought?.takeIf { it.app == null } ?: return
        yap.brought = null
        if (yap.repository.isPrivacyLocked() || got.isStale) return
        val who = got.person?.let(yap.people::find) ?: return
        got.words?.let { earHost.leave(who, it) }
    }

    /** Ambient comes on when Yap is opened, if you want that. Once: stop it, and it stays off until Yap starts afresh. */
    private fun listenOnOpen() {
        val settings = yap.repository.settings.value
        if (!settings.ambientOnOpen || yap.listenedOnOpen) return
        yap.listenedOnOpen = true
        if (setup.micGranted && !settings.privacyLockEnabled && !yap.repository.isAmbientListening.value && !engine.isActive) YapAmbientService.start(this, meeting = false)
    }

    override fun onStop() {
        super.onStop()
        ear.away()
        if (engine.isActive) engine.stop()
    }

    override fun onDestroy() {
        engine.destroy()
        super.onDestroy()
    }

    /** The note on screen in the Notes tab, or none for all of them. */
    var openNote by mutableStateOf<String?>(null)

    /** The person whose page is open in the People tab, or none for everybody. */
    var openPerson by mutableStateOf<String?>(null)
    /** Whose page should turn to its conversation. */
    var showChat by mutableStateOf<String?>(null)
    /** Your own card is up in the People tab. */
    var openCard by mutableStateOf(false)
    /** Goes back there, not to all your notes, once a note about them is closed. */
    private var fromPerson = false

    fun showNote(id: String) {
        fromPerson = true
        openNote = id
        tab = YapTab.Notes
    }

    internal fun noteOpened(id: String?) {
        openNote = id
        if (id == null && fromPerson) tab = YapTab.People
        fromPerson = false
    }

    /** Catch-Up was asked for from outside, and opens once the Ambient page is there. */
    var openCatchUp by mutableStateOf(false)

    /** Search is up, over whatever page you were on. */
    var searching by mutableStateOf(false)
    /** A line of Ambient's to go to once its page is there, and a dictation of History's. */
    var openLine by mutableStateOf<String?>(null)

    /** To where [line] was said, in Ambient. */
    fun showLine(line: String) { openLine = line; tab = YapTab.Ambient }
    /** What was said at [atMillis], with [person] there. */
    fun showSaid(atMillis: Long, person: String) {
        lifecycleScope.launch {
            // Nobody may have looked at Ambient yet, and then it still has to be worked out.
            val heard = yap.repository.heardUnlessLocked() ?: return@launch
            val lines = heard.shown.filter { it.timestampMillis == atMillis }
            (lines.firstOrNull { it.person == person } ?: lines.firstOrNull())?.let { showLine(it.id) }
        }
    }
    fun showPerson(id: String) { openPerson = id; tab = YapTab.People }
    fun showPeople() { openPerson = null; openCard = false; tab = YapTab.People }
    fun showCard() { openPerson = null; openCard = true; tab = YapTab.People }
    fun showAmbient() { tab = YapTab.Ambient }
    fun showTalk() { tab = YapTab.Dictate }
    fun showSettings(page: String) { openSettings = page; tab = YapTab.Settings }
    fun catchUp() { openCatchUp = true; tab = YapTab.Ambient }
    var openDictation by mutableStateOf<String?>(null)

    /** Goes to where something was found. */
    fun show(found: Searchable) {
        searching = false
        when (found.where) {
            Found.SAID -> { openLine = found.id; tab = YapTab.Ambient }
            Found.DICTATED -> { openDictation = found.id; tab = YapTab.History }
            Found.NOTES -> { openNote = found.id; tab = YapTab.Notes }
            Found.PEOPLE -> { openPerson = found.id; tab = YapTab.People }
        }
    }

    /** A page of Settings to open once it's there, by name. */
    var openSettings by mutableStateOf<String?>(null)

    /** The Playground is up, over whatever page you were on. */
    var playing by mutableStateOf(false)
    /** The stage to open on, by link: yap://playground/lens. */
    var playFirst by mutableStateOf<Trick?>(null)

    /** Something to say as soon as there's a screen to say it on. */
    var notice by mutableStateOf<String?>(null)

    private fun handleIntent(intent: Intent?) {
        // Somebody's alo ID: it's for People, whatever else may be in it.
        if (intent?.action == Intent.ACTION_VIEW && yap.yapper.opened(intent.dataString)) return showPeople()
        val page = intent?.getStringExtra(TabKey.name) ?: intent?.data?.host
        if (page == TAB_AMBIENT || page == TAB_CATCH_UP) tab = YapTab.Ambient
        if (page == TAB_CATCH_UP) openCatchUp = true
        if (page == PEOPLE) tab = YapTab.People
        // Asked for a permission, say, it stays where you were.
        if (page != null || intent?.hasExtra(EXTRA_NOTE) == true || intent?.hasExtra(EXTRA_PERSON) == true) {
            playing = page == PLAYGROUND
            searching = page == SEARCH
        }
        if (page == SETTINGS) {
            tab = YapTab.Settings
            openSettings = intent?.data?.lastPathSegment
        }
        if (page == NEW_NOTE) {
            tab = YapTab.Notes
            if (!yap.repository.isPrivacyLocked()) openNote = freshNote(yap.notes, titled = true)
        }
        // External browsable links can navigate, but never start camera capture.
        if (intent?.action != Intent.ACTION_VIEW && intent?.getStringExtra(TabKey.name) == CAMERA) openCamera()
        if (page == CARD) showCard()
        if (page == PLAYGROUND) playFirst = intent?.data?.lastPathSegment?.let { name -> Trick.entries.firstOrNull { it.name.equals(name.replace('-', '_'), ignoreCase = true) } }
        intent?.getStringExtra(EXTRA_NOTE)?.let {
            tab = YapTab.Notes
            openNote = it
        }
        intent?.getStringExtra(EXTRA_PERSON)?.let {
            tab = YapTab.People
            openPerson = it.ifEmpty { null }
        }
        if (intent?.getBooleanExtra(EXTRA_REQUEST_MIC, false) == true) requestMic()
        if (intent?.getBooleanExtra(EXTRA_CAPTURE_REFUSED, false) == true) {
            notice = "Android only allows the microphone while alo is on screen. Tap the ear to start."
        }
    }

    fun refreshSetup() {
        val imm = getSystemService(InputMethodManager::class.java)
        val enabled = imm.enabledInputMethodList.any { it.packageName == packageName }
        val current = Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD).orEmpty()
        setup = SetupStatus(
            micGranted = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED,
            keyboardEnabled = enabled,
            keyboardSelected = current.startsWith("$packageName/"),
        )
    }

    fun requestMic() = micPermission.launch(Manifest.permission.RECORD_AUDIO)

    fun requestNotifications() {
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    fun openKeyboardSettings() {
        startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
    }

    fun showKeyboardPicker() {
        getSystemService(InputMethodManager::class.java).showInputMethodPicker()
    }
}

@OptIn(ExperimentalLayoutApi::class, androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun YapRoot(
    tab: YapTab,
    onTab: (YapTab) -> Unit,
    setup: SetupStatus,
    resumeTick: Int,
    activity: MainActivity,
) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(Unit) {
        activity.yap.events.collect { snackbar.showSnackbar(it) }
    }
    LaunchedEffect(activity.notice) {
        val notice = activity.notice ?: return@LaunchedEffect
        snackbar.showSnackbar(notice, duration = SnackbarDuration.Long)
        activity.notice = null
    }

    val colors = MaterialTheme.colorScheme
    val flowing = LocalFinish.current.isFlowing
    val dock = rememberPageDockState()
    val typing = WindowInsets.isImeVisible
    val settings by activity.yap.repository.settings.collectAsState()
    val locked = settings.privacyLockEnabled
    // A note has the whole screen to itself.
    val inNote = tab == YapTab.Notes && activity.openNote != null && !locked
    val people by activity.yap.people.people.collectAsState()
    // Locked, there's no page to be on, and the way to Settings has to stay.
    val inPerson = tab == YapTab.People && (activity.openPerson != null || activity.openCard) && !locked
    val docked = !inNote && !inPerson && !typing
    LaunchedEffect(tab) { dock.folded = false }

    // While Ambient listens, its page is another colour, and what thins out at the edges goes with it.
    val listening by activity.yap.repository.isAmbientListening.collectAsState()
    val ground by animateColorAsState(if (tab == YapTab.Ambient && listening && !locked) colors.primaryContainer else colors.surface, tween(420), label = "ground")

    val edges = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
    val imeBottom = WindowInsets.ime.asPaddingValues().calculateBottomPadding()
    val way = LocalLayoutDirection.current
    // Continuously absorb dock room into the rising IME height so content never dips or snaps.
    val dockClearance = (edges.calculateBottomPadding() + DockRoom - imeBottom).coerceAtLeast(12.dp)
    val room = PaddingValues(
        start = edges.calculateStartPadding(way), end = edges.calculateEndPadding(way), top = edges.calculateTopPadding(),
        bottom = dockClearance
    )

    Surface(color = colors.surface, contentColor = colors.onSurface) {
        Box(Modifier.fillMaxSize().paper().nestedScroll(dock.scrolls)) {
            CompositionLocalProvider(LocalPageRoom provides room) {
                val tabSpatial = MaterialTheme.motionScheme.fastSpatialSpec<androidx.compose.ui.unit.IntOffset>()
                val tabEffects = MaterialTheme.motionScheme.fastEffectsSpec<Float>()
                val flows = LocalFinish.current.isFlowing
                val top by animateFloatAsState(if (inNote || inPerson) 0f else 1f, label = "thinTop")
                val end by animateFloatAsState(if (docked && !dock.folded) 1f else 0f, label = "thinEnd")
                AnimatedContent(
                    targetState = tab,
                    // Ambient and the first page do this themselves, around buttons of their own.
                    modifier = Modifier.thinOut(flows && tab != YapTab.Dictate && (tab != YapTab.Ambient || locked), 0.dp, (edges.calculateTopPadding() + 3.dp) * top, (edges.calculateBottomPadding() + DockRoom + 14.dp) * end, 0.dp),
                    transitionSpec = {
                        // The way you went along the dock.
                        val on = if (targetState > initialState) 1 else -1
                        (fadeIn(tabEffects) + slideInHorizontally(tabSpatial) { on * it / 9 })
                            .togetherWith(fadeOut(tabEffects) + slideOutHorizontally(tabSpatial) { -on * it / 16 })
                    },
                    label = "tab"
                ) { t ->
                    when (t) {
                        YapTab.Dictate -> DictateScreen(activity, setup, onOpenHistory = { onTab(YapTab.History) })
                        YapTab.Notes -> NotesScreen(activity, snackbar, activity.openNote, onOpen = activity::noteOpened)
                        YapTab.People -> PeopleScreen(activity, snackbar, activity.openPerson, resumeTick, onOpen = { activity.openPerson = it })
                        YapTab.History -> HistoryScreen(activity, snackbar)
                        YapTab.Ambient -> AmbientScreen(activity)
                        YapTab.Settings -> SettingsScreen(activity, setup, resumeTick)
                    }
                }
            }

            // Off at once for a note, and back only when it's out of the way again.
            val shade = if (inNote || inPerson) tween<Float>(90) else tween(220, delayMillis = 280)
            // What scrolls up behind the clock thins out, so the time stays readable.
            val veil by animateFloatAsState(if (inNote || inPerson) 0f else 1f, shade, label = "veil")
            Box(
                Modifier.fillMaxWidth().height(edges.calculateTopPadding() + 8.dp).graphicsLayer { alpha = if (flowing) 0f else veil }
                    .background(Brush.verticalGradient(0f to ground.copy(alpha = 0.94f), 0.55f to ground.copy(alpha = 0.75f), 1f to ground.copy(alpha = 0f)))
            )

            // Ambient has buttons of its own down there, and does this behind them.
            val under by animateFloatAsState(if (docked && !dock.folded && (tab != YapTab.Ambient || locked)) 1f else 0f, shade, label = "under")
            Box(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(edges.calculateBottomPadding() + DockRoom + 12.dp).graphicsLayer { alpha = if (flowing) 0f else under }
                    .background(Brush.verticalGradient(0f to ground.copy(alpha = 0f), 0.5f to ground.copy(alpha = 0.7f), 1f to ground.copy(alpha = 0.94f)))
            )

            val clear by animateDpAsState(if (docked) DockRoom else if (inNote || inPerson) 60.dp else 8.dp, label = "clear")
            SnackbarHost(
                snackbar,
                Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars)).padding(bottom = clear)
            )
            PageDock(
                tab, onTab, dock, visible = docked, haptics = activity.yap.haptics,
                waiting = if (locked || !settings.hasChats) 0 else people.sumOf { it.waiting },
                onNewNote = null,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = edges.calculateBottomPadding() + 6.dp)
            )
            AnimatedVisibility(
                activity.playing, enter = slideInVertically(MaterialTheme.motionScheme.defaultSpatialSpec()) { it / 3 } + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                exit = slideOutVertically(MaterialTheme.motionScheme.fastSpatialSpec()) { it / 4 } + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec())
            ) { Playground(activity, setup, onClose = { activity.yap.haptics.lightClick(); activity.playing = false }) }
            AnimatedVisibility(
                activity.searching, enter = slideInVertically(MaterialTheme.motionScheme.fastSpatialSpec()) { -it / 8 } + fadeIn(MaterialTheme.motionScheme.fastEffectsSpec()),
                exit = slideOutVertically(MaterialTheme.motionScheme.fastSpatialSpec()) { -it / 8 } + fadeOut(MaterialTheme.motionScheme.fastEffectsSpec())
            ) { SearchScreen(activity, onClose = { activity.yap.haptics.lightClick(); activity.searching = false }) }
        }
    }
}
