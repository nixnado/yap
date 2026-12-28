package com.yapdictate.android.camera

import android.Manifest
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import androidx.lifecycle.lifecycleScope
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.Code
import com.yapdictate.android.core.YapBrightness
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.answerThrough
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.ui.theme.YapTheme
import com.yapdictate.android.MainActivity
import com.yapdictate.android.yap
import com.yapdictate.android.yapper.YapperDesk
import com.yapdictate.android.yapper.YapperFailure
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** What the camera brought back for whoever opened it: the keyboard, or somebody's conversation. */
class Brought(
    /** The app whose field it's for, or none if it's for [person]'s message bar. */
    val app: String?, val person: String?, val words: String? = null, val picture: File? = null, val atMillis: Long = System.currentTimeMillis()
) {
    /** You may have gone somewhere else instead. */
    val isStale: Boolean get() = System.currentTimeMillis() - atMillis > 60_000
}

/**
 * alo's camera. It reads words and codes on the phone, and what you take goes where you were: into the
 * chat the keyboard was in, to the person whose conversation you came from, or to anybody you pick. A
 * picture is only kept if you save it.
 */
class CameraActivity : ComponentActivity() {
    /** Taken, and what was found in it so far. */
    class Shot(val file: File, val picture: Bitmap)

    internal lateinit var eye: Eye
        private set
    private lateinit var reader: Reader
    internal var isAllowed by mutableStateOf(false)
        private set
    /** Android won't ask again, so only its settings can help. */
    internal var isRefused by mutableStateOf(false)
        private set
    internal var isTaking by mutableStateOf(false)
        private set
    internal var shot by mutableStateOf<Shot?>(null)
        private set
    /** Read off the picture, or null while it's still being read. */
    internal var words by mutableStateOf<String?>(null)
        private set
    /** Something to write along with it, by Gemini Nano. */
    internal var line by mutableStateOf<String?>(null)
        private set
    internal var isWriting by mutableStateOf(false)
        private set
    internal var code by mutableStateOf<Code?>(null)
        private set
    /** What has just been done with it, for a moment. */
    internal var done by mutableStateOf<String?>(null)
    private var codeSeenAt = 0L
    private var reading: Job? = null

    internal val person: YapPerson? get() = if (yap.repository.settings.value.privacyLockEnabled) null else yap.people.find(intent.getStringExtra(EXTRA_PERSON))
    /** The app the keyboard was in, if that's where you came from. */
    private val from: String? get() = intent.getStringExtra(EXTRA_APP)
    internal val isFromKeyboard: Boolean get() = from != null
    /** The field you were in takes a picture from a keyboard. */
    internal val takesPicture: Boolean get() = from != null && intent.getBooleanExtra(EXTRA_TAKES, false)
    /** It was opened to scan somebody's alo ID. */
    internal val isForId: Boolean get() = intent.getBooleanExtra(EXTRA_FOR_ID, false)
    /** There's somewhere to put words. */
    internal val takesWords: Boolean get() = from != null || person != null

    private val asking = registerForActivityResult(ActivityResultContracts.RequestPermission()) { yes ->
        isAllowed = yes
        isRefused = !yes
        if (yes) look()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val dark = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(dark, dark)
        super.onCreate(savedInstanceState)
        reader = Reader(this) { found -> runOnUiThread { saw(found) } }
        eye = Eye(this, this, reader)
        lifecycleScope.launch(Dispatchers.IO) { sweep(this@CameraActivity) }
        isAllowed = ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        if (isAllowed) look() else if (savedInstanceState == null) asking.launch(Manifest.permission.CAMERA)
        setContent {
            val settings by yap.repository.settings.collectAsState()
            // Dark whatever the rest is: what counts is what you're looking at.
            YapTheme(settings.look.copy(mode = person?.theme ?: settings.look.mode, brightness = YapBrightness.DARK, trueBlack = true)) { CameraScreen(this) }
        }
    }

    override fun onResume() {
        super.onResume()
        // You may have been to Android's settings for it.
        if (!isAllowed && ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) { isAllowed = true; isRefused = false; look() }
    }

    private fun look() {
        reader.prepare()
        lifecycleScope.launch { eye.open() }
        lifecycleScope.launch {
            while (true) {
                delay(400)
                if (shot == null && code != null && System.currentTimeMillis() - codeSeenAt > CODE_STAYS_MS) code = null
            }
        }
    }

    private fun saw(found: Code) {
        if (shot != null) return
        if (code != found) yap.haptics.keyTick()
        code = found
        codeSeenAt = System.currentTimeMillis()
    }

    fun openSettings() = startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

    // ---------- taking one ----------

    fun take() {
        if (isTaking || shot != null || eye.surface == null) return
        isTaking = true
        yap.knocks.ignore(500)
        yap.haptics.play(YapHaptic.CLUNK)
        lifecycleScope.launch {
            val file = File(shots(this@CameraActivity).apply { mkdirs() }, "${System.currentTimeMillis()}.jpg")
            val picture = if (eye.take(file)) withContext(Dispatchers.IO) { decode(file) } else null
            isTaking = false
            if (picture == null) { file.delete(); done = "That one didn't come out"; return@launch }
            taken(Shot(file, picture))
        }
    }

    internal fun taken(new: Shot) {
        shot = new
        words = null
        line = null
        reading = lifecycleScope.launch {
            val found = withContext(Dispatchers.Default) { reader.read(new.picture) }
            words = found.words
            if (found.code != null) code = found.code
        }
    }

    /** Back to looking, and the last one is gone. */
    fun again() {
        reading?.cancel()
        shot?.file?.delete()
        shot = null
        words = null
        line = null
        code = null
        isWriting = false
    }

    private fun decode(file: File): Bitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val most = maxOf(info.size.width, info.size.height)
            if (most > SHOWN) decoder.setTargetSize(info.size.width * SHOWN / most, info.size.height * SHOWN / most)
        }
    }.getOrNull()

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode != KeyEvent.KEYCODE_VOLUME_DOWN && keyCode != KeyEvent.KEYCODE_VOLUME_UP || shot != null) return super.onKeyDown(keyCode, event)
        if (event?.repeatCount == 0) take()
        return true
    }

    // ---------- and where it goes ----------

    /** Into the field you came from, as soon as the keyboard is back. */
    fun putIn() {
        yap.brought = Brought(from, null, picture = shot?.file)
        landed()
    }

    fun putInWords(text: String) {
        val over = intent.getBooleanExtra(EXTRA_OVER, false)
        yap.brought = Brought(from, intent.getStringExtra(EXTRA_PERSON).takeIf { over || from == null }, words = text)
        landed()
    }

    private fun landed() {
        yap.haptics.dictationLanded()
        finish()
    }

    private fun uri(file: File): Uri = FileProvider.getUriForFile(this, "$packageName.stickers", file)

    private fun picture(file: File): Intent = Intent(Intent.ACTION_SEND).setType("image/jpeg").putExtra(Intent.EXTRA_STREAM, uri(file)).apply {
        clipData = ClipData.newUri(contentResolver, "Picture", uri(file))
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    /** Hands it to the app you talk to them in. You still press send there. */
    fun sendTo(who: YapPerson) {
        val file = shot?.file ?: return
        val chat = answerThrough(who.chats, yap.people.messages(who.id).value, null, yap.chats::canReply)
        yap.haptics.lightClick()
        // The apps that say which chat is which can go straight to it. The others ask you who it's for.
        if (chat != null && runCatching { startActivity(picture(file).setPackage(chat.app).putExtra(Intent.EXTRA_SHORTCUT_ID, chat.key)) }.isSuccess) return finish()
        share()
    }

    fun share() {
        val file = shot?.file ?: return
        yap.haptics.lightClick()
        startActivity(Intent.createChooser(picture(file), null))
    }

    fun save() {
        val file = shot?.file ?: return
        lifecycleScope.launch {
            val kept = withContext(Dispatchers.IO) { keep(file) }
            yap.haptics.play(if (kept) YapHaptic.LANDED else YapHaptic.WOBBLE)
            done = if (kept) "Saved to Photos" else "It couldn't be saved"
        }
    }

    private fun keep(file: File): Boolean = runCatching {
        val about = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "IMG_${file.name}")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/alo")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val at = contentResolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), about) ?: return false
        val written = runCatching { contentResolver.openOutputStream(at)!!.use { out -> file.inputStream().use { it.copyTo(out) } } }.isSuccess
        if (!written) { contentResolver.delete(at, null, null); return false }
        contentResolver.update(at, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        true
    }.getOrDefault(false)

    fun sticker() {
        val file = shot?.file ?: return
        yap.haptics.lightClick()
        done = "Cutting it out"
        yap.scope.launch {
            val cut = yap.stickers.add(this@CameraActivity, uri(file))
            yap.haptics.play(if (cut != null) YapHaptic.LANDED else YapHaptic.WOBBLE)
            done = if (cut != null) "It's with your stickers, in the keyboard" else "There was nothing to cut out"
        }
    }

    fun copy(text: String) {
        yap.copyToClipboard(text)
        yap.haptics.lightClick()
        done = "Copied"
    }

    fun note(text: String) {
        yap.notes.put(YapNote(text = text, paper = yap.notes.nextPaper()))
        yap.notes.flush()
        yap.haptics.play(YapHaptic.LANDED)
        done = "Kept as a note"
    }

    /** A line to go with it, from what Gemini Nano sees in it. */
    fun write() {
        val picture = shot ?: return
        if (isWriting) return
        yap.haptics.lightClick()
        isWriting = true
        lifecycleScope.launch {
            val said = YapNano.about(picture.picture)
            if (shot !== picture) return@launch
            isWriting = false
            line = said
            if (said != null) yap.haptics.play(YapHaptic.SPARKLE) else done = "Gemini Nano had nothing to say about it"
        }
    }

    fun open(code: Code) {
        yap.haptics.lightClick()
        val ok = when (code) {
            is Code.Web, is Code.Pay -> runCatching { startActivity(Intent(Intent.ACTION_VIEW, code.raw.toUri()).addCategory(Intent.CATEGORY_BROWSABLE)) }.isSuccess
            is Code.Wifi -> join(code)
            is Code.Id -> { add(code); true }
            is Code.Words -> { copy(code.raw); true }
        }
        if (!ok) copy(code.raw)
    }

    /** They're standing there, so you aren't asked again, but for who they are if they may be somebody you've added. */
    private fun add(id: Code.Id) {
        lifecycleScope.launch {
            val taken = try { yap.yapper.scanned(id.share) } catch (e: YapperFailure) {
                yap.haptics.play(YapHaptic.WOBBLE)
                done = YapperDesk.words(e)
                return@launch
            }
            yap.haptics.play(YapHaptic.SPARKLE)
            val said = YapperDesk.words(taken)
            val who = yap.place(taken.contact, person.takeIf { from == null })
            if (who == null) startActivity(Intent(this@CameraActivity, MainActivity::class.java).putExtra(MainActivity.TabKey.name, MainActivity.PEOPLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            else if (!isForId && person == null) { done = said; return@launch }
            else yap.emit(said)
            finish()
        }
    }

    /** Android asks you before it joins. */
    private fun join(wifi: Code.Wifi): Boolean {
        if (Build.VERSION.SDK_INT < 30) { wifi.password?.let(::copy); return true }
        val network = android.net.wifi.WifiNetworkSuggestion.Builder().setSsid(wifi.name).apply { wifi.password?.let { setWpa2Passphrase(it) } }
        return runCatching { startActivity(Intent(Settings.ACTION_WIFI_ADD_NETWORKS).putParcelableArrayListExtra(Settings.EXTRA_WIFI_NETWORK_LIST, arrayListOf(network.build()))) }.isSuccess
    }

    override fun onDestroy() {
        eye.close()
        reader.close()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_PERSON = "yap.person"
        private const val EXTRA_APP = "yap.camera.app"
        private const val EXTRA_TAKES = "yap.camera.takes"
        private const val EXTRA_OVER = "yap.camera.over"
        private const val EXTRA_FOR_ID = "yap.camera.id"
        private const val CODE_STAYS_MS = 1_600L
        /** The longest side of what's shown and read. */
        private const val SHOWN = 2_048
        /** The app it was given to may take a while to read it. */
        private const val KEPT_MS = 60 * 60_000L

        fun intent(context: Context, person: String? = null): Intent = Intent(context, CameraActivity::class.java).putExtra(EXTRA_PERSON, person)
        /** To scan an alo ID: [person]'s, or anybody's. */
        fun forId(context: Context, person: String? = null): Intent = intent(context, person).putExtra(EXTRA_FOR_ID, true)

        /** From the keyboard, over [app]. [over]: you were in [person]'s conversation there. */
        fun fromKeyboard(context: Context, app: String, takes: Boolean, person: String?, over: Boolean): Intent = intent(context, person)
            .putExtra(EXTRA_APP, app).putExtra(EXTRA_TAKES, takes).putExtra(EXTRA_OVER, over)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)

        fun shots(context: Context) = File(context.cacheDir, "shots")
        /** What nobody can still be reading. */
        fun sweep(context: Context, all: Boolean = false) = shots(context).listFiles().orEmpty().forEach { if (all || System.currentTimeMillis() - it.lastModified() > KEPT_MS) it.delete() }
    }
}
