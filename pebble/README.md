# alo: Yap on a Pebble

See and steer Yap on your Mac from your wrist, and record with the watch's own microphone. For Pebble Round 2 (`gabbro`) and Pebble Time 2 (`emery`), with PebbleOS 4.44.3 or later.

```
watch  ──Bluetooth──  Pebble app (src/pkjs)  ──Tailscale──  bridge on the Mac  ──  Yap
```

There is no server in between and nothing is kept on the phone. The bridge listens on this Mac's Tailscale address and on 127.0.0.1, never on Wi-Fi, because it speaks plain HTTP and Tailscale is what encrypts it.

## Set up

1. On the Mac, start the bridge and leave it running: `node pebble/bridge/server.mjs`
2. Build and install the app. On the phone, open the Pebble app with its developer connection on.

   ```sh
   cd pebble && pebble build
   pebble install --phone <phone's address> build/pebble.pbw
   ```

3. In the Pebble app, allow alo the microphone.
4. Run `node pebble/bridge/server.mjs pair`. Enter the address and code it shows in the Pebble app → alo → Settings.
5. For bookmarks on the Mac and the last line said, run `node pebble/bridge/server.mjs connect-yap` and give it the code from Yap → Settings → iPhone Sync → Pair Another…

To feel it when Yap hears your name or a sound in the room, add a hook and approve it in Yap → Settings → Agents → Event Hooks:

```sh
yap hook add --id alo --event ambient.alert --cmd "$(which node) $PWD/pebble/bridge/server.mjs alert"
```

## Buttons

| | Ambient | Meeting | Voice note |
|---|---|---|---|
| **Select** | Record here, or resume | Start or stop on the Mac | Talk, press again to stop |
| **Hold Select** | Mark this moment | Mark this moment | |
| **Hold Down** | Pause or resume | Record on the watch | Clear the note |
| **Hold Up** | Lock | Lock | Lock |

Up and Down, or a swipe, change the page. While the watch records, Select or Back stops it. Two flicks of the wrist mark a moment while something records. Opened with Quick Launch, alo starts on Voice note.

Each vibration is its own: started is short-long, stopped long-short, marked two taps, your name three taps and a long one, locked one long one, refused three quick ones.

## Privacy

- **Locked.** The bridge reads Yap's settings from disk for every request. If Privacy Lock or the Ambient Vault is on, or the settings are missing or damaged, the watch is told only that it is locked. A recording under way ends and is deleted. The microphone is not opened until the Mac has said it may be.
- **Locking from the watch** takes effect at once, pauses Ambient, and can only be undone on the Mac: `node pebble/bridge/server.mjs unlock`
- **Ambient paused** (Yap's Privacy Mute): nothing is recorded on the watch and no words are sent to it.
- **Ghost Mode** is shown on the watch and switched in Yap. While it is on, or Yap is paused for somebody nearby, the watch records no Ambient or meetings, and one under way loses its last 20 seconds. The watch cannot notice somebody in Ghost Mode itself: only the Mac can, near the Mac.
- **Recordings** become ordinary Yap sessions, so search, Forget and the vault apply to them.

## What it cannot do

- Record with the app closed. PebbleOS gives the microphone to the app in front only, and the phone's side runs only while the app is open. That goes for alerts too.
- Record through a notification. An Ambient or meeting recording goes on if it is dismissed within a minute; a voice note ends there.
- Be a watchface you can tap. PebbleOS 4.48 gives a watchface no touches, no buttons and no microphone.

## Work on it

`npm test` runs the tests of the bridge and the phone's side, and needs only Node. To try the app on made-up data, in a home of its own:

```sh
node bridge/test/demo.mjs
ALO_HOST=127.0.0.1 pebble build && pebble install --emulator gabbro
pebble emu-app-config --emulator gabbro   # code 123456
pebble emu-mic --file speech.wav --emulator gabbro
pebble kill
```

A build suggests this Mac's Tailscale address in Settings. It is written to `src/pkjs/defaults.json`, which is not committed.
