# alo for Android

Dictation, a full keyboard, notes, home screen widgets, Ambient with Catch-Up, and Mac pairing, in Kotlin and Jetpack Compose with Material 3. It talks to alo on the Mac with the same `/v1/ping`, `/v1/pair`, `/v1/sync` and `/v1/paste` calls as the iPhone app, encrypted the same way when the Mac can.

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

### What to put on a phone

`assembleDebug` is for working on alo. Android runs it unoptimised, and animations stutter: on a Pixel 9 Pro the slowest frame of changing pages took 250 ms, and 65 ms from `assembleRelease`. Never judge how alo moves by a debug build.

The release build is shrunk by R8, down to 7 MB of code from 88. Whatever is made by its name, by a library or from C++, needs a line in `app/proguard-rules.pro`, or it crashes or quietly does nothing: after adding a library, start a release build. `app/src/main/baseline-prof.txt` has what Android should compile while it installs.

## Where things are

| Folder in `app/src/main/java/com/yapdictate/android` | What it does |
| --- | --- |
| `ime/` | The keyboard: typing, gliding, suggestions, clipboard, dictation |
| `ui/screens/playground/` | The Playground: every trick of the keyboard, to play with |
| `notes/` | The note editor, used by the keyboard's note card and the Notes tab |
| `people/` | A person's badge and colours, shared by the keyboard and the People tab |
| `speech/` | Microphone, recognition, telling speakers apart |
| `service/` | Ambient listening in the background, haptics |
| `meeting/` | One meeting shared by two phones |
| `gestures/` | Raise to talk, answering with the phone at your ear, flip to pause, knock to mark |
| `camera/` | The camera, what it reads, and where pictures go |
| `ghost/` | Ghost Mode: asking others not to record you, and heeding those who ask |
| `core/` | Settings, history, and sync with the Mac |
| `widget/`, `ui/` | Widgets and app screens |

`tools/build_next_words.py` rebuilds the keyboard's next-word table.
`tools/import_keyboard_data.py` copies the swipe words, word pairs and emoji that alo for iPhone keeps in Swift.

## Two looks

Everything is drawn in one of two styles (`YapStyle`), picked in Settings → Themes. Each keeps colours of its own, so going back finds them as they were.

- **Yap Tribute** is how the app looked while it was called Yap: Material 3 Expressive with loud themes.
- **alo Originals** comes from alo's lettering, one ribbon with a flick at the end. It has three rules. Corners flow: a side leans into its curve before it turns (`ui/theme/Carve.kt`), and they come in six sizes that nest. The ribbon is only for the one thing you're there to do: talk, or Enter where it sends or searches. The flick's colour is only for what's waiting for you.

alo Originals also has a first page of its own (`ui/screens/HomeScreen.kt`), with the button to talk where your thumb is. Pages begin right under the clock (`PageBar`), and one with nothing on it yet offers something to do (`Offer`, or the starters in Notes) instead of saying it's empty.

`ui/theme/Originals.kt` makes its colours from a `Ribbon`: two hues, a flick and a paper. One of Yap Tribute's themes, as somebody in People may have, lends it a hue, so everyone keeps their colour in either style. `LocalFinish` says which style it is and has what a colour scheme can't: the ribbon, the keys, the light on the paper.

For new screens: use `carved(…)` and never `RoundedCornerShape`, `springy(…)` and never `spring(dampingRatio = …)`, `PageBar` with `Modifier.folds`, `underBar` and `belowBar` for a page's title and what's below it, `Modifier.ribbon(…)` for the one main button, and `LocalFinish.current.flick` for a count. In Yap Tribute they all fall back to what was there before.

`springy` leaves alo Originals under half of the bounce. It can't ask the theme, since most springs are let go of from a finger, so `YapApplication` tells it which style is on. Nothing in alo Originals moves by itself: the bars of a voice move while there's a voice, and lie still otherwise. What does move is drawn as often as the screen can. Drawing it less often to save battery looks like a stutter.

## Beyond typing

Everything the keyboard does besides typing is a `Trick` (`core/Trick.kt`), and most of them are ports of Raj's for iPhone. `ime/Tricks.kt` holds what they do to the text, and the settings are in `core/KeyboardTricks.kt`. The rules themselves are plain functions with tests: `TypingFixes`, `KeyAlternates`, `VoiceWords`, `LensSteps`, `TouchGuess`, `Shorthand`, `BlindTyping`, `StanceReplies`, `EmojiGuess`.

- **Offers** are kinds of `SuggestionStrip`: what you just deleted, what you might say next, the rest of a sentence, something from your pocket. One that `stand`s stays up for as long as the text does.
- **Learned** things (`SentenceBook`, `FollowUps`) and the pocket (`PocketDrafts`) are sealed by `core/Vault.kt`. Nothing is learned where a field doesn't allow it, or under Privacy Lock. **alo Keyboard → What it has learned** forgets it.
- A message counts as sent when a field that had words in it is suddenly empty without your having deleted them (`SentWatch`).
- **Trays, trails, sounds and key caps** are drawn and made in code (`SlideTray`, `SwipeTrails`, `KeySounds`, `KeyCaps`). Keys are silent while anything is listening.
- **Stickers** are cut out by ML Kit's subject segmentation, on the phone. Play services fetches the model the first time. They go into a chat through `commitContent`, in apps that take pictures from a keyboard.

The Playground (`yap://playground`, or `yap://playground/lens` for one of them) runs the same engines and the same parts as the keyboard. A new trick needs an `Act`, a toy and a `Mini`. `YapApplication.did` tells it when you've pulled one off.

- **Sums and short words** (`Sums`, `Triggers`): `12*9=` offers its answer, `/today` the date, and a snippet whose trigger is one word its expansion.
- **Letter layouts** (`LetterLayout`) are the one place that says where a letter is. Touch correction, autocorrect's neighbours, swipes, blind typing, held digits and flicks all ask it. What `YapKeyReachability` has learned is kept for each layout by itself.
- **Links** you paste lose their trackers (`LinkCleaner`).

## The camera

Swipe the microphone to the right, on the keyboard or on alo's first page, and its button opens the camera. So do the icon's shortcut, `yap://camera`, and the camera in a message bar. It's a screen of its own (`camera/CameraActivity.kt`), with more room than the keys have, and it hands what you chose back through `YapApplication.brought`: the keyboard puts it in once the field is there again.

- `camera/Reader.kt` reads words and codes with ML Kit, on the phone. Play services fetches the models the first time. `core/Codes.kt` says what a code is for, and shows where an address really leads. Nothing in a code is opened until you tap it.
- A picture goes into the chat through `commitContent` where the app takes one, or to somebody through their chat app's own share screen. alo never sends one by itself.
- Pictures stay in the cache for an hour, for whichever app is still reading them, and go at once with Privacy Lock. They're only kept if you save them, and where they were taken isn't in them.
- "Describe" asks Gemini Nano, on the phone, for a line to go with the picture.

## Notes in the keyboard

The note card is a real text field inside the keyboard's own window. A keyboard's window can't have the focus, so `NoteCard` tells the field it does and catches its request for an input connection, and `YapInputMethodService.getCurrentInputConnection()` hands that out in place of the app's. Everything the keyboard can do to an app, it does to the note.

`core/NoteText.kt` holds the rules for formatting as plain functions over text and marks. Lists are characters in the text (`• `, `☐ `, `1. `), so they survive being copied anywhere. Notes stay on the phone in `yap_store/notes.json`; they aren't synced with the Mac.

## Ambient

One page that reads down to now: what's being said, and everything before it. `core/AmbientTalk.kt` cuts what was heard into talks wherever there were five minutes of silence, and runs one voice's words together. About a day of talk is kept, in `yap_store/turns.json`. It stays on the phone: a Mac makes no use of what a phone heard, so a sync doesn't send it. Forgetting a talk also notes when it was, so that a Mac's lines from that time don't come back with the next sync.

What the paired Mac hears is on the page as well. `core/MacFollower.kt` asks for it as you open alo and every two minutes while you're on the page, and `service/MacFollowJob.kt` about every 15 minutes in between, when Android lets it. It's the usual `/v1/sync`, without a word of it on screen, and only with a Mac that encrypts. A Mac sends its last half hour, 100 lines at the most, so anything older that was missed stays on the Mac. Its lines are in `turns.mac.json`, up to 12,000 of them. Under Privacy Lock nothing is fetched, and nothing a sync brings along is kept.

`core/OneRoom.kt` finds what both of them wrote down and shows it once, by rules like those of Raj's `YapOneRoomDeduplicator`. A phone cuts speech into a few words at a time, so a line is looked for among everything the Mac wrote around then. One with a "not", a day, a number or a decision that the other doesn't have is never a copy, and nor is a single short sentence with no other like it nearby. Nothing is deleted: copies are only left out of what's shown (`YapRepository.heard`). What the two heard is one talk if they share a sentence. Otherwise they were in different places, and each has a talk of its own.

A Mac's "Speaker 1" isn't this phone's. It's kept as "Speaker 1 · Mac", and naming it only changes that talk.

Somebody whose voice you've linked has their own name, picture and colours on the page, whatever the Mac calls them, and a tap on them opens their page. See [People](#people).

Catch-Up is a button on that page. Tap it, or hold it and slide to how far back to go, which counts from the last thing said. It shows quotes at once, and Gemini Nano's summary takes their place if it's ready. Every line Nano writes has to share words with something that was said, and leads to it; the rest are dropped (`YapQuickRecapEngine.understand`).

While it listens, a notification says so, live in the status bar where Android has room (`YapAmbientService.buildNotification`). It never has a word of what was said. `core/WatchWords.kt` tells you when your name or another word you wait for is said. Two knocks on the back of the phone mark the moment (`gestures/KnockDetector.kt`), only while alo is on screen. Tiles, widgets and the icon's shortcuts start listening through `ListenActivity`, because Android only gives the microphone to an app that's in front of you.

## Ghost Mode

A port of Raj's, and wire-compatible: `ghost/GhostFrame.kt` is held to `src/test/resources/ghost_vectors.txt`, printed by `scripts/ghost-vectors.mjs`. Whoever is in Ghost Mode announces a Bluetooth service and answers a read with a frame that has nothing about them in it. `GhostRadio` decides what to do with Bluetooth and `GhostBluetooth` does it. While Ambient records, `YapGhost` looks for others:

- As someone is noticed, nothing is shown or kept until their frame has been read, for 2.5 seconds at the most (`mayKeep`). Your own paired devices are recognised and don't stop you.
- For anyone else the microphone goes off, and what was written down in the last 20 seconds is deleted with `YapRepository.dropTurns`, which leaves no trace of when that was.
- `YapGhostService` keeps alo running while you're a ghost yourself. Otherwise Android would put it to sleep and nobody would be told any more.

Like on the iPhone, Privacy Lock doesn't turn Ghost Mode off: that would get you recorded more, not less.

## Privacy Lock

Everything said, written or copied is hidden: Ambient, People, notes, history, the clipboard, widgets, search. Nothing is learned, kept or recorded around you. You can still dictate, on this phone, or on your own Mac if you allow that.

It fails closed (`YapRepository.openSettings`). Settings that can't be read, or that are gone, count as locked. So does a lock that couldn't be saved because the phone is full: an empty file called `locked` stands for it. It only comes off when you turn it off, and alo says why it's on.

## People

Someone you add has a theme, notes and quick replies, and the keyboard takes them on while you write to them. Android tells a keyboard which app it's in but not which chat, so `core/ChatSense.kt` goes by what led there: the notification you tapped, their name in the field, or whom you picked. Only a tap or a name switches the keyboard by itself. Anything less nods the People button, and waits for you.

Which chats are with one person is for you to say, and `core/ChatMatch.kt` makes it a tap: it finds chats with the same number or a similar name in different apps, and the People page asks "Same person?". It never links any by itself, keeps quiet where two people fit equally well, and doesn't ask again about what you've said no to. For that, `ChatBook` remembers which private chats have had a notification: the app, the name and the app's own id for it, sealed, and nothing that was said. It's deleted when you turn off Bring chats together.

You can say it from the keyboard too. Tap the notification of a chat that's nobody's yet, and `ChatSense` knows which one you're in: the People button shows its initial, and asks who it is (`ime/WhoseChat.kt`, `core/ChatLinking.kt`). The likeliest come first, one tap links it and another takes that back, along with whatever came in through it. If you pick someone from the row instead, the bar offers to link the chat to them. "Not now" is remembered.

A chat goes by the id its app gives it: the notification's shortcut, or the thread its tag names (`chatId`). Only without either does it go by a name. When an id turns up for one that was known by name, it stays with the person it was with (`YapPeople.rename`). A chat whose notifications have buttons, but none to answer with, is a channel or a shop that texts codes, and is never asked about.

`core/Asks.kt` finds what somebody asked you in the last week, and what you said you'd do. It goes by the words, at once, and Gemini Nano adds what they don't show. Each line leads to its message, and one that Nano can't trace to the right side of the conversation is dropped. "To answer" means alo hasn't seen you write since: what you send in an app without alo's keyboard on that person, it doesn't know of, so every line can be ticked off. None of it is written down but the ticks.

### At your ear

With somebody's conversation up, on their page or over the keyboard, lifting the phone reads you what they wrote since you last looked, listens, and sends your answer three seconds after you lower it. Everywhere else, lifting it dictates as ever.

- `gestures/EarTalk.kt` holds the rules, and knows nothing of Android: what's new, whose turn it is, when an answer goes and when it waits in the message bar instead. It waits if you touch it, if there was something in the bar already, if the chat can't be answered from alo, or if the conversation was gone before you could see it.
- `service/EarVoice.kt` reads through the earpiece and nothing else. It starts silent, looks where Android has really sent the sound, and gives up if that's anywhere else. The voice is one that's on the phone, since what somebody wrote to you isn't sent away to be spoken. The recordings are deleted as the conversation closes.
- `core/Fresh.kt` remembers what was new as you opened the conversation, because looking at it counts as having seen it.

A person can have a rhythm of their own (`core/Buzz.kt`), tapped on their page. It plays when they write, a second after their app's own, and counts as a notification: Do Not Disturb, silent mode and a chat you've silenced all keep it quiet.

### alo ID

Your card, and those people have handed you (`yapper/`, `ui/screens/IdPage.kt`). It was called Yapper ID, and still is in everything devices say to each other. There's no account and no server: whoever has the 32 bytes in `yap_store/id/yapper.sealed` is you.

- `YapperKeys`, `YapperCard`, `YapperBook`, `YapperRecovery` and `YapperHandoff` are ports of the Swift files with those names, held to the same vectors (`scripts/yapper-id-vectors.mjs`, in `yapper_id_vectors.txt`). `yapper_mac_sealed.txt` was sealed by the Mac's own code. None of the formats can change here alone.
- `YapperVault` keeps it, sealed. With Privacy Lock on nothing is read or changed, and a file that can't be opened is set aside only when you say so.
- `YapperMac` makes this phone and a paired Mac the same person over `/v1/sync/yapper-id`. It only goes over a pairing that proved both keys (`macPublicKey`), which one from before this didn't: those have to be paired once more. If one of the two has no ID, tapping it here is enough. Two different IDs need a yes on the Mac too, with the same four digits on both.
- Somebody's ID is a way to know them, like a voice (`YapPerson.ids`, `ChatLink.isId`). Scanned, it goes to the person whose page you came from, or to somebody new; if it could be somebody you've added, you're asked.
- `yap://id/…`, `alo://id/…` and codes in the camera lead there. A card from a link is asked about first, since a link is only as sure as the chat it came through.

It has no photos or teams, and hands back what the Mac says of them unchanged.

### Chats from alo to alo

With somebody whose card you have, on Android, iPhone or Mac (`mesh/`). There's no server: it goes straight from one device to the other, sealed, when both are on the same Wi-Fi, and waits until then. Another device of yours takes it along, and may meet them first. It's off until you turn it on, on your alo ID's page or somebody's.

- `MeshWire`, `MeshNoise`, `MeshRatchet`, `MeshRoster`, `MeshOp` and `MeshLink` are the format, a port of `YapMesh`. `MeshVectorTest` holds them to `scripts/yap-mesh-vectors.mjs`, as the iPhone and the Mac are. It can't change here alone.
- `MeshMailroom` seals, opens, puts in order and carries. `MeshEffects` is what edits, reactions, deleting and read marks do. Every device works both out for itself from what it has, so all of them end up with the same chat: `MeshRoomTest` has four devices write, part and meet at random. `MESH_SEEDS=2500` makes that a long run.
- `MeshStore` is SQLite in `yap_store/mesh`, one file for each alo ID this phone has been. Words, names and keys in it are sealed once more, with a key that `Vault` keeps. Its SQL runs without a phone in the tests, on a newer SQLite than Android 10 has, so nothing newer than 3.22 may be used.
- `MeshEngine` finds devices and links with them; `MeshNearby` is Bonjour. Both are only on while the phone is in use and for two minutes after, and never under Privacy Lock or in Ghost Mode. Nearby, this phone shows a token and tags that only your contacts can read, and never a name. A stranger who connects isn't answered.
- `people/NearChats.kt` is all the rest of the app sees. Their alo is one more way to reach them, in the same conversation as their other chats (`people/Talk.kt`). It's never picked by itself: what's sent there may have to wait.
- Screenshots are off in a chat until both of you allow them, the same rule as on iPhone and Mac. While one is on screen Android takes no picture, and lists and notifications only say that there's a message.

Not here yet: groups, and sending photos, voice notes and files. Of those that come you see the small picture, the words and the caption; the file stays on your iPhone or Mac. Two phones without a common Wi-Fi don't find each other: Apple's own way of doing that is closed to Android.

### Voices

A Mac knows people by voice, and so does this phone. `core/Voices.kt` treats a voice with a name like a chat: `ChatMatch` asks "Same person?" about it, and you can pick one on somebody's page or in Ambient. It's never linked by itself, since a Mac mostly knows people by one name. The link goes by the id the voice has on the Mac or here, not by the name. From then on what they say in Ambient is theirs (`WhoSaid`), and "Out loud" on their page has it, talk by talk.

`YapMacSyncClient.voices()` asks the Mac through `/v1/sync/voiceprints`, only once the two encrypt. The list it sends is empty, so nothing on the Mac's side changes and nothing about your people is said. The answer has what each voice sounds like in it, which isn't read or kept: the Mac tells voices apart by 256 numbers and this phone by 512 others, so they'd be of no use. `MacVoices` keeps the names and ids, sealed. It asks every six hours, or when a name turns up that it doesn't know.

A line says only what its voice was called when it was written down. So where two of the Mac's voices share a name, its lines are nobody's. A name the Mac has changed still leads to the same person, and so does one it has deleted. The Mac's own "you" is You here as well.

Of what was said out loud, "to answer" has only favours that take a while ("can you send me…") and what you said you'd do, and only from talks with nobody else in them: with others there, it may have been asked of any of them. Talking back doesn't answer it. Writing to them does, or ticking it off.

Beside what somebody wrote is their picture, as the chat app put it on the notification, cut to the shape of their badge (`people/PersonFace.kt`). Not every app sends one, and then it's the badge itself. `core/Faces.kt` keeps one small picture for each linked chat, sealed, and drops it when the chat or the person goes. A conversation names an app only where it moves to another.

Tap the People button while the keyboard is somebody's, and what you've said to each other floats over the app (`ime/ChatOver.kt`), with a bar to write in on top of the keyboard. The bar is a text field in the keyboard's own window, like the note card. An answer goes out through the reply button of the chat app's own notification, so there has to have been one since alo last started. Without one, Send puts the words in the app's field or opens the chat, and says so.

A button still works after its notification is gone, so `service/ChatWays.kt` holds on to it, in memory only. If an app points the same button at another chat, the first chat loses it: an answer must never reach somebody else.

When someone you've added writes, they turn up on the corner of the People button, or on the arrow beside the suggestions. A tap opens their conversation wherever you are, and closing it gives you back the keyboard you had. They stay there until you've read or answered them, here or in the app, or cleared the notification.

Android slides a keyboard away before telling it so, which would cut off whatever floats over it. While a conversation or a note is out, the keyboard takes the back swipe itself (`watchBack`) and they leave together.

"Bring chats together" is off until you turn it on in alo and allow it in Android's settings. `service/YapChats.kt` then reads chat notifications (`MessagingStyle`). It keeps messages only from private chats you've linked to someone, and only from then on: a notification is all Android shows of another app, so older messages, chats you have open and groups aren't there. An answer goes out through the notification's own reply action, or by opening the app. What you send inside a chat app is noticed by its field emptying (`SentWatch`), while the keyboard is on that person.

`core/YapPeople.kt` writes it all through `core/Vault.kt`, AES-GCM with a key in Android's keystore. None of it is synced with the Mac. Privacy Lock hides people and messages, and what arrives while it's on is never kept.

## Search and sharing

`core/SearchAll.kt` looks through what Ambient heard, dictations, notes and messages, in memory. There's no index on the disk, so what you delete can't be found any more. `core/SettingsIndex.kt` is what Settings can find: a new setting needs an entry there.

`ShareActivity` takes words, links and pictures from other apps. Nothing is kept until you say where.

## Sync with the Mac

`core/SealedSync.kt` is the envelope of `YapPhoneSyncE2EE.swift` and `core/SealedTransport.kt` decides when to use it. Both follow the iPhone's rules: once a Mac has proved it can encrypt, nothing goes to it in the clear again. The phone asks `/v1/ping` first, so its token is never sent to a Mac that can encrypt.

`SealedSyncTest` holds it to the vectors in `src/test/resources/sealed_sync_vectors.txt`, printed by `scripts/phone-sync-e2ee-vectors.mjs`. If those have to change, the wire format did.

Pairing is encrypted too (`core/SealedPairing.kt`, a port of `YapPhoneSyncPairV2.swift`): the PIN is never sent, and both devices show a four-digit number to compare. A Mac from before 0.1.88 can't do that. alo then asks before it pairs the old way, where the PIN and the new token cross the network once. alo only connects to addresses on your own network or Tailscale, and refuses public ones.

## Speech and privacy

When a paired Mac is in reach and free, dictations stream to it and its speech model writes them (`core/MacDictation.kt`, the same `/v1/compute/stream` calls as the iPhone). Whether it's ready is asked ahead of time, so starting to talk never waits for the network. If the Mac lets go halfway, the phone reads the same recording itself from the first word the Mac hadn't finished. **Settings → Your Mac → Dictate with your Mac** turns this off.

Otherwise speech is recognized on the phone, by Android's on-device recognizer, which needs Android 12 or later. If that is missing, busy or stuck, alo stops and says so. It doesn't fall back to the phone's default recognizer, which may send audio to Google, unless you turn on **Settings → Dictation & Formatting → Allow cloud recognition**, and never in a password or incognito field. `speech/SpeechPolicy.kt` decides this for every surface that listens.

`ime/FieldPolicy.kt` decides what the keyboard may do in a field. In password fields, and where an app asks for no suggestions or no personalized learning, it suggests, corrects and learns nothing, and keeps no history of what you type, dictate or copy.

Clipboard history is kept for 24 hours unless you choose otherwise. Codes, card and account numbers and passwords stay out of it (`core/ClipSecrets.kt`), as does anything an app marks as sensitive. The clip offered in the toolbar is separate: it's only in memory, for three minutes.

Android's backup and device transfer are off for everything alo stores.
