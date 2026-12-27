package com.yapdictate.android.core

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.concurrent.Executors

/**
 * Shared local JSON repository accessed directly by the main Compose app, YapKeyboard IME,
 * Ambient foreground service, and Glance widgets — all running inside one process on Android!
 *
 * The keyboard and the app write from the main thread while a sync with the Mac is merged on
 * another. Every change is read, made and written to disk under one [lock], so none is lost to
 * another made at the same moment, and what's on disk is what was changed last.
 */
class YapRepository internal constructor(private val dir: File, private val now: () -> Long = System::currentTimeMillis) {

    constructor(context: Context) : this(File(context.applicationContext.filesDir, "yap_store"))

    init { dir.mkdirs() }

    /** Held for every change. Reentrant, so one change may be part of another. */
    private val lock = Any()
    private val json = Json {
        prettyPrint = false
        ignoreUnknownKeys = true
        // An unknown theme or mode falls back to its default instead of discarding every setting.
        coerceInputValues = true
        encodeDefaults = true
    }

    private val historyFile = File(dir, "history.json")
    private val turnsFile = File(dir, "turns.json")
    /** What a Mac heard has a file of its own: it only changes with a sync, and gets long. */
    private val macTurnsFile = File(dir, "turns.mac.json")
    private val bookmarksFile = File(dir, "bookmarks.json")
    private val forgottenFile = File(dir, "forgotten.json")
    private val daysFile = File(dir, "days.json")
    private val turnsWriter = Executors.newSingleThreadExecutor { Thread(it, "yap-turns").apply { isDaemon = true } }
    private val settingsFile = File(dir, "settings.json")
    /** The settings as they were last read, for the day the file itself can't be. */
    private val settingsCopy = File(dir, "settings.last.json")
    /** There while Privacy Lock is on. It takes no room, so it's made even when the phone is too full to save a setting. */
    private val lockMark = File(dir, "locked")
    private val syncFile = File(dir, "sync.json")
    private val clipboardFile = File(dir, "clipboard.json")

    private val _history = MutableStateFlow(readJson<List<YapDictationItem>>(historyFile) ?: emptyList())
    val history: StateFlow<List<YapDictationItem>> = _history.asStateFlow()

    private val _days = MutableStateFlow(readJson<List<DayCount>>(daysFile) ?: Rhythm.of(_history.value))
    /** How much you said each day, for longer than what you said is kept. */
    val days: StateFlow<List<DayCount>> = _days.asStateFlow()

    private val _clipboardHistory = MutableStateFlow(readJson<List<YapClipboardItem>>(clipboardFile) ?: emptyList())
    val clipboardHistory: StateFlow<List<YapClipboardItem>> = _clipboardHistory.asStateFlow()

    private val _turns = MutableStateFlow((readJson<List<YapTranscriptTurn>>(turnsFile) ?: emptyList()).map { it.withOrigin() })
    /** Everything that was heard, by this phone and by a Mac. */
    val turns: StateFlow<List<YapTranscriptTurn>> = _turns.asStateFlow()
    /** The people you've linked to their voices. */
    val who = MutableStateFlow(WhoSaid())
    /** The same, by the names you know people by, and which of it is there twice. Only worked out while somebody looks. Until it is, it's what this phone heard. */
    val heard: StateFlow<Overheard> = combine(_turns.map { OneRoom.of(it) }, who) { heard, who -> who.named(heard) }
        .stateIn(CoroutineScope(SupervisorJob() + Dispatchers.Default), SharingStarted.WhileSubscribed(5_000), Overheard(_turns.value.filterNot { it.mac }))

    private val _bookmarks = MutableStateFlow(readJson<List<YapMomentBookmark>>(bookmarksFile) ?: emptyList())
    val bookmarks: StateFlow<List<YapMomentBookmark>> = _bookmarks.asStateFlow()

    private val _forgotten = MutableStateFlow(readJson<List<ForgottenSpan>>(forgottenFile) ?: emptyList())

    // Too long to have the keyboard wait for. Whatever is written comes after it, on the same thread.
    init {
        turnsWriter.execute {
            val mac = readJson<List<YapTranscriptTurn>>(macTurnsFile) ?: return@execute
            synchronized(lock) {
                macWritten = mac
                val here = _turns.value.map { it.id }.toHashSet()
                _turns.value = kept(_turns.value + mac.filter { it.id !in here })
            }
        }
    }

    private val _lockedItself = MutableStateFlow(false)
    /** The settings couldn't be read, so there's no telling whether Privacy Lock was on. It is, until you turn it off. */
    val lockedItself: StateFlow<Boolean> = _lockedItself.asStateFlow()

    private val _settings = MutableStateFlow(openSettings())
    val settings: StateFlow<YapSettings> = _settings.asStateFlow()

    private fun openSettings(): YapSettings {
        // Never saved is not the same as lost: a new Yap has neither file.
        val saved = if (settingsFile.exists() || settingsCopy.exists()) readJson<YapSettings>(settingsFile) else YapSettings()
        if (saved != null) {
            if (settingsFile.exists()) runCatching { settingsFile.copyTo(settingsCopy, overwrite = true) }
            _lockedItself.value = lockMark.length() > 0
            return if (lockMark.exists()) saved.copy(privacyLockEnabled = true) else saved
        }
        _lockedItself.value = true
        // Something in it, so that this is still known once the settings have been saved again.
        runCatching { lockMark.writeText("unreadable") }
        return (readJson<YapSettings>(settingsCopy) ?: YapSettings()).copy(privacyLockEnabled = true)
    }

    private val _syncState = MutableStateFlow(readJson<YapSyncState>(syncFile) ?: YapSyncState())
    val syncState: StateFlow<YapSyncState> = _syncState.asStateFlow()

    // What ran out, or shouldn't have been kept by an earlier version, goes before anyone sees it.
    init { purgeClipboard(alsoSecrets = true) }

    private val _isAmbientListening = MutableStateFlow(false)
    val isAmbientListening: StateFlow<Boolean> = _isAmbientListening.asStateFlow()

    private val _ambientHold = MutableStateFlow<Hold?>(null)
    /** Why the microphone is off while capture is on, or null while it's hearing things. */
    val ambientHold: StateFlow<Hold?> = _ambientHold.asStateFlow()

    fun setAmbientHold(hold: Hold?) {
        _ambientHold.value = hold
    }

    private val _activeMeetingStartedAt = MutableStateFlow<Long?>(null)
    val activeMeetingStartedAt: StateFlow<Long?> = _activeMeetingStartedAt.asStateFlow()

    private val _ambientLiveText = MutableStateFlow("")
    val ambientLiveText: StateFlow<String> = _ambientLiveText.asStateFlow()

    private val _ambientAudioLevel = MutableStateFlow(0f)
    val ambientAudioLevel: StateFlow<Float> = _ambientAudioLevel.asStateFlow()

    /** How often Privacy Lock has been turned on: a capture from before the last time is over for good. */
    private var timesLocked = 0L

    /** Permission to capture from here on, or null while Privacy Lock is on. */
    fun openCapture(): CapturePass? = synchronized(lock) {
        val since = timesLocked
        if (_settings.value.privacyLockEnabled) null
        else CapturePass(lock) { !_settings.value.privacyLockEnabled && timesLocked == since }
    }

    /** You're in a meeting right now, and Privacy Lock is off: the only time another phone is told anything. */
    val isMeetingOpen: Boolean
        get() = _isAmbientListening.value && _activeMeetingStartedAt.value != null && !_settings.value.privacyLockEnabled

    private val _ambientSince = MutableStateFlow<Long?>(null)
    /** When it began listening, or null while it isn't. */
    val ambientSince: StateFlow<Long?> = _ambientSince.asStateFlow()

    fun setAmbientState(listening: Boolean, meetingStartedAt: Long? = _activeMeetingStartedAt.value) {
        if (listening != _isAmbientListening.value) _ambientSince.value = if (listening) now() else null
        _isAmbientListening.value = listening
        _activeMeetingStartedAt.value = meetingStartedAt
    }

    fun updateAmbientLive(partial: String, level: Float) {
        _ambientLiveText.value = partial
        _ambientAudioLevel.value = level
    }

    fun formatDictation(raw: String): String {
        val s = _settings.value
        return YapTextFormatter.format(
            rawText = raw,
            config = s.formatting,
            vocabulary = s.activeVocabulary,
            snippets = s.activeSnippets
        )
    }

    fun addDictation(rawText: String, formattedText: String, source: YapDictationSource): YapDictationItem {
        val item = YapDictationItem(
            formattedText = formattedText,
            rawText = rawText,
            source = source
        )
        _history.change(historyFile) { (listOf(item) + it).take(200) }
        _days.change(daysFile) { Rhythm.add(it, Rhythm.dayOf(now()), item.wordCount) }
        return item
    }

    fun updateDictation(id: String, transform: (YapDictationItem) -> YapDictationItem): YapDictationItem? {
        var updatedItem: YapDictationItem? = null
        _history.change(historyFile) { items ->
            items.map { if (it.id == id) transform(it).also { n -> updatedItem = n } else it }
        }
        return updatedItem
    }

    fun deleteDictation(id: String) = synchronized(lock) {
        // Noted first: a sync that comes in next must not bring it back.
        updateSyncState { it.copy(deletedDictationIds = (it.deletedDictationIds + id).distinct().takeLast(500)) }
        _history.change(historyFile) { items -> items.filterNot { it.id == id } }
        Unit
    }

    /** Every one of them, and none comes back with a sync. How much you said each day goes as well. */
    fun clearHistory() = synchronized(lock) {
        updateSyncState { it.copy(deletedDictationIds = (it.deletedDictationIds + _history.value.map { d -> d.id }).distinct().takeLast(500)) }
        _history.change(historyFile) { emptyList() }
        _days.change(daysFile) { emptyList() }
        Unit
    }

    fun restoreDictation(item: YapDictationItem): Unit = synchronized(lock) {
        if (_history.value.any { it.id == item.id }) return
        _history.change(historyFile) { items -> (items + item).sortedByDescending { it.createdAtMillis }.take(200) }

        if (item.id in _syncState.value.deletedDictationIds) {
            updateSyncState { it.copy(deletedDictationIds = it.deletedDictationIds - item.id) }
        }
    }

    /**
     * Keep [rawText], copied at [copiedAt], in clipboard history. Null if it isn't something to
     * keep: a code, a card number or a password (see [ClipSecrets]), or a copy whose time is up.
     */
    fun recordClipboard(rawText: String, copiedAt: Long = now()): YapClipboardItem? {
        val text = rawText.trim()
        if (text.isEmpty() || text.length > 4_000 || ClipSecrets.isSecret(text)) return null
        return synchronized(lock) {
            val clips = _clipboardHistory.value
            val existing = clips.firstOrNull { it.text == text }
            val item = existing?.copy(createdAtMillis = maxOf(existing.createdAtMillis, copiedAt)) ?: YapClipboardItem(text = text, createdAtMillis = copiedAt)
            val kept = (listOf(item) + clips.filterNot { it.text == text }).filterNot { isOver(it) }
            setClipboard(kept.filter { it.pinned } + kept.filterNot { it.pinned }.sortedByDescending { it.createdAtMillis }.take(24))
            item.takeIf { it in kept }
        }
    }

    /**
     * The pin was all that kept an old clip, or one that Yap wouldn't keep today. Without it, it's
     * judged like any other, by when it was copied: over its time or a secret, and it's gone.
     */
    fun togglePinClipboard(id: String) = changeClipboard { clips ->
        clips.mapNotNull { clip ->
            when {
                clip.id != id -> clip
                !clip.pinned -> clip.copy(pinned = true)
                ClipSecrets.isSecret(clip.text) -> null
                else -> clip.copy(pinned = false)
            }
        }
    }

    fun deleteClipboard(id: String) = changeClipboard { clips -> clips.filterNot { it.id == id } }

    fun clearUnpinnedClipboard() = changeClipboard { clips -> clips.filter { it.pinned } }

    /** Pinned clips too. */
    fun clearClipboard() = changeClipboard { emptyList() }

    /** Takes what has run out off the disk. Cheap when there's nothing to do. */
    fun purgeClipboard() = purgeClipboard(alsoSecrets = false)

    private fun purgeClipboard(alsoSecrets: Boolean): Unit = synchronized(lock) {
        val clips = _clipboardHistory.value
        // One you pinned yourself is yours to keep or clear.
        val kept = clips.filterNot { isOver(it) || alsoSecrets && !it.pinned && ClipSecrets.isSecret(it.text) }
        if (kept.size != clips.size) setClipboard(kept)
    }

    private fun isOver(clip: YapClipboardItem): Boolean {
        val s = _settings.value
        if (clip.pinned && !s.clipboardPinsExpire) return false
        val age = now() - clip.createdAtMillis
        // From the future means the clock was wrong, and its real age can't be told.
        return age >= s.clipboardKeep.millis || age < -CLOCK_SLACK_MS
    }

    private fun changeClipboard(transform: (List<YapClipboardItem>) -> List<YapClipboardItem>): Unit = synchronized(lock) {
        setClipboard(transform(_clipboardHistory.value).filterNot { isOver(it) })
    }

    private fun setClipboard(clips: List<YapClipboardItem>) {
        _clipboardHistory.change(clipboardFile) {
            clips.sortedWith(compareByDescending<YapClipboardItem> { it.pinned }.thenByDescending { it.createdAtMillis })
        }
    }

    fun addTurn(
        text: String,
        speaker: String = "You",
        source: YapTurnSource = if (_activeMeetingStartedAt.value != null) YapTurnSource.MEETING else YapTurnSource.AMBIENT,
        tags: List<YapSoundTag> = inferTags(text),
        timestampMillis: Long = System.currentTimeMillis(),
        speakerKey: String? = null,
    ): YapTranscriptTurn {
        val turn = YapTranscriptTurn(
            speaker = speaker,
            text = text,
            source = source,
            soundTags = tags,
            timestampMillis = timestampMillis,
            speakerKey = speakerKey,
        )
        changeTurns { turns -> kept(turns + turn) }
        return turn
    }

    fun updateTurn(id: String, transform: (YapTranscriptTurn) -> YapTranscriptTurn) {
        changeTurns { turns -> turns.map { if (it.id == id) transform(it) else it } }
    }

    fun addBookmark(note: String = "", now: Long = System.currentTimeMillis()): YapMomentBookmark {
        val meetingStart = _activeMeetingStartedAt.value
        val offsetSec = if (meetingStart != null) ((now - meetingStart) / 1000L).toInt().coerceAtLeast(0) else 0
        val source = if (meetingStart != null) YapTurnSource.MEETING else YapTurnSource.AMBIENT
        val bm = YapMomentBookmark(
            timestampMillis = now,
            offsetSeconds = offsetSec,
            source = source,
            note = note
        )
        _bookmarks.change(bookmarksFile) { (it + bm).takeLast(200) }
        return bm
    }

    /** Rename a voice everywhere it appears (by cluster key, or by its old label for older turns). */
    fun renameSpeaker(key: String?, oldName: String, newName: String) {
        changeTurns { turns ->
            turns.map { if ((key != null && it.speakerKey == key) || (key == null && it.speaker == oldName)) it.copy(speaker = newName) else it }
        }
    }

    /** These lines are [name]'s, or [person]'s if they're in People, and then keep what they were called. Nothing is learned from it: a Mac's voices are for the Mac to know. */
    fun renameLines(ids: Set<String>, name: String, person: String? = null) = changeTurns { turns -> turns.map { if (it.id in ids) it.copy(speaker = if (person == null) name else it.speaker, person = person) else it } }

    /** [other] is [person] now, or nobody you know if that's null. */
    fun movePerson(other: String, person: String?) {
        if (_turns.value.any { it.person == other }) changeTurns { turns -> turns.map { if (it.person == other) it.copy(person = person) else it } }
    }

    /** Two voice clusters turned out to be one person: relabel the absorbed one's turns. */
    fun mergeSpeakers(fromKeys: List<String>, toKey: String, toName: String) {
        if (fromKeys.isEmpty()) return
        val keys = fromKeys.toSet()
        changeTurns { turns ->
            turns.map { if (it.speakerKey in keys || it.speakerKey == toKey) it.copy(speakerKey = toKey, speaker = toName) else it }
        }
    }

    /** Everything that was heard is forgotten, and what a Mac heard up to now doesn't come back with a sync. */
    fun clearTimeline() = forgetTalk(0, maxOf(now(), _turns.value.maxOfOrNull { it.timestampMillis } ?: 0, _bookmarks.value.maxOfOrNull { it.timestampMillis } ?: 0))

    /** Forgets what was said and marked between these two moments. Off the disk too, by the time it returns. */
    fun forgetTalk(fromMillis: Long, toMillis: Long) {
        // Yap may only just have started, with a Mac's lines still to come from the disk.
        flushTurns()
        synchronized(lock) {
            _forgotten.change(forgottenFile) { spans ->
                // One that covers others takes their place.
                (spans.filterNot { it.from >= fromMillis && it.to <= toMillis } + ForgottenSpan(fromMillis, toMillis)).takeLast(200)
            }
            changeTurns { turns -> turns.filterNot { it.timestampMillis in fromMillis..toMillis } }
            _bookmarks.change(bookmarksFile) { marks -> marks.filterNot { it.timestampMillis in fromMillis..toMillis } }
        }
        flushTurns()
    }

    /**
     * Forgets one talk, with every copy of it, and nothing else that was said meanwhile somewhere else.
     * What a Mac hasn't sent of that time yet won't come any more. Off the disk too, by the time it returns.
     */
    fun forgetTalk(talk: Talk) {
        flushTurns()
        synchronized(lock) {
            val ids = (talk.lines + talk.copies).map { it.id }.toHashSet()
            val from = (talk.lines + talk.copies).minOf { it.timestampMillis }
            val to = (talk.lines + talk.copies).maxOf { it.timestampMillis }
            _forgotten.change(forgottenFile) { spans -> (spans.filterNot { it.from >= from && it.to <= to } + ForgottenSpan(from, to)).takeLast(200) }
            changeTurns { turns -> turns.filterNot { it.id in ids } }
            // You mark what this phone hears.
            if (talk.ears != Ears.MAC) _bookmarks.change(bookmarksFile) { marks -> marks.filterNot { it.timestampMillis in from..to } }
        }
        flushTurns()
    }

    /** Somebody near didn't want to be recorded. Off the disk too, by the time it returns, and unlike [forgetTalk] it leaves no word of when that was. */
    fun dropTurns(ids: Set<String>) {
        if (ids.isEmpty()) return
        changeTurns { turns -> turns.filterNot { it.id in ids } }
        flushTurns()
    }

    private var turnsWaiting = false

    /**
     * What was heard is a long file by the end of a day, and gets another line every few seconds. It's
     * written by a thread of its own, so nothing on screen waits for it, and once for several changes.
     */
    private fun changeTurns(transform: (List<YapTranscriptTurn>) -> List<YapTranscriptTurn>): Unit = synchronized(lock) {
        _turns.value = transform(_turns.value)
        if (!turnsWaiting) {
            turnsWaiting = true
            turnsWriter.execute {
                val (mac, own) = synchronized(lock) { turnsWaiting = false; _turns.value }.partition { it.mac }
                // The Mac's first: they may still be in the other file, from when there was only one.
                if (mac != macWritten && writeJson(macTurnsFile, mac)) macWritten = mac
                if (own != ownWritten && writeJson(turnsFile, own)) ownWritten = own
            }
        }
    }

    /** Only for [turnsWriter]: what's on the disk, as far as that's known. */
    private var macWritten: List<YapTranscriptTurn>? = null
    private var ownWritten: List<YapTranscriptTurn>? = null

    /** In order, without the oldest of what's too much. A Mac that hears a lot doesn't push out what this phone heard. */
    private fun kept(turns: List<YapTranscriptTurn>): List<YapTranscriptTurn> {
        val all = turns.sortedBy { it.timestampMillis }
        var mac = all.count { it.mac } - MAC_TURNS_KEPT
        var own = all.size - all.count { it.mac } - TURNS_KEPT
        return if (mac <= 0 && own <= 0) all else all.filter { if (it.mac) mac-- <= 0 else own-- <= 0 }
    }

    /** Waits until what was heard is on the disk. Not to be called while holding [lock]. */
    internal fun flushTurns() {
        turnsWriter.submit {}.get()
    }

    fun seedSampleConversation() {
        val now = System.currentTimeMillis()
        val sample = listOf(
            YapTranscriptTurn(
                speaker = "Alex",
                text = "Should we ship the Material 3 Expressive keyboard and Glance widgets together for Android?",
                timestampMillis = now - 360_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.QUESTION)
            ),
            YapTranscriptTurn(
                speaker = "Sam",
                text = "Yes, let's build both natively on the Pixel 9 Pro and hook straight into the Mac Sync protocol.",
                timestampMillis = now - 280_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.DECISION)
            ),
            YapTranscriptTurn(
                speaker = "Alex",
                text = "Awesome — make sure Auto-Paste to Mac works from the Quick Dictate widget and the keyboard too.",
                timestampMillis = now - 160_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.ACTION_ITEM)
            ),
            YapTranscriptTurn(
                speaker = "Sam",
                text = "Done, we'll also add a Quick Settings tile and real-time audio waveform feedback.",
                timestampMillis = now - 60_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.FOCUS)
            )
        )
        changeTurns { turns -> kept(turns + sample) }
    }

    fun updateSettings(transform: (YapSettings) -> YapSettings): Unit = synchronized(lock) {
        val kept = _settings.value.run { clipboardKeep to clipboardPinsExpire }
        val wasLocked = _settings.value.privacyLockEnabled
        val next = transform(_settings.value)
            // What was said while it was locked is never caught up on.
            .let { if (wasLocked && !it.privacyLockEnabled) it.copy(peopleSinceMillis = now()) else it }
        // Marked before it's saved, and unmarked only once it is: whatever goes wrong in between, it's locked.
        if (next.privacyLockEnabled) runCatching { lockMark.createNewFile() }
        // Counted before anyone watching the settings hears of it.
        if (next.privacyLockEnabled && !wasLocked) timesLocked++
        val written = _settings.change(settingsFile) { next }
        if (!next.privacyLockEnabled && written) {
            lockMark.delete()
            _lockedItself.value = false
        }
        if (next.run { clipboardKeep to clipboardPinsExpire } != kept) purgeClipboard()
    }

    fun updateSyncState(transform: (YapSyncState) -> YapSyncState) {
        _syncState.change(syncFile, transform)
    }

    /** The pairing with [token] is encrypted from now on. False if that couldn't be written down. */
    fun keepSealed(token: String, keyName: String): Boolean = synchronized(lock) {
        updateSyncState { if (it.token == token) it.copy(sealedKey = keyName) else it }
        val saved = readJson<YapSyncState>(syncFile) ?: return false
        saved.token != token || saved.sealedKey == keyName
    }

    /**
     * Changes the pairing, and makes sure that it's written down. False if it couldn't be: it's then as
     * it was before, since a pairing that forgets it's encrypted mustn't be used.
     */
    fun savePairing(transform: (YapSyncState) -> YapSyncState): Boolean = synchronized(lock) {
        val before = _syncState.value
        updateSyncState(transform)
        if (readJson<YapSyncState>(syncFile) == _syncState.value) return true
        updateSyncState { before }
        false
    }

    /** All of it in one go: nothing you change meanwhile falls between the parts. */
    fun mergeSyncResponse(response: YapSyncResponse): Unit = synchronized(lock) {
        val deletedIds = _syncState.value.deletedDictationIds.toSet()

        // 1. Union dictations by ID
        val dictMap = _history.value.associateBy { it.id }.toMutableMap()
        for (remote in response.dictations) {
            if (remote.id in deletedIds) continue
            if (!dictMap.containsKey(remote.id)) {
                dictMap[remote.id] = YapDictationItem(
                    id = remote.id,
                    formattedText = remote.text,
                    rawText = remote.rawText.ifBlank { remote.text },
                    createdAtMillis = (remote.createdAt * 1000.0).toLong(),
                    source = YapDictationSource.fromWire(remote.source),
                    wordCount = remote.wordCount.takeIf { it > 0 } ?: YapDictationItem.countWords(remote.text)
                )
            }
        }
        val mergedHistory = dictMap.values.sortedByDescending { it.createdAtMillis }.take(200)
        _history.change(historyFile) { mergedHistory }

        // 2. What it heard that isn't here yet. Under Privacy Lock nothing of what's said around you is kept, whoever heard it.
        val here = _turns.value.associateBy { it.id }.toMutableMap()
        val forgotten = _forgotten.value
        val better = HashMap<String, YapTranscriptTurn>()
        val new = if (_settings.value.privacyLockEnabled) emptyList() else response.ambientTurns.mapNotNull { remote ->
            val at = (remote.timestamp * 1000.0).toLong()
            if (remote.text.isBlank() || forgotten.any { at in it.from..it.to }) return@mapNotNull null
            val speaker = YapTranscriptTurn.macVoice(remote.speaker)
            here[remote.id]?.let { had ->
                // It has listened again since, or knows who it was by now. A name you gave stays.
                val name = if (had.speaker != speaker && had.speaker.endsWith(YapTranscriptTurn.ON_MAC)) speaker else had.speaker
                if (had.mac && (had.text != remote.text || had.speaker != name)) better[remote.id] = had.copy(text = remote.text, speaker = name, soundTags = inferTags(remote.text))
                return@mapNotNull null
            }
            YapTranscriptTurn(
                id = remote.id,
                speaker = speaker,
                text = remote.text,
                timestampMillis = at,
                source = YapTurnSource.fromWire(remote.source),
                soundTags = inferTags(remote.text),
                mac = true,
            ).also { here[it.id] = it }
        }
        if (new.isNotEmpty() || better.isNotEmpty()) changeTurns { turns -> kept(turns.map { better[it.id] ?: it } + new) }

        // 3. Last-write-wins vocabulary & snippets
        updateSettings { current ->
            val vocabMap = current.vocabulary.associateBy { it.id }.toMutableMap()
            for (rv in response.vocabulary) {
                val local = vocabMap[rv.id]
                if (local == null || rv.updatedAt >= local.updatedAtSeconds) {
                    vocabMap[rv.id] = YapVocabularyEntry(
                        id = rv.id,
                        spokenForm = rv.spoken,
                        replacement = rv.replacement,
                        updatedAtSeconds = rv.updatedAt,
                        isDeleted = rv.deleted
                    )
                }
            }

            val snipMap = current.snippets.associateBy { it.id }.toMutableMap()
            for (rs in response.snippets) {
                val local = snipMap[rs.id]
                if (local == null || rs.updatedAt >= local.updatedAtSeconds) {
                    snipMap[rs.id] = YapSnippet(
                        id = rs.id,
                        trigger = rs.trigger,
                        expansion = rs.expansion,
                        updatedAtSeconds = rs.updatedAt,
                        isDeleted = rs.deleted
                    )
                }
            }

            current.copy(
                vocabulary = vocabMap.values.toList(),
                snippets = snipMap.values.toList()
            )
        }

        updateSyncState {
            it.copy(
                macName = response.macName.ifBlank { it.macName },
                lastSyncedAtSeconds = if (response.serverTime > 0) response.serverTime else System.currentTimeMillis() / 1000.0,
                lastErrorMessage = null
            )
        }
    }

    private fun inferTags(text: String): List<YapSoundTag> {
        val lower = text.lowercase()
        val tags = mutableListOf<YapSoundTag>()
        if (lower.contains("decided") || lower.contains("let's go with") || lower.contains("agreed")) {
            tags.add(YapSoundTag.DECISION)
        }
        if (lower.contains("todo") || lower.contains("need to") || lower.contains("make sure") || lower.contains("action")) {
            tags.add(YapSoundTag.ACTION_ITEM)
        }
        if (text.contains("?")) {
            tags.add(YapSoundTag.QUESTION)
        }
        return tags
    }

    /** The one way anything here changes: from what it is now, under the lock, and onto the disk. */
    private inline fun <reified T> MutableStateFlow<T>.change(file: File, transform: (T) -> T): Boolean =
        synchronized(lock) {
            val updated = transform(value)
            value = updated
            writeJson(file, updated)
        }

    private inline fun <reified T> readJson(file: File): T? {
        if (!file.exists()) return null
        return runCatching { json.decodeFromString<T>(file.readText()) }.getOrNull()
    }

    /** False if it couldn't be, and what was there before still is. */
    private inline fun <reified T> writeJson(file: File, value: T): Boolean = runCatching {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(value))
        tmp.renameTo(file)
    }.getOrDefault(false)

    companion object {
        /** How often expired clips are looked for while Yap is running. */
        const val CLIPBOARD_SWEEP_MS = 10 * 60_000L
        /** Lines of talk that are kept, about a day's worth. The oldest go first. */
        const val TURNS_KEPT = 4_000
        /** And of what a Mac heard, which goes on listening when you're out: a few days. */
        const val MAC_TURNS_KEPT = 12_000
        private const val CLOCK_SLACK_MS = 60_000L
    }
}
