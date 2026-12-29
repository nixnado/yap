package com.yapdictate.android.ime

import com.yapdictate.android.camera.CameraActivity
import com.yapdictate.android.gestures.EarTalk
import com.yapdictate.android.people.EarHost
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.Likeness
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.YapMessage
import com.yapdictate.android.core.SentWatch
import com.yapdictate.android.core.Guess
import android.os.SystemClock
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.text.InputType
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import com.yapdictate.android.MainActivity
import com.yapdictate.android.gestures.YapGestures
import com.yapdictate.android.core.NoteText
import com.yapdictate.android.core.YapDictationSource
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.notes.NoteEditing
import com.yapdictate.android.notes.NotesDesk
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.speech.SpeechPolicy
import com.yapdictate.android.speech.YapSpeechEngine
import com.yapdictate.android.ui.theme.YapTheme
import com.yapdictate.android.ui.theme.isDark
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

enum class KeyboardPage { Letters, Symbols, MoreSymbols, Numbers }
enum class ShiftState { Off, Once, Locked }
enum class KeyboardDrawer { None, Emoji, Clipboard, Notes, People, CatchUp }

/** One slot in the suggestion strip. [literal] = "keep exactly what I typed". */
data class Suggestion(val text: String, val emphasized: Boolean = false, val literal: Boolean = false)

enum class StripKind {
    Completion, Prediction, Glide, Polish,
    /** What you just deleted, to have it back. */
    Undo,
    /** What you might say next, right after sending something. */
    FollowUp,
    /** The rest of your sentence. */
    Sentence,
    /** Something you put by for later. */
    Draft,
    /** Written out from something shorter: the words it isn't sure of. */
    Written,
    /** Their last message, to answer on the Reply Pad. */
    Reply,
    /** What a sum comes to, or what something short stands for. */
    Answer,
    /** The chat you're in could be linked to whom you've just picked, or was a moment ago. */
    Whose,
}

data class SuggestionStrip(
    val kind: StripKind,
    val slots: List<Suggestion?>,
    /** All decoded words for a glide, best first, so alternates can be swapped in. */
    val glideWords: List<String> = emptyList(),
    /** Goes with the word before the cursor. */
    val emoji: List<String> = emptyList(),
    /** Whatever [kind] needs to know it by. */
    val key: String = "",
)

/** A Gemini Nano proofread of the dictation just inserted, offered as a one-tap swap. */
data class PendingPolish(val dictationId: String, val from: String, val to: String)

private const val TAG = "YapIME"
/** Two people kissing, each with a skin tone, is 15 chars; a run of flags needs an even number of them. */
private const val LONGEST_EMOJI = 32
/** Yap's own fields say who they're for. */
const val PERSON_OPTION = "com.yapdictate.person="
/** How much of a long message is kept. */
private const val MOST_SENT = 2_000
private const val LATE_MS = 4_000L
/** For an app to have its field ready again, after the camera. */
private const val BRING_MS = 350L
/** A pause in typing long enough to look at the whole field in. */
private const val SEND_LOOK_MS = 220L
/** An offer that nobody took. */
private const val STANDS_MS = 45_000L
private const val SAID_MS = 3_200L
/** Older than this, a message isn't waiting for an answer any more. */
private const val ANSWER_WITHIN_MS = 6 * 60 * 60_000L
private val OFFERS = setOf(StripKind.Undo, StripKind.FollowUp, StripKind.Sentence, StripKind.Draft, StripKind.Written, StripKind.Reply, StripKind.Answer, StripKind.Whose)
/** From being told the keyboard is hidden to its being out of sight: older Androids say so first. */
private const val HIDDEN_MS = 450L
/** From asking for it to be hidden, should Android never get round to it. */
private const val AWAY_MS = 900L

class YapInputMethodService : InputMethodService(), LifecycleOwner, SavedStateRegistryOwner {

    private val lifecycleRegistry = LifecycleRegistry(this)
    private val savedStateController = SavedStateRegistryController.create(this)
    override val lifecycle: Lifecycle get() = lifecycleRegistry
    override val savedStateRegistry: SavedStateRegistry get() = savedStateController.savedStateRegistry

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    lateinit var speech: YapSpeechEngine
        private set

    var page by mutableStateOf(KeyboardPage.Letters)
    var shift by mutableStateOf(ShiftState.Once)
    /** What the keyboard looks like. What it may do is up to [editor], which knows when it's over. */
    var field by mutableStateOf(FieldInfo())
        private set
    private val editors = EditorSessions(scope, { yap.repository.isPrivacyLocked() }) { currentInputConnection }
    /** The field being typed into, and all that may be done with what's typed, swiped or said there. */
    val editor: EditorSession get() = editors.current
    var voiceMode by mutableStateOf(false)
        private set
    var drawer by mutableStateOf(KeyboardDrawer.None)
        private set
    private var emojiSearch by mutableStateOf<String?>(null)
    /** What's been typed to find an emoji. While it isn't null the keys write here, not in the app. */
    val emojiQuery: String? get() = emojiSearch.takeIf { drawer == KeyboardDrawer.Emoji }

    /** Height in px of the system navigation strip under the keyboard (gesture bar / IME switcher). */
    var bottomInsetPx by androidx.compose.runtime.mutableIntStateOf(0)
        private set

    /** Where the camera is on the screen, and how far in from either side it reaches. */
    var cutouts by mutableStateOf<List<androidx.compose.ui.geometry.Rect>>(emptyList())
        private set
    var cutLeftPx by androidx.compose.runtime.mutableIntStateOf(0)
        private set
    var cutRightPx by androidx.compose.runtime.mutableIntStateOf(0)
        private set
    private var inputView: ComposeView? = null

    /** Counts openings, so per-opening moments (like showing your last copy) can restart. */
    var timesShown by androidx.compose.runtime.mutableIntStateOf(0)
        private set

    var strip by mutableStateOf<SuggestionStrip?>(null)
        private set

    // ---- who you're writing to: see ChatSense ----

    private var personId by mutableStateOf<String?>(null)
    private var askingId by mutableStateOf<String?>(null)
    /** Whose keyboard it is right now, in their colours. */
    val person: YapPerson? get() = everyone.firstOrNull { it.id == (visitingId ?: personId) }
    /** Whose conversation is up, when the field under it is somebody else's. What's typed there isn't for them. */
    private var visitingId by mutableStateOf<String?>(null)
    /** Who has written since you last looked, the latest first. */
    val waiting: List<YapPerson> get() = everyone.filter { it.waiting > 0 && canChat(it) && !(chatOpen && it.id == person?.id) }.sortedByDescending { it.wroteAtMillis }
    /** Someone you're sliding over, or null inside for nobody: the keyboard shows how it would be. */
    internal var trying by mutableStateOf<Trying?>(null)
    internal class Trying(val person: YapPerson?)
    /** Whom the keyboard is dressed for: [person], but for a moment's try. */
    val dressedFor: YapPerson? get() = trying.let { if (it != null) it.person else person }
    /** Who it might be. A tap on the People button says so. */
    val asking: YapPerson? get() = if (personId != null) null else everyone.firstOrNull { it.id == askingId }
    /** The people you've added; nobody while Privacy Lock is on. */
    internal var everyone by mutableStateOf<List<YapPerson>>(emptyList())
        private set
    private val sent = SentWatch()
    /** The app whose field this is, and when it was entered. */
    private var app = ""
    internal val appName: String get() = app
    private var enteredAt = 0L

    /** Another field: works out whose it is. */
    private fun meet(info: EditorInfo) {
        app = info.packageName.orEmpty()
        enteredAt = SystemClock.uptimeMillis()
        sent.reset()
        linked = null
        val own = info.privateImeOptions?.takeIf { app == packageName }?.substringAfter(PERSON_OPTION, "")?.takeIf { it.isNotEmpty() }
        val guess = when {
            settings.privacyLockEnabled || info.inputType == InputType.TYPE_NULL || describeField(info.inputType, info.imeOptions).isPassword -> Guess.Nobody
            own != null -> yap.people.find(own)?.let { Guess.Sure(it) } ?: Guess.Nobody
            else -> yap.chats.sense.guess(app, info.hintText?.toString(), yap.people.people.value, if (settings.peopleChats) yap.chats.loose() else emptyList())
        }
        stranger = (guess as? Guess.Stranger)?.chat?.takeIf { settings.peopleChats && !yap.chats.isLeft(it) }
        personId = (guess as? Guess.Sure)?.person?.id
        askingId = (guess as? Guess.Maybe)?.person?.id
        personId?.let { if (own == null) yap.people.used(it) }
    }

    /** What you tapped to get here is sometimes only heard of once you're here. */
    private fun heardWhoItIs() {
        val info = super.getCurrentInputEditorInfo() ?: return
        if (personId == null && noteInput == null && info.inputType != InputType.TYPE_NULL && SystemClock.uptimeMillis() - enteredAt < LATE_MS) meet(info)
    }

    /** It's [who], or nobody in particular. */
    fun pickPerson(who: YapPerson?) {
        yap.haptics.play(if (who == null) YapHaptic.UNDO else YapHaptic.CLUNK)
        if (visitingId != null) {
            // The field is still whose it was.
            if (canChat(who)) visitingId = who?.id else closeChat()
            return
        }
        personId = who?.id
        askingId = null
        sent.reset()
        yap.chats.sense.picked(app, who?.id)
        if (who == null) return
        yap.people.used(who.id)
        // You were in a chat of nobody's, and now you've said who you're writing to.
        val chat = stranger ?: return
        if (who.chats.none { it.app == chat.app }) stand(SuggestionStrip(StripKind.Whose, listOf(Suggestion(chat.title)), key = who.id))
    }

    // ---- whose chat it is: see ChatLinking ----

    /** The chat in front of you, as far as Yap can tell, if it's with nobody you've added. */
    var stranger by mutableStateOf<ChatLink?>(null)
        private set
    /** What you've just said about a chat, for as long as you can take it back. */
    var linked by mutableStateOf<Linked?>(null)
        private set
    class Linked(val chat: ChatLink, val who: YapPerson, val isNew: Boolean, internal val before: List<YapMessage>)
    private var forgetting: Job? = null

    /** You say who [chat] is with: [who], or somebody new. */
    fun thisIs(chat: ChatLink, who: YapPerson?) {
        if (settings.privacyLockEnabled) return
        val before = who?.let { yap.people.messages(it.id).value }.orEmpty()
        val they = yap.samePerson(Match(who, who?.name ?: chat.title, listOf(chat), Likeness.NAME))
        linked = Linked(chat, they, who == null, before)
        forgetting?.cancel()
        forgetting = scope.launch { delay(STANDS_MS); linked = null }
        stranger = null
        yap.haptics.play(YapHaptic.SPARKLE)
        if (app != chat.app) return
        personId = they.id
        askingId = null
        sent.reset()
        yap.chats.sense.picked(app, they.id)
        yap.people.used(they.id)
    }

    /** It wasn't them. */
    fun takeBackLink() {
        val was = linked ?: return
        linked = null
        yap.haptics.play(YapHaptic.UNDO)
        if (was.isNew) yap.people.remove(was.who.id) else yap.people.takeBack(was.who.id, was.chat, was.before)
        if (app != was.chat.app) return
        if (was.isNew || personId == was.who.id) personId = null
        yap.chats.sense.picked(app, null)
        stranger = was.chat
    }

    /** Asks whose [chat] is, or stops asking. */
    fun askWhose(chat: ChatLink?) {
        yap.haptics.keyTick()
        if (chat == null) stranger?.let(yap.chats::leave)
        stranger = chat
    }

    /** Whoever just wrote; or says who it is if that was the question, brings up what you've said to each other, or shows everyone. */
    fun tapPeople() {
        val wrote = waiting.firstOrNull()
        val who = asking
        if (wrote != null) answer(wrote) else if (chatOpen) closeChat() else if (who != null) pickPerson(who) else if (canChat(person)) openChat() else toggleDrawer(KeyboardDrawer.People)
    }

    // ---- a conversation over the app: see ChatOver ----

    var chatOpen by mutableStateOf(false)
        private set
    /** On its way out; [chatGone] follows. */
    var chatLeaving by mutableStateOf(false)
        private set
    /** How far over the keyboard it reaches. */
    private var chatTallPx = 0
    /** What you were writing to someone is still there when you come back to them. */
    private val drafts = HashMap<String, TextFieldState>()
    val chatSpace: Dp get() = spaceOver(ChatSpace)

    fun canChat(who: YapPerson?): Boolean = who != null && !settings.privacyLockEnabled && (settings.peopleChats && who.chats.isNotEmpty() || settings.nearChats && who.ids.isNotEmpty())

    fun draftFor(id: String): TextFieldState = drafts.getOrPut(id) { TextFieldState() }

    /** Their conversation, to answer them from wherever you are. Close it, and the keyboard is as it was. */
    fun answer(who: YapPerson) {
        visitingId = who.id.takeIf { it != personId }
        openChat()
    }

    fun openChat() {
        if (yap.repository.isPrivacyLocked()) return
        yap.haptics.play(YapHaptic.THOCK)
        stay()
        if (noteOpen) noteGone()
        drawer = KeyboardDrawer.None
        chatLeaving = false
        chatOpen = true
    }

    fun closeChat() {
        if (!chatOpen) return
        yap.haptics.lightClick()
        chatLeaving = true
    }

    fun chatGone() {
        ear.away()
        person?.let { yap.fresh.closed(it.id) }
        yap.earVoice.forget()
        if (settings.privacyLockEnabled) drafts.clear()
        chatOpen = false
        chatLeaving = false
        visitingId = null
        chatTallPx = 0
        noteSized()
    }

    fun chatReaches(px: Int) {
        if (px == chatTallPx) return
        chatTallPx = px
        noteSized()
    }

    // ---- the phone at your ear, over somebody's conversation: see EarTalk ----

    internal val earHost by lazy {
        object : EarHost(yap) {
            override fun hasDraft(who: YapPerson) = draftFor(who.id).text.isNotBlank()
            override fun send(who: YapPerson, text: String) = !yap.repository.isPrivacyLocked() && super.send(who, text)
            override fun leave(who: YapPerson, text: String) {
                if (yap.repository.isPrivacyLocked()) return
                draftFor(who.id).edit { append(if (length == 0 || charAt(length - 1).isWhitespace()) text else " $text") }
            }
            override fun say(what: String) = this@YapInputMethodService.say(what)
        }
    }
    val ear by lazy {
        // It outlives the keyboard, so that an answer you saw going still goes.
        EarTalk(yap.scope, object : EarTalk.Mic {
            override val isActive get() = speech.isActive
            override fun start() { if (yap.repository.isPrivacyLocked()) return; yap.haptics.startListening(); speech.start(com.yapdictate.android.service.SoundCue.LATCH) }
            override fun stop() = speech.stop()
            override fun cancel() = speech.cancel()
            override fun reset() = speech.reset()
        }, yap.earVoice, earHost)
    }

    // ---- the camera ----

    /** The microphone's button has been swiped over, and is the camera's until you've used it or gone. */
    var micIsCamera by mutableStateOf(false)
        internal set

    fun openCamera() {
        if (yap.repository.isPrivacyLocked()) return
        yap.haptics.play(YapHaptic.THOCK)
        val takes = currentInputEditorInfo?.contentMimeTypes.orEmpty().any { android.content.ClipDescription.compareMimeTypes("image/jpeg", it) }
        startActivity(CameraActivity.fromKeyboard(this, app, takes = takes && !chatOpen, person = person?.id, over = chatOpen))
        micIsCamera = false
    }

    private var bringing: Job? = null
    /**
     * What the camera has for this field goes in, now that it's back. An app may start its field over
     * a time or two as it returns, so nothing is given up until it's in.
     */
    private fun takeBrought() {
        val got = yap.brought?.takeIf { it.app != null } ?: return
        if (yap.repository.isPrivacyLocked() || got.isStale) { yap.brought = null; return }
        if (got.app != app) return
        bringing?.cancel()
        bringing = scope.launch {
            delay(BRING_MS)
            if (yap.repository.isPrivacyLocked() || yap.brought !== got || got.app != app || field.isPassword) return@launch
            yap.brought = null
            val who = got.person?.let { id -> everyone.firstOrNull { it.id == id } }
            if (who != null && got.words != null && canChat(who)) {
                earHost.leave(who, got.words)
                answer(who)
                return@launch
            }
            got.words?.let { insertText(it) }
            got.picture?.let(::putPicture)
        }
    }

    private fun putPicture(file: java.io.File) {
        val sent = file.exists() && runCatching {
            currentInputConnection?.commitContent(
                android.view.inputmethod.InputContentInfo(yap.stickers.uri(this, file), android.content.ClipDescription("Picture", arrayOf("image/jpeg")), null), InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION, null
            )
        }.getOrNull() == true
        if (sent) yap.haptics.dictationLanded() else { yap.haptics.play(YapHaptic.WOBBLE); say("This app wouldn't take the picture") }
    }

    enum class Sent { YES, NOTHING, REFUSED, IN_APP }

    /**
     * Sends [who] what you've written, the way [chat]'s notification would. If it can't be answered
     * like that, it goes in the field of the app you're in when that's the one, or else on the
     * clipboard as the chat opens. Either way nothing has been sent until you do it there.
     */
    fun sendInChat(who: YapPerson, chat: ChatLink): Sent {
        if (yap.repository.isPrivacyLocked()) return Sent.REFUSED
        // What's still being said belongs to this message, not to the next.
        if (speech.isActive) exitVoiceMode()
        val draft = draftFor(who.id)
        val message = draft.text.toString().trim()
        if (yap.chats.canReply(chat)) {
            if (message.isEmpty()) return Sent.NOTHING
            if (!yap.chats.reply(who, chat, message)) return Sent.REFUSED.also { yap.haptics.play(YapHaptic.WOBBLE) }
            draft.clearText()
            yap.haptics.dictationLanded()
            tricks.closeReply()
            learnMessage(message, who.id)
            tricks.offerNext(message, who.id)
            return Sent.YES
        }
        val field = super.getCurrentInputConnection()
        if (message.isNotEmpty() && app == chat.app && visitingId == null && field != null) field.commitText(message, 1)
        else {
            if (message.isNotEmpty()) yap.copyToClipboard(message)
            if (!yap.chats.open(chat, this)) return Sent.REFUSED.also { yap.haptics.play(YapHaptic.WOBBLE) }
        }
        draft.clearText()
        yap.haptics.lightClick()
        closeChat()
        return Sent.IN_APP
    }

    /**
     * Notices a message going out: a field that had words in it, and has none now without your having
     * deleted them. It's kept with whoever it was for, where you've asked for that, and what you
     * usually say next is offered.
     */
    private fun watchSending() {
        val practice = app == packageName && yap.practising != null
        if (noteInput != null || app == packageName && !practice || settings.privacyLockEnabled || !editor.mayLearn) return
        if (field.kind != FieldKind.TEXT || field.actionLabel == EnterAction.Search || field.actionLabel == EnterAction.Go) return
        sending?.cancel()
        // Asking the app for all of it takes a moment, so it waits for a pause, unless there may be nothing left.
        if (personId != null && settings.peopleChats || reportedCursor <= 0) return lookAtField(practice)
        sending = editor.launch { delay(SEND_LOOK_MS); lookAtField(practice) }
    }

    private var sending: Job? = null

    private fun lookAtField(practice: Boolean) {
        val ic = currentInputConnection ?: return
        // What's selected is neither before the cursor nor after it: with all of it selected, the field would look empty.
        val text = ic.getTextBeforeCursor(MOST_SENT, 0)?.toString().orEmpty() + ic.getSelectedText(0)?.toString().orEmpty() + ic.getTextAfterCursor(MOST_SENT, 0)?.toString().orEmpty()
        val message = sent.saw(text) ?: return
        val who = personId
        if (who != null && settings.peopleChats) yap.people.said(who, app, message, settings.peopleKeep)
        if (!practice) learnMessage(message, who ?: app)
        tricks.offerNext(message, who ?: app)
    }

    /** How you put things, and what you say after what. */
    private fun learnMessage(message: String, chat: String) {
        if (!editor.mayLearn) return
        yap.writing.sentences.learn(message)
        yap.writing.followUps.sent(message, chat)
    }

    // ---- beyond typing: see Tricks ----

    internal val tricks = Tricks(this)
    private class Standing(val tail: String, val strip: SuggestionStrip, val until: Long)
    private var standing: Standing? = null

    /** Puts [offer] over the keys, for as long as the text stays as it is. */
    internal fun stand(offer: SuggestionStrip) {
        suggestJob?.cancel()
        standing = Standing(textBefore(), offer, SystemClock.uptimeMillis() + STANDS_MS)
        strip = offer
    }

    /** Something to tell you, over the keyboard, for a moment. */
    var word by mutableStateOf<String?>(null)
        private set
    private var saying: Job? = null

    internal fun say(what: String) {
        saying?.cancel()
        word = what
        saying = scope.launch { delay(SAID_MS); word = null }
    }

    /** Where the cursor is in the field, or -1. */
    internal fun cursorNow(): Int {
        val et = currentInputConnection?.getExtractedText(android.view.inputmethod.ExtractedTextRequest(), 0)
        return if (et != null && et.selectionEnd >= 0) et.startOffset + et.selectionEnd else if (noteInput == null) reportedCursor else -1
    }

    internal fun moveTo(at: Int) {
        lastAutocorrect = null
        lastGlide = null
        phantomSpace = false
        currentInputConnection?.setSelection(at, at)
    }

    /** A sentence somebody else wrote, just put in: one delete takes all of it, and it isn't offered so soon again. */
    private class Taken(val text: String, val refuse: () -> Unit)
    private var taken: Taken? = null
    /** What was sent last, and to whom: what [Tricks.offerNext] goes by. */
    internal var lastMessage: Pair<String, String?>? = null

    /** You emptied it yourself: nothing was sent. */
    internal fun byHand() = sent.deleted()

    /** What's been said in this dictation so far. */
    internal val heardSoFar: String get() = lastLiveText

    /** [text] went in with a space after it that you didn't type: a full stop takes its place. */
    internal fun spaced(text: String) { autoSpaced = text.takeLast(24) + " " }
    private var autoSpaced: String? = null

    /** The word being typed, for the next touch to be judged by. Kept here, as asking the app takes too long. */
    private var prefix = ""
    private var prefixIsWord = false

    private fun follow(word: String) {
        prefix = word
        prefixIsWord = word.length > 1 && YapWords.isWord(word)
        if (word.isNotEmpty() && settings.tricks.smartTouch) scope.launch(Dispatchers.Default) { YapWords.nextLetters(word) }
    }
    internal val midWord: Boolean get() = prefix.isNotEmpty()
    /** For the edge of the space bar. A word that's whole may still go on, but not as often. */
    internal val wordSoFar: WordSoFar get() = when {
        !editor.maySuggest || emojiQuery != null || prefix.isEmpty() -> WordSoFar.NONE
        prefixIsWord -> WordSoFar.WHOLE
        else -> WordSoFar.PART
    }
    internal val nextLetters: NextLetters? get() = when {
        !settings.tricks.smartTouch || !editor.maySuggest || emojiQuery != null -> null
        prefix.isEmpty() -> TouchBias.starts
        else -> YapWords.nextLettersNow(prefix)
    }

    /** Takes [s] from an earlier [strip], as if it were still up. */
    internal fun pickFrom(strip: SuggestionStrip, s: Suggestion) {
        this.strip = strip
        if (strip.kind == StripKind.Glide) lastGlide = strip.slots.firstOrNull { it?.emphasized == true }?.text
        pickSuggestion(s)
    }

    /** An answer from the Reply Pad: into the conversation if that's what's up, or else the field. */
    internal fun takeReply(r: Replying) {
        yap.haptics.dictationLanded()
        if (r.inChat && r.from != null) draftFor(r.from.id).edit { replace(0, length, r.text) } else insertText(r.text)
    }

    /** Their last message, if it's one to answer, or the one you're practising on. */
    internal fun toAnswer(): String? {
        if (!settings.tricks.replyPad || settings.privacyLockEnabled) return null
        if (app == packageName && !chatOpen) return yap.practising?.takeIf { it.isNotEmpty() }
        // In a conversation it's whoever that is with, whatever app is behind it.
        val who = (if (chatOpen) person?.id else personId?.takeIf { noteInput == null })?.takeIf { settings.peopleChats } ?: return null
        val last = yap.people.messages(who).value.lastOrNull() ?: return null
        return last.text.takeIf { !last.mine && System.currentTimeMillis() - last.atMillis < ANSWER_WITHIN_MS }
    }

    /** The emoji that goes with what you just wrote. */
    fun addEmoji(text: String) {
        val ic = currentInputConnection ?: return
        yap.haptics.lightClick()
        val before = textBefore(1)
        ic.commitText((if (before.isEmpty() || before.last().isWhitespace()) "" else " ") + text + " ", 1)
        spaced(text)
        lastAutocorrect = null
        lastGlide = null
        phantomSpace = false
        if (editor.mayKeep) EmojiHistory.used(EmojiCatalog.shared.value?.find(text)?.text ?: text)
        yap.did(com.yapdictate.android.core.Trick.EMOJI)
    }

    /** Puts one of their quick replies in the field, for you to send. */
    fun insertReply(text: String) {
        yap.haptics.lightClick()
        insertText(text)
        closeDrawer()
    }

    /** What's in the field now becomes something you can say to them with one tap. */
    fun keepAsReply() {
        val who = person ?: return
        val ic = currentInputConnection ?: return
        val text = (ic.getTextBeforeCursor(500, 0)?.toString().orEmpty() + ic.getTextAfterCursor(500, 0)?.toString().orEmpty()).trim()
        if (text.isEmpty() || field.isPassword) return yap.haptics.play(YapHaptic.WOBBLE)
        yap.people.update(who.id) { if (text in it.replies) it else it.copy(replies = listOf(text) + it.replies) }
        yap.haptics.play(YapHaptic.SPARKLE)
    }

    fun openPeople(id: String? = null) {
        yap.haptics.lightClick()
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(MainActivity.EXTRA_PERSON, id.orEmpty()))
    }

    fun openTheirNote(id: String?) {
        closeDrawer()
        if (!noteOpen) toggleNote()
        noteAsked = id ?: desk.pages.firstOrNull()
    }

    // ---- putting it all away ----

    /** How far a swipe back has come, which what's over the keyboard gives way to. */
    var leaning by androidx.compose.runtime.mutableFloatStateOf(0f)
        private set
    /** The keyboard is going too: what's over it keeps its room until nobody can see that change. */
    var hiding by mutableStateOf(false)
        private set
    private var clearing: Job? = null

    /** What's over the keyboard leaves along with it. */
    private fun putAway(within: Long) {
        if (!chatOpen && !noteOpen) return
        // The next field may be somebody else's before this one is out of sight.
        if (chatOpen) visitingId = person?.id
        hiding = true
        if (chatOpen) chatLeaving = true
        if (noteOpen) noteLeaving = true
        noteSized()
        clearing?.cancel()
        clearing = scope.launch {
            delay(within)
            allGone()
        }
    }

    private fun stay() {
        clearing?.cancel()
        hiding = false
        leaning = 0f
    }

    private fun allGone() {
        stay()
        if (noteOpen) noteGone()
        if (chatOpen) chatGone()
    }

    /**
     * Android slides a keyboard away first and tells it afterwards, so whatever was over it would
     * come down with it and then be cut off. A swipe back comes here instead, while there's something.
     */
    fun watchBack(): () -> Unit {
        if (android.os.Build.VERSION.SDK_INT < 34) return {}
        val from = window.window?.onBackInvokedDispatcher ?: return {}
        val back = object : android.window.OnBackAnimationCallback {
            override fun onBackStarted(event: android.window.BackEvent) { leaning = 0f }
            override fun onBackProgressed(event: android.window.BackEvent) { leaning = event.progress }
            override fun onBackCancelled() { leaning = 0f }
            override fun onBackInvoked() = hideKeyboard()
        }
        from.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_OVERLAY, back)
        return { from.unregisterOnBackInvokedCallback(back) }
    }

    /** The arrow under the keyboard, and back in apps that know nothing of the swipe. */
    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK && event.isTracking && !event.isCanceled) putAway(AWAY_MS)
        return super.onKeyUp(keyCode, event)
    }

    // ---- a note over the app: see NoteCard ----

    val desk by lazy { NotesDesk(yap.notes) }
    var noteOpen by mutableStateOf(false)
        private set
    /** On its way out; [noteGone] follows. */
    var noteLeaving by mutableStateOf(false)
        private set
    /** The page to start on; it follows along, for when the keyboard is laid out again. */
    var firstNote = 0
    /** A page to go to. */
    var noteAsked by mutableStateOf<String?>(null)
    /** The note in front, for what isn't typing. */
    var noteWritten: NoteEditing? = null
    var noteHeight = NoteUsual
    /** Room over the keyboard for the note to be pulled up into: what the screen has left, up to [NoteSpace]. */
    val noteSpace: Dp get() = spaceOver(NoteSpace)
    private fun spaceOver(most: Dp): Dp {
        val screen = resources.configuration.screenHeightDp
        // The system's strips, below the keyboard and at the top of the screen.
        val strips = (bottomInsetPx + systemSize("status_bar_height")) / resources.displayMetrics.density
        return (screen - keyboardHeight(screen, settings.tricks).value - NoteHeadroomDp - strips).coerceIn(NoteTight.value, most.value).dp
    }
    /** Thrown away while the card is up: deleting one slides the next under your finger, so all can be had back. */
    var notesRemoved by mutableStateOf<List<YapNote>>(emptyList())
        private set
    private var noteInput: Pair<InputConnection, EditorInfo>? = null

    /** Everything that types, corrects, deletes or dictates goes through here: into the note, while there is one. */
    override fun getCurrentInputConnection(): InputConnection? = noteInput?.first ?: super.getCurrentInputConnection()
    override fun getCurrentInputEditorInfo(): EditorInfo? = noteInput?.second ?: super.getCurrentInputEditorInfo()

    fun toggleNote() {
        yap.haptics.lightClick()
        if (noteOpen) return closeNote()
        if (settings.privacyLockEnabled) return say("Privacy Lock is on, so your notes are hidden")
        if (chatOpen) chatGone()
        stay()
        firstNote = desk.lay(personId)
        noteLeaving = false
        noteOpen = true
    }

    fun closeNote() {
        if (noteOpen) noteLeaving = true
    }

    /** The card has left the screen: write the notes down and give the app its keyboard back. */
    fun noteGone() {
        noteOpen = false
        noteLeaving = false
        noteWritten = null
        noteAsked = null
        notesRemoved = emptyList()
        if (drawer == KeyboardDrawer.Notes) drawer = KeyboardDrawer.None
        desk.clear()
        noteSized()
    }

    fun writeInNote(connection: InputConnection, info: EditorInfo) {
        leaveField()
        noteInput = connection to info
        enterField(info)
    }

    fun leaveNote(connection: InputConnection) {
        if (noteInput?.first !== connection) return
        leaveField()
        noteInput = null
        super.getCurrentInputEditorInfo()?.let(::enterField)
    }

    /** The cursor in the note moved, by whatever means. */
    fun onNoteCursor(start: Int, end: Int) {
        if (noteInput != null) cursorMoved(start, end)
    }

    /** The system asks where touches go only when the layout changes. */
    fun noteSized() = window.window?.decorView?.requestLayout()

    fun pickNote(id: String?) {
        yap.haptics.lightClick()
        noteAsked = id
        closeDrawer()
    }

    fun deleteNote(id: String) {
        yap.haptics.play(YapHaptic.UNDO)
        notesRemoved += desk.remove(id) ?: return
    }

    fun undoDeleteNote() {
        notesRemoved.asReversed().forEach(desk::putBack)
        notesRemoved = emptyList()
        yap.haptics.play(YapHaptic.SPARKLE)
    }

    /** The note's words into the field underneath, as if you'd typed them there. */
    fun sendNote() {
        val text = noteWritten?.text?.text?.toString()?.trim().orEmpty()
        val app = super.getCurrentInputConnection()
        if (text.isEmpty() || app == null) return yap.haptics.play(YapHaptic.WOBBLE)
        val before = app.getTextBeforeCursor(1, 0)?.toString().orEmpty()
        app.commitText(if (before.isEmpty() || before.last().isWhitespace()) text else " $text", 1)
        yap.haptics.dictationLanded()
        closeNote()
    }

    fun openNoteInApp() {
        val note = noteWritten ?: return
        yap.haptics.lightClick()
        desk.keep(note.id)
        yap.notes.flush()
        startActivity(
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(MainActivity.EXTRA_NOTE, note.id)
        )
        closeNote()
    }

    private var lastSpaceAt = 0L
    internal var composingLive = false
        private set(value) {
            field = value
            noteWritten?.speaking = value
        }
    private var lastLiveText = ""

    /** (what you typed, what it became, separator) — one backspace undoes it. */
    private var lastAutocorrect: Triple<String, String, String>? = null
    /** Word just produced by a glide; a space is added automatically before the next word. */
    private var lastGlide: String? = null
    private var phantomSpace = false
    private var suggestJob: Job? = null
    /** Last suggestion result, reused on space so autocorrect never recomputes on the hot path. */
    private var lastSuggest: SuggestResult? = null
    /** After a plain letter the caps state is already known — skip the IPC round-trip. */
    private var skipShiftCheck = false
    private var pendingPolish: PendingPolish? = null
    /** The dictation going on, if any, and the field it's for. */
    private var dictation: DictationTicket? = null

    private val settings get() = yap.repository.settings.value
    val glideEnabled: Boolean get() = settings.keyboardGlideTyping && this.field.allowGlide && YapWords.canGlide && editor.isCurrent

    override fun onCreate() {
        super.onCreate()
        savedStateController.performRestore(null)
        lifecycleRegistry.handleLifecycleEvent(Lifecycle.Event.ON_CREATE)
        getSystemService(android.hardware.display.DisplayManager::class.java).registerDisplayListener(turns, android.os.Handler(mainLooper))
        speech = YapSpeechEngine(this, policy = { SpeechPolicy.of(yap.repository.settings.value, privateField = !editor.mayUseCloud) }, tag = "keyboard", mac = yap.macCompute, sounds = yap.sounds)
        scope.launch { speech.state.collect(::onSpeechState) }
        scope.launch {
            yap.repository.settings.map { it.privacyLockEnabled }.distinctUntilChanged().collect { locked ->
                if (locked) {
                    dictation = null
                    ear.cancel()
                    voiceMode = false
                    lastLiveText = ""
                    bringing?.cancel()
                    drafts.clear()
                    stranger = null
                    linked = null
                    askingId = null
                    personId = null
                    trying = null
                    tricks.closeReply()
                    tricks.dropProof()
                    if (chatOpen) chatGone()
                    if (noteOpen) noteGone()
                    drawer = KeyboardDrawer.None
                    pendingPolish = null
                    strip = null
                    standing = null
                }
            }
        }
        scope.launch {
            withContext(Dispatchers.IO) { yap.people }
            yap.chats.sense.onOpened = ::heardWhoItIs
            // Locked, there's nobody here.
            combine(yap.people.people, yap.repository.settings) { all, s -> if (s.privacyLockEnabled) emptyList() else all }.distinctUntilChanged().collect { everyone = it }
        }
        scope.launch {
            yap.repository.settings.map { s -> s.activeVocabulary.map { it.replacement } }.distinctUntilChanged()
                .collect(YapWords::useVocabulary)
        }
        scope.launch { EmojiCatalog.load(this@YapInputMethodService) }
        scope.launch {
            yap.repository.settings.map { it.tricks.sounds to it.tricks.soundVolume }.distinctUntilChanged().collect { (pack, volume) ->
                if (pack != null && sounds == null) sounds = KeySounds(this@YapInputMethodService)
                sounds?.use(pack)
                sounds?.volume = volume
            }
        }
        scope.launch { yap.repository.settings.map { it.tricks.capsFix }.distinctUntilChanged().collect { YapWords.fixesCapitals = it } }
        scope.launch {
            YapWords.load(this@YapInputMethodService)
            refreshSuggestions()
            withContext(Dispatchers.Default) { yap.writing }
            // Build the suggestion's font weights ahead of the first word.
            withContext(Dispatchers.Default) { for (w in 100..1000 step 20) FlexPaints.at(w.toFloat()) }
        }
    }

    override fun onCreateInputView(): View {
        window.window?.let {
            androidx.core.view.WindowCompat.setDecorFitsSystemWindows(it, false)
            it.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT))
            // Held sideways, the strip beside the camera is the keyboard's as well: the keys make room for the hole itself.
            it.attributes = it.attributes.apply {
                layoutInDisplayCutoutMode = if (android.os.Build.VERSION.SDK_INT >= 30) android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                else android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        // Turning the phone asks for another one, and the last would live on unseen.
        inputView?.disposeComposition()
        window.window?.decorView?.let {
            it.setViewTreeLifecycleOwner(this)
            it.setViewTreeSavedStateRegistryOwner(this)
        }
        lifecycleRegistry.handleLifecycleEvent(Lifecycle.Event.ON_START)
        lifecycleRegistry.handleLifecycleEvent(Lifecycle.Event.ON_RESUME)
        return ComposeView(this).also { inputView = it }.apply {
            setViewTreeLifecycleOwner(this@YapInputMethodService)
            setViewTreeSavedStateRegistryOwner(this@YapInputMethodService)
            // Keep the Compose tree warm across IME show/hide cycles so rising never stutters.
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnLifecycleDestroyed(this@YapInputMethodService))
            androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(this) { _, insets ->
                val nav = insets.getInsetsIgnoringVisibility(
                    androidx.core.view.WindowInsetsCompat.Type.navigationBars()
                ).bottom
                val next = if (nav > 0) nav else systemSize("navigation_bar_frame_height")
                if (next != bottomInsetPx) {
                    bottomInsetPx = next
                    android.util.Log.d("YapIME", "bottom inset nav=$nav applied=$bottomInsetPx")
                }
                findCamera()
                insets
            }
            bottomInsetPx = systemSize("navigation_bar_frame_height")
            setContent {
                val settings by yap.repository.settings.collectAsState()
                val splash = rememberSplash(this@YapInputMethodService, settings.look)
                YapTheme(splash.look, keyboard = true) {
                    // Android draws the hide and switch-keyboard buttons on top of us: keep them legible.
                    val dark = settings.look.isDark()
                    androidx.compose.runtime.LaunchedEffect(dark) {
                        window.window?.let {
                            androidx.core.view.WindowCompat.getInsetsController(it, it.decorView).isAppearanceLightNavigationBars = !dark
                        }
                    }
                    YapKeyboard(this@YapInputMethodService, splash)
                }
            }
        }
    }

    /** Raise to talk in any app: dictates into the field you're in, inserts when lowered. */
    private val gestures = object : YapGestures.Target {
        override fun onRaised(): Boolean {
            if (voiceMode || !editor.mayDictate || !hasMicPermission() || yap.repository.isPrivacyLocked()) return false
            // With somebody's conversation up, it's them you're lifting it for.
            val who = person?.takeIf { chatOpen && !chatLeaving && canChat(it) && tricks.reply == null }
            if (who != null && yap.earVoice.isPossible) return ear.raised(who)
            if (app == packageName && yap.talkingWith != null) return false
            startVoice()
            return voiceMode
        }
        override fun onLowered(heardNothing: Boolean) {
            if (ear.isUp) ear.lowered(heardNothing) else if (heardNothing) cancelVoice() else if (speech.isActive) stopVoice()
        }
        override fun heardAnything(): Boolean = if (ear.isUp) ear.isBusy else lastLiveText.isNotBlank()
        override fun isReading(): Boolean = ear.isReading
    }

    override fun onWindowShown() {
        super.onWindowShown()
        findCamera()
        timesShown++
        keepMacFresh?.cancel()
        keepMacFresh = scope.launch {
            while (true) {
                yap.macCompute.check()
                delay(com.yapdictate.android.core.YapMacCompute.KEEP_FRESH_MS)
            }
        }
        yap.gestures.attach(gestures, YapGestures.PRIORITY_KEYBOARD)
    }

    private var keepMacFresh: Job? = null

    override fun onWindowHidden() {
        keepMacFresh?.cancel()
        yap.gestures.detach(gestures)
        // Settle newly learned reachability weights while off-screen so keys never jitter during rise.
        if (!yap.repository.isPrivacyLocked() && settings.keyboardAdaptiveMode != com.yapdictate.android.core.AdaptiveKeyMode.OFF) {
            YapKeyReachability.commitSessionLayout(immediate = false)
        }
        super.onWindowHidden()
    }

    /**
     * The first word of any change of field, whether or not the keyboard is on screen. The app
     * starting the same field over counts: it may have made it a private one.
     */
    override fun onStartInput(info: EditorInfo?, restarting: Boolean) {
        super.onStartInput(info, restarting)
        if (info != null) yap.clipboard.entered(info.inputType, info.imeOptions)
        if (!restarting && info != null) meet(info)
        // A note has its own connection, and whatever the app does with its field is none of its business.
        if (noteInput != null) return
        val offer = standing.takeIf { restarting }
        leaveField()
        if (info != null) enterField(info, offer)
        // An app that empties its field starts it over, and says nothing of the cursor.
        if (restarting) { sent.restarted(); watchSending() }
    }

    override fun onStartInputView(info: EditorInfo, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        // The app may start its field over at any time; the note goes on. Another field means you've left it.
        if (noteInput != null && restarting) return
        val offer = standing.takeIf { restarting }
        leaveField()
        if ((noteOpen || chatOpen) && !restarting) {
            noteInput = null
            allGone()
        }
        // Before the clipboard is looked at: what's first seen from a private field isn't kept.
        yap.clipboard.entered(info.inputType, info.imeOptions)
        if (!restarting) {
            voiceMode = false
            drawer = KeyboardDrawer.None
            yap.clipboard.refreshFromSystem()
        }
        enterField(info, offer)
        takeBrought()
    }

    /**
     * Everything begun in the field so far ends here: dictation, with whatever it recorded, the
     * swipe being worked out, suggestions, and what's remembered of the last few words. None of it
     * is for the next field, and the connection may already lead there, so nothing is written.
     */
    private fun leaveField() {
        editors.leave()
        suggestJob = null
        dictation = null
        val wasComposing = composingLive
        composingLive = false
        lastLiveText = ""
        if (speech.isActive) speech.cancel() else speech.reset()
        voiceMode = false
        strip = null
        pendingPolish = null
        lastSuggest = null
        lastAutocorrect = null
        lastGlide = null
        phantomSpace = false
        autoSpaced = null
        standing = null
        taken = null
        prefix = ""
        tricks.leave()
        scrubAnchor = -1
        // The app may still have the words marked as unfinished, and the next key would replace them.
        if (wasComposing) currentInputConnection?.finishComposingText()
    }

    /** What's typed goes into a field like [info] from here on. */
    private fun enterField(info: EditorInfo, offer: Standing? = null) {
        reportedCursor = info.initialSelEnd
        field = describeField(info.inputType, info.imeOptions)
        editors.enter(field)
        // The same field, started over: apps do that as they empty it, which is just when there's something to say next.
        if (editor.maySuggest) standing = offer
        page = if (!field.isNumeric) KeyboardPage.Letters else if (settings.tricks.numberPad) KeyboardPage.Numbers else KeyboardPage.Symbols
        symbolTyped = false
        shift = ShiftState.Off
        updateAutoShift()
        refreshSuggestions()
    }

    override fun onFinishInput() {
        super.onFinishInput()
        leaveField()
        drawer = KeyboardDrawer.None
        val ctx = applicationContext
        scope.launch(Dispatchers.IO) {
            if (!yap.repository.isPrivacyLocked()) {
                YapWords.saveUser(ctx)
                EmojiHistory.save(ctx)
                YapKeyReachability.saveIfDirty()
            }
        }
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        super.onFinishInputView(finishingInput)
        Log.d(TAG, "onFinishInputView active=${speech.isActive} live=${lastLiveText.length}")
        micIsCamera = false
        // The last moment this is still the field you spoke in: the words on screen in it stay.
        keepLiveTextAndStop()
        leaveField()
        noteInput = null
        putAway(HIDDEN_MS)
        drawer = KeyboardDrawer.None
    }

    override fun onUpdateSelection(
        oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int,
        candidatesStart: Int, candidatesEnd: Int
    ) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        // The app's own cursor is no business of a note's.
        if (noteInput == null) cursorMoved(newSelStart, newSelEnd)
    }

    private fun cursorMoved(from: Int, to: Int) {
        reportedCursor = to
        if (noteInput == null) sent.selected(from != to)
        // A delete drag moves the selection on every step; shift and suggestions settle on release. So does the lens.
        if (composingLive || scrubbing || tricks.lens != null) return
        tricks.selection(from, to)
        if (shift != ShiftState.Locked && !skipShiftCheck) updateAutoShift()
        skipShiftCheck = false
        refreshSuggestions()
        watchSending()
    }

    override fun onDestroy() {
        yap.gestures.detach(gestures)
        yap.chats.sense.onOpened = null
        getSystemService(android.hardware.display.DisplayManager::class.java).unregisterDisplayListener(turns)
        speech.destroy()
        sounds?.close()
        scope.cancel()
        lifecycleRegistry.handleLifecycleEvent(Lifecycle.Event.ON_DESTROY)
        super.onDestroy()
    }

    /** From the screen itself: a keyboard's window isn't told about it, nor that the phone was turned right round. */
    private fun findCamera() {
        val cut = window.window?.decorView?.display?.cutout
        val round = cut?.boundingRects.orEmpty().filterNot { it.isEmpty }
        // The rectangle reaches to the edge of the screen; the hole itself often doesn't.
        val hole = if (round.size == 1 && android.os.Build.VERSION.SDK_INT >= 31) cut?.cutoutPath?.let { path ->
            android.graphics.RectF().also { path.computeBounds(it, true) }.let { android.graphics.Rect().apply(it::roundOut) }.takeIf { it.intersect(round[0]) && !it.isEmpty }
        } else null
        cutouts = (hole?.let(::listOf) ?: round).map { androidx.compose.ui.geometry.Rect(it.left.toFloat(), it.top.toFloat(), it.right.toFloat(), it.bottom.toFloat()) }
        cutLeftPx = cut?.safeInsetLeft ?: 0
        cutRightPx = cut?.safeInsetRight ?: 0
    }

    private val turns = object : android.hardware.display.DisplayManager.DisplayListener {
        override fun onDisplayChanged(displayId: Int) = findCamera()
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
    }

    /** Sideways, Android would put a plain text box of its own over the app. You write in the app's, as ever. */
    override fun onEvaluateFullscreenMode(): Boolean = false

    override fun onComputeInsets(outInsets: Insets) {
        super.onComputeInsets(outInsets)
        // Reserve transparent top headroom above the rounded keyboard card so top-row key popups
        // float cleanly over the app without clipping or pushing app content up.
        val density = resources.displayMetrics.density
        val room = if (noteOpen) noteSpace.value + NoteHeadroomDp else if (chatOpen) chatSpace.value + NoteHeadroomDp else PopupHeadroomDp
        val baseTop = outInsets.contentTopInsets.coerceAtLeast(0)
        val keysTop = baseTop + (room * density).toInt()
        // A note or a conversation lies over the app, which keeps the room it had and has nothing to lay out again.
        outInsets.contentTopInsets = keysTop
        outInsets.visibleTopInsets = keysTop
        if (noteOpen && !noteLeaving || chatOpen && !chatLeaving) {
            val reach = if (noteOpen) ((minOf(noteHeight, noteSpace - NoteGap) + NoteGap).value * density).toInt() else chatTallPx
            val noteTop = (keysTop - reach).coerceAtLeast(0)
            outInsets.touchableInsets = Insets.TOUCHABLE_INSETS_REGION
            window.window?.decorView?.let { outInsets.touchableRegion.set(0, noteTop, it.width, it.height) }
        } else {
            outInsets.touchableInsets = Insets.TOUCHABLE_INSETS_CONTENT
        }
    }

    @android.annotation.SuppressLint("DiscouragedApi", "InternalInsetResource")
    private fun systemSize(name: String): Int {
        val id = resources.getIdentifier(name, "dimen", "android")
        return if (id > 0) resources.getDimensionPixelSize(id) else 0
    }

    // ---- typing ----

    private var sounds: KeySounds? = null
    /** Silent while anything is listening: it would only hear the keys. */
    fun keySound(zone: KeyZone, pan: Float, down: Boolean) {
        val s = sounds ?: return
        if (settings.tricks.sounds == null || speech.isActive || yap.repository.isAmbientListening.value) return
        if (down) s.press(zone, pan) else s.release(zone, pan)
    }

    fun haptic() = yap.haptics.keyPress()
    fun tick() = yap.haptics.keyTick()

    private fun isWordChar(c: Char) = c.isLetter() || c == '\''
    private val sentencePunct = ".,!?;:"

    /** The word right before the cursor and the word before that (if separated only by spaces). */
    private fun splitWord(before: String): Pair<String, String?> {
        val word = before.takeLastWhile(::isWordChar)
        val rest = before.dropLast(word.length)
        val prev = if (rest.endsWith(' ') && rest.isNotBlank()) {
            val trimmed = rest.trimEnd()
            if (trimmed.lastOrNull()?.let(::isWordChar) == true) trimmed.takeLastWhile(::isWordChar) else null
        } else null
        return word to prev
    }

    internal fun textBefore(n: Int = 80): String =
        currentInputConnection?.getTextBeforeCursor(n, 0)?.toString().orEmpty()

    // Everything the keyboard learns from typing goes through these four, and only where the field allows it.

    private fun learn(word: String, prev: String?, boost: Int = 1) {
        if (editor.mayLearn) YapWords.learn(word, prev, boost)
    }

    private fun unlearn(word: String, prev: String?) {
        if (editor.mayLearn) YapWords.unlearn(word, prev)
    }

    private fun learnSwap(read: String, meant: String) {
        if (editor.mayLearn) YapWords.learnSwap(read, meant)
    }

    private fun learnText(text: String) {
        if (editor.mayLearn) YapWords.learnText(text)
    }

    /** Finish the word before the cursor (autocorrecting if needed), then commit [sep]. */
    private fun finishWord(sep: String) {
        val ic = currentInputConnection ?: return
        val (word, prev) = splitWord(textBefore())
        var finalWord = word
        lastAutocorrect = null
        if (word.isNotEmpty() && word != lastGlide && editor.maySuggest) {
            // Read later, all together: see Blind.
            if (field.allowAutocorrect && settings.keyboardAutocorrect && YapWords.isReady && tricks.blind == null) {
                val fix = (lastSuggest?.takeIf { it.typed == word } ?: YapWords.suggest(word)).autocorrect
                if (fix != null && fix != word) {
                    ic.deleteSurroundingText(word.length, 0)
                    ic.commitText(fix, 1)
                    finalWord = fix
                    lastAutocorrect = Triple(word, fix, sep)
                    tricks.autocorrected(word, fix)
                    // Only a real fix ticks — capitalising "i" or similar stays quiet.
                    if (!fix.equals(word, ignoreCase = true)) {
                        yap.haptics.play(YapHaptic.AUTOCORRECT)
                        if (editor.mayLearn && settings.keyboardAdaptiveMode != com.yapdictate.android.core.AdaptiveKeyMode.OFF) {
                            YapKeyReachability.recordAutocorrect(word, fix)
                        }
                    }
                }
            }
            if (tricks.blind == null) learn(finalWord, prev)
        }
        ic.commitText(sep, 1)
    }

    /** Something other than a letter has been typed since the symbols came up. */
    private var symbolTyped = false
    /** Done with the symbols you came for. */
    private fun backToLetters() {
        if (!symbolTyped || !settings.tricks.backToLetters || field.isNumeric || page != KeyboardPage.Symbols && page != KeyboardPage.MoreSymbols) return
        symbolTyped = false
        page = KeyboardPage.Letters
        yap.did(com.yapdictate.android.core.Trick.BACK_TO_LETTERS)
    }

    /** From the space bar to a mark that belongs right behind the word: the space Yap put there goes. */
    private fun eatSpace(mark: Char) {
        val put = autoSpaced ?: return
        autoSpaced = null
        if (TypingFixes.eatsSpace(mark) && textBefore(put.length) == put) currentInputConnection?.deleteSurroundingText(1, 0)
    }

    fun typeChar(c: String) {
        emojiQuery?.let { return searchEmoji(it + c) }
        val ic = currentInputConnection ?: return
        val ch = c.first()
        val out = if (shift != ShiftState.Off && page == KeyboardPage.Letters && c.length == 1) c.uppercase() else c
        if (page != KeyboardPage.Letters) symbolTyped = true
        tricks.typedOn()
        taken = null
        if (tricks.blind != null && ch in sentencePunct) return tricks.readBlind(goOn = true, then = c)
        ic.beginBatchEdit()
        eatSpace(ch)
        follow(if (c.length == 1 && (ch.isLetter() || ch == '\'')) prefix + ch else "")
        when {
            ch.isLetter() || ch == '\'' -> {
                if (phantomSpace) ic.commitText(" ", 1)
                lastAutocorrect = null
                ic.commitText(out, 1)
                skipShiftCheck = shift != ShiftState.Locked
            }
            ch in sentencePunct -> {
                // Punctuation ends a word: autocorrect it and attach the mark.
                val before = textBefore(1)
                if (before.lastOrNull()?.let(::isWordChar) == true) finishWord(out)
                else ic.commitText(out, 1)
            }
            else -> {
                lastAutocorrect = null
                ic.commitText(out, 1)
            }
        }
        ic.endBatchEdit()
        phantomSpace = false
        lastGlide = null
        if (shift == ShiftState.Once) shift = ShiftState.Off
        if (ch == '\'') backToLetters()
        if (ch in ".!?") updateAutoShift()
    }

    /** Picked off a tray, or flicked out of a key: goes in as it is, whatever Shift says. */
    internal fun typeChosen(text: String) {
        val was = shift
        if (text.firstOrNull()?.isLetter() == true) shift = ShiftState.Off
        typeChar(text)
        if (was == ShiftState.Locked) shift = was
    }

    /** The finger is off the space bar: the cursor stays where it was taken. */
    internal fun lensDone() {
        if (tricks.lens == null) return
        tricks.lensCloses()
        updateAutoShift()
        refreshSuggestions()
    }

    fun space() {
        emojiQuery?.let { return searchEmoji("$it ".trimStart()) }
        val ic = currentInputConnection ?: return
        val now = System.currentTimeMillis()
        val before = textBefore(2)
        tricks.typedOn()
        tricks.blindSpace()
        autoSpaced = null
        follow("")
        if (tricks.blind == null && now - lastSpaceAt < 350 && before.length == 2 && before[1] == ' ' && before[0].isLetterOrDigit()) {
            // Double-space → ". "
            ic.deleteSurroundingText(1, 0)
            ic.commitText(". ", 1)
            lastSpaceAt = 0
            lastAutocorrect = null
        } else {
            ic.beginBatchEdit()
            finishWord(" ")
            ic.endBatchEdit()
            lastSpaceAt = now
        }
        phantomSpace = false
        lastGlide = null
        backToLetters()
        updateAutoShift()
    }

    /** [held] counts the deletes since delete was pressed: 0 for a tap, or the first of a hold. */
    fun backspace(held: Int = 0) {
        if (deletesFromSearch(held)) return
        sent.deleted()
        val ic = currentInputConnection ?: return
        autoSpaced = null
        follow(prefix.dropLast(1))
        if (held == 0 && tricks.unwrite()) return refreshSuggestions()
        taken?.let { t ->
            taken = null
            if (held == 0 && textBefore(t.text.length) == t.text) {
                t.refuse()
                ic.deleteSurroundingText(t.text.length, 0)
                yap.haptics.play(YapHaptic.UNDO)
                updateAutoShift()
                return refreshSuggestions()
            }
        }
        tricks.blindDelete()
        // Undo an autocorrect with a single backspace, and remember the word you meant.
        lastAutocorrect?.let { (original, corrected, sep) ->
            lastAutocorrect = null
            if (textBefore(corrected.length + sep.length) == corrected + sep) {
                ic.beginBatchEdit()
                ic.deleteSurroundingText(corrected.length + sep.length, 0)
                ic.commitText(original, 1)
                ic.endBatchEdit()
                yap.haptics.play(YapHaptic.UNDO)
                learn(original, null, boost = 3)
                return
            }
        }
        // Backspace right after a glide removes the whole glided word.
        lastGlide?.let { g ->
            lastGlide = null
            phantomSpace = false
            if (textBefore(g.length) == g) {
                unlearn(g, splitWord(textBefore()).second)
                ic.deleteSurroundingText(g.length, 0)
                updateAutoShift()
                return
            }
        }
        val selected = ic.getSelectedText(0)
        if (selected.isNullOrEmpty()) {
            if (editor.mayLearn && settings.keyboardAdaptiveMode != com.yapdictate.android.core.AdaptiveKeyMode.OFF) {
                YapKeyReachability.recordBackspace()
            }
        }
        if (!selected.isNullOrEmpty()) {
            tricks.took(selected, first = true)
            ic.commitText("", 1)
            tricks.offerBack()
        } else {
            val before = ic.getTextBeforeCursor(LONGEST_EMOJI, 0)?.toString()
            if (before.isNullOrEmpty()) {
                if (noteInput == null) sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL)
            } else {
                val n = DeleteScrubber.lastCharacter(before)
                tricks.took(before.takeLast(n), first = held == 0)
                ic.deleteSurroundingText(n, 0)
            }
        }
        updateAutoShift()
    }

    /**
     * While looking for an emoji, delete takes from the search. Once that's empty it's your text
     * again, but a hold that emptied it stops there instead of running on into your message.
     */
    private fun deletesFromSearch(held: Int): Boolean {
        val query = emojiQuery ?: return false
        if (held == 0) holdEmptiedSearch = false
        if (query.isEmpty()) return holdEmptiedSearch
        holdEmptiedSearch = true
        searchEmoji(query.dropLast(1))
        return true
    }

    private var holdEmptiedSearch = false

    /** Long-hold backspace accelerates to deleting whole words. */
    fun deleteWord(held: Int = 0) {
        if (deletesFromSearch(held)) return
        sent.deleted()
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(64, 0)?.toString().orEmpty()
        if (before.isEmpty()) return
        val trimmed = before.trimEnd()
        val cut = trimmed.lastIndexOfAny(charArrayOf(' ', '\n')).let { if (it < 0) 0 else it + 1 }
        tricks.took(before.substring(cut))
        ic.deleteSurroundingText(before.length - cut, 0)
        lastAutocorrect = null
        lastGlide = null
        updateAutoShift()
    }

    // ---- swipe gestures ----

    /** Space-bar drag: nudge the cursor one character per step. */
    fun moveCursor(steps: Int) {
        if (steps == 0 || emojiQuery != null) return
        lastAutocorrect = null
        lastGlide = null
        phantomSpace = false
        // Key events never reach a window without the focus, which a keyboard's never has.
        if (noteInput != null) return noteWritten?.moveCursor(steps) ?: Unit
        val code = if (steps < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT
        repeat(kotlin.math.abs(steps)) { sendDownUpKeyEvents(code) }
    }

    /** Cursor position when a delete drag began, or -1 when none is in progress. */
    private var scrubAnchor = -1
    internal val scrubbing: Boolean get() = scrubAnchor >= 0
    private var scrubbed = ""
    /** Last cursor the app reported; used when the app can't answer getExtractedText. */
    private var reportedCursor = -1

    /** Start a delete drag at the cursor. Null when there's nothing to scrub (or text is already selected). */
    fun beginDeleteScrub(): String? {
        if (!emojiQuery.isNullOrEmpty()) return null
        val ic = currentInputConnection ?: return null
        if (!ic.getSelectedText(0).isNullOrEmpty()) return null
        val before = ic.getTextBeforeCursor(1_000, 0)?.toString().orEmpty()
        if (before.isEmpty()) return null
        val et = ic.getExtractedText(android.view.inputmethod.ExtractedTextRequest(), 0)
        val cursor = if (et != null && et.selectionEnd >= 0) et.startOffset + et.selectionEnd else reportedCursor
        if (cursor < before.length) return null
        scrubAnchor = cursor
        scrubbed = before
        return before
    }

    /** Highlight the [length] characters before the cursor as what will be deleted on release. */
    fun previewDeleteScrub(length: Int) {
        if (scrubbing) currentInputConnection?.setSelection(scrubAnchor - length, scrubAnchor)
    }

    /** Finger lifted: delete exactly what was highlighted. */
    fun commitDeleteScrub(length: Int) = finishDeleteScrub(length)

    /** The gesture was interrupted: put the cursor back and delete nothing. */
    fun cancelDeleteScrub() = finishDeleteScrub(0)

    private fun finishDeleteScrub(length: Int) {
        val anchor = scrubAnchor
        if (anchor < 0) return
        scrubAnchor = -1
        if (length > 0) sent.deleted()
        currentInputConnection?.let { ic ->
            ic.beginBatchEdit()
            // commitText replaces a composing region in preference to the selection, so drop it first.
            ic.finishComposingText()
            ic.setSelection(anchor - length, anchor)
            if (length > 0) ic.commitText("", 1)
            ic.endBatchEdit()
        }
        lastAutocorrect = null
        lastGlide = null
        phantomSpace = false
        autoSpaced = null
        updateAutoShift()
        if (length > 0) {
            tricks.took(scrubbed.takeLast(length), first = true)
            tricks.offerBack()
        }
        refreshSuggestions()
    }

    fun hideKeyboard() {
        putAway(AWAY_MS)
        requestHideSelf(0)
    }

    // ---- suggestions ----

    fun refreshSuggestions() {
        if (emojiQuery != null) return
        suggestJob?.cancel()
        if (!editor.maySuggest || !settings.keyboardSuggestions || composingLive || voiceMode) {
            strip = null
            return
        }
        suggestJob = editor.launch { editor ->
            // Let any queued key events run first; during a burst only the last refresh survives.
            editor.still { kotlinx.coroutines.yield() }
            // Asked for once: it's a trip to the other app and back. A sum can be longer than the rest needs.
            val far = textBefore(Sums.WINDOW)
            val before = far.takeLast(80)
            standing?.let { s ->
                if (before == s.tail && SystemClock.uptimeMillis() < s.until) { strip = s.strip; return@launch }
                standing = null
            }
            pendingPolish?.let { p ->
                if (before.endsWith(p.from + " ")) return@launch // keep the polish offer up
                pendingPolish = null
            }
            if (!YapWords.isReady) return@launch
            lastGlide?.let { g ->
                if (before.endsWith(g)) return@launch // keep the glide alternates up
                lastGlide = null
                phantomSpace = false
            }
            val (word, prev) = splitWord(before)
            if (word != prefix) follow(word)
            if (tricks.blind != null) { strip = null; return@launch }
            // Nothing written yet: their message to answer, or something you put by for them.
            if (before.isEmpty()) toAnswer()?.let { strip = SuggestionStrip(StripKind.Reply, listOf(Suggestion(it))); return@launch }
            tricks.answerFor(far)?.let { strip = it; return@launch }
            tricks.draftFor(before)?.let { strip = it; return@launch }
            tricks.sentences(before)?.let { strip = it; return@launch }
            val emoji = if (settings.tricks.emojiGuess) EmojiGuess.after(before).take(2).map { EmojiCatalog.shared.value?.find(it)?.inTone(EmojiHistory.tone) ?: it } else emptyList()
            val (found, next) = editor.still { withContext(Dispatchers.Default) {
                if (word.isEmpty()) {
                    null to predictionStrip(prev, wordBefore(before)).let { p -> if (emoji.isEmpty()) p else (p ?: SuggestionStrip(StripKind.Prediction, emptyList())).copy(emoji = emoji) }
                } else {
                    val r = YapWords.suggest(word)
                    val c = r.candidates
                    val slots = when {
                        r.autocorrect != null -> listOf(
                            Suggestion(word, literal = true),
                            Suggestion(r.autocorrect, emphasized = true),
                            c.getOrNull(1)?.let(::Suggestion),
                        )
                        r.valid -> listOf(
                            c.getOrNull(0)?.let(::Suggestion),
                            Suggestion(word, emphasized = true),
                            c.getOrNull(1)?.let(::Suggestion),
                        )
                        // A lone letter: just offer the likeliest words.
                        word.length == 1 -> listOf(
                            c.getOrNull(1)?.let(::Suggestion),
                            c.getOrNull(0)?.let { Suggestion(it, emphasized = true) },
                            c.getOrNull(2)?.let(::Suggestion),
                        )
                        else -> listOf(
                            Suggestion(word, literal = true),
                            c.getOrNull(0)?.let(::Suggestion),
                            c.getOrNull(1)?.let(::Suggestion),
                        )
                    }
                    r to SuggestionStrip(StripKind.Completion, slots, emoji = emoji)
                }
            } }
            if (found != null) lastSuggest = found
            strip = next
        }
    }

    /** The likeliest next words, best in the middle. */
    private fun predictionStrip(prev: String?, earlier: String?): SuggestionStrip? =
        YapWords.predict(prev, earlier).takeIf { it.isNotEmpty() }?.let { p ->
            SuggestionStrip(StripKind.Prediction, listOf(p.getOrNull(1), p.getOrNull(0), p.getOrNull(2)).map { it?.let(::Suggestion) })
        }

    /** The word before the last finished word of [before]: "how" in "how are ". */
    private fun wordBefore(before: String): String? = splitWord(before.trimEnd()).second

    /**
     * Use suggestion [s], then go straight on to what probably comes next. The new guesses replace
     * the old ones at once, so tapping twice takes two words, never the same one again.
     */
    fun pickSuggestion(s: Suggestion) {
        val ic = currentInputConnection ?: return
        val current = strip ?: return
        yap.haptics.lightClick()
        val before = textBefore()
        if (current.kind in OFFERS) return takeOffer(current, s, before)
        follow("")
        ic.beginBatchEdit()
        when (current.kind) {
            StripKind.Undo, StripKind.FollowUp, StripKind.Sentence, StripKind.Draft, StripKind.Written, StripKind.Reply, StripKind.Answer, StripKind.Whose -> Unit
            StripKind.Polish -> {
                val p = pendingPolish
                if (p != null && before.endsWith(p.from + " ")) {
                    ic.deleteSurroundingText(p.from.length + 1, 0)
                    ic.commitText(p.to + " ", 1)
                    yap.repository.updateDictation(p.dictationId) {
                        it.copy(formattedText = p.to, wordCount = com.yapdictate.android.core.YapDictationItem.countWords(p.to), polished = true)
                    }
                    learnText(p.to)
                    yap.haptics.play(YapHaptic.SPARKLE)
                }
                pendingPolish = null
                strip = null
            }
            StripKind.Glide -> {
                val g = lastGlide
                if (g != null && before.endsWith(g)) {
                    val prev = splitWord(before).second
                    ic.deleteSurroundingText(g.length, 0)
                    ic.commitText(s.text + " ", 1)
                    lastGlide = null
                    phantomSpace = false
                    unlearn(g, prev)
                    learnSwap(g, s.text)
                    learn(s.text, prev, boost = 2)
                    strip = predictionStrip(s.text, prev)
                }
            }
            StripKind.Completion -> {
                val (word, prev) = splitWord(before)
                ic.deleteSurroundingText(word.length, 0)
                ic.commitText(s.text + " ", 1)
                learn(s.text, prev, boost = if (s.literal) 3 else 1)
                lastAutocorrect = null
                strip = predictionStrip(s.text, prev)
            }
            StripKind.Prediction -> {
                val needsSpace = before.isNotEmpty() && !before.last().isWhitespace()
                val prev = splitWord(if (needsSpace) "$before " else before).second
                ic.commitText((if (needsSpace) " " else "") + s.text + " ", 1)
                learn(s.text, prev)
                strip = predictionStrip(s.text, prev)
            }
        }
        ic.endBatchEdit()
        spaced(textBefore(24).trimEnd())
        if (shift == ShiftState.Once) shift = ShiftState.Off
        updateAutoShift()
    }

    /** One of the offers that isn't a word. */
    private fun takeOffer(offer: SuggestionStrip, s: Suggestion, before: String) {
        val ic = currentInputConnection ?: return
        standing = null
        when (offer.kind) {
            StripKind.Undo -> { strip = null; tricks.putBack(s.text) }
            StripKind.FollowUp -> {
                strip = null
                ic.commitText(s.text, 1)
                taken = Taken(s.text, lastMessage?.let { (after, chat) -> { yap.writing.followUps.undone(s.text, after, chat) } } ?: {})
                yap.did(com.yapdictate.android.core.Trick.FOLLOW_UPS)
            }
            StripKind.Sentence -> {
                val gap = if (before.isEmpty() || before.last().isWhitespace()) "" else " "
                // Half a word is part of the sentence it begins.
                val put = (if (s.text.firstOrNull()?.isLetter() == true) gap else "") + s.text
                ic.commitText(put, 1)
                val whole = (before.substring(before.indexOfLast { it in ".!?\n" } + 1) + put).trim()
                taken = Taken(put) { yap.writing.sentences.unlearn(whole) }
                yap.did(com.yapdictate.android.core.Trick.SENTENCES)
            }
            StripKind.Draft -> { strip = null; tricks.useDraft(offer.key, before) }
            StripKind.Reply -> tricks.answer(s.text, person, inChat = chatOpen)
            StripKind.Answer -> { strip = null; tricks.useAnswer(offer.key, s.text) }
            StripKind.Whose -> {
                strip = null
                val who = yap.people.find(offer.key)
                if (who == null) {
                    takeBackLink()
                    refreshSuggestions()
                }
                else stranger?.let { chat ->
                    thisIs(chat, who)
                    stand(SuggestionStrip(StripKind.Whose, listOf(Suggestion(who.name))))
                }
                return
            }
            StripKind.Written -> Unit
            else -> Unit
        }
        updateAutoShift()
        refreshSuggestions()
    }

    private fun glideStrip(words: List<String>, chosen: String): SuggestionStrip {
        val others = words.filter { it != chosen }
        return SuggestionStrip(
            StripKind.Glide,
            listOf(others.getOrNull(0)?.let(::Suggestion), Suggestion(chosen, emphasized = true), others.getOrNull(1)?.let(::Suggestion)),
            glideWords = words,
        )
    }

    /** Decode a glide trail (root coordinates) and type the best word, into [from]: the field it was begun in, or none. */
    fun commitGlide(trail: List<androidx.compose.ui.geometry.Offset>, centers: Map<Char, androidx.compose.ui.geometry.Offset>, from: EditorSession) {
        if (!from.isCurrent) return
        val shiftAtStart = shift
        // A swipe always starts a new word, so the one before it is whatever the text ends with.
        val previous = splitWord(textBefore() + " ").second
        val personal = from.mayLearn
        from.launch { editor ->
            val started = System.nanoTime()
            val words = editor.still { withContext(Dispatchers.Default) { YapWords.glide(trail, centers, previous, personal = personal) } }
            Log.d(TAG, "swipe: ${trail.size} points, ${words.size} words, ${(System.nanoTime() - started) / 1_000}us")
            if (words.isEmpty()) return@launch
            emojiQuery?.let { query ->
                searchEmoji((if (query.isEmpty() || query.endsWith(' ')) query else "$query ") + words[0])
                return@launch
            }
            val shaped = words.map {
                when (shiftAtStart) {
                    ShiftState.Locked -> it.uppercase()
                    ShiftState.Once -> it.replaceFirstChar { c -> c.uppercase() }
                    ShiftState.Off -> it
                }
            }.distinct()
            val ic = currentInputConnection ?: return@launch
            val before = textBefore()
            autoSpaced = null
            standing = null
            tricks.typedOn()
            follow("")
            val (_, prev) = splitWord(before + " x")
            ic.beginBatchEdit()
            val last = before.lastOrNull()
            if (last != null && !last.isWhitespace() && last !in "([{\"'/@#") ic.commitText(" ", 1)
            ic.commitText(shaped[0], 1)
            ic.endBatchEdit()
            if (shift == ShiftState.Once) shift = ShiftState.Off
            lastAutocorrect = null
            lastGlide = shaped[0]
            phantomSpace = true
            learn(shaped[0], prev)
            strip = if (editor.maySuggest) glideStrip(shaped, shaped[0]) else null
            yap.haptics.lightClick()
        }
    }

    fun toggleShift() {
        if (shift == ShiftState.Once) yap.haptics.play(YapHaptic.CLUNK)
        shift = when (shift) {
            ShiftState.Off -> ShiftState.Once
            ShiftState.Once -> ShiftState.Locked
            ShiftState.Locked -> ShiftState.Off
        }
    }

    fun enter() {
        emojiQuery?.let { query ->
            // The best match, and straight back to typing.
            val best = EmojiCatalog.shared.value?.search(query, EmojiHistory.recent, limit = 1)?.firstOrNull() ?: return
            insertEmoji(best.inTone(EmojiHistory.tone))
            closeDrawer()
            return
        }
        val ic = currentInputConnection ?: return
        val info = currentInputEditorInfo
        val action = info?.imeOptions?.and(EditorInfo.IME_MASK_ACTION) ?: EditorInfo.IME_ACTION_NONE
        // Sent with it, the last words would be missed.
        if (sending?.isActive == true) { sending?.cancel(); lookAtField(practice = app == packageName) }
        if (tricks.blind != null) return tricks.readBlind(goOn = false)
        val noEnterAction = info != null && (info.imeOptions and EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0
        if (field.actionLabel != EnterAction.Newline && !noEnterAction) {
            ic.performEditorAction(action)
        } else {
            ic.commitText("\n", 1)
        }
        follow("")
        backToLetters()
        updateAutoShift()
    }

    fun insertText(text: String) {
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(1, 0)?.toString().orEmpty()
        val prefix = if (before.isNotEmpty() && !before.last().isWhitespace()) " " else ""
        ic.commitText(prefix + text, 1)
        updateAutoShift()
    }

    fun switchKeyboard() {
        if (!switchToNextInputMethod(false)) {
            (getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                .showInputMethodPicker()
        }
    }

    fun canSwitchKeyboard(): Boolean = shouldOfferSwitchingToNextInputMethod()

    fun toggleDrawer(target: KeyboardDrawer) {
        yap.haptics.lightClick()
        if (target == KeyboardDrawer.Clipboard) yap.clipboard.refreshFromSystem()
        emojiSearch = null
        drawer = if (drawer == target) KeyboardDrawer.None else target
        if (drawer != KeyboardDrawer.None && voiceMode) exitVoiceMode()
    }

    fun closeDrawer() {
        drawer = KeyboardDrawer.None
        updateAutoShift()
        refreshSuggestions()
    }

    // ---- emoji ----

    /** Type [text] into the app. The drawer stays open: emoji rarely come alone. */
    fun insertEmoji(text: String) {
        val ic = currentInputConnection ?: return
        yap.haptics.keyPress()
        // After a swiped word the space is still owed.
        ic.commitText(if (phantomSpace) " $text" else text, 1)
        phantomSpace = false
        lastGlide = null
        lastAutocorrect = null
        if (editor.mayKeep) EmojiHistory.used(EmojiCatalog.shared.value?.find(text)?.text ?: text)
    }

    /** A face or a sign from the drawer. It stays open, for another. */
    fun insertSign(text: String) {
        val ic = currentInputConnection ?: return
        yap.haptics.keyPress()
        ic.commitText(if (phantomSpace) " $text" else text, 1)
        phantomSpace = false
        lastGlide = null
        lastAutocorrect = null
    }

    /** Look for an emoji by name: the letters come back, and write into the search. */
    fun searchEmoji(query: String = "") {
        if (emojiSearch == null) {
            yap.haptics.lightClick()
            page = KeyboardPage.Letters
            shift = ShiftState.Off
        }
        emojiSearch = query.lowercase().take(40)
    }

    fun closeEmojiSearch() {
        emojiSearch = null
        updateAutoShift()
    }

    fun pasteClip(text: String, consumeFresh: Boolean = true) {
        val ic = currentInputConnection ?: return
        yap.haptics.lightClick()
        val before = ic.getTextBeforeCursor(1, 0)?.toString().orEmpty()
        val prefix = if (before.isNotEmpty() && !before.last().isWhitespace() && !text.startsWith(" ")) " " else ""
        val clean = if (settings.tricks.cleanLinks) LinkCleaner.clean(text) else text
        ic.commitText(prefix + clean, 1)
        if (clean != text) say("Took the trackers out of that link")
        if (consumeFresh) yap.clipboard.consumeFresh()
        drawer = KeyboardDrawer.None
        updateAutoShift()
    }

    fun recordKeyTouch(letter: Char, touchRoot: androidx.compose.ui.geometry.Offset, bounds: androidx.compose.ui.geometry.Rect, from: EditorSession) {
        if (settings.keyboardAdaptiveMode == com.yapdictate.android.core.AdaptiveKeyMode.OFF) return
        if (!from.mayLearn) return
        YapKeyReachability.recordTap(letter, touchRoot, bounds)
    }

    fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // ---- voice ----

    fun hasMicPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun startVoice() {
        if (!editor.mayDictate || ear.isUp) return
        if (!hasMicPermission()) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .putExtra(MainActivity.EXTRA_REQUEST_MIC, true)
            )
            return
        }
        tricks.voiceBegins(strip)
        tricks.closeReply()
        voiceMode = true
        drawer = KeyboardDrawer.None
        yap.haptics.startListening()
        dictation = DictationTicket(editor)
        speech.start(com.yapdictate.android.service.SoundCue.LATCH)
    }

    fun stopVoice() = speech.stop()

    fun cancelVoice() {
        Log.d(TAG, "cancelVoice (discard)")
        dictation = null
        speech.cancel()
        clearLiveComposing()
        voiceMode = false
    }

    /** Back to the keys. Anything already spoken stays in the field. */
    fun exitVoiceMode() {
        Log.d(TAG, "exitVoiceMode active=${speech.isActive}")
        keepLiveTextAndStop()
        speech.reset()
        voiceMode = false
    }

    /** Stop listening without throwing away words that are already in the field. */
    private fun keepLiveTextAndStop() {
        val spoken = lastLiveText
        Log.d(TAG, "keepLiveText composing=$composingLive spoken=${spoken.length} ic=${currentInputConnection != null}")
        val ticket = dictation
        dictation = null
        if (speech.isActive) speech.cancel()
        if (!composingLive && spoken.isNotBlank() && tricks.proofs) {
            ticket?.redeem { tricks.hold(spoken, tricks.heldKeys()) }
            lastLiveText = ""
            return
        }
        val kept = composingLive && spoken.isNotBlank() && ticket?.redeem { editor ->
            val item = yap.commitDictation(spoken, YapDictationSource.KEYBOARD, copyToClipboard = false, keep = editor.mayKeep, formatted = tricks.toned(spoken, tricks.heldKeys(), settings.tricks.tone))
            currentInputConnection?.let { ic ->
                ic.setComposingText(item?.formattedText ?: spoken, 1)
                ic.finishComposingText()
            }
            composingLive = false
            lastLiveText = ""
        } == true
        if (!kept) clearLiveComposing()
    }

    private fun onSpeechState(state: DictationState) {
        Log.d(TAG, "speech state ${state::class.simpleName}")
        if (ear.hears(state)) return
        // Only for the field it was started in. Late words, and any for a field since left, go nowhere.
        val ticket = dictation?.takeIf { it.isGood } ?: return
        when (state) {
            is DictationState.Listening -> showLiveComposing(state.text)
            is DictationState.Finishing -> showLiveComposing(state.text)
            is DictationState.Done -> {
                ticket.redeem { commitVoice(state.text, it) }
                ticket.editor.launch {
                    delay(500)
                    // You may have started on the next one.
                    if (dictation !== ticket) return@launch
                    speech.reset()
                    voiceMode = false
                }
            }
            is DictationState.Error -> {
                clearLiveComposing()
                yap.haptics.errorPulse()
                // Why nothing was sent to the cloud stays up until you've read it: see LocalOnlyPanel.
                if (state.local == null) ticket.editor.launch {
                    delay(1_400)
                    if (dictation === ticket) speech.reset()
                }
            }
            DictationState.Idle -> Unit
        }
    }

    private fun showLiveComposing(text: String) {
        val ic = currentInputConnection ?: return
        if (text.isBlank()) return
        // To be looked at first: until then it's only on the keyboard.
        if (tricks.proofs && !composingLive) { lastLiveText = text; return }
        if (!composingLive) {
            composingLive = true
            ic.beginBatchEdit()
            seamBefore = textBefore(24)
            seamAfter = ic.getTextAfterCursor(24, 0)?.toString().orEmpty()
            // Over something you'd selected, its own spaces will do.
            val over = !ic.getSelectedText(0).isNullOrEmpty()
            val before = seamBefore
            seamSpaced = !over && before.isNotEmpty() && !before.last().isWhitespace()
            if (seamSpaced) ic.commitText(" ", 1)
            ic.endBatchEdit()
        }
        lastLiveText = text
        ic.setComposingText(text, 1)
    }

    private fun clearLiveComposing() {
        if (!composingLive) return
        currentInputConnection?.setComposingText("", 1)
        currentInputConnection?.finishComposingText()
        composingLive = false
        lastLiveText = ""
    }

    /** What was either side of the cursor as you began to talk. */
    private var seamBefore = ""
    private var seamAfter = ""
    /** A space was put in ahead of what you're saying. */
    private var seamSpaced = false

    private fun commitVoice(raw: String, editor: EditorSession) {
        tricks.spoken(raw)?.let { (strip, word) ->
            // You were choosing, not dictating: as if it had never been said.
            if (composingLive) {
                clearLiveComposing()
                if (seamSpaced) currentInputConnection?.deleteSurroundingText(1, 0)
            }
            lastLiveText = ""
            return pickFrom(strip, word)
        }
        val held = tricks.heldKeys()
        if (tricks.proofs && !composingLive) {
            tricks.hold(raw, held)
            lastLiveText = ""
            return
        }
        insertDictation(raw, tricks.toned(raw, held, settings.tricks.tone))
    }

    /** [text] is what [raw], as you said it, came to. */
    internal fun insertDictation(raw: String, text: String) {
        val ic = currentInputConnection
        val item = yap.commitDictation(raw, YapDictationSource.KEYBOARD, copyToClipboard = false, keep = editor.mayKeep, formatted = text)
        val fits = if (composingLive) VoiceSeam.fit(text, seamBefore, seamAfter) else text
        learnText(fits)
        if (settings.tricks.tone == com.yapdictate.android.core.DictationTone.POLISHED) {
            tricks.polishInPlace(fits) { better ->
                item?.let { i -> yap.repository.updateDictation(i.id) { it.copy(formattedText = better, wordCount = com.yapdictate.android.core.YapDictationItem.countWords(better), polished = true) } }
            }
        } else if (settings.tricks.tone == com.yapdictate.android.core.DictationTone.CLEAN) offerPolish(item?.id, fits, editor)
        if (ic != null) {
            if (composingLive) {
                ic.setComposingText(fits, 1)
                ic.finishComposingText()
            } else {
                insertText(fits)
            }
            if (ic.getTextAfterCursor(1, 0)?.firstOrNull()?.let { it.isWhitespace() || it in ".,;:!?)" } != true) {
                ic.commitText(" ", 1)
                spaced(fits)
            }
        }
        composingLive = false
        lastLiveText = ""
        updateAutoShift()
    }

    /** Ask Gemini Nano to proofread what we just inserted; offer the result as a ✨ chip. */
    private fun offerPolish(dictationId: String?, text: String, editor: EditorSession) {
        if (dictationId == null || !editor.mayKeep || !yap.repository.settings.value.aiPolishDictations) return
        val pass = yap.repository.openCapture() ?: return
        if (!com.yapdictate.android.ai.YapNano.isReady || !editor.maySuggest) return
        editor.launch { editor ->
            val better = editor.still { com.yapdictate.android.ai.YapNano.polish(this@YapInputMethodService, text) } ?: return@launch
            if (!pass.isOpen || !textBefore(text.length + 1).endsWith(text + " ")) return@launch // user moved on
            pendingPolish = PendingPolish(dictationId, text, better)
            strip = SuggestionStrip(StripKind.Polish, listOf(Suggestion(better, emphasized = true)))
            yap.haptics.keyTick()
        }
    }

    // ---- helpers ----

    private fun updateAutoShift() {
        if (shift == ShiftState.Locked || emojiQuery != null) return
        val info = currentInputEditorInfo ?: return
        val ic = currentInputConnection ?: return
        val caps = info.inputType != InputType.TYPE_NULL && ic.getCursorCapsMode(info.inputType) != 0 ||
            noteInput != null && startsListItem(ic)
        shift = if (caps) ShiftState.Once else ShiftState.Off
    }

    /** Right after "• " or a box, where a sentence starts as much as on any other line. */
    private fun startsListItem(ic: InputConnection): Boolean {
        val line = ic.getTextBeforeCursor(6, 0)?.toString().orEmpty().substringAfterLast('\n')
        return NoteText.prefix(line, 0)?.length == line.length
    }
}
