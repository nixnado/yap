package com.yapdictate.android.ime

import com.yapdictate.android.core.Vault
import kotlinx.coroutines.CoroutineScope
import java.io.File

/** What the keyboard has picked up from how you write, sealed, and what you've put by for later. */
internal class WritingAids(dir: File, vault: Vault, locked: () -> Boolean, scope: CoroutineScope) {
    val sentences = SentenceBook(File(dir, "sentences.sealed"), vault, locked, scope)
    val followUps = FollowUps(File(dir, "followups.sealed"), vault, locked, scope)
    val pocket = PocketDrafts(File(dir, "pocket.sealed"), vault, locked, scope)

    /** Privacy Lock went on or off: what was read is let go of, or read again. */
    fun lockChanged() {
        sentences.refresh()
        followUps.refresh()
        pocket.refresh()
    }

    /** Sentences and which message follows which. What's in your pocket is yours, and stays. */
    fun forgetLearned() {
        sentences.forgetAll()
        followUps.forgetAll()
    }
}
