package com.yapdictate.android.ime

import android.text.InputType
import android.view.inputmethod.EditorInfo

enum class EnterAction { Newline, Go, Search, Send, Next, Done }

/** What goes in a field, as far as it changes the keys. */
enum class FieldKind { TEXT, EMAIL, WEB, NUMBER, DECIMAL, PHONE, DATE }

/** Everything the keyboard needs to know about the field it's typing into. */
data class FieldInfo(
    val actionLabel: EnterAction = EnterAction.Newline,
    val isPassword: Boolean = false,
    /** The app asked keyboards to learn nothing here, as a browser's incognito tabs do. */
    val isIncognito: Boolean = false,
    /** The app asked for no suggestions. */
    val isUnsuggested: Boolean = false,
    val isNumeric: Boolean = false,
    val kind: FieldKind = FieldKind.TEXT,
    /** A number that may be below zero. */
    val isSigned: Boolean = false,
    /** Word suggestions (off for passwords, emails, URLs, and fields that opt out). */
    val allowSuggestions: Boolean = true,
    val allowAutocorrect: Boolean = true,
    /** Swiping words. Where [allowLearning] is off it knows only the built-in dictionary. */
    val allowGlide: Boolean = true,
    /** Take note of the words, swipes and key presses here, and let earlier ones bend what's typed. */
    val allowLearning: Boolean = true,
) {
    /** Nothing from this field is written down: no history, no clipboard, no recent emoji, no sync. */
    val keepsNothing: Boolean get() = isPassword || isIncognito || isUnsuggested

    /** What's said here never goes to a cloud recognizer, whatever the setting. */
    val forbidsCloudSpeech: Boolean get() = isPassword || isIncognito
}

/** What an app's own description of a field, [EditorInfo.inputType] and [EditorInfo.imeOptions], lets the keyboard do. */
fun describeField(inputType: Int, imeOptions: Int): FieldInfo {
    val cls = inputType and InputType.TYPE_MASK_CLASS
    val variation = inputType and InputType.TYPE_MASK_VARIATION
    val text = cls == InputType.TYPE_CLASS_TEXT
    val password = text && variation in PASSWORDS ||
        cls == InputType.TYPE_CLASS_NUMBER && variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
    val incognito = imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0
    val unsuggested = text && inputType and InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS != 0
    val words = text && !password && variation !in MACHINE_TEXT
    val suggests = words && !incognito && !unsuggested

    val multiLine = text && inputType and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
    val noEnter = imeOptions and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0
    val action = when (imeOptions and EditorInfo.IME_MASK_ACTION) {
        EditorInfo.IME_ACTION_GO -> EnterAction.Go
        EditorInfo.IME_ACTION_SEARCH -> EnterAction.Search
        EditorInfo.IME_ACTION_SEND -> EnterAction.Send
        EditorInfo.IME_ACTION_NEXT -> EnterAction.Next
        EditorInfo.IME_ACTION_DONE -> EnterAction.Done
        else -> EnterAction.Newline
    }
    return FieldInfo(
        actionLabel = if (multiLine || noEnter) EnterAction.Newline else action,
        isPassword = password,
        isIncognito = incognito,
        isUnsuggested = unsuggested,
        isNumeric = cls == InputType.TYPE_CLASS_NUMBER || cls == InputType.TYPE_CLASS_PHONE || cls == InputType.TYPE_CLASS_DATETIME,
        kind = when {
            cls == InputType.TYPE_CLASS_PHONE -> FieldKind.PHONE
            cls == InputType.TYPE_CLASS_DATETIME -> FieldKind.DATE
            cls == InputType.TYPE_CLASS_NUMBER -> if (inputType and InputType.TYPE_NUMBER_FLAG_DECIMAL != 0) FieldKind.DECIMAL else FieldKind.NUMBER
            text && (variation == InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS || variation == InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS) -> FieldKind.EMAIL
            text && variation == InputType.TYPE_TEXT_VARIATION_URI -> FieldKind.WEB
            else -> FieldKind.TEXT
        },
        isSigned = cls == InputType.TYPE_CLASS_NUMBER && inputType and InputType.TYPE_NUMBER_FLAG_SIGNED != 0,
        allowSuggestions = suggests,
        allowAutocorrect = suggests,
        allowGlide = words,
        allowLearning = suggests,
    )
}

private val PASSWORDS = setOf(
    InputType.TYPE_TEXT_VARIATION_PASSWORD,
    InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
    InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
)

private val MACHINE_TEXT = setOf(
    InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
    InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS,
    InputType.TYPE_TEXT_VARIATION_URI,
    InputType.TYPE_TEXT_VARIATION_FILTER,
)
