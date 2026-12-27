# alo: Yap on a Pebble

`pebble/` is **alo**, the watchapp: record with the watch's own microphone, mark moments, and see and steer Yap on your Mac. `pebble-watchface/` is **alo Ink**, a watchface that paints your day as one stroke of ink. Both are for Pebble Round 2 (`gabbro`) and Pebble Time 2 (`emery`) with PebbleOS 4.44.3 or later.

```
watch  ──Bluetooth──  Pebble app (src/pkjs)  ──Wi-Fi or Tailscale, sealed──  Yap on the Mac
```

Yap itself is the other end (`native/Sources/yap-helper/Wearables/`), on the listener of iPhone Sync and sealed the same way. There is no server in between, and nothing is kept on the phone.

## Set up

1. In Yap on the iPhone, open **Settings → Pebble**. Tap **alo** and choose Pebble in the share sheet.
2. In the Pebble app, allow alo the microphone.
3. Open alo on the watch, and tap **Connect** in Yap. That is all: no code, no address.

The same goes for alo Ink. It pairs by itself, and can read the shape of the day and nothing else.

Without Yap on an iPhone, open **Settings → iPhone & Nearby → Pebble** in Yap on the Mac. **Pair Watch → Copy Setup** gives one line to paste in the Pebble app → alo → Settings. It works once, for five minutes. The six digits next to it are enough to pair a watch again over Tailscale. They are refused over Wi-Fi, where they could be read.

"Connect with Yap" in alo's settings opens `yap://pebble/pair`. The Pebble app for iPhone does not open other apps from there today, so the page then says to start from Yap.

## Buttons

| | Ambient | Meeting | Voice note |
|---|---|---|---|
| **Select** | Record here, or resume | Start or stop on the Mac | Talk, press again to stop |
| **Hold Select** | Mark this moment | Mark this moment | |
| **Hold Down** | More: forget the last minute, let them stop it, record on this watch, pause, Ghost Mode | The same | The same |
| **Hold Up** | Lock | Lock | Lock |

Up and Down, or a swipe, change the page. While the watch records, Select or Back stops it. Two flicks of the wrist mark a moment while something records.

**From any watchface.** In the Pebble app's watch settings, under Quick Launch, set *Hold Up* (or any single button) to alo: it marks the moment, buzzes twice and closes. Set *Hold Combo Up+Down* to alo: it locks Yap.

**Let them stop it.** While something records, turn your wrist to whoever is with you. The watch says "Recording. Tap to stop." the right way up for them, and a tap stops it.

## Privacy

- **Locked.** Yap reads its settings from disk for every request. If the Ambient Vault or a Privacy Lock is on, or the settings cannot be read, the watch is told only that it is locked, and a recording under way is deleted. The microphone is not opened until the Mac has said it may be. Nobody can pair.
- **Locking from the watch** takes effect there at once, also out of reach. The watch stays locked and keeps telling the Mac until the Mac says it has it. Only the Mac undoes it, in Settings → Pebble.
- **Ambient paused** (Yap's Privacy Mute): nothing is recorded on the watch, and no words are sent to it.
- **Ghost Mode**, or a pause for somebody nearby: the watch records no Ambient or meetings, and one under way loses its last 30 seconds. The watch cannot notice somebody in Ghost Mode itself: only the Mac can, near the Mac.
- **Forget the last minute** takes it from Ambient, a running meeting and what the watch records or has just recorded. It says so only once it is done. It cannot reach a meeting that has ended on the Mac, or what others in a shared room recorded.
- **Marks** made out of reach are kept on the watch with their time and put in the right place later.
- **alo Ink** is told, for every ten minutes, whether something was recorded: no words, names or counts. Time in Ghost Mode looks like any other quiet. Locked, paused or out of touch for 25 minutes, it shows the time alone.
- **Recordings** become ordinary Yap sessions, so search, Forget and the vault apply to them.

## What it cannot do

- Record with the app closed. PebbleOS gives the microphone to the app in front only, and the phone's side runs only while the app is open. That goes for alerts too.
- Record through a notification. An Ambient or meeting recording goes on if it is dismissed within a minute; a voice note ends there.
- Be a watchface you can tap. PebbleOS 4.48 gives a watchface no touches, no buttons and no microphone.

## Work on it

`npm test` in `pebble/` tests the phone's side and needs only Node. `WearableTests` tests the Mac's. After a change, `node scripts/build-pebble.mjs` builds both apps into `native/Resources`, where the Mac and iPhone apps take them from. Commit them with it.

`src/pkjs/shared` belongs to both apps. The numbers in `src/pkjs/protocol.js`, `src/c/model.h` and `WearableModels.swift` have to agree, and a test compares them.

To try them on made-up data against the real server, never against your own Yap:

```sh
YAP_WEARABLE_DEMO=/tmp/alo swift test --package-path native --filter WearableDemoTests   # runs until {"stop":1} is in /tmp/alo/state.json
pebble install --emulator gabbro native/Resources/alo-pebble.pbw
pebble emu-app-config --emulator gabbro   # paste what is in /tmp/alo/setup
pebble emu-mic --file speech.wav --emulator gabbro
pebble kill
```
