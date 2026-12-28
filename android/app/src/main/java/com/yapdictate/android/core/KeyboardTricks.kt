package com.yapdictate.android.core

import com.yapdictate.android.ime.KeySoundPack
import com.yapdictate.android.ime.LetterLayout
import com.yapdictate.android.ime.TrailStyle
import kotlinx.serialization.Serializable

/** How the keys are made. */
@Serializable
enum class KeyCapStyle(val label: String, val about: String) {
    SOFT("Soft", "Flat and rounded, squashing as you press"),
    PEBBLE("Pebble", "Smooth stones, round all the way"),
    TILE("Tile", "Close together, with hardly a corner"),
    DISH("Dish", "Tall caps with a hollow for your finger"),
    GLASS("Glass", "Clear, with light along the top"),
    CLAY("Clay", "Puffy, and lit from above"),
    LINE("Line", "Nothing but an outline"),
    BARE("Bare", "Only the letters"),
}

/** The shape Enter is cut in. The rest of the keys stay out of its way. */
@Serializable
enum class EnterShape(val label: String) {
    KEY("Key"), COOKIE("Cookie"), SUNNY("Sunny"), CLOVER("Clover"), GEM("Gem"), HEART("Heart"), BURST("Burst"),
}

/** How much of what you say is tidied before it goes in. */
@Serializable
enum class DictationTone(val label: String, val about: String) {
    VERBATIM("Verbatim", "Every word, just as you said it"),
    CLEAN("Clean", "Without the ums and false starts"),
    POLISHED("Polished", "Grammar put right by Gemini Nano"),
    BULLETS("Bullets", "One line for each thing you said"),
}

/** Everything the Playground shows and lets you change. */
@Serializable
data class KeyboardTricks(
    // Basics
    val accents: Boolean = true,
    val numberPad: Boolean = true,
    val fieldKeys: Boolean = true,
    val backToLetters: Boolean = true,
    val undo: Boolean = true,
    val emojiGuess: Boolean = true,
    val selectionTools: Boolean = true,
    val numberRow: Boolean = false,
    /** 0.8 to 1.25 times the usual height of a key. */
    val height: Float = 1f,
    /** "THe" is "The". */
    val capsFix: Boolean = true,
    val sendGuard: Boolean = true,
    val flickDown: Boolean = false,
    /** 12*9= has its answer ready, and /today the date. */
    val sums: Boolean = true,
    /** What you paste loses what only follows you around. */
    val cleanLinks: Boolean = true,
    val layout: LetterLayout = LetterLayout.QWERTY,

    // People
    val replyPad: Boolean = true,
    val followUps: Boolean = true,
    val pocket: Boolean = true,
    val sentences: Boolean = true,

    // Voice
    val proofStrip: Boolean = false,
    val tone: DictationTone = DictationTone.CLEAN,
    val voiceKeys: Boolean = true,
    val speakToPick: Boolean = true,

    // Speed
    val shorthand: Boolean = true,
    val blindBurst: Boolean = false,
    val smartTouch: Boolean = true,

    // Feel
    /** Null is silent. */
    val sounds: KeySoundPack? = null,
    val soundVolume: Float = 0.6f,
    val trail: TrailStyle = TrailStyle.RIBBON,
    val keyCaps: KeyCapStyle = KeyCapStyle.SOFT,
    val enterShape: EnterShape = EnterShape.KEY,
    val spaceLens: Boolean = true,

    /** The Playground has been opened, so the Yap page doesn't point to it any more. */
    val seen: Boolean = false,
    /** Each [Trick] you've pulled off at least once, by name: a list with an unknown one in it would be thrown away whole. */
    val done: Set<String> = emptySet(),
) {
    companion object {
        val HEIGHTS = 0.8f..1.25f
    }
}
