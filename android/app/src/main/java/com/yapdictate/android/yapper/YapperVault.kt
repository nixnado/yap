package com.yapdictate.android.yapper

import com.yapdictate.android.core.Vault
import com.yapdictate.android.yapper.YapperFailure.Why
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.io.File

/** Who you are to others, and who they are to you. There's no secret in it. */
data class YapperMe(
    /** Null when this phone is nobody yet. */
    val card: YapperCard? = null, val share: YapperShare? = null, val book: YapperBook = YapperBook(),
    /** It's there and can't be opened. Nothing is written over it. */
    val isUnreadable: Boolean = false,
)

/**
 * What this phone keeps of an alo ID: the seed, the card and the contacts, in one file sealed by [Vault].
 * With Privacy Lock on nothing is read and nothing is changed; the lock is asked before anything is read
 * and again right before anything is written or handed out. After `YapperVault.swift`. Any thread, but
 * not the screen's: all of it touches the disk.
 */
class YapperVault internal constructor(
    private val file: File, private val vault: Vault, private val isLocked: () -> Boolean, private val now: () -> Long = System::currentTimeMillis,
) {
    @Serializable
    private data class State(
        val seed: Bytes? = null, val card: YapperCard? = null, val moves: List<YapperMove> = emptyList(),
        val book: YapperBook = YapperBook(), val avatar: YapperAvatar? = null,
        /** The keys of this phone itself, for chats, and what says that it's this person's. Neither ever leaves it. */
        val device: Bytes? = null, val certificate: Bytes? = null,
    ) {
        override fun toString() = "State(redacted)"
    }

    private val lock = Any()
    private var loaded: State? = null
    private val _me = MutableStateFlow<YapperMe?>(null)
    /** Null until it has been read, and while it's locked. */
    val me: StateFlow<YapperMe?> = _me.asStateFlow()

    private fun requireOpen() { if (isLocked()) fail(Why.LOCKED) }

    private fun state(): State {
        requireOpen()
        loaded?.let { return it }
        val read = try {
            vault.read(file)?.let { YapperHandoff.json.decodeFromString<State>(String(it)) } ?: State()
        } catch (e: Exception) {
            fail(Why.UNREADABLE)
        }
        // A card without the seed it was made from is nobody's.
        if ((read.card == null) != (read.seed == null) || read.card?.isOf(YapperRoot(read.seed!!)) == false) fail(Why.UNREADABLE)
        return read.also { loaded = it }
    }

    private fun show(state: State) { _me.value = if (isLocked()) null else YapperMe(state.card, state.card?.let { YapperShare(it, state.moves) }, state.book) }

    /** Reads it for the first time, or again once the lock is off. */
    fun open(): Unit = synchronized(lock) {
        try { show(state()) } catch (e: YapperFailure) {
            _me.value = if (e.why == Why.UNREADABLE) YapperMe(isUnreadable = true) else null
        }
    }

    /** The lock came on: nothing is left in memory. */
    fun letGo(): Unit = synchronized(lock) { loaded = null; _me.value = null }

    private fun <T> change(body: (State) -> Pair<State, T>): T = synchronized(lock) {
        val before = state()
        val (after, value) = body(before)
        // The last thing before it: the lock may have come on while this was being worked out.
        requireOpen()
        if (after != before) {
            try { vault.write(file, YapperHandoff.json.encodeToString(after).toByteArray()) } catch (e: Exception) { fail(Why.NOT_SAVED) }
            loaded = after
        }
        show(after)
        value
    }

    private fun root(state: State) = YapperRoot(state.seed ?: fail(Why.NO_ID))

    /** Later than any this person has made, on whichever device: minutes since 1970, or one more than the last. */
    private fun revision(after: UInt?): UInt = maxOf((now() / 60_000).toUInt(), (after ?: 0u) + 1u)

    // ---------- being somebody ----------

    fun create(name: String, line: String, color: Int): Unit = change { s ->
        if (s.card != null) fail(Why.ALREADY)
        val root = YapperRoot()
        s.copy(seed = root.seed, card = YapperCard.make(root, name, line, color, revision = revision(null))) to Unit
    }

    fun edit(name: String, line: String, color: Int): Unit = change { s ->
        val old = s.card ?: fail(Why.NO_ID)
        // Letters that were picked on another device stay, unless they were only the name's own.
        val monogram = if (old.monogram == YapperName.initials(old.name)) "" else old.monogram
        val new = YapperCard.make(root(s), name, line, color, monogram, revision(old.revision))
        val isSame = new.name == old.name && new.line == old.line && new.color == old.color && new.monogram == old.monogram
        (if (isSame) s else s.copy(card = new)) to Unit
    }

    /** The ID, its seed and the contacts are gone from this phone. */
    fun erase(): Unit = synchronized(lock) {
        requireOpen()
        if (file.exists() && !file.delete()) fail(Why.NOT_SAVED)
        loaded = null
        show(state())
    }

    /** What can't be read is set aside, not deleted, and this phone is nobody again. */
    fun startOver(): Unit = synchronized(lock) {
        requireOpen()
        if (file.exists() && !file.renameTo(File(file.parentFile, "${file.name}.unreadable-${now()}"))) fail(Why.NOT_SAVED)
        loaded = null
        show(state())
    }

    /** Becomes who [root] is. If this phone was somebody else, that one signs that it has moved, and contacts who hear of it follow. */
    private fun become(root: YapperRoot, share: YapperShare, from: YapperBundle?, onlyIfNobody: Boolean = false): Unit = change { s ->
        val old = s.card
        val isSame = old?.identityKey == share.card.identityKey
        if (onlyIfNobody && old != null && !isSame) fail(Why.ALREADY)
        val moves = if (old == null || isSame) s.moves else s.moves + YapperMove.make(root(s), root, now() / 1000)
        val book = (if (from == null) s.book else s.book.merged(from.book, share.card.identityKey)).without(share.card.id, swiftDate(now()))
        State(
            seed = root.seed, card = if (isSame) YapperCard.later(old!!, share.card) else share.card, moves = joined(moves, share.moves, share.card), book = book,
            avatar = if (isSame) YapperAvatar.later(s.avatar, from?.avatar) else YapperAvatar.later(from?.avatar, null) ?: s.avatar,
            // Somebody else has a phone of their own: nobody can tell from its keys that it was this one.
            device = s.device.takeIf { isSame }, certificate = s.certificate.takeIf { isSame },
        ) to Unit
    }

    private fun joined(a: List<YapperMove>, b: List<YapperMove>, card: YapperCard) = YapperShare(card, (a + b).distinct()).moves

    // ---------- contacts ----------

    /** What [take] would do, with nothing done. */
    fun preview(share: YapperShare, trust: YapperTrust): Taken = synchronized(lock) { state().run { book.take(share, trust, card?.identityKey, swiftDate(now())).second } }

    fun take(share: YapperShare, trust: YapperTrust): Taken = change { s -> s.book.take(share, trust, s.card?.identityKey, swiftDate(now())).let { (book, taken) -> s.copy(book = book) to taken } }

    fun verified(isSame: Boolean, id: String): Unit = change { it.copy(book = it.book.verified(isSame, id, swiftDate(now()))) to Unit }

    fun remove(id: String): Unit = change { it.copy(book = it.book.without(id, swiftDate(now()))) to Unit }

    // ---------- chats ----------

    /**
     * The keys of this phone at work. Made the first time they're asked for, and that's when this phone becomes
     * one of this person's devices: not before chats are switched on. Whoever asks lets go of them under lock.
     */
    internal fun meshKeys(): YapperMeshKeys = change { s ->
        val root = root(s); val seconds = now() / 1_000
        val device = s.device?.let { YapperDeviceKeys.read(it.raw) } ?: YapperDeviceKeys()
        val kept = s.certificate?.let { try { YapperDeviceCert.read(it.raw) } catch (e: YapperFailure) { null } }?.takeIf { it.deviceId == device.deviceId && it.isGood(root.identityKey, seconds) && !it.needsRenewal(seconds) }
        val certificate = kept ?: device.certificate(YapperDeviceKind.ANDROID, root, seconds)
        s.copy(device = Bytes(device.data), certificate = certificate.data) to YapperMeshKeys(s.card!!, certificate, device, root)
    }

    // ---------- the way back, and your Mac ----------

    /** Takes a moment. */
    internal fun kit(passphrase: String): ByteArray {
        val (root, share) = synchronized(lock) { state().let { root(it) to YapperShare(it.card!!, it.moves) } }
        return YapperRecovery.seal(root, share, passphrase).also { requireOpen() }
    }

    /** Takes a moment. */
    internal fun restore(kit: ByteArray, passphrase: String) {
        requireOpen()
        val (root, share) = YapperRecovery.open(kit, passphrase)
        become(root, share, null)
    }

    internal fun bundle(): YapperBundle = synchronized(lock) { state().let { YapperBundle(root(it).seed, it.card!!, it.moves, it.book, it.avatar) }.also { requireOpen() } }

    /** Becomes who the Mac is, whoever this phone was. */
    internal fun adopt(bundle: YapperBundle) = become(bundle.root(), bundle.share, bundle)
    /** The same, but never in place of somebody else. */
    internal fun adoptIfNobody(bundle: YapperBundle) = become(bundle.root(), bundle.share, bundle, onlyIfNobody = true)

    /** Takes over the contacts and the past of a device that's the same person. Its seed is the proof of that. */
    internal fun merge(bundle: YapperBundle) {
        bundle.root()
        change { s ->
            val card = s.card ?: fail(Why.NO_ID)
            if (bundle.card.identityKey != card.identityKey) fail(Why.NOT_AUTHENTIC)
            s.copy(
                card = YapperCard.later(card, bundle.card), moves = joined(s.moves, bundle.moves, card),
                book = s.book.merged(bundle.book, card.identityKey), avatar = YapperAvatar.later(s.avatar, bundle.avatar)
            ) to Unit
        }
    }

    /** The number the two of you compare. */
    fun safetyCode(contact: YapperContact): String? = _me.value?.card?.let { YapperSafetyCode.code(it.identityKey, contact.card.identityKey) }
}
