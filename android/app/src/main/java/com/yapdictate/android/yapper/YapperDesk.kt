package com.yapdictate.android.yapper

import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.yapper.YapperFailure.Why
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What the app does with alo ID: the vault, the Mac, and cards on their way in. Main thread. */
class YapperDesk internal constructor(val vault: YapperVault, val mac: YapperMac, private val scope: CoroutineScope, private val disk: CoroutineDispatcher = Dispatchers.IO, private val say: (String) -> Unit) {
    val me: StateFlow<YapperMe?> get() = vault.me

    private val _asks = MutableStateFlow<YapperShare?>(null)
    /** A card from a link, of somebody new. In memory only, and with Privacy Lock on it waits, unread, until the lock is off. */
    val asks: StateFlow<YapperShare?> = _asks.asStateFlow()
    private val _added = MutableStateFlow<String?>(null)
    /** Somebody who has just been added, for you to say who they are among your people. */
    val added: StateFlow<String?> = _added.asStateFlow()

    fun lockChanged(locked: Boolean) {
        if (locked) { _added.value = null; vault.letGo() } else scope.launch { withContext(disk) { vault.open() }; asks.value?.let { settle(it) } }
    }

    /** Whether [text] is a link to an ID. Then it's dealt with here, and by nothing else. */
    fun opened(text: String?): Boolean {
        if (!YapperShare.isLink(text)) return false
        val share = try { YapperShare.of(text!!) } catch (e: YapperFailure) { say(words(e)); return true }
        scope.launch { settle(share) }
        return true
    }

    /** Somebody new is asked about. A newer card of a contact, and one who has signed that they moved, is taken as it is. */
    private suspend fun settle(share: YapperShare) {
        _asks.value = null
        try {
            val would = withContext(disk) { vault.preview(share, YapperTrust.LINK) }
            if (would is Taken.Added) _asks.value = share else tell(withContext(disk) { vault.take(share, YapperTrust.LINK) })
        } catch (e: YapperFailure) {
            if (e.why == Why.LOCKED) { _asks.value = share; say("Privacy Lock is on. The card waits until you turn it off.") } else say(words(e))
        }
    }

    fun answer(yes: Boolean) {
        val share = _asks.value ?: return
        _asks.value = null
        if (yes) scope.launch { attempt { vault.take(share, YapperTrust.LINK) }?.let(::tell) }
    }

    /** What the camera read off somebody's screen: they're standing there, so you aren't asked again. Throws [YapperFailure]. */
    suspend fun scanned(share: YapperShare): Taken = withContext(disk) { vault.take(share, YapperTrust.SCANNED) }.also { if (it is Taken.Added) _added.value = it.contact.id }

    private fun tell(taken: Taken) { if (taken is Taken.Added) _added.value = taken.contact.id else say(words(taken)) }

    /** You've said who they are, or would rather not. */
    fun placed() { _added.value = null }

    /** Does something that may fail, and says so if it did. Null then. */
    suspend fun <T> attempt(what: suspend () -> T): T? = try {
        withContext(disk) { what() }
    } catch (e: YapperFailure) {
        say(words(e)); null
    } catch (e: MacTrouble) {
        say(e.message.orEmpty()); null
    }

    /** After a sync: what one of the two doesn't know yet goes over. Quiet, whatever comes of it. */
    suspend fun keepInStep() { if (me.value?.card != null) try { withContext(disk) { mac.keepInStep() } } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { } }

    companion object {
        fun words(taken: Taken): String = taken.contact.name.let { name ->
            when (taken) {
                is Taken.Added -> "$name's alo ID is in People"
                is Taken.Moved -> "$name has a new alo ID, signed with the old one"
                is Taken.Updated -> "$name is up to date"
                is Taken.Unchanged -> "You already have $name"
            }
        }

        fun words(e: YapperFailure): String = when (e.why) {
            Why.YOURSELF -> "That's your own card"
            Why.ANOTHER_KEY -> "This card doesn't match the one you have of them. Nothing was changed. Ask them in person"
            Why.FULL -> "There's no room for more"
            Why.UNKNOWN -> "They aren't a contact any more"
            Why.NO_NAME -> "Type a name"
            Why.NO_ID -> "Make your alo ID first"
            Why.ALREADY -> "There's an alo ID on this phone already"
            Why.NEWER -> "This was made by a newer alo. Update alo to open it"
            Why.MALFORMED, Why.NOT_AUTHENTIC -> "That isn't a valid alo ID"
            Why.LOCKED -> "Privacy Lock is on"
            Why.UNREADABLE -> "Your alo ID can't be read right now. Nothing was changed"
            Why.NOT_SAVED -> "That couldn't be saved. Check this phone's free storage"
            Why.WEAK_PASSPHRASE -> "Use a longer passphrase: ${YapperRecovery.SHORTEST} characters or more, not all the same"
            Why.WRONG_PASSPHRASE -> "That passphrase doesn't open this kit"
        }
    }
}

/** Among the ways to reach somebody, theirs. */
val YapperContact.link: ChatLink get() = ChatLink(YAPPER_ID, id, name)
