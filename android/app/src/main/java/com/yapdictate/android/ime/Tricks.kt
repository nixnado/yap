package com.yapdictate.android.ime

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.DictationTone
import com.yapdictate.android.core.KeyboardTricks
import com.yapdictate.android.core.NoteStyle
import com.yapdictate.android.core.Trick
import com.yapdictate.android.core.YapDictationSource
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.core.YapSnippet
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.yap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Words that were written out for you, and how you'd typed them: one delete brings that back. */
internal class Rewritten(val typed: String, val written: String, val doubts: List<Doubt>, val trick: Trick)

/** A dictation held back for you to look at before it goes in. */
internal data class Proofing(val raw: String, val held: List<Pair<VoiceKey, IntRange>>, val tone: DictationTone, val text: String, val keep: Boolean, val working: Boolean = false)

/** What the space bar is moving through, while a finger is on it. */
internal data class LensView(val text: String, val at: Int, val gear: LensGear)

/** A message being answered on the Reply Pad. [across] goes from No to Yes, [up] from Brief to Warm. */
internal data class Replying(val message: String, val from: YapPerson?, val inChat: Boolean, val across: Int, val up: Int, val text: String, val written: Boolean = false)

/** Letters going in without anybody looking, until they're read all at once. */
internal class Blind(val centers: Map<Char, androidx.compose.ui.geometry.Offset>, val pitch: Float) {
    val taps = ArrayList<BlindTap>()
    val typed = StringBuilder()
}

/**
 * What the keyboard can do beyond typing. It works on the text through [ime], and only in fields
 * where words may be suggested: never in a password, nor where an app asks to be left alone.
 */
@Stable
internal class Tricks(private val ime: YapInputMethodService) {
    private val app get() = ime.yap
    private val on: KeyboardTricks get() = app.repository.settings.value.tricks
    private val ic get() = ime.currentInputConnection
    private val editor get() = ime.editor

    private fun did(trick: Trick) = app.did(trick)

    /** Another field: none of it was for this one. */
    fun leave() {
        selected = null
        swaps = emptyList()
        rewritten = null
        corrected.clear()
        blind = null
        // Said and never put anywhere: it's in your history, not gone.
        proof?.let { if (it.keep) app.repository.addDictation(it.raw, it.text, YapDictationSource.KEYBOARD) }
        proof = null
        lens = null
        reply = null
        taking.clear()
        polishing?.cancel()
        voiceEnds()
    }

    // ---------- what was deleted ----------

    private val taking = StringBuilder()

    fun took(text: CharSequence, first: Boolean = false) {
        if (first) taking.clear()
        if (taking.length < MOST_BACK) taking.insert(0, text)
    }

    /** The finger is off delete. More than a slip, and it can be had back. */
    fun offerBack() {
        val text = taking.toString()
        taking.clear()
        if (!on.undo || !editor.maySuggest || text.trim().length < LEAST_BACK) return
        ime.stand(SuggestionStrip(StripKind.Undo, listOf(Suggestion(text))))
    }

    fun putBack(text: String) {
        ic?.commitText(text, 1)
        app.haptics.play(YapHaptic.SPARKLE)
        did(Trick.UNDO)
    }

    // ---------- what's selected ----------

    var selected by mutableStateOf<String?>(null)
        private set
    private var selectedAt = 0
    /** What a single selected word could be instead. */
    var swaps by mutableStateOf<List<String>>(emptyList())
        private set
    private var swapping: Job? = null

    fun selection(from: Int, to: Int) {
        val text = if (from == to || !on.selectionTools || !editor.maySuggest || ime.scrubbing) null
        else ic?.getSelectedText(0)?.toString()?.takeIf { it.isNotBlank() && it.length <= MOST_SELECTED }
        selectedAt = minOf(from, to)
        if (text == selected) return
        selected = text
        swaps = emptyList()
        swapping?.cancel()
        val word = text?.trim()?.takeIf { w -> w.length > 1 && w.all { it.isLetter() || it == '\'' } } ?: return
        swapping = editor.launch { it.still { withContext(Dispatchers.Default) { YapWords.instead(word) } }.let { found -> if (selected == text) swaps = found } }
    }

    private fun replaceSelected(text: String) {
        val ic = ic ?: return
        ic.beginBatchEdit()
        ic.commitText(text, 1)
        ic.setSelection(selectedAt, selectedAt + text.length)
        ic.endBatchEdit()
        // As long as it was, it's in the same place, and Android has nothing to tell us.
        selected = text
    }

    fun use(tool: SelectionTool) {
        val text = selected ?: return
        app.haptics.lightClick()
        when (tool) {
            SelectionTool.CUT -> { ime.byHand(); ic?.performContextMenuAction(android.R.id.cut) }
            SelectionTool.COPY -> { ic?.performContextMenuAction(android.R.id.copy); app.haptics.play(YapHaptic.CLUNK) }
            SelectionTool.CASE -> replaceSelected(TypingFixes.nextCase(text))
            SelectionTool.BOLD -> ime.noteWritten?.toggle(NoteStyle.Bold) ?: TypingFixes.boldMark(ime.appName).let { replaceSelected(TypingFixes.wrapped(text, it)) }
            SelectionTool.LIST -> replaceSelected(TypingFixes.bulleted(text))
            SelectionTool.QUOTE -> replaceSelected(TypingFixes.wrapped(text, "“", "”"))
            SelectionTool.SAY -> ime.startVoice()
            SelectionTool.LATER -> { keepForLater(text); return }
        }
        did(Trick.SELECTION)
    }

    fun swap(word: String) {
        val text = selected ?: return
        app.haptics.lightClick()
        // The spaces you caught along with it stay.
        replaceSelected(text.replace(text.trim(), word))
        did(Trick.WORD_SWAP)
    }

    // ---------- for later ----------

    fun keepForLater(text: String) {
        val kept = app.writing.pocket.save(text)
        app.haptics.play(if (kept == null) YapHaptic.WOBBLE else YapHaptic.CLUNK)
        ime.say(if (kept != null) "Kept as “${kept.label}”. Type its first letters in any chat" else if (app.repository.settings.value.privacyLockEnabled) "Privacy Lock is on, so nothing is kept" else "Your pocket is full. Throw something out first")
    }

    /** The draft you're asking for by the first letters of its name, if a message starts with them. */
    fun draftFor(before: String): SuggestionStrip? {
        if (!on.pocket || before.length !in 2..12) return null
        val draft = app.writing.pocket.match(before) ?: return null
        return SuggestionStrip(StripKind.Draft, listOf(Suggestion(draft.text)), key = draft.id)
    }

    fun useDraft(id: String, typed: String) {
        val draft = app.writing.pocket.drafts.value.firstOrNull { it.id == id } ?: return
        val ic = ic ?: return
        ic.beginBatchEdit()
        ic.deleteSurroundingText(typed.length, 0)
        ic.commitText(draft.text, 1)
        ic.endBatchEdit()
        app.writing.pocket.remove(id)
        app.haptics.dictationLanded()
        did(Trick.POCKET)
    }

    // ---------- what it comes to ----------

    private var triggers = Triggers()
    private var triggersFor: List<YapSnippet>? = null

    /** [before] has to be all of the sum there may be: the end of a long one is another sum. The answer, or what a short word stands for: a date, or one of your snippets. */
    fun answerFor(before: String): SuggestionStrip? {
        if (!on.sums) return null
        // "12*9=108", or just the 108.
        Sums.answer(before)?.let { return SuggestionStrip(StripKind.Answer, listOf(Suggestion(it))) }
        val snippets = app.repository.settings.value.activeSnippets
        if (snippets != triggersFor) {
            triggersFor = snippets
            triggers = Triggers(snippets, hours24 = android.text.format.DateFormat.is24HourFormat(app))
        }
        val found = triggers.before(before) ?: return null
        return SuggestionStrip(StripKind.Answer, listOf(Suggestion(found.text)), key = found.typed)
    }

    /** [typed] goes for a trigger. A sum stays, with its answer after it. */
    fun useAnswer(typed: String, answer: String) {
        val ic = ic ?: return
        if (typed.isNotEmpty() && !ime.textBefore(typed.length).equals(typed, ignoreCase = true)) return
        ic.beginBatchEdit()
        if (typed.isNotEmpty()) ic.deleteSurroundingText(typed.length, 0)
        ic.commitText(answer, 1)
        ic.endBatchEdit()
        app.haptics.dictationLanded()
        did(Trick.SUMS)
    }

    // ---------- what you might say next ----------

    fun offerNext(after: String, chat: String?) {
        if (!on.followUps || !editor.maySuggest) return
        val next = app.writing.followUps.offer(after, chat).take(3)
        ime.lastMessage = after to chat
        if (next.isNotEmpty()) ime.stand(SuggestionStrip(StripKind.FollowUp, next.map { Suggestion(it) }))
    }

    /** Suggestions a sentence at a time, instead of a word. A swipe along the bar changes over. */
    var bySentence by mutableStateOf(false)
        private set

    fun swapSentences() {
        if (!on.sentences) return
        bySentence = !bySentence
        app.haptics.play(YapHaptic.THOCK)
        ime.refreshSuggestions()
    }

    fun sentences(before: String): SuggestionStrip? {
        // An empty field has the tools to show.
        if (!bySentence || !on.sentences || before.isBlank()) return null
        val found = app.writing.sentences.finish(before)
        // None: it says so, rather than going back to words by itself.
        return SuggestionStrip(StripKind.Sentence, found.map { Suggestion(it) })
    }

    // ---------- written out ----------

    var rewritten: Rewritten? = null
        private set
    /** What autocorrect made of your words, in the order you typed them: "snd" was short for something, not a slip. */
    private val corrected = ArrayList<Pair<String, String>>()

    fun autocorrected(typed: String, became: String) {
        corrected += typed to became
        if (corrected.size > 60) corrected.removeAt(0)
    }

    /** [text] as your fingers had it. */
    private fun asTyped(text: String): String {
        val left = ArrayDeque(corrected)
        // From the end, where the latest ones are.
        return text.split(' ').asReversed().map { word ->
            val i = left.indexOfLast { it.second == word }
            if (i < 0) word else left[i].first.also { while (left.size > i) left.removeLast() }
        }.asReversed().joinToString(" ")
    }

    private fun rewrite(typed: String, written: String, doubts: List<Doubt>, trick: Trick) {
        val ic = ic ?: return
        ic.beginBatchEdit()
        ic.finishComposingText()
        ic.deleteSurroundingText(typed.length, 0)
        ic.commitText("$written ", 1)
        ic.endBatchEdit()
        ime.spaced(written)
        rewritten = Rewritten(typed, "$written ", doubts, trick)
        ime.stand(SuggestionStrip(StripKind.Written, doubts.map { d -> Suggestion(written.substring(d.start, d.end)) }))
        app.haptics.dictationLanded()
        did(trick)
    }

    /** One delete, straight after. */
    fun unwrite(): Boolean {
        val last = rewritten ?: return false
        rewritten = null
        if (ime.textBefore(last.written.length) != last.written) return false
        val ic = ic ?: return false
        ic.beginBatchEdit()
        ic.deleteSurroundingText(last.written.length, 0)
        ic.commitText(last.typed, 1)
        ic.endBatchEdit()
        app.haptics.play(YapHaptic.UNDO)
        return true
    }

    fun typedOn() { rewritten = null }

    /** The next thing doubt number [i] could be. */
    fun nextReading(i: Int) {
        val last = rewritten ?: return
        val d = last.doubts.getOrNull(i) ?: return
        val now = last.written.substring(d.start, d.end)
        // Round and round, with what you'd typed yourself among them.
        val readings = (d.others + if (d.typed.equals(now, ignoreCase = true) || d.typed in d.others) emptyList() else listOf(d.typed))
        val other = readings.firstOrNull() ?: return
        val ic = ic ?: return
        if (ime.textBefore(last.written.length) != last.written) return
        val written = last.written.replaceRange(d.start, d.end, other)
        val moved = other.length - now.length
        val doubts = last.doubts.mapIndexed { n, it ->
            if (n == i) it.copy(end = it.end + moved, others = readings.drop(1) + now) else if (it.start > d.start) it.copy(start = it.start + moved, end = it.end + moved) else it
        }
        ic.beginBatchEdit()
        ic.deleteSurroundingText(last.written.length, 0)
        ic.commitText(written, 1)
        ic.endBatchEdit()
        ime.spaced(written.trimEnd())
        rewritten = Rewritten(last.typed, written, doubts, last.trick)
        app.haptics.play(YapHaptic.DETENT)
        ime.stand(SuggestionStrip(StripKind.Written, doubts.map { Suggestion(written.substring(it.start, it.end)) }))
    }

    /** A flick up on space: what you've typed short since the last full stop, written out. */
    fun writeOut(): Boolean {
        if (!on.shorthand || !editor.maySuggest || blind != null) return false
        val before = ime.textBefore(MOST_SHORT)
        // Where the last sentence ended: a mark in the middle of "notes.txt" is nothing of the kind.
        val end = before.indices.lastOrNull { i -> before[i] == '\n' || before[i] in ".!?" && before.getOrNull(i + 1)?.isWhitespace() == true && i + 1 < before.trimEnd().length } ?: -1
        val typed = before.substring(end + 1).trimStart()
        if (typed.isBlank()) return false
        val short = asTyped(typed.trimEnd())
        editor.launch { editor ->
            val found = editor.still { withContext(Dispatchers.Default) { YapWords.shorthand()?.expand(short) } }
            if (ime.textBefore(typed.length) != typed) return@launch
            if (found == null || found.text == typed.trimEnd()) return@launch app.haptics.play(YapHaptic.WOBBLE)
            rewrite(typed, found.text, found.doubts, Trick.SHORTHAND)
        }
        return true
    }

    // ---------- without looking ----------

    var blind by mutableStateOf<Blind?>(null)
        private set

    fun toggleBlind(centers: Map<Char, androidx.compose.ui.geometry.Offset>, pitch: Float) {
        if (blind != null) return readBlind(goOn = false)
        if (!on.blindBurst || !editor.maySuggest) return
        blind = Blind(centers, pitch)
        app.haptics.play(YapHaptic.THOCK)
        ime.refreshSuggestions()
    }

    fun blindTap(at: androidx.compose.ui.geometry.Offset, letter: Char) {
        blind?.run { taps += BlindTap(at.x, at.y); typed.append(letter) }
    }

    fun blindSpace() {
        blind?.run { taps += BlindTap(spaceAt.x, spaceAt.y, space = true); typed.append(' ') }
    }

    /** Where the finger was: a letter that hit the space bar looks like one from here. */
    var spaceAt = androidx.compose.ui.geometry.Offset.Zero

    fun blindDelete() {
        blind?.run { if (taps.isNotEmpty()) taps.removeAt(taps.lastIndex); if (typed.isNotEmpty()) typed.deleteCharAt(typed.lastIndex) }
    }

    /** Reads everything tapped so far as one sentence. [then] is the mark that ended it. */
    fun readBlind(goOn: Boolean, then: String = "") {
        val run = blind ?: return
        blind = if (goOn) Blind(run.centers, run.pitch) else null
        if (!goOn) app.haptics.play(YapHaptic.THOCK)
        val typed = run.typed.toString()
        if (typed.isBlank()) { if (then.isNotEmpty()) ic?.commitText(then, 1); return ime.refreshSuggestions() }
        editor.launch { editor ->
            val words = editor.still { withContext(Dispatchers.Default) { YapWords.blind()?.read(run.taps, run.centers, run.pitch) } }.orEmpty()
            // The app's own idea of capitals comes with the first letter, and stays.
            val shown = ime.textBefore(typed.length)
            if (words.isEmpty() || !shown.equals(typed, ignoreCase = true)) return@launch app.haptics.play(YapHaptic.WOBBLE)
            var at = 0
            val doubts = ArrayList<Doubt>()
            val text = StringBuilder()
            words.forEachIndexed { i, w ->
                val word = if (i == 0 && shown.firstOrNull { it.isLetter() }?.isUpperCase() == true) w.text.replaceFirstChar(Char::uppercaseChar) else w.text
                if (i > 0) text.append(' ')
                at = text.length
                text.append(word)
                if (w.sure < SURE && w.others.isNotEmpty()) doubts += Doubt(at, text.length, word, w.others)
            }
            rewrite(shown, text.toString() + then, doubts, Trick.BLIND)
            // Your fingers can tell how many to look at, since you can't.
            repeat(minOf(doubts.size, 4)) { delay(110); app.haptics.play(YapHaptic.DETENT) }
        }
    }

    // ---------- talking ----------

    /** The key that's down while you talk. */
    var voiceKey by mutableStateOf<VoiceKey?>(null)
        private set
    private var keyFrom = 0
    private val held = ArrayList<Pair<VoiceKey, IntRange>>()
    private var marking: Job? = null
    /** What was on offer as you started talking, to be picked by saying it. */
    var offered by mutableStateOf<SuggestionStrip?>(null)
        private set

    fun voiceBegins(strip: SuggestionStrip?) {
        voiceEnds()
        offered = strip?.takeIf { on.speakToPick && it.kind in PICKABLE && it.slots.count { s -> s != null } > 1 }
    }

    private fun voiceEnds() {
        marking?.cancel()
        voiceKey = null
        held.clear()
        offered = null
    }

    private fun heard(): Int = ime.heardSoFar.trim().let { if (it.isEmpty()) 0 else it.split(Regex("\\s+")).size }

    fun holdVoiceKey(key: VoiceKey) {
        voiceKey = key
        app.haptics.play(YapHaptic.THOCK)
        keyFrom = heard()
        marking?.cancel()
        // Words turn up a moment after they're said: those just before the key went down aren't meant.
        marking = editor.launch { delay(BEHIND_MS); if (voiceKey == key) keyFrom = maxOf(keyFrom, heard()) }
    }

    fun liftVoiceKey() {
        val key = voiceKey ?: return
        voiceKey = null
        app.haptics.keyTick()
        val from = keyFrom
        val open = key to from..Int.MAX_VALUE
        held += open
        marking?.cancel()
        // And the last ones said with it down are still on their way.
        marking = editor.launch {
            delay(BEHIND_MS * 2)
            val i = held.indexOf(open)
            if (i >= 0) held[i] = key to (from until maxOf(heard(), from + 1))
        }
    }

    /** Which key did what to which words, now that it's all been said. */
    fun heldKeys(): List<Pair<VoiceKey, IntRange>> {
        voiceKey?.let { held += it to keyFrom..Int.MAX_VALUE }
        voiceKey = null
        marking?.cancel()
        return held.toList().also { if (it.isNotEmpty()) did(Trick.VOICE_KEYS) }
    }

    /** The suggestion you asked for by name, or by its place. Null if you were just talking. */
    fun spoken(heard: String): Pair<SuggestionStrip, Suggestion>? {
        val strip = offered ?: return null
        offered = null
        val slots = strip.slots.filterNotNull()
        val i = VoiceWords.picked(heard, slots.map { it.text }) ?: return null
        did(Trick.SPEAK_TO_PICK)
        return strip to slots[i]
    }

    /** What [raw] comes to in [tone]. Polishing takes longer, and starts from the clean one. */
    fun toned(raw: String, held: List<Pair<VoiceKey, IntRange>>, tone: DictationTone): String {
        val said = VoiceWords.apply(raw, held) { name -> emojiNamed(name) }
        return when (tone) {
            DictationTone.VERBATIM -> said.trim()
            DictationTone.CLEAN, DictationTone.POLISHED -> if (held.any { it.first == VoiceKey.CODE }) said.trim() else app.repository.formatDictation(said)
            DictationTone.BULLETS -> TypingFixes.asList(app.repository.formatDictation(said))
        }
    }

    private fun emojiNamed(name: String): String? {
        if (name.length < 3) return null
        val found = EmojiCatalog.shared.value?.search(name, EmojiHistory.recent, limit = 1)?.firstOrNull() ?: return null
        return found.inTone(EmojiHistory.tone).takeIf { name in found.phrases.take(found.names) }
    }

    /** Nano's version goes in over the clean one once it's there, unless you've gone on. */
    fun polishInPlace(text: String, then: (String) -> Unit) {
        editor.launch { editor ->
            val better = editor.still { YapNano.polish(ime, text) } ?: return@launch
            if (ime.textBefore(text.length + 1) != "$text ") return@launch
            val ic = ic ?: return@launch
            ic.beginBatchEdit()
            ic.deleteSurroundingText(text.length + 1, 0)
            ic.commitText("$better ", 1)
            ic.endBatchEdit()
            ime.spaced(better)
            rewritten = Rewritten("$text ", "$better ", emptyList(), Trick.TONE)
            app.haptics.play(YapHaptic.SPARKLE)
            did(Trick.TONE)
            then(better)
        }
    }

    // ---------- looked at first ----------

    var proof by mutableStateOf<Proofing?>(null)
        private set
    private var polishing: Job? = null

    val proofs: Boolean get() = on.proofStrip && editor.maySuggest

    fun hold(raw: String, held: List<Pair<VoiceKey, IntRange>>) {
        proof = Proofing(raw, held, on.tone, toned(raw, held, on.tone), keep = editor.mayKeep)
        app.haptics.dictationLanded()
        if (on.tone == DictationTone.POLISHED) polishProof()
    }

    fun proofTone(tone: DictationTone) {
        val now = proof ?: return
        if (tone == now.tone) return
        polishing?.cancel()
        proof = now.copy(tone = tone, text = toned(now.raw, now.held, tone), working = false)
        app.repository.updateSettings { it.copy(tricks = it.tricks.copy(tone = tone)) }
        did(Trick.TONE)
        if (tone == DictationTone.POLISHED) polishProof()
    }

    private fun polishProof() {
        val now = proof ?: return
        if (!YapNano.isReady) return
        proof = now.copy(working = true)
        polishing = editor.launch { editor ->
            val better = editor.still { YapNano.polish(ime, now.text) }
            proof = proof?.takeIf { it.tone == DictationTone.POLISHED }?.let { it.copy(text = better ?: it.text, working = false) } ?: proof
        }
    }

    fun insertProof() {
        val now = proof ?: return
        proof = null
        polishing?.cancel()
        ime.insertDictation(now.raw, now.text)
        did(Trick.PROOF)
    }

    fun dropProof() {
        proof = null
        polishing?.cancel()
        app.haptics.play(YapHaptic.UNDO)
    }

    fun proofForLater() {
        val now = proof ?: return
        proof = null
        polishing?.cancel()
        keepForLater(now.text)
    }

    // ---------- answering ----------

    var reply by mutableStateOf<Replying?>(null)
        private set
    private var wording: Job? = null

    fun answer(message: String, from: YapPerson?, inChat: Boolean) {
        app.haptics.play(YapHaptic.THOCK)
        reply = Replying(message, from, inChat, across = 1, up = 1, text = StanceReplies.reply(message, 1, 1))
    }

    /** The finger is over another place on the pad. */
    fun stance(across: Int, up: Int) {
        val now = reply ?: return
        if (now.across == across && now.up == up) return
        app.haptics.play(YapHaptic.DETENT)
        reply = now.copy(across = across, up = up, text = StanceReplies.reply(now.message, across, up), written = false)
        wording?.cancel()
    }

    /** It has settled. Nano may know a better way to put it; what's there already stands until then. */
    fun settle() {
        val now = reply ?: return
        did(Trick.REPLY_PAD)
        wording?.cancel()
        if (YapNano.isReady) wording = editor.launch { editor ->
            val better = editor.still { YapNano.reply(now.message, StanceReplies.name(now.across, now.up)) } ?: return@launch
            reply?.takeIf { it.across == now.across && it.up == now.up && it.message == now.message }?.let {
                reply = it.copy(text = better, written = true)
                app.haptics.keyTick()
            }
        }
    }

    fun useReply() {
        val now = reply ?: return
        closeReply()
        ime.takeReply(now)
    }

    fun closeReply() {
        wording?.cancel()
        reply = null
    }

    // ---------- the space bar's lens ----------

    var lens by mutableStateOf<LensView?>(null)
        private set
    /** Where [LensView.text] begins in the field. */
    private var lensFrom = 0
    private var lensSteps = 0

    fun lensOpens() {
        lens = null
        lensSteps = 0
        if (!on.spaceLens || ime.field.isPassword || ime.emojiQuery != null) return
        val ic = ic ?: return
        val before = ic.getTextBeforeCursor(LENS_REACH, 0)?.toString().orEmpty()
        val after = ic.getTextAfterCursor(LENS_REACH, 0)?.toString().orEmpty()
        val at = ime.cursorNow()
        if (before.isEmpty() && after.isEmpty() || at < before.length) return
        lensFrom = at - before.length
        lens = LensView(before + after, before.length, LensGear.LETTER)
    }

    /** [steps] along from where the finger came down, and [up] px over it. True if the cursor moved. */
    fun lensMoves(steps: Int, up: Float, dp: Float): Boolean {
        val now = lens ?: return false
        val gear = LensSteps.gear(up, dp, now.gear)
        // Longer strides take a longer way to go, or a sentence would fly by.
        val stride = if (gear == LensGear.LETTER) 1 else 3
        val to = LensSteps.move(now.text, now.at, (steps - lensSteps) / stride, gear)
        if ((steps - lensSteps) / stride != 0) lensSteps = steps - (steps - lensSteps) % stride
        if (gear != now.gear) app.haptics.play(YapHaptic.THOCK)
        if (gear != now.gear || to != now.at) lens = now.copy(at = to, gear = gear)
        if (to == now.at) return false
        ime.moveTo(lensFrom + to)
        return true
    }

    fun lensCloses() {
        if (lens != null) did(Trick.LENS)
        lens = null
    }

    private companion object {
        const val LEAST_BACK = 3
        const val MOST_BACK = 4_000
        const val MOST_SELECTED = 4_000
        const val MOST_SHORT = 400
        const val LENS_REACH = 1_500
        /** Under this, a word read blind is one to look at. */
        const val SURE = 0.6f
        /** About how far behind your voice the words are. */
        const val BEHIND_MS = 300L
        val PICKABLE = setOf(StripKind.Glide, StripKind.Completion, StripKind.Prediction)
    }
}

/** What can be done to words you've selected. */
internal enum class SelectionTool(val label: String) {
    CUT("Cut"), COPY("Copy"), CASE("Change case"), BOLD("Bold"), LIST("List"), QUOTE("Quote"), SAY("Say it again"), LATER("Keep for later"),
}

/** How spoken words meet what's already around them. */
internal object VoiceSeam {
    /** [text] made to fit between [before] and [after]: small in the middle of a sentence, and without a full stop there. */
    fun fit(text: String, before: String, after: String): String {
        val behind = before.trimEnd(' ')
        val mid = behind.isNotEmpty() && behind.last() !in ".!?\n:•☐☑“\""
        val onwards = after.trimStart(' ').firstOrNull()
        var out = text
        if (onwards != null && (onwards.isLowerCase() || onwards in ",.;:!?)") && out.endsWith(".") && !out.endsWith("..")) out = out.dropLast(1)
        // "I" and names keep their capitals: only a word that is known small gives it up.
        if (mid && onwards != null) out = out.replaceFirstChar { c -> if (isSmall(out)) c.lowercaseChar() else c }
        return out
    }

    private fun isSmall(text: String): Boolean {
        val word = text.takeWhile { it.isLetter() || it == '\'' }
        return word.length > 1 && word.drop(1).none { it.isUpperCase() } && !word.startsWith("I'") && YapWords.isCommon(word)
    }
}
