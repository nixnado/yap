# Yap for Android

Dictation, a full keyboard, notes, home screen widgets, Ambient with Catch-Up, and Mac pairing, in Kotlin and Jetpack Compose with Material 3. It talks to Yap on the Mac with the same `/v1/ping`, `/v1/pair`, `/v1/sync` and `/v1/paste` calls as the iPhone app, encrypted the same way when the Mac can.

Built for and tested on a Pixel 9 Pro with Android 17. It should install on any arm64 phone with Android 10 or later, but nothing else has been tried.

## Build

You need JDK 17 and the Android SDK with platform 37.2.

```sh
cd android
./gradlew :app:assembleDebug          # app/build/outputs/apk/debug/app-debug.apk
./gradlew :app:testDebugUnitTest
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

The first build downloads the speaker recognition library and model (70 MB) from sherpa-onnx's GitHub releases and checks them against the checksums in `app/build.gradle.kts`.

## Where things are

| Folder in `app/src/main/java/com/yapdictate/android` | What it does |
| --- | --- |
| `ime/` | The keyboard: typing, gliding, suggestions, clipboard, dictation |
| `notes/` | The note editor, used by the keyboard's note card and the Notes tab |
| `people/` | A person's badge and colours, shared by the keyboard and the People tab |
| `speech/` | Microphone, recognition, telling speakers apart |
| `service/` | Ambient listening in the background, haptics |
| `meeting/` | One meeting shared by two phones |
| `gestures/` | Raise to talk, flip to pause |
| `core/` | Settings, history, and sync with the Mac |
| `widget/`, `ui/` | Widgets and app screens |

`tools/build_next_words.py` rebuilds the keyboard's next-word table.
`tools/import_keyboard_data.py` copies the swipe words, word pairs and emoji that Yap for iPhone keeps in Swift.

## Notes in the keyboard

The note card is a real text field inside the keyboard's own window. A keyboard's window can't have the focus, so `NoteCard` tells the field it does and catches its request for an input connection, and `YapInputMethodService.getCurrentInputConnection()` hands that out in place of the app's. Everything the keyboard can do to an app, it does to the note.

`core/NoteText.kt` holds the rules for formatting as plain functions over text and marks. Lists are characters in the text (`• `, `☐ `, `1. `), so they survive being copied anywhere. Notes stay on the phone in `yap_store/notes.json`; they aren't synced with the Mac.

## Ambient

One page that reads down to now: what's being said, and everything before it. `core/AmbientTalk.kt` cuts what was heard into talks wherever there were five minutes of silence, and runs one voice's words together. About a day of talk is kept, in `yap_store/turns.json`. It stays on the phone: a Mac makes no use of what a phone heard, so a sync doesn't send it. Forgetting a talk also notes when it was, so that a Mac's lines from that time don't come back with the next sync.

Catch-Up is a button on that page. Tap it, or hold it and slide to how far back to go, which counts from the last thing said. It shows quotes at once, and Gemini Nano's summary takes their place if it's ready. Every line Nano writes has to share words with something that was said, and leads to it; the rest are dropped (`YapQuickRecapEngine.understand`).

## People

Someone you add has a theme, notes and quick replies, and the keyboard takes them on while you write to them. Android tells a keyboard which app it's in but not which chat, so `core/ChatSense.kt` goes by what led there: the notification you tapped, their name in the field, or whom you picked. Only a tap or a name switches the keyboard by itself. Anything less nods the People button, and waits for you.

Tap the People button while the keyboard is somebody's, and what you've said to each other floats over the app (`ime/ChatOver.kt`), with a bar to write in on top of the keyboard. The bar is a text field in the keyboard's own window, like the note card. An answer goes out through the reply button of the chat app's own notification, so there has to have been one since Yap last started. Without one, Send puts the words in the app's field or opens the chat, and says so.

"Bring chats together" is off until you turn it on in Yap and allow it in Android's settings. `service/YapChats.kt` then reads chat notifications (`MessagingStyle`). It keeps messages only from private chats you've linked to someone, and only from then on: a notification is all Android shows of another app, so older messages, chats you have open and groups aren't there. An answer goes out through the notification's own reply action, or by opening the app. What you send inside a chat app is noticed by its field emptying (`SentWatch`), while the keyboard is on that person.

`core/YapPeople.kt` writes it all through `core/Vault.kt`, AES-GCM with a key in Android's keystore. None of it is synced with the Mac. Privacy Lock hides people and messages, and what arrives while it's on is never kept.

## Sync with the Mac

`core/SealedSync.kt` is the envelope of `YapPhoneSyncE2EE.swift` and `core/SealedTransport.kt` decides when to use it. Both follow the iPhone's rules: once a Mac has proved it can encrypt, nothing goes to it in the clear again. The phone asks `/v1/ping` first, so its token is never sent to a Mac that can encrypt.

`SealedSyncTest` holds it to the vectors in `src/test/resources/sealed_sync_vectors.txt`, printed by `scripts/phone-sync-e2ee-vectors.mjs`. If those have to change, the wire format did.

Pairing is encrypted too (`core/SealedPairing.kt`, a port of `YapPhoneSyncPairV2.swift`): the PIN is never sent, and both devices show a four-digit number to compare. A Mac from before 0.1.88 can't do that. Yap then asks before it pairs the old way, where the PIN and the new token cross the network once. Yap only connects to addresses on your own network or Tailscale, and refuses public ones.

## Speech and privacy

When a paired Mac is in reach and free, dictations stream to it and its speech model writes them (`core/MacDictation.kt`, the same `/v1/compute/stream` calls as the iPhone). Whether it's ready is asked ahead of time, so starting to talk never waits for the network. If the Mac lets go halfway, the phone reads the same recording itself from the first word the Mac hadn't finished. **Settings → Your Mac → Dictate with your Mac** turns this off.

Otherwise speech is recognized on the phone, by Android's on-device recognizer, which needs Android 12 or later. If that is missing, busy or stuck, Yap stops and says so. It doesn't fall back to the phone's default recognizer, which may send audio to Google, unless you turn on **Settings → Dictation & Formatting → Allow cloud recognition**, and never in a password or incognito field. `speech/SpeechPolicy.kt` decides this for every surface that listens.

`ime/FieldPolicy.kt` decides what the keyboard may do in a field. In password fields, and where an app asks for no suggestions or no personalized learning, it suggests, corrects and learns nothing, and keeps no history of what you type, dictate or copy.

Clipboard history is kept for 24 hours unless you choose otherwise. Codes, card and account numbers and passwords stay out of it (`core/ClipSecrets.kt`), as does anything an app marks as sensitive. The clip offered in the toolbar is separate: it's only in memory, for three minutes.

Android's backup and device transfer are off for everything Yap stores.
