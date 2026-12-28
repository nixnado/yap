package com.yapdictate.android.yapper

import com.yapdictate.android.core.MacAnswer
import com.yapdictate.android.core.SealedPairing
import com.yapdictate.android.core.SealedSync
import com.yapdictate.android.yapper.YapperHandoff.Direction
import com.yapdictate.android.yapper.YapperHandoff.Operation
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Why nothing came of asking the Mac, in words for whoever holds the phone. */
class MacTrouble(val kind: Kind, words: String = kind.words) : Exception(words) {
    enum class Kind(val words: String) {
        NOT_PAIRED("Pair your Mac first, in Settings."),
        PAIR_AGAIN("Pair your Mac once more. This pairing is from before alo could hand over an ID safely."),
        DECLINED("It wasn't approved on your Mac. Nothing was changed."),
        MAC_HAS_NONE("There's no alo ID on your Mac yet."),
        MAC_ERASED("The alo ID was deleted on your Mac, so it doesn't go back there by itself."),
        MAC_LOCKED("People is locked on your Mac. Unlock it there and try again."),
        MAC_TOO_OLD("Update alo on your Mac first."),
        BUSY("Your Mac is busy. Try again in a moment."),
        DIFFERENT("Your Mac has another alo ID."),
        FAILED("Your Mac couldn't do this. Nothing was changed."),
        NOT_BELIEVED("The answer wasn't from your Mac. Nothing was changed."),
    }
}

/** A pairing that proved both keys, and so can carry an ID. */
internal class YapperPairing(val phone: SealedPairing.PrivateKey, val mac: ByteArray)

/** Who the Mac is, held against who this phone is. */
sealed interface MacIs {
    /** Neither is anybody. */
    data object Nobody : MacIs
    /** Only the Mac is. */
    data class Somebody(val card: YapperCard) : MacIs
    /** Only this phone is. */
    data object NotYet : MacIs
    data object Same : MacIs
    data class Another(val card: YapperCard) : MacIs
}

/**
 * Makes this phone and the paired Mac the same person. The phone always asks: the Mac can't reach it.
 * After `YapperHandoffClient.swift`. [ask] only ever sends sealed.
 *
 * Where one of the two is nobody, tapping it here is the yes: that you own both was settled by comparing
 * four digits when you paired them. Two different people are only brought together by somebody saying yes
 * at the Mac as well, with the same four digits on both.
 */
class YapperMac internal constructor(private val vault: YapperVault, private val pairing: () -> YapperPairing, private val ask: suspend (body: String, timeoutMs: Int) -> MacAnswer) {
    /** What the Mac had when the two were last in step, and what this phone had. */
    private var step: Pair<Bytes?, YapperMe?>? = null

    @Serializable private data class Refusal(val error: String = "", val code: String = "")
    private val refusals = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    private class Exchange(val pairing: YapperPairing, val nonce: Bytes = Bytes(SealedSync.randomBytes(YapperHandoff.NONCE_BYTES))) {
        val matchCode: String get() = YapperHandoff.matchCode(nonce, pairing.phone.publicKey, pairing.mac)
    }

    private suspend fun ask(operation: Operation, over: Exchange, bundle: YapperBundle? = null, phone: YapperHandoff.Phone? = null, timeoutMs: Int = BY_ITSELF_MS): YapperHandoff.Answer {
        val envelope = bundle?.let { YapperHandoff.seal(it, Direction.TO_MAC, over.pairing.phone, over.pairing.mac, over.nonce) }
        val answer = ask(YapperHandoff.json.encodeToString(YapperHandoff.Request(operation, over.nonce, envelope, phone)), timeoutMs)
        if (answer.status !in 200..299) throw refused(answer)
        return try { YapperHandoff.json.decodeFromString(String(answer.body)) } catch (e: SerializationException) { throw MacTrouble(MacTrouble.Kind.FAILED) }
    }

    private fun refused(answer: MacAnswer): MacTrouble {
        val said = runCatching { refusals.decodeFromString<Refusal>(String(answer.body)) }.getOrDefault(Refusal())
        return MacTrouble(
            when (answer.status) {
                401 -> MacTrouble.Kind.PAIR_AGAIN
                403 -> when (said.code) { "disabled" -> MacTrouble.Kind.PAIR_AGAIN; "privacy_locked" -> MacTrouble.Kind.MAC_LOCKED; else -> MacTrouble.Kind.DECLINED }
                404, 405 -> MacTrouble.Kind.MAC_TOO_OLD
                409 -> MacTrouble.Kind.DIFFERENT
                410 -> MacTrouble.Kind.MAC_ERASED
                // It says which of the two has to be updated.
                426 -> return MacTrouble(MacTrouble.Kind.MAC_TOO_OLD, said.error.ifBlank { MacTrouble.Kind.MAC_TOO_OLD.words })
                503 -> if (said.code == "unavailable") MacTrouble.Kind.MAC_HAS_NONE else MacTrouble.Kind.BUSY
                else -> MacTrouble.Kind.FAILED
            }
        )
    }

    private fun opened(answer: YapperHandoff.Answer, over: Exchange): YapperBundle = try {
        YapperHandoff.open(answer.envelope ?: throw MacTrouble(MacTrouble.Kind.FAILED), Direction.TO_PHONE, over.pairing.phone, over.pairing.mac, over.nonce)
    } catch (e: YapperFailure) {
        throw MacTrouble(MacTrouble.Kind.NOT_BELIEVED)
    }

    private fun mine(): YapperMe { vault.open(); return vault.me.value ?: fail(YapperFailure.Why.LOCKED) }

    /** Who the Mac is. Nobody is asked there. */
    suspend fun look(): MacIs = asked().first

    private suspend fun asked(): Pair<MacIs, Bytes?> {
        val mine = mine().card
        val answer = ask(Operation.STATUS, Exchange(pairing()), phone = YapperHandoff.Phone(mine))
        val standing = answer.standing ?: throw MacTrouble(MacTrouble.Kind.MAC_TOO_OLD)
        val theirs = answer.card
        val who = if (theirs == null) (if (mine == null) MacIs.Nobody else MacIs.NotYet) else if (mine == null) MacIs.Somebody(theirs) else if (mine.identityKey == theirs.identityKey) MacIs.Same else MacIs.Another(theirs)
        return who to standing.digest
    }

    /** This phone is nobody, and becomes who the Mac is. [expected] is whom you were shown. */
    suspend fun use(expected: YapperCard) {
        val over = Exchange(pairing())
        val bundle = opened(ask(Operation.AUTOMATIC, over), over)
        if (bundle.card.identityKey != expected.identityKey) throw MacTrouble(MacTrouble.Kind.NOT_BELIEVED)
        vault.adoptIfNobody(bundle)
    }

    /** The Mac is nobody and becomes who this phone is, or is the same person and hears what's new. What it knew comes back. */
    suspend fun give() {
        val over = Exchange(pairing())
        vault.merge(opened(ask(Operation.AUTOMATIC, over, vault.bundle()), over))
    }

    /** Brings two that are the same person in step, if either has anything to tell. True if that's what they are. */
    suspend fun keepInStep(): Boolean {
        val (who, digest) = asked()
        if (who != MacIs.Same) { step = null; return false }
        val now = digest to vault.me.value
        if (step == now) return true
        give()
        step = asked().second to vault.me.value
        return true
    }

    /** Whoever the Mac is, once somebody there has said yes to the digits that [shown] is told. Nothing is changed here until [accept]. */
    suspend fun fetch(shown: (matchCode: String) -> Unit): Received {
        val over = Exchange(pairing())
        shown(over.matchCode)
        return Received(opened(ask(Operation.FETCH, over, timeoutMs = SOMEBODY_MS), over))
    }

    class Received internal constructor(internal val bundle: YapperBundle) { val card: YapperCard get() = bundle.card }
    fun accept(received: Received) = vault.adopt(received.bundle)

    /** Makes the Mac who this phone is, once somebody there has said yes. */
    suspend fun send(shown: (matchCode: String) -> Unit) {
        val over = Exchange(pairing())
        shown(over.matchCode)
        vault.merge(opened(ask(Operation.SEND, over, vault.bundle(), timeoutMs = SOMEBODY_MS), over))
    }

    private companion object {
        /** How long somebody has to get to the Mac, and the Mac by itself. */
        const val SOMEBODY_MS = 75_000
        const val BY_ITSELF_MS = 15_000
    }
}
