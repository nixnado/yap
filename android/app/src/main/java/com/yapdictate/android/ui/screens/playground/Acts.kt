package com.yapdictate.android.ui.screens.playground

import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.KeyboardType
import com.yapdictate.android.core.Trick

/** What to do on the real keyboard, and the field to do it in. */
internal class Practice(
    val how: String,
    val hint: String = "Try it here",
    val start: String = "",
    val type: KeyboardType = KeyboardType.Text,
    /** Somebody's message over the field, to be answered. */
    val message: String? = null,
    /** There's nothing to notice you've done: it's just how the keyboard is now. */
    val watches: Boolean = true,
)

internal enum class Chapter(val title: String, val about: String) {
    BASICS("The basics", "Small things you'll use all day"),
    PEOPLE("People", "For when you don't know what to say"),
    VOICE("Your voice", "Talk, and stay in charge of it"),
    SPEED("Speed", "Fewer taps, or no looking"),
    FEEL("Feel", "Make it yours"),
}

/** The theme's own colours, turned up. */
internal enum class Hue {
    FIRST, FIRST_SOFT, SECOND, SECOND_SOFT, THIRD, THIRD_SOFT;

    fun back(c: ColorScheme): Color = when (this) {
        FIRST -> c.primary; FIRST_SOFT -> c.primaryContainer; SECOND -> c.secondary; SECOND_SOFT -> c.secondaryContainer; THIRD -> c.tertiary; THIRD_SOFT -> c.tertiaryContainer
    }

    fun ink(c: ColorScheme): Color = when (this) {
        FIRST -> c.onPrimary; FIRST_SOFT -> c.onPrimaryContainer; SECOND -> c.onSecondary; SECOND_SOFT -> c.onSecondaryContainer; THIRD -> c.onTertiary; THIRD_SOFT -> c.onTertiaryContainer
    }
}

/** One tile on the wall, and the stage it opens onto. */
internal class Act(val trick: Trick, val chapter: Chapter, val title: String, val line: String, val hue: Hue, val wide: Boolean, val practice: Practice)

internal val acts: List<Act> = listOf(
    Act(
        Trick.ACCENTS, Chapter.BASICS, "Hold for more", "Hold a key, slide to an accent or a sign, and let go.", Hue.FIRST_SOFT, true,
        Practice("Hold e, slide to é and let go.", start = "Meet me at the caf")
    ),
    Act(
        Trick.EMOJI, Chapter.BASICS, "Emoji as you go", "Write the word and its emoji turns up beside it.", Hue.THIRD, false,
        Practice("Write “pizza”, then tap the emoji over the keys.")
    ),
    Act(
        Trick.UNDO, Chapter.BASICS, "Bring it back", "Deleted too much? It's one tap away.", Hue.SECOND_SOFT, false,
        Practice("Drag left from delete to rub some of this out. Then tap Bring back.", start = "I wrote all of this and I'd like to keep it")
    ),
    Act(
        Trick.SELECTION, Chapter.BASICS, "Pick it up", "Select some words and the bar turns into tools for them.", Hue.THIRD_SOFT, false,
        Practice("Double-tap a word, then tap Aa.", start = "Meet me by the big clock")
    ),
    Act(
        Trick.NUMBER_PAD, Chapter.BASICS, "Big numbers", "A field for numbers gets a proper pad.", Hue.FIRST, false,
        Practice("Type a number. The pad is just there.", "A phone number", type = KeyboardType.Phone, watches = false)
    ),
    Act(
        Trick.FIELD_KEYS, Chapter.BASICS, "@ and .com", "Beside the space bar, in email and web fields. Hold .com for the other endings.", Hue.SECOND, true,
        Practice("Write an address. @ and .com are beside the space bar.", "name@example.com", type = KeyboardType.Email, watches = false)
    ),
    Act(
        Trick.BACK_TO_LETTERS, Chapter.BASICS, "Back by itself", "A sign, a space, and you're back on the letters.", Hue.THIRD_SOFT, false,
        Practice("Tap ?123, type a 5, then a space.")
    ),
    Act(
        Trick.SLIPS, Chapter.BASICS, "Slips, caught", "Shift let go too late is put right. In the middle of a word, Send is harder to hit.", Hue.FIRST_SOFT, false,
        Practice("Turn Shift on for good, type TH, turn it off and type e. Then a space.", watches = false)
    ),
    Act(
        Trick.FLICK, Chapter.BASICS, "Flick for signs", "Flick a key down for its number or sign. Off until you want it, as it's close to a swipe.", Hue.SECOND_SOFT, false,
        Practice("Flick w straight down for a 2.")
    ),
    Act(
        Trick.SUMS, Chapter.BASICS, "12*9=", "Sums have their answer ready. /today is the date, /time the time.", Hue.SECOND, false,
        Practice("Type 12*9= and tap the answer.")
    ),
    Act(
        Trick.LAYOUTS, Chapter.BASICS, "Your letters", "AZERTY, QWERTZ, Dvorak, Colemak or Workman. Swiping goes along.", Hue.FIRST, false,
        Practice("These are your keys now. Try swiping a word.", watches = false)
    ),
    Act(
        Trick.SIZE, Chapter.BASICS, "Your size", "Taller, shorter, or with a row of numbers on top.", Hue.THIRD, false,
        Practice("This is your size now.", watches = false)
    ),

    Act(
        Trick.REPLY_PAD, Chapter.PEOPLE, "One finger answers", "Across from No to Yes, up from Brief to Warm. The words follow you.", Hue.FIRST, true,
        Practice("Tap the message over the keys, slide about, then use what you like.", message = "Dinner at ours on Friday?")
    ),
    Act(
        Trick.FOLLOW_UPS, Chapter.PEOPLE, "What next?", "Send something, and what you'd say after it is ready. It learns how you do it.", Hue.SECOND_SOFT, false,
        Practice("Send “On my way”, then tap one of the three.", message = "Where are you?")
    ),
    Act(
        Trick.POCKET, Chapter.PEOPLE, "Pocket", "Put something by for later. Two letters of its name bring it out.", Hue.THIRD_SOFT, false,
        Practice("Put something in your pocket first. Then type the first two letters of its name here.")
    ),
    Act(
        Trick.SENTENCES, Chapter.PEOPLE, "Whole sentences", "Swipe along the suggestions and they finish your sentence instead of your word.", Hue.THIRD, true,
        Practice("Swipe along the suggestions, then tap the ending you like.", start = "Can you ")
    ),

    Act(
        Trick.PROOF, Chapter.VOICE, "Look first", "What you said waits on a card. Flick it up to put it in, or aside to be rid of it.", Hue.THIRD_SOFT, false,
        Practice("Tap the microphone, say something, then flick the card up.")
    ),
    Act(
        Trick.TONE, Chapter.VOICE, "How tidy?", "From every word as you said it, to polished, to a list.", Hue.FIRST, false,
        Practice("Tap the microphone. The dial is under it.")
    ),
    Act(
        Trick.VOICE_KEYS, Chapter.VOICE, "Hold while you talk", "For digits, titles, code or emoji, only while your finger's down.", Hue.SECOND, true,
        Practice("Tap the microphone, hold Digits and say “four one five”.")
    ),
    Act(
        Trick.SPEAK_TO_PICK, Chapter.VOICE, "Say which one", "With words on offer, say the one you want, or “the second one”.", Hue.FIRST_SOFT, true,
        Practice("Type “ther”, tap the microphone and say “the second one”.")
    ),

    Act(
        Trick.SHORTHAND, Chapter.SPEED, "cn u rd ths", "Type it short, flick the space bar up, and it's written out.", Hue.THIRD, true,
        Practice("Type “cn u snd th rprt” and flick up on the space bar.")
    ),
    Act(
        Trick.BLIND, Chapter.SPEED, "Eyes closed", "Rest two fingers on the keys, then type without looking. It reads the lot at once.", Hue.SECOND_SOFT, false,
        Practice("Rest two fingers on the letters until the keys go blank. Type away, then tap Read it.")
    ),
    Act(
        Trick.SMART_TOUCH, Chapter.SPEED, "It leans your way", "Between two keys, you get the one that makes a word. The keys look the same.", Hue.FIRST_SOFT, false,
        Practice("Just type. Be sloppy about it.")
    ),
    Act(
        Trick.WORD_SWAP, Chapter.SPEED, "Swap a word", "Select one word, and others that fit come up.", Hue.FIRST, true,
        Practice("Double-tap “adress”, then tap the right one.", start = "What's your adress")
    ),

    Act(
        Trick.TRAILS, Chapter.FEEL, "Swipe trails", "What your finger leaves behind it.", Hue.SECOND_SOFT, true,
        Practice("Swipe a word.", watches = false)
    ),
    Act(
        Trick.SOUNDS, Chapter.FEEL, "Key sounds", "Twelve of them, and never while alo is listening.", Hue.FIRST, false,
        Practice("Type, and listen. Your phone has to have its sound on.", watches = false)
    ),
    Act(
        Trick.KEY_CAPS, Chapter.FEEL, "Key caps", "What the keys are made of, and the shape of Enter.", Hue.THIRD, false,
        Practice("These are your keys now.", watches = false)
    ),
    Act(
        Trick.LENS, Chapter.FEEL, "The lens", "Slide along the space bar and see where you are. Higher up, you go by words, then by sentences.", Hue.THIRD_SOFT, true,
        Practice("Slide along the space bar, and then higher.", start = "Your words run past, and the cursor stays where you can see it. Handy, isn't it?")
    ),
    Act(
        Trick.STICKERS, Chapter.FEEL, "Your stickers", "Anything in a photo, cut out on this phone. They're over the emoji, in apps that take them.", Hue.SECOND, true,
        Practice("Your stickers are at the top of the emoji.", watches = false)
    ),
)
