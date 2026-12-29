package com.yapdictate.android.core

import kotlinx.serialization.Serializable
import java.util.UUID

@Serializable
enum class YapDictationSource(val wireValue: String, val displayLabel: String) {
    APP("app", "alo"),
    KEYBOARD("keyboard", "Keyboard"),
    WIDGET("actionButton", "Widget"),
    TILE("actionButton", "Quick Tile"),
    MAC("mac", "Mac");

    companion object {
        fun fromWire(value: String): YapDictationSource = when (value.lowercase()) {
            "keyboard" -> KEYBOARD
            "actionbutton", "widget", "tile" -> WIDGET
            "mac" -> MAC
            else -> APP
        }
    }
}

@Serializable
enum class YapTurnSource(val wireValue: String, val displayLabel: String) {
    AMBIENT("ambient", "Ambient"),
    MEETING("meeting", "Meeting");

    companion object {
        fun fromWire(value: String): YapTurnSource =
            if (value.equals("meeting", ignoreCase = true)) MEETING else AMBIENT
    }
}

@Serializable
enum class YapSoundTag(val label: String) {
    DECISION("Decision"),
    ACTION_ITEM("Action"),
    QUESTION("Question"),
    FOCUS("Focus")
}

@Serializable
enum class YapCatchUpWindow(val minutes: Int, val shortLabel: String, val displayTitle: String) {
    FIVE(5, "5m", "5 min"),
    TEN(10, "10m", "10 min"),
    FIFTEEN(15, "15m", "15 min");

    val millis: Long get() = minutes * 60_000L
}

/** What the whole app is cut from: its shapes, its paper and how it moves. Each has colours of its own. */
@Serializable
enum class YapStyle(val label: String, val about: String) {
    ORIGINALS("alo Originals", "One ribbon, quiet paper"),
    TRIBUTE("Yap Tribute", "Loud, chunky, every colour at once"),
}

enum class YapThemeGroup(val label: String, val about: String) {
    ELECTRIC("Electric", "Colours that clash on purpose"),
    SOAKED("Soaked", "One colour floods the whole screen"),
    SOFTER("Softer", "Just as many colours, turned down a little"),
    ORIGINAL("Classics", "One colour each, and your wallpaper's"),
    /** Those of alo Originals. */
    RIBBON("Ribbons", "One runs into the next, with a flick at the end"),
}

@Serializable
enum class YapThemeMode(val label: String, val group: YapThemeGroup = YapThemeGroup.ORIGINAL) {
    // Names are saved in settings, so they stay put; labels are free to change.
    YAP_ORANGE("Signature"),
    DYNAMIC("Wallpaper"),
    OCEAN("Ocean"),
    MINT("Mint"),
    GRAPE("Grape"),
    ROSE("Rose"),
    CITRUS("Citrus"),
    MONO("Mono"),

    NEON("Neon", YapThemeGroup.ELECTRIC),
    ACID("Acid", YapThemeGroup.ELECTRIC),
    ARCADE("Arcade", YapThemeGroup.ELECTRIC),
    VOLCANO("Volcano", YapThemeGroup.ELECTRIC),
    AURORA("Aurora", YapThemeGroup.ELECTRIC),
    MIAMI("Miami", YapThemeGroup.ELECTRIC),

    COBALT("Cobalt", YapThemeGroup.SOAKED),
    CHERRY("Cherry", YapThemeGroup.SOAKED),
    JUNGLE("Jungle", YapThemeGroup.SOAKED),
    ULTRAVIOLET("Ultraviolet", YapThemeGroup.SOAKED),
    TANGERINE("Tangerine", YapThemeGroup.SOAKED),
    LAGOON("Lagoon", YapThemeGroup.SOAKED),

    BUBBLEGUM("Bubblegum", YapThemeGroup.SOFTER),
    SUNSET("Sunset", YapThemeGroup.SOFTER),
    SUNFLOWER("Sunflower", YapThemeGroup.SOFTER),
    SHERBET("Sherbet", YapThemeGroup.SOFTER),
    PEACOCK("Peacock", YapThemeGroup.SOFTER),
    MATCHA("Matcha", YapThemeGroup.SOFTER),

    PEARL("Pearl", YapThemeGroup.RIBBON),
    DUSK("Dusk", YapThemeGroup.RIBBON),
    MOSS("Moss", YapThemeGroup.RIBBON),
    CLAY("Clay", YapThemeGroup.RIBBON),
    INK("Ink", YapThemeGroup.RIBBON);

    companion object {
        /** The ones there are to pick from in [style]. The wallpaper goes with both. */
        fun of(style: YapStyle): List<YapThemeMode> = if (style == YapStyle.ORIGINALS) entries.filter { it.group == YapThemeGroup.RIBBON } + DYNAMIC else entries.filter { it.group != YapThemeGroup.RIBBON }
    }
}

@Serializable
enum class YapBrightness(val label: String) { SYSTEM("Auto"), LIGHT("Light"), DARK("Dark") }

/** Everything that decides Yap's colours. */
data class YapLook(
    val mode: YapThemeMode = YapThemeMode.DYNAMIC,
    val brightness: YapBrightness = YapBrightness.SYSTEM,
    val trueBlack: Boolean = false,
    val style: YapStyle = YapStyle.TRIBUTE,
) {
    /** What it's called where there's room for a few words. */
    val label: String get() = if (style == YapStyle.ORIGINALS) "${style.label} · ${mode.label}" else mode.label
}

/** Which way the keyboard's top corners go. */
@Serializable
enum class KeyboardCurve(val label: String, val subtitle: String) {
    INWARD("Inward", "The keyboard's corners are rounded off"),
    OUTWARD("Outward", "The keyboard curves up around the app"),
}

@Serializable
enum class AdaptiveKeyMode(val label: String, val subtitle: String) {
    OFF("Off", "Uniform standard key widths"),
    HITBOX_ONLY("Smart hitboxes", "Invisible touch targets adapt to your thumbs"),
    ORGANIC("Organic sizing", "Keys subtly grow and shrink to fit your reach")
}

/** How long clipboard history holds on to what you copied. */
@Serializable
enum class ClipboardKeep(val label: String, val millis: Long) {
    NOTHING("Off", 0),
    HOUR("1 hour", 60 * 60_000L),
    DAY("24 hours", 24 * 60 * 60_000L),
    WEEK("7 days", 7 * 24 * 60 * 60_000L),
}

@Serializable
data class YapClipboardItem(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val text: String,
    val createdAtMillis: Long = System.currentTimeMillis(),
    val pinned: Boolean = false,
)

@Serializable
data class YapDictationItem(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val formattedText: String,
    val rawText: String = formattedText,
    val createdAtMillis: Long = System.currentTimeMillis(),
    val source: YapDictationSource = YapDictationSource.APP,
    val wordCount: Int = countWords(formattedText),
    /** True once Gemini Nano has proofread this dictation. */
    val polished: Boolean = false,
) {
    companion object {
        fun countWords(text: String): Int =
            text.trim().split(Regex("\\s+")).count { it.isNotBlank() }
    }
}

@Serializable
data class YapTranscriptTurn(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val speaker: String = "You",
    val text: String,
    val timestampMillis: Long = System.currentTimeMillis(),
    val source: YapTurnSource = YapTurnSource.AMBIENT,
    val soundTags: List<YapSoundTag> = emptyList(),
    /** Stable id of the voice cluster this turn was attributed to (null = not diarized). */
    val speakerKey: String? = null,
    /** Your Mac heard it, and not this phone. */
    val mac: Boolean = false,
    /** The one in People who said it, where you've said so of this very line. */
    val person: String? = null,
) {
    /** Lines from before that was written down. A Mac makes its ids from what they stand for, and a phone at random. */
    internal fun withOrigin(): YapTranscriptTurn = if (!mac && id.length == 36 && id[14] == '5') copy(mac = true, speaker = macVoice(speaker)) else this

    companion object {
        internal const val ON_MAC = " · Mac"
        /** Its "Speaker 2" is somebody else than this phone's. */
        internal fun macVoice(label: String): String = if (Regex("Speaker \\w{1,3}").matches(label)) label + ON_MAC else label
    }
}

/** A stretch of time you had Yap forget. */
@Serializable
data class ForgottenSpan(val from: Long, val to: Long)

@Serializable
data class YapMomentBookmark(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val timestampMillis: Long = System.currentTimeMillis(),
    val offsetSeconds: Int = 0,
    val source: YapTurnSource = YapTurnSource.AMBIENT,
    val note: String = ""
) {
    val offsetLabel: String
        get() {
            val mins = offsetSeconds / 60
            val secs = offsetSeconds % 60
            return "%02d:%02d".format(mins, secs)
        }
}

@Serializable
data class YapVocabularyEntry(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val spokenForm: String,
    val replacement: String,
    val updatedAtSeconds: Double = System.currentTimeMillis() / 1000.0,
    val isDeleted: Boolean = false
)

@Serializable
data class YapSnippet(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val trigger: String,
    val expansion: String,
    val updatedAtSeconds: Double = System.currentTimeMillis() / 1000.0,
    val isDeleted: Boolean = false
)

@Serializable
data class YapFormattingConfig(
    val removeFillerWords: Boolean = true,
    val cleanSelfRepairs: Boolean = true,
    val smartPunctuation: Boolean = true,
    val autoCapitalize: Boolean = true
)

@Serializable
data class YapSettings(
    val formatting: YapFormattingConfig = YapFormattingConfig(),
    val defaultCatchUpWindow: YapCatchUpWindow = YapCatchUpWindow.TEN,
    val privacyLockEnabled: Boolean = false,
    /** Your Mac may write down what you dictate while Privacy Lock is on. */
    val macWhileLocked: Boolean = false,
    val autoCopyDictations: Boolean = true,
    val autoSyncEnabled: Boolean = true,
    /** Fetches what the paired Mac hears by itself, and not only along with a dictation. */
    val followMac: Boolean = true,
    val autoPasteToMacEnabled: Boolean = true,
    /** Let the paired Mac's speech model read dictations when it's there and free. */
    val macDictation: Boolean = true,
    val preferOnDeviceRecognition: Boolean = true,
    /**
     * You've agreed that speech may go to the phone's default recognizer, which can send it to
     * Google. Off, nothing but on-device recognition and your own Mac ever hears you.
     */
    val allowCloudRecognition: Boolean = false,
    val hapticFeedbackEnabled: Boolean = true,
    /** 0.3–1.0 multiplier applied to every haptic pattern. */
    val hapticStrength: Float = 1f,
    /** Soft taps on each syllable while dictating. */
    val voiceHaptics: Boolean = true,
    val keyboardSuggestions: Boolean = true,
    val keyboardAutocorrect: Boolean = true,
    val keyboardGlideTyping: Boolean = true,
    val keyboardAdaptiveMode: AdaptiveKeyMode = AdaptiveKeyMode.ORGANIC,
    val keyboardCurve: KeyboardCurve = KeyboardCurve.INWARD,
    val keyboardKeyPreview: Boolean = true,
    val keyboardClipboardStrip: Boolean = true,
    val clipboardKeep: ClipboardKeep = ClipboardKeep.DAY,
    /** Pinned clips go when their time is up, like the rest. */
    val clipboardPinsExpire: Boolean = false,
    /** Read chat notifications, for the people you've added. Android asks you as well. */
    val peopleChats: Boolean = false,
    /** Chats between alo IDs, straight from device to device on the same Wi-Fi. */
    val nearChats: Boolean = false,
    val peopleKeep: MessageKeep = MessageKeep.MONTH,
    /** When Privacy Lock last came off: what was said before that and isn't kept yet never will be. */
    val peopleSinceMillis: Long = 0,
    val tricks: KeyboardTricks = KeyboardTricks(),
    val aiPolishDictations: Boolean = true,
    val aiCatchUp: Boolean = true,
    /** Lift the phone to your ear to dictate; lower it to finish. */
    val raiseToTalk: Boolean = true,
    /** What you answer somebody with the phone at your ear goes out by itself, a moment after. */
    val earSends: Boolean = true,
    /** Turn the phone face down to pause listening; turn it back up to resume. */
    val flipToPause: Boolean = true,
    /** You've been asked whether Yap may look for others nearby in Ghost Mode. */
    val askedToNotice: Boolean = false,
    /** Knock twice on the back of the phone to mark the moment, while it's listening. */
    val knockToMark: Boolean = false,
    /** Ambient starts by itself when Yap is opened. */
    val ambientOnOpen: Boolean = false,
    /** A notification when one of [watchWords] is said while Ambient listens. */
    val mentionAlerts: Boolean = false,
    /** Words and short phrases, with commas between them. */
    val watchWords: String = "",
    /** Yap makes a sound as it starts and stops listening. */
    val sounds: Boolean = false,
    val soundPack: String = "classic",
    /** Use both microphones to tell speakers apart by direction. */
    val speakerDirection: Boolean = true,
    /** How you appear on another phone in a shared meeting. */
    val ownerName: String = "",
    val style: YapStyle = YapStyle.TRIBUTE,
    /** The colours of Yap Tribute, and those of alo Originals: going back finds them as they were. */
    val themeMode: YapThemeMode = YapThemeMode.DYNAMIC,
    val ribbon: YapThemeMode = YapThemeMode.PEARL,
    val brightness: YapBrightness = YapBrightness.SYSTEM,
    /** Pure black backgrounds in dark themes, for AMOLED screens. */
    val trueBlack: Boolean = false,
    val macCompanionHost: String = "",
    val macCompanionPort: Int = 48391,
    val vocabulary: List<YapVocabularyEntry> = defaultVocabulary(),
    val snippets: List<YapSnippet> = defaultSnippets()
) {
    /** Somebody can write to you here at all. */
    val hasChats: Boolean get() = peopleChats || nearChats

    val look: YapLook get() = YapLook(if (style == YapStyle.ORIGINALS) ribbon else themeMode, brightness, trueBlack, style)
    val activeVocabulary: List<YapVocabularyEntry> get() = vocabulary.filter { !it.isDeleted }
    val activeSnippets: List<YapSnippet> get() = snippets.filter { !it.isDeleted }

    companion object {
        fun defaultVocabulary(): List<YapVocabularyEntry> = listOf(
            YapVocabularyEntry(
                id = "DEFAULT-VOCAB-1",
                spokenForm = "alo",
                replacement = "alo",
                updatedAtSeconds = 1_700_000_000.0
            ),
            YapVocabularyEntry(
                id = "DEFAULT-VOCAB-2",
                spokenForm = "parakeet",
                replacement = "Parakeet",
                updatedAtSeconds = 1_700_000_000.0
            ),
            YapVocabularyEntry(
                id = "DEFAULT-VOCAB-3",
                spokenForm = "tailscale",
                replacement = "Tailscale",
                updatedAtSeconds = 1_700_000_000.0
            )
        )

        fun defaultSnippets(): List<YapSnippet> = listOf(
            YapSnippet(
                id = "DEFAULT-SNIP-1",
                trigger = "on my way",
                expansion = "On my way — be there in 10 minutes!",
                updatedAtSeconds = 1_700_000_000.0
            ),
            YapSnippet(
                id = "DEFAULT-SNIP-2",
                trigger = "my calendar",
                expansion = "Let's grab 15 minutes this week — send me a slot that works for you.",
                updatedAtSeconds = 1_700_000_000.0
            )
        )
    }
}

@Serializable
data class YapSyncState(
    val deviceId: String = UUID.randomUUID().toString().uppercase(),
    val macName: String? = null,
    val host: String? = null,
    val port: Int = 48391,
    val token: String? = null,
    /** Names the pairing's key once the Mac has proved it encrypts: from then on, nothing else will do. */
    val sealedKey: String? = null,
    /** This phone's own key for pairing, the same for every Mac. */
    val identityKey: String? = null,
    /** The Mac's, as pairing proved it. None from a pairing made before this was kept, and an ID can't go over one of those. */
    val macPublicKey: String? = null,
    val lastSyncedAtSeconds: Double? = null,
    val lastErrorMessage: String? = null,
    val deletedDictationIds: List<String> = emptyList()
) {
    val isPaired: Boolean get() = !token.isNullOrBlank() && !host.isNullOrBlank()
    val isSealed: Boolean get() = isPaired && sealedKey != null
    val endpointDisplay: String get() = if (host.isNullOrBlank()) "" else "$host:$port"
}

data class YapCatchUpSummary(
    val window: YapCatchUpWindow,
    val generatedAtMillis: Long,
    val headline: String,
    val bullets: List<String>,
    val turnCount: Int,
    val speakerCount: Int,
    val speakers: List<String>,
    val timeSpanDescription: String,
    val engineDescription: String,
    val isPrivacyLocked: Boolean
) {
    val isEmpty: Boolean get() = bullets.isEmpty()

    val shareableText: String
        get() = buildString {
            appendLine(headline)
            bullets.forEach { appendLine("• $it") }
            append(timeSpanDescription)
        }
}
