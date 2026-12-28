package com.yapdictate.android.ui.screens

import com.yapdictate.android.ui.components.belowBar
import com.yapdictate.android.ui.components.PageBar
import com.yapdictate.android.ui.components.folds
import com.yapdictate.android.ui.components.underBar
import com.yapdictate.android.ui.theme.carved
import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.graphics.drawable.Icon as AndroidIcon
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.NewReleases
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.Spellcheck
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.Vibration
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.Widgets
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.yapdictate.android.BuildConfig
import com.yapdictate.android.MainActivity
import com.yapdictate.android.R
import com.yapdictate.android.SetupStatus
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.core.DiscoveryStatus
import com.yapdictate.android.core.PairingCantBeSealed
import com.yapdictate.android.core.SyncActivity
import com.yapdictate.android.core.WatchWords
import com.yapdictate.android.core.WhatsNew
import com.yapdictate.android.core.YapBrightness
import com.yapdictate.android.core.YapSnippet
import com.yapdictate.android.core.YapVocabularyEntry
import com.yapdictate.android.service.SoundPack
import com.yapdictate.android.service.YapAmbientTile
import com.yapdictate.android.service.YapGhostTile
import com.yapdictate.android.service.YapMeetingTile
import com.yapdictate.android.service.YapQuickTileService
import com.yapdictate.android.speech.OfflineSpeech
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.speech.YapSpeechSupport
import com.yapdictate.android.ui.components.LocalPageRoom
import com.yapdictate.android.ui.components.YapActionPair
import com.yapdictate.android.ui.components.YapSegmentedActionRow
import com.yapdictate.android.ui.components.YapSegmentedNavRow
import com.yapdictate.android.ui.components.YapSegmentedSection
import com.yapdictate.android.ui.components.YapSegmentedSwitchRow
import com.yapdictate.android.ui.components.yapSegmentedItemColors
import com.yapdictate.android.widget.YapCatchUpWidgetReceiver
import com.yapdictate.android.widget.YapDashboardWidgetReceiver
import com.yapdictate.android.widget.YapLaunchpadWidgetReceiver
import com.yapdictate.android.widget.YapRhythmWidgetReceiver
import com.yapdictate.android.widget.YapQuickDictateWidgetReceiver
import com.yapdictate.android.ui.screens.playground.PlaygroundDoor
import com.yapdictate.android.yap
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

internal enum class SettingsPage(val title: String, val subtitle: String = "") {
    Hub("Settings", "Tune alo on this Pixel"),
    Keyboard("alo Keyboard", "Adaptive keys, glide & clipboard"),
    Haptics("Haptics Lab", "Pixel motor textures"),
    AiAndVoices("On-device AI & Voices", "Gemini Nano & voiceprints"),
    MacSync("Your Mac", "Encrypted LAN & Tailscale sync"),
    Dictation("Dictation & Formatting", "Cleanup & gestures"),
    Ambient("Ambient", "Listening around you"),
    Sounds("Sounds", "What alo sounds like"),
    Privacy("Privacy", "Lock, Ghost Mode & your data"),
    VocabAndSnippets("Vocabulary & Snippets", "Custom names & triggers"),
    Widgets("Widgets & Shortcuts", "Home screen & shade"),
    Themes("Themes", "alo Originals, Yap Tribute & brightness"),
    New("What's new", "Tap one to try it"),
    About("About & Licenses", "Open source attributions"),
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun SettingsScreen(activity: MainActivity, setup: SetupStatus, resumeTick: Int) {
    val app = activity.yap
    var page by rememberSaveable { mutableStateOf(SettingsPage.Hub) }
    LaunchedEffect(activity.openSettings) {
        activity.openSettings?.let { name -> page = SettingsPage.entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: page }
        activity.openSettings = null
    }

    BackHandler(enabled = page != SettingsPage.Hub) {
        app.haptics.keyTick()
        page = SettingsPage.Hub
    }

    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<androidx.compose.ui.unit.IntOffset>()
    val effects = MaterialTheme.motionScheme.fastEffectsSpec<Float>()

    AnimatedContent(
        targetState = page,
        transitionSpec = {
            if (targetState != SettingsPage.Hub) {
                (slideInHorizontally(spatial) { it / 4 } + fadeIn(effects))
                    .togetherWith(slideOutHorizontally(spatial) { -it / 6 } + fadeOut(effects))
            } else {
                (slideInHorizontally(spatial) { -it / 4 } + fadeIn(effects))
                    .togetherWith(slideOutHorizontally(spatial) { it / 6 } + fadeOut(effects))
            }
        },
        label = "settingsPage",
    ) { current ->
        if (current == SettingsPage.Hub) {
            SettingsHub(
                activity = activity,
                setup = setup,
                resumeTick = resumeTick,
                onOpen = {
                    app.haptics.lightClick()
                    page = it
                },
            )
        } else {
            SettingsSubPage(
                title = current.title,
                subtitle = current.subtitle,
                onBack = {
                    app.haptics.keyTick()
                    page = SettingsPage.Hub
                },
            ) {
                when (current) {
                    SettingsPage.Keyboard -> KeyboardSettingsContent(activity, setup)
                    SettingsPage.Haptics -> HapticsLab(activity)
                    SettingsPage.AiAndVoices -> {
                        AiSection(activity, resumeTick)
                        VoicesSection()
                    }
                    SettingsPage.MacSync -> MacSection(activity)
                    SettingsPage.Dictation -> DictationSection(activity)
                    SettingsPage.VocabAndSnippets -> VocabAndSnippetsSection(activity)
                    SettingsPage.Widgets -> WidgetsSection(activity)
                    SettingsPage.Themes -> ThemeSettings(activity)
                    SettingsPage.Ambient -> AmbientSection(activity)
                    SettingsPage.Sounds -> SoundsSection(activity)
                    SettingsPage.Privacy -> PrivacySection(activity)
                    SettingsPage.New -> WhatsNewSection(activity) { name -> page = SettingsPage.valueOf(name) }
                    SettingsPage.About -> AboutAndLicenses()
                    SettingsPage.Hub -> Unit
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun SettingsHub(
    activity: MainActivity,
    setup: SetupStatus,
    resumeTick: Int,
    onOpen: (SettingsPage) -> Unit,
) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val sync by repo.syncState.collectAsState()
    val nano by YapNano.status.collectAsState()
    val voices by YapSpeakers.profiles.collectAsState()
    val colors = MaterialTheme.colorScheme
    val room = LocalPageRoom.current
    val dir = LocalLayoutDirection.current
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()

    LaunchedEffect(resumeTick) { YapNano.refresh(app) }

    Column(
        Modifier
            .fillMaxSize()
            .folds(scrollBehavior)
    ) {
        PageBar("Settings", scrollBehavior, about = "On-device dictation, keyboard & Mac sync")

        Column(
            Modifier
                .fillMaxSize()
                .underBar()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(
                    start = room.calculateStartPadding(dir) + 16.dp,
                    end = room.calculateEndPadding(dir) + 16.dp,
                    top = belowBar(8.dp),
                    bottom = room.calculateBottomPadding() + 16.dp,
                ),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            var query by rememberSaveable { mutableStateOf("") }
            SettingsSearch(query, { query = it }) { entry ->
                app.haptics.lightClick()
                query = ""
                if (entry.trick != null) { activity.playFirst = entry.trick; activity.playing = true } else onOpen(entry.page)
            }
            if (query.isNotBlank()) return@Column
            PlaygroundDoor(settings.tricks.done.size, { app.haptics.lightClick(); activity.playing = true })

            // Group 1: Core Experience
            YapSegmentedSection("Typing & dictation") {
                YapSegmentedNavRow(
                    index = 0, count = 4,
                    icon = Icons.Rounded.Keyboard,
                    iconBg = colors.primaryContainer,
                    iconFg = colors.onPrimaryContainer,
                    title = "alo Keyboard",
                    subtitle = buildString {
                        append(
                            when {
                                setup.keyboardSelected -> "Active"
                                setup.keyboardEnabled -> "Enabled"
                                else -> "Off"
                            }
                        )
                        append(" · ${settings.keyboardAdaptiveMode.label}")
                    },
                    onClick = { onOpen(SettingsPage.Keyboard) },
                )
                YapSegmentedNavRow(
                    index = 1, count = 4,
                    icon = Icons.Rounded.Mic,
                    iconBg = colors.secondaryContainer,
                    iconFg = colors.onSecondaryContainer,
                    title = "Dictation & Formatting",
                    subtitle = buildList {
                        if (settings.formatting.removeFillerWords) add("Fillers")
                        if (settings.formatting.cleanSelfRepairs) add("Restarts")
                        if (settings.formatting.smartPunctuation) add("Punctuation")
                    }.ifEmpty { listOf("Raw output") }.joinToString(" · "),
                    onClick = { onOpen(SettingsPage.Dictation) },
                )
                YapSegmentedNavRow(
                    index = 2, count = 4,
                    icon = Icons.Rounded.Spellcheck,
                    iconBg = colors.tertiaryContainer,
                    iconFg = colors.onTertiaryContainer,
                    title = "Vocabulary & Snippets",
                    subtitle = "${settings.activeVocabulary.count()} terms · ${settings.activeSnippets.count()} snippets",
                    onClick = { onOpen(SettingsPage.VocabAndSnippets) },
                )
                YapSegmentedNavRow(
                    index = 3, count = 4,
                    icon = Icons.Rounded.Hearing,
                    iconBg = colors.primaryContainer,
                    iconFg = colors.onPrimaryContainer,
                    title = "Ambient",
                    subtitle = listOfNotNull(
                        "Listens when alo opens".takeIf { settings.ambientOnOpen },
                        "Waits for ${WatchWords.parse(settings.watchWords).size} word${if (WatchWords.parse(settings.watchWords).size == 1) "" else "s"}".takeIf { settings.mentionAlerts && settings.watchWords.isNotBlank() },
                        "Knock to mark".takeIf { settings.knockToMark }
                    ).joinToString(" · ").ifEmpty { "Word alerts, knocks & starting by itself" },
                    onClick = { onOpen(SettingsPage.Ambient) },
                )
            }

            // Group 2: Intelligence, Feel & Devices
            YapSegmentedSection("Intelligence & devices") {
                YapSegmentedNavRow(
                    index = 0, count = 4,
                    icon = Icons.Rounded.AutoAwesome,
                    iconBg = colors.tertiaryContainer,
                    iconFg = colors.onTertiaryContainer,
                    title = "On-device AI & Voices",
                    subtitle = buildString {
                        append(
                            when (nano) {
                                NanoStatus.Ready -> "Gemini Nano ready"
                                NanoStatus.Downloadable -> "Gemini Nano available"
                                is NanoStatus.Downloading -> "Downloading Gemini Nano…"
                                NanoStatus.Checking -> "Checking AICore…"
                                is NanoStatus.Unavailable -> "Rule-based mode"
                            }
                        )
                        if (voices.isNotEmpty()) append(" · ${voices.size} voice${if (voices.size == 1) "" else "s"}")
                    },
                    onClick = { onOpen(SettingsPage.AiAndVoices) },
                )
                YapSegmentedNavRow(
                    index = 1, count = 4,
                    icon = Icons.Rounded.Vibration,
                    iconBg = colors.primaryContainer,
                    iconFg = colors.onPrimaryContainer,
                    title = "Haptics Lab",
                    subtitle = if (settings.hapticFeedbackEnabled) {
                        "On · ${(settings.hapticStrength * 100).roundToInt()}%" + if (settings.voiceHaptics) " · voice taps" else ""
                    } else "Off",
                    onClick = { onOpen(SettingsPage.Haptics) },
                )
                YapSegmentedNavRow(
                    index = 2, count = 4,
                    icon = Icons.Rounded.Laptop,
                    iconBg = colors.secondaryContainer,
                    iconFg = colors.onSecondaryContainer,
                    title = "Your Mac",
                    subtitle = if (sync.isPaired) {
                        "Paired with ${sync.macName ?: "Mac"}" + if (settings.autoPasteToMacEnabled) " · auto-paste" else ""
                    } else "Not paired · local Wi-Fi or Tailscale",
                    onClick = { onOpen(SettingsPage.MacSync) },
                )
                YapSegmentedNavRow(
                    index = 3, count = 4,
                    icon = Icons.Rounded.Widgets,
                    iconBg = colors.surfaceContainerHighest,
                    iconFg = colors.onSurface,
                    title = "Widgets & Shortcuts",
                    subtitle = "Five widgets, four Quick Settings tiles",
                    onClick = { onOpen(SettingsPage.Widgets) },
                )
            }

            // Group 3: Look & privacy
            YapSegmentedSection("Look & privacy") {
                YapSegmentedNavRow(
                    index = 0, count = 3,
                    icon = Icons.Rounded.Palette,
                    iconBg = colors.primary,
                    iconFg = colors.onPrimary,
                    title = "Themes",
                    subtitle = settings.look.label + if (settings.trueBlack && settings.brightness != YapBrightness.LIGHT) " · True black" else "",
                    onClick = { onOpen(SettingsPage.Themes) },
                )
                YapSegmentedNavRow(
                    index = 1, count = 3,
                    icon = Icons.AutoMirrored.Rounded.VolumeUp,
                    iconBg = colors.tertiary,
                    iconFg = colors.onTertiary,
                    title = "Sounds",
                    subtitle = if (settings.sounds) SoundPack.of(settings.soundPack).title else "Off",
                    onClick = { onOpen(SettingsPage.Sounds) },
                )
                YapSegmentedNavRow(
                    index = 2, count = 3,
                    icon = if (settings.privacyLockEnabled) Icons.Rounded.Lock else Icons.Rounded.LockOpen,
                    iconBg = colors.secondary,
                    iconFg = colors.onSecondary,
                    title = "Privacy",
                    subtitle = if (settings.privacyLockEnabled) "Privacy Lock is on" else "Privacy Lock, Ghost Mode & your data",
                    onClick = { onOpen(SettingsPage.Privacy) },
                )
            }

            // Group 4: About
            YapSegmentedSection {
                YapSegmentedNavRow(
                    index = 0, count = 2,
                    icon = Icons.Rounded.NewReleases,
                    iconBg = colors.tertiaryContainer,
                    iconFg = colors.onTertiaryContainer,
                    title = "What's new",
                    subtitle = WhatsNew.editions.first().news.take(3).joinToString(" · ") { it.title },
                    onClick = { onOpen(SettingsPage.New) },
                )
                YapSegmentedNavRow(
                    index = 1, count = 2,
                    icon = Icons.Rounded.Info,
                    iconBg = colors.surfaceContainerHighest,
                    iconFg = colors.onSurface,
                    title = "About & Licenses",
                    subtitle = "alo for Android · ${BuildConfig.VERSION_NAME}",
                    onClick = { onOpen(SettingsPage.About) },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun SettingsSubPage(
    title: String,
    subtitle: String,
    onBack: () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val room = LocalPageRoom.current
    val dir = LocalLayoutDirection.current
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()

    Column(
        Modifier
            .fillMaxSize()
            .folds(scrollBehavior)
    ) {
        PageBar(title, scrollBehavior, about = subtitle, onBack = onBack)
        Column(
            Modifier
                .fillMaxSize()
                .underBar()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(
                    start = room.calculateStartPadding(dir) + 16.dp,
                    end = room.calculateEndPadding(dir) + 16.dp,
                    top = belowBar(8.dp),
                    bottom = room.calculateBottomPadding() + 24.dp,
                ),
            verticalArrangement = Arrangement.spacedBy(20.dp),
            content = content,
        )
    }
}

@Composable
private fun DictationSection(activity: MainActivity) {
    val repo = activity.yap.repository
    val settings by repo.settings.collectAsState()
    val f = settings.formatting
    YapSegmentedSection("Formatting & cleanup") {
        YapSegmentedSwitchRow(0, 4, "Remove filler words", "um, uh, you know, like", f.removeFillerWords) { v ->
            repo.updateSettings { it.copy(formatting = it.formatting.copy(removeFillerWords = v)) }
        }
        YapSegmentedSwitchRow(1, 4, "Fix self-corrections", "\"at 3 — no wait, 4\" becomes \"at 4\"", f.cleanSelfRepairs) { v ->
            repo.updateSettings { it.copy(formatting = it.formatting.copy(cleanSelfRepairs = v)) }
        }
        YapSegmentedSwitchRow(2, 4, "Smart punctuation", null, f.smartPunctuation) { v ->
            repo.updateSettings { it.copy(formatting = it.formatting.copy(smartPunctuation = v)) }
        }
        YapSegmentedSwitchRow(3, 4, "Auto-capitalize", null, f.autoCapitalize) { v ->
            repo.updateSettings { it.copy(formatting = it.formatting.copy(autoCapitalize = v)) }
        }
    }
    YapSegmentedSection("Gestures") {
        YapSegmentedSwitchRow(
            0, if (settings.raiseToTalk) 2 else 1, "Raise to talk",
            "Lift the phone to your ear to dictate, lower it to finish. In a conversation it reads you what's new first",
            settings.raiseToTalk,
        ) { v ->
            repo.updateSettings { it.copy(raiseToTalk = v) }
        }
        if (settings.raiseToTalk) YapSegmentedSwitchRow(
            1, 2, "Send answers by itself",
            if (settings.earSends) "What you say to somebody goes out three seconds after you lower the phone, unless you touch it" else "What you say to somebody waits in the message bar",
            settings.earSends,
        ) { v ->
            repo.updateSettings { it.copy(earSends = v) }
        }
    }
    YapSegmentedSection("Behavior") {
        YapSegmentedSwitchRow(0, 1, "Copy dictations automatically", null, settings.autoCopyDictations) { v ->
            repo.updateSettings { it.copy(autoCopyDictations = v) }
        }
    }
}

/** Whether speech may ever leave the phone for anywhere but your own Mac. It takes a yes to a plain question. */
@Composable
internal fun SpeechPrivacySection(activity: MainActivity) {
    val repo = activity.yap.repository
    val settings by repo.settings.collectAsState()
    var asking by remember { mutableStateOf(false) }

    val count = if (settings.allowCloudRecognition) 2 else 1
    YapSegmentedSection("Speech privacy") {
        YapSegmentedSwitchRow(
            0, count, "Allow cloud recognition",
            if (settings.allowCloudRecognition) "On: what you say may be sent to Google. Never used in password or incognito fields"
            else "Off: speech is only read on this phone, or by your paired Mac",
            settings.allowCloudRecognition,
        ) { v ->
            if (v) asking = true else repo.updateSettings { it.copy(allowCloudRecognition = false) }
        }
        if (settings.allowCloudRecognition) {
            YapSegmentedSwitchRow(
                1, count, "Prefer on-device recognition",
                "Only use the cloud when this phone can't do it",
                settings.preferOnDeviceRecognition,
            ) { v ->
                repo.updateSettings { it.copy(preferOnDeviceRecognition = v) }
            }
        }
    }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            icon = { Icon(Icons.Rounded.Warning, null) },
            title = { Text("Send speech to the cloud?") },
            text = {
                Text(
                    "When this phone can't recognize speech itself, alo would use Android's default recognizer. " +
                        "It may send the audio of what you say, and of people near you while Ambient listens, to Google.\n\n" +
                        "To stay offline, download your language in On-device AI & Voices, or pair your Mac."
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    repo.updateSettings { it.copy(allowCloudRecognition = true) }
                    asking = false
                }) { Text("Allow") }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text("Keep it off") } },
        )
    }
}

@Composable
private fun VocabAndSnippetsSection(activity: MainActivity) {
    val repo = activity.yap.repository
    val settings by repo.settings.collectAsState()

    WordListSection(
        title = "Personal vocabulary",
        hint = "Teach alo names and jargon (syncs with Mac)",
        entries = settings.activeVocabulary.map { Triple(it.id, it.spokenForm, it.replacement) },
        firstLabel = "When I say",
        secondLabel = "Write",
        onAdd = { a, b ->
            repo.updateSettings { it.copy(vocabulary = it.vocabulary + YapVocabularyEntry(spokenForm = a, replacement = b)) }
        },
        onDelete = { id ->
            repo.updateSettings { s ->
                s.copy(vocabulary = s.vocabulary.map {
                    if (it.id == id) it.copy(isDeleted = true, updatedAtSeconds = System.currentTimeMillis() / 1000.0) else it
                })
            }
        },
    )

    WordListSection(
        title = "Snippets",
        hint = "Say a trigger or tap it from the keyboard Snippets drawer",
        entries = settings.activeSnippets.map { Triple(it.id, it.trigger, it.expansion) },
        firstLabel = "Trigger",
        secondLabel = "Expands to",
        onAdd = { a, b ->
            repo.updateSettings { it.copy(snippets = it.snippets + YapSnippet(trigger = a, expansion = b)) }
        },
        onDelete = { id ->
            repo.updateSettings { s ->
                s.copy(snippets = s.snippets.map {
                    if (it.id == id) it.copy(isDeleted = true, updatedAtSeconds = System.currentTimeMillis() / 1000.0) else it
                })
            }
        },
    )
}

@Composable
private fun WidgetsSection(activity: MainActivity) {
    val widgets = listOf(
        Triple("Dictate", "One tap from your home screen", YapQuickDictateWidgetReceiver::class.java),
        Triple("Launchpad", "Dictate, listen, start a meeting, write a note, catch up", YapLaunchpadWidgetReceiver::class.java),
        Triple("Dashboard", "Words today, your last dictation and Catch-Up", YapDashboardWidgetReceiver::class.java),
        Triple("Catch-Up", "What was said in the last few minutes", YapCatchUpWidgetReceiver::class.java),
        Triple("Rhythm", "How much you've said, and how many days in a row", YapRhythmWidgetReceiver::class.java),
    )
    YapSegmentedSection("Home screen") {
        widgets.forEachIndexed { i, (title, about, receiver) -> YapSegmentedActionRow(i, widgets.size, title, about, "Add") { pinWidget(activity, receiver) } }
    }
    if (Build.VERSION.SDK_INT >= 33) {
        val tiles = listOf(
            Tiled("Dictate", "Starts listening right away", YapQuickTileService::class.java, R.string.tile_dictate_label, R.drawable.ic_yap_mic),
            Tiled("Ambient", "Listen, and stop", YapAmbientTile::class.java, R.string.tile_ambient_label, R.drawable.ic_yap_wave),
            Tiled("Meeting", "Start and end one", YapMeetingTile::class.java, R.string.tile_meeting_label, R.drawable.ic_yap_people),
            Tiled("Ghost Mode", "Nobody's alo hears you", YapGhostTile::class.java, R.string.tile_ghost_label, R.drawable.ic_yap_ghost),
        )
        YapSegmentedSection("Quick Settings") {
            tiles.forEachIndexed { i, tile ->
                YapSegmentedActionRow(i, tiles.size, tile.title, tile.about, "Add") {
                    activity.getSystemService(StatusBarManager::class.java).requestAddTileService(
                        ComponentName(activity, tile.service), activity.getString(tile.label), AndroidIcon.createWithResource(activity, tile.icon), activity.mainExecutor
                    ) {}
                }
            }
        }
    }
    Text(
        "Hold alo's icon for Dictate, Listen, Search and New note. Drag one of them out to keep it on your home screen.",
        Modifier.padding(horizontal = 14.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant
    )
}

private class Tiled(val title: String, val about: String, val service: Class<*>, val label: Int, val icon: Int)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun AiSection(activity: MainActivity, resumeTick: Int) {
    val app = activity.yap
    val repo = app.repository
    val settings by repo.settings.collectAsState()
    val nano by YapNano.status.collectAsState()
    val speech by YapSpeechSupport.state.collectAsState()
    LaunchedEffect(resumeTick) { YapNano.refresh(app) }

    YapSegmentedSection("On-device AI") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(0, 4),
            colors = yapSegmentedItemColors(),
            supportingContent = {
                Column {
                    Text(
                        when (val n = nano) {
                            NanoStatus.Checking -> "Checking AICore…"
                            NanoStatus.Ready -> "Ready · polishes dictation, rewrites tone, writes Catch-Up summaries"
                            NanoStatus.Downloadable -> "Available for this Pixel — download once, then it runs offline"
                            is NanoStatus.Downloading -> if (n.totalBytes > 0)
                                "Downloading ${(n.fraction * 100).toInt()}% of ${n.totalBytes / 1_000_000} MB"
                            else "Downloading…"
                            is NanoStatus.Unavailable -> n.reason
                        }
                    )
                    (nano as? NanoStatus.Downloading)?.let { d ->
                        Spacer(Modifier.height(8.dp))
                        if (d.totalBytes > 0) LinearWavyProgressIndicator(progress = { d.fraction }, modifier = Modifier.fillMaxWidth())
                        else LinearWavyProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }
                }
            },
            trailingContent = {
                if (nano == NanoStatus.Downloadable) {
                    FilledTonalButton(onClick = { YapNano.download(app, app.scope) }, shapes = ButtonDefaults.shapes()) { Text("Get") }
                }
            },
        ) { Text("Gemini Nano", style = MaterialTheme.typography.titleSmallEmphasized) }

        YapSegmentedSwitchRow(1, 4, "Polish dictations", "Fixes grammar and misheard words after you speak", settings.aiPolishDictations) { v ->
            repo.updateSettings { it.copy(aiPolishDictations = v) }
        }
        YapSegmentedSwitchRow(2, 4, "AI Catch-Up", "Summaries with decisions, actions and open questions", settings.aiCatchUp) { v ->
            repo.updateSettings { it.copy(aiCatchUp = v) }
        }

        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(3, 4),
            colors = yapSegmentedItemColors(),
            supportingContent = {
                Text(
                    when (val sp = speech) {
                        OfflineSpeech.Unknown -> "Tap Check to see if your language works offline"
                        is OfflineSpeech.Installed -> "${sp.language} installed · dictation works with no network"
                        is OfflineSpeech.Downloading -> "Downloading ${sp.language}" + (sp.percent?.let { " · $it%" } ?: "")
                        is OfflineSpeech.Downloadable -> "${sp.language} isn't downloaded yet"
                        is OfflineSpeech.Unsupported -> sp.reason
                    }
                )
            },
            trailingContent = {
                if (speech is OfflineSpeech.Downloadable) {
                    FilledTonalButton(onClick = { YapSpeechSupport.download(activity) }, shapes = ButtonDefaults.shapes()) { Text("Get") }
                } else {
                    TextButton(onClick = { YapSpeechSupport.check(activity) }) { Text("Check") }
                }
            },
        ) { Text("Offline speech", style = MaterialTheme.typography.titleSmallEmphasized) }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun VoicesSection() {
    val voices by YapSpeakers.profiles.collectAsState()
    val total = 1 + voices.size
    YapSegmentedSection("Voices alo knows") {
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(0, total),
            colors = yapSegmentedItemColors(),
        ) {
            Text(
                if (voices.isEmpty()) "Name a voice in Ambient and alo will recognise it on-device from then on."
                else "Recognised automatically in Ambient. Voice prints never leave your phone.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        voices.forEachIndexed { idx, v ->
            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(idx + 1, total),
                colors = yapSegmentedItemColors(),
                supportingContent = { Text("Learned from ${v.samples} utterance${if (v.samples == 1) "" else "s"}") },
                trailingContent = {
                    IconButton(onClick = { YapSpeakers.forget(v.id) }) { Icon(Icons.Rounded.Close, "Forget voice") }
                },
            ) { Text(v.name, style = MaterialTheme.typography.titleSmallEmphasized) }
        }
    }
}

private fun pinWidget(activity: MainActivity, receiver: Class<*>) {
    val mgr = AppWidgetManager.getInstance(activity)
    if (mgr.isRequestPinAppWidgetSupported) {
        mgr.requestPinAppWidget(ComponentName(activity, receiver), null, null)
    } else {
        activity.yap.emit("Long-press your home screen → Widgets → alo")
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MacSection(activity: MainActivity) {
    val app = activity.yap
    val repo = app.repository
    val sync by repo.syncState.collectAsState()
    val settings by repo.settings.collectAsState()
    val discovered by app.syncClient.discovered.collectAsState()
    val discoveryStatus by app.syncClient.discoveryStatus.collectAsState()
    val activityState by app.syncClient.activity.collectAsState()
    val scope = rememberCoroutineScope()
    var host by remember { mutableStateOf(settings.macCompanionHost) }
    var pin by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var blocked by remember { mutableStateOf(false) }
    var match by remember { mutableStateOf<MatchQuestion?>(null) }
    var saidSame by remember { mutableStateOf(false) }
    var cantSeal by remember { mutableStateOf<String?>(null) }
    /** Pairing with it once more. The pairing there is holds until the new one does. */
    var again by rememberSaveable { mutableStateOf(false) }

    suspend fun allowed(): Boolean {
        val ok = activity.ensureLocalNetwork()
        blocked = !ok
        if (!ok) error = "alo can't reach your Mac until you allow access to nearby devices."
        return ok
    }

    DisposableEffect(Unit) {
        onDispose { app.syncClient.stopDiscovery() }
    }

    fun pair(inTheClear: Boolean) {
        val parsed = app.syncClient.parseHostAndPort(host)
        if (parsed == null) {
            error = "Enter your Mac's IP or hostname"
            return
        }
        busy = true
        error = null
        repo.updateSettings { it.copy(macCompanionHost = host) }
        scope.launch {
            try {
                if (!allowed()) return@launch
                app.syncClient.pair(parsed.first, parsed.second, pin, inTheClear) { code ->
                    val question = MatchQuestion(code)
                    match = question
                    app.haptics.lightClick()
                    try { question.answer.await().also { saidSame = it } } finally { match = null }
                }.onSuccess {
                    pin = ""
                    again = false
                    app.emit("Paired with ${it.macName}")
                    app.syncClient.syncNow(full = true)
                }.onFailure {
                    if (it is PairingCantBeSealed) cantSeal = it.message else error = it.message ?: "Pairing failed"
                }
            } finally {
                busy = false
                saidSame = false
            }
        }
    }
    match?.let { MatchDialog(it) }
    cantSeal?.let { why ->
        PairInTheClearDialog(why, onPair = { cantSeal = null; pair(inTheClear = true) }, onDismiss = { cantSeal = null })
    }

    YapSegmentedSection("Mac connection") {
        // Neither has the other's proven key, and an ID goes over no other pairing.
        if (sync.isPaired && !again && sync.macPublicKey == null) Surface(shape = carved(22.dp), color = MaterialTheme.colorScheme.primaryContainer, contentColor = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
            Column(Modifier.padding(18.dp)) {
                Text("Pair once more to share your alo ID", style = MaterialTheme.typography.titleMediumEmphasized)
                Text("This pairing is from before alo could hand over an ID safely. Nothing you have is lost.", Modifier.padding(top = 2.dp, bottom = 12.dp), style = MaterialTheme.typography.bodyMedium)
                Button(onClick = { app.haptics.lightClick(); error = null; host = sync.endpointDisplay; again = true }, shapes = ButtonDefaults.shapes()) { Text("Pair again") }
            }
        }
        if (again) TextButton(onClick = { again = false; error = null }) { Text("Keep the pairing I have") }
        if (sync.isPaired && !again) {
            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(0, 6),
                colors = yapSegmentedItemColors(),
                leadingContent = {
                    Box(
                        Modifier.size(40.dp).clip(carved(14.dp)).background(MaterialTheme.colorScheme.tertiaryContainer),
                        contentAlignment = Alignment.Center,
                    ) { Icon(Icons.Rounded.Laptop, null, tint = MaterialTheme.colorScheme.onTertiaryContainer) }
                },
                supportingContent = {
                    Column {
                        Text(
                            when (val a = activityState) {
                                SyncActivity.Syncing -> "Syncing…"
                                is SyncActivity.Failed -> a.message
                                SyncActivity.Idle -> (sync.lastSyncedAtSeconds?.let {
                                    "Synced ${relativeTime((it * 1000).toLong())} · ${sync.endpointDisplay}"
                                } ?: sync.endpointDisplay) +
                                    if (sync.isSealed) "\nEnd-to-end encrypted" else "\nNot encrypted: that needs a newer alo on your Mac"
                            }
                        )
                        if (activityState == SyncActivity.Syncing) {
                            Spacer(Modifier.height(6.dp))
                            LinearWavyProgressIndicator(Modifier.fillMaxWidth())
                        }
                    }
                },
            ) { Text(sync.macName ?: "Mac", style = MaterialTheme.typography.titleMediumEmphasized) }

            YapSegmentedSwitchRow(
                1, 6, "Dictate with your Mac",
                "When it's in reach, its speech model writes what you say. Otherwise this phone does",
                settings.macDictation,
            ) { v -> repo.updateSettings { it.copy(macDictation = v) } }

            YapSegmentedSwitchRow(
                2, 6, "Auto-paste on Mac",
                "Dictations appear where your Mac cursor is",
                settings.autoPasteToMacEnabled,
            ) { v -> repo.updateSettings { it.copy(autoPasteToMacEnabled = v) } }

            YapSegmentedSwitchRow(
                3, 6, "Sync automatically",
                "History, vocabulary and snippets",
                settings.autoSyncEnabled,
            ) { v -> repo.updateSettings { it.copy(autoSyncEnabled = v) } }

            YapSegmentedSwitchRow(
                4, 6, "Keep up with your Mac",
                if (sync.isSealed) "Brings over what it hears: when you open alo, and about every 15 minutes in between" else "Needs a newer alo on your Mac, one that encrypts",
                settings.followMac && settings.autoSyncEnabled && sync.isSealed, enabled = settings.autoSyncEnabled && sync.isSealed,
            ) { v -> repo.updateSettings { it.copy(followMac = v) } }

            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(5, 6),
                colors = yapSegmentedItemColors(),
            ) {
                Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    YapActionPair(
                        leadingLabel = "Sync now",
                        leadingIcon = Icons.Rounded.Sync,
                        onLeading = { scope.launch { if (allowed()) app.syncClient.syncNow() } },
                        trailingLabel = "Unpair",
                        trailingIcon = Icons.Rounded.Close,
                        onTrailing = { app.syncClient.unpair() },
                        trailingPrimary = false,
                        leadingWeight = 1.3f,
                        trailingWeight = 1f,
                        leadingEnabled = activityState != SyncActivity.Syncing,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (activityState is SyncActivity.Failed) {
                        OutlinedButton(
                            onClick = {
                                scope.launch {
                                    if (allowed() && !app.syncClient.findPairedMacAgain()) {
                                        app.emit("Couldn't find ${sync.macName ?: "your Mac"} on this Wi-Fi")
                                    }
                                }
                            },
                            shapes = ButtonDefaults.shapes(),
                        ) { Text("Find it again") }
                    }
                }
            }
        } else {
            val total = 2 + discovered.size
            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(0, total),
                colors = yapSegmentedItemColors(),
            ) {
                Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        "On your Mac, open alo → Settings → iPhone & Nearby, turn on iPhone Sync, and click Pair iPhone to show a 6-digit PIN. Pairing is encrypted. If your Mac's alo is too old for that, you're asked first.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    FilledTonalButton(
                        onClick = {
                            error = null
                            scope.launch {
                                if (allowed()) app.syncClient.scanWifiForMacs().singleOrNull()?.let { host = "${it.host}:${it.port}" }
                            }
                        },
                        enabled = discoveryStatus != DiscoveryStatus.Scanning,
                        shapes = ButtonDefaults.shapes(),
                    ) {
                        Text(if (discoveryStatus == DiscoveryStatus.Scanning) "Scanning Wi-Fi…" else "Scan Wi-Fi for Mac")
                    }
                    if (discoveryStatus == DiscoveryStatus.Scanning) {
                        LinearWavyProgressIndicator(Modifier.fillMaxWidth())
                    }
                    when (val ds = discoveryStatus) {
                        DiscoveryStatus.FinishedEmpty -> Text(
                            "No Mac found on this Wi-Fi. Make sure iPhone Sync is turned ON in alo on your Mac, or enter your Mac's IP below.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        is DiscoveryStatus.Error -> Text(
                            ds.message,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                        else -> Unit
                    }
                }
            }
            discovered.forEachIndexed { idx, mac ->
                val statusTag = when (mac.pairingActive) {
                    true -> " · Pairing active"
                    false -> " · Click Pair on Mac"
                    null -> ""
                }
                SegmentedListItem(
                    onClick = {
                        host = "${mac.host}:${mac.port}"
                        error = null
                    },
                    shapes = ListItemDefaults.segmentedShapes(idx + 1, total),
                    colors = yapSegmentedItemColors(),
                    leadingContent = {
                        Box(
                            Modifier.size(36.dp).clip(carved(12.dp)).background(MaterialTheme.colorScheme.primaryContainer),
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons.Rounded.Laptop, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer) }
                    },
                    supportingContent = { Text("${mac.host}:${mac.port}$statusTag") },
                    trailingContent = {
                        FilledTonalButton(
                            onClick = {
                                host = "${mac.host}:${mac.port}"
                                error = null
                            },
                            shapes = ButtonDefaults.shapes(),
                        ) { Text("Select") }
                    },
                ) { Text(mac.serviceName, style = MaterialTheme.typography.titleSmallEmphasized) }
            }
            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(total - 1, total),
                colors = yapSegmentedItemColors(),
            ) {
                Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = host,
                        onValueChange = { host = it },
                        label = { Text("Mac address (LAN or Tailscale)") },
                        singleLine = true,
                        shape = carved(20.dp),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = pin,
                        onValueChange = { pin = it.filter(Char::isDigit).take(6) },
                        label = { Text("6-digit PIN") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                        shape = carved(20.dp),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                    if (blocked) {
                        TextButton(onClick = { activity.openAppSettings() }) { Text("Open permission settings") }
                    }
                    Button(
                        onClick = { pair(inTheClear = false) },
                        enabled = !busy && pin.length == 6 && host.isNotBlank(),
                        shapes = ButtonDefaults.shapes(),
                    ) { Text(if (saidSame) "Choose Pair on your Mac to finish" else if (busy) "Pairing…" else "Pair") }
                }
            }
        }
    }
}

private class MatchQuestion(val code: String) {
    val answer = CompletableDeferred<Boolean>()
}

/** Your Mac shows the same four digits, unless somebody between the two is passing them on. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun MatchDialog(question: MatchQuestion) {
    AlertDialog(
        onDismissRequest = { question.answer.complete(false) },
        properties = DialogProperties(dismissOnClickOutside = false),
        icon = { Icon(Icons.Rounded.Laptop, null) },
        title = { Text("Does your Mac show this number?") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                    question.code.forEach { digit ->
                        Box(
                            Modifier.size(width = 52.dp, height = 68.dp).clip(carved(20.dp)).background(MaterialTheme.colorScheme.primaryContainer),
                            contentAlignment = Alignment.Center,
                        ) { Text("$digit", style = MaterialTheme.typography.displaySmallEmphasized, color = MaterialTheme.colorScheme.onPrimaryContainer) }
                    }
                }
                Text(
                    "If it shows another number, or none, somebody nearby may be pretending to be your Mac.",
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
        },
        confirmButton = { Button(onClick = { question.answer.complete(true) }, shapes = ButtonDefaults.shapes()) { Text("Same number") } },
        dismissButton = { TextButton(onClick = { question.answer.complete(false) }) { Text("Different") } },
    )
}

/** Before a Mac could pair without sending the PIN, pairing was only as private as the network. */
@Composable
private fun PairInTheClearDialog(why: String, onPair: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        icon = { Icon(Icons.Rounded.Warning, null) },
        title = { Text("Pair without encryption?") },
        text = {
            Text(
                "$why The PIN and this phone's new key would cross the network once, and anyone listening could take them.\n\n" +
                    "If you go on, use your home Wi-Fi, your own hotspot or Tailscale, never public Wi-Fi. An up-to-date alo on your Mac encrypts everything after that."
            )
        },
        confirmButton = { TextButton(onClick = onPair) { Text("Pair anyway") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Not now") } },
    )
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun WordListSection(
    title: String,
    hint: String,
    entries: List<Triple<String, String, String>>,
    firstLabel: String,
    secondLabel: String,
    onAdd: (String, String) -> Unit,
    onDelete: (String) -> Unit,
) {
    var adding by remember { mutableStateOf(false) }
    val total = 1 + entries.size
    YapSegmentedSection(title) {
        entries.forEachIndexed { idx, (id, a, b) ->
            SegmentedListItem(
                shapes = ListItemDefaults.segmentedShapes(idx, total),
                colors = yapSegmentedItemColors(),
                supportingContent = { Text("→ $b", maxLines = 2) },
                trailingContent = {
                    IconButton(onClick = { onDelete(id) }) { Icon(Icons.Rounded.Close, "Remove") }
                },
            ) { Text(a, style = MaterialTheme.typography.titleSmallEmphasized) }
        }
        SegmentedListItem(
            shapes = ListItemDefaults.segmentedShapes(total - 1, total),
            colors = yapSegmentedItemColors(),
        ) {
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(hint, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                FilledTonalButton(
                    onClick = { adding = true },
                    shapes = ButtonDefaults.shapes(),
                ) {
                    Icon(Icons.Rounded.Add, null)
                    Spacer(Modifier.size(6.dp))
                    Text("Add")
                }
            }
        }
    }
    if (adding) {
        var a by remember { mutableStateOf("") }
        var b by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { adding = false },
            title = { Text(title) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(a, { a = it }, label = { Text(firstLabel) }, singleLine = true)
                    OutlinedTextField(b, { b = it }, label = { Text(secondLabel) })
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onAdd(a.trim(), b.trim())
                        adding = false
                    },
                    enabled = a.isNotBlank() && b.isNotBlank(),
                ) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { adding = false }) { Text("Cancel") } },
        )
    }
}
