package com.yapdictate.android.core

import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.withContext

/**
 * Whether Yap may fetch what the Mac hears by itself. Only from a Mac that has proved it's yours by
 * encrypting: another network may have somebody else's computer at the same address, and an older
 * pairing would hand it the token.
 */
fun mayFollowMac(settings: YapSettings, sync: YapSyncState): Boolean =
    settings.autoSyncEnabled && settings.followMac && !settings.privacyLockEnabled && sync.isSealed

/**
 * Keeps up with what your Mac hears: as you open Yap, and again every so often while you're reading
 * along. [fetch] says whether the Mac answered. One that doesn't is asked less and less.
 */
class MacFollower(private val may: () -> Boolean, private val now: () -> Long, private val fetch: suspend () -> Boolean) {
    private var last = Long.MIN_VALUE / 2
    private var isAsking = false

    /** Asks, unless that was done less than [apart] ago or may not be. True if the Mac answered. */
    suspend fun look(apart: Long = 0): Boolean {
        if (isAsking || !may() || now() - last < apart) return false
        isAsking = true
        return try {
            // Turning to another page isn't changing your mind about it.
            withContext(NonCancellable) { fetch() }.also { if (it) last = now() }
        } finally {
            isAsking = false
        }
    }

    /** Never returns. [front]: Yap is in front of you. [reading]: it's on the Ambient page. All of it on one thread. */
    suspend fun follow(front: Flow<Boolean>, reading: Flow<Boolean>, allowed: Flow<Boolean>) {
        combine(front, reading, allowed) { f, r, a -> Triple(f && a, r, a) }.distinctUntilChanged().collectLatest { (isOpen, isReading) ->
            if (!isOpen) return@collectLatest
            var answered = look(SOON_MS) || now() - last < SOON_MS
            var wait = EVERY_MS
            while (isReading) {
                wait = if (answered) EVERY_MS else minOf(wait * 2, SELDOM_MS)
                delay(wait)
                answered = look()
            }
        }
    }

    companion object {
        const val EVERY_MS = 2 * 60_000L
        const val SELDOM_MS = 16 * 60_000L
        /** From one page to the next and back isn't opening it again. */
        const val SOON_MS = 45_000L
    }
}
