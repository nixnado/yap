package com.yapdictate.android.core

/** Something you can change, by every name you might look for it under. [page] is the page of Settings it's on. */
class SettingEntry(val title: String, val page: String, val keywords: String = "", val trick: Trick? = null)

/** What Settings can find. */
object SettingsIndex {
    private fun on(page: String, vararg entries: Pair<String, String>) = entries.map { (title, keywords) -> SettingEntry(title, page, keywords) }

    val entries: List<SettingEntry> =
        on(
            "Keyboard",
            "alo Keyboard" to "turn on enable switch default", "Keyboard corners" to "curve style rounded inward outward", "Adaptive keys" to "hitbox reach thumbs organic size",
            "Letter layout" to "azerty qwertz dvorak colemak workman qwerty", "Paste bar" to "clipboard copied", "Key press pop-up" to "preview letter magnify", "Word suggestions" to "predictions next word bar",
            "Autocorrect" to "typos fix spelling", "Glide typing" to "swipe slide gesture", "Sums and shortcuts" to "maths calculate calculator date today time", "Links without trackers" to "clean utm url privacy paste",
            "What it has learned" to "forget sentences dictionary reset", "Clipboard history" to "copied keep hours pins", "Try the keyboard" to "test practice"
        ) + on(
            "Dictation", "Remove filler words" to "um uh like", "Fix self-corrections" to "restarts no wait", "Smart punctuation" to "commas dash", "Auto-capitalize" to "capitals uppercase",
            "Raise to talk" to "ear lift gesture listen messages aloud", "Send answers by itself" to "ear lift reply automatically", "Copy dictations automatically" to "clipboard"
        ) + on("VocabAndSnippets", "Personal vocabulary" to "names jargon dictionary words", "Snippets" to "text expansion phrases trigger") +
        on("Ambient", "Listen when alo opens" to "auto start launch", "Flip to pause" to "face down turn over", "Knock to mark" to "back tap bookmark moment", "Voices by direction" to "stereo microphones speakers", "Words you're waiting for" to "alert notification mention name keyword") +
        on("Sounds", "Sounds" to "start stop chime click pack marimba typewriter volume") +
        on("Privacy", "Privacy Lock" to "hide secure lock", "Ghost Mode" to "bluetooth nobody records me anonymous", "Allow cloud recognition" to "google offline speech", "Your Mac while locked" to "privacy", "Save your history as a file" to "export backup transcripts markdown", "Delete dictations" to "clear erase history", "Delete what Ambient heard" to "clear erase timeline meetings") +
        on("AiAndVoices", "Gemini Nano" to "ai download model", "Polish dictations" to "grammar proofread", "AI Catch-Up" to "summary recap", "Offline speech" to "language download", "Voices alo knows" to "speaker voiceprint forget") +
        on("MacSync", "Pair your Mac" to "computer pin tailscale connect again alo id", "Dictate with your Mac" to "compute offload", "Auto-paste on Mac" to "cursor insert", "Sync automatically" to "history", "Keep up with your Mac" to "ambient transcripts background fetch follow", "Unpair" to "disconnect forget remove") +
        on("Haptics", "Haptics" to "vibration buzz feel strength", "Voice taps" to "syllables") +
        on("Themes", "Theme" to "colour color palette wallpaper alo originals yap tribute look style design ribbon pearl", "Brightness" to "light dark auto night", "True black" to "amoled oled") +
        on("Widgets", "Widgets" to "home screen launchpad catch-up rhythm dashboard", "Quick Settings tiles" to "shade toggle") +
        on("New", "What's new" to "changes version updates release") + on("About", "About & licenses" to "version open source credits") +
        listOf(
            SettingEntry("Accents", "", "long press diacritics alternates", Trick.ACCENTS), SettingEntry("Keyboard size", "", "height one-handed bigger smaller", Trick.SIZE),
            SettingEntry("Number row", "", "digits numbers", Trick.NUMBER_PAD), SettingEntry("Key shapes", "", "caps keycaps", Trick.KEY_CAPS), SettingEntry("Swipe trails", "", "glide trail", Trick.TRAILS),
            SettingEntry("Key sounds", "", "click typing mechanical", Trick.SOUNDS), SettingEntry("Lens", "", "space bar cursor trackpad", Trick.LENS), SettingEntry("Shorthand", "", "vowels abbreviations txt", Trick.SHORTHAND),
            SettingEntry("Blind typing", "", "without looking eyes", Trick.BLIND), SettingEntry("Reply pad", "", "answers yes no", Trick.REPLY_PAD), SettingEntry("Follow-ups", "", "next message", Trick.FOLLOW_UPS),
            SettingEntry("Pocket", "", "drafts save later", Trick.POCKET), SettingEntry("Whole sentences", "", "prediction finish", Trick.SENTENCES), SettingEntry("Look first", "", "proof card review dictation", Trick.PROOF),
            SettingEntry("Tone", "", "polished casual bullets", Trick.TONE), SettingEntry("Speak to pick", "", "voice choose suggestion", Trick.SPEAK_TO_PICK), SettingEntry("Stickers", "", "cut out photo", Trick.STICKERS),
            SettingEntry("Flick for signs", "", "swipe down symbols", Trick.FLICK), SettingEntry("Undo", "", "bring back deleted", Trick.UNDO), SettingEntry("Emoji suggestions", "", "smiley", Trick.EMOJI)
        )

    /** Every word has to begin a word of the title or the keywords. Titles come first. */
    fun find(query: String, most: Int = 8): List<SettingEntry> {
        val words = SearchAll.words(query)
        if (words.isEmpty()) return emptyList()
        return entries.mapNotNull { entry ->
            val title = SearchAll.words(entry.title)
            val all = title + SearchAll.folded(entry.keywords).split(' ', '-')
            if (words.all { w -> all.any { it.startsWith(w) } }) entry to words.count { w -> title.any { it.startsWith(w) } } else null
        }.sortedByDescending { it.second }.map { it.first }.take(most)
    }
}
