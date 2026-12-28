package com.yapdictate.android.core

/** Everything the keyboard can do beyond typing. Each has a stage of its own in the Playground. */
enum class Trick {
    ACCENTS, NUMBER_PAD, FIELD_KEYS, BACK_TO_LETTERS, UNDO, EMOJI, SELECTION, SIZE, SLIPS, FLICK, SUMS, LAYOUTS,
    REPLY_PAD, FOLLOW_UPS, POCKET, SENTENCES,
    PROOF, TONE, VOICE_KEYS, SPEAK_TO_PICK,
    SHORTHAND, BLIND, SMART_TOUCH, WORD_SWAP,
    SOUNDS, TRAILS, KEY_CAPS, LENS, STICKERS;

    fun isOn(t: KeyboardTricks): Boolean = when (this) {
        ACCENTS -> t.accents
        NUMBER_PAD -> t.numberPad
        FIELD_KEYS -> t.fieldKeys
        BACK_TO_LETTERS -> t.backToLetters
        UNDO -> t.undo
        EMOJI -> t.emojiGuess
        SELECTION, WORD_SWAP -> t.selectionTools
        SLIPS -> t.capsFix
        FLICK -> t.flickDown
        SUMS -> t.sums
        REPLY_PAD -> t.replyPad
        FOLLOW_UPS -> t.followUps
        POCKET -> t.pocket
        SENTENCES -> t.sentences
        PROOF -> t.proofStrip
        VOICE_KEYS -> t.voiceKeys
        SPEAK_TO_PICK -> t.speakToPick
        SHORTHAND -> t.shorthand
        BLIND -> t.blindBurst
        SMART_TOUCH -> t.smartTouch
        SOUNDS -> t.sounds != null
        LENS -> t.spaceLens
        // Nothing to switch: you choose one, or have some.
        SIZE, LAYOUTS, TONE, TRAILS, KEY_CAPS, STICKERS -> true
    }

    /** [t] with this on or off; null for one without a switch. */
    fun switched(t: KeyboardTricks, on: Boolean): KeyboardTricks? = when (this) {
        ACCENTS -> t.copy(accents = on)
        NUMBER_PAD -> t.copy(numberPad = on)
        FIELD_KEYS -> t.copy(fieldKeys = on)
        BACK_TO_LETTERS -> t.copy(backToLetters = on)
        UNDO -> t.copy(undo = on)
        EMOJI -> t.copy(emojiGuess = on)
        SELECTION, WORD_SWAP -> t.copy(selectionTools = on)
        SLIPS -> t.copy(capsFix = on, sendGuard = on)
        FLICK -> t.copy(flickDown = on)
        SUMS -> t.copy(sums = on)
        REPLY_PAD -> t.copy(replyPad = on)
        FOLLOW_UPS -> t.copy(followUps = on)
        POCKET -> t.copy(pocket = on)
        SENTENCES -> t.copy(sentences = on)
        PROOF -> t.copy(proofStrip = on)
        VOICE_KEYS -> t.copy(voiceKeys = on)
        SPEAK_TO_PICK -> t.copy(speakToPick = on)
        SHORTHAND -> t.copy(shorthand = on)
        BLIND -> t.copy(blindBurst = on)
        SMART_TOUCH -> t.copy(smartTouch = on)
        LENS -> t.copy(spaceLens = on)
        SOUNDS, SIZE, LAYOUTS, TONE, TRAILS, KEY_CAPS, STICKERS -> null
    }
}
