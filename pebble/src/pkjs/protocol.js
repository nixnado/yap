// What crosses to the watch, as numbers. The same lists are in src/c/model.h.

module.exports = {
  COMMAND: {
    hello: 0, recordStart: 1, recordStop: 2, recordCancel: 3, mark: 4, pause: 5, resume: 6, meetingStart: 7, meetingStop: 8, lock: 9,
    strike: 10, ghostOn: 11, ghostOff: 12,
  },
  KIND: ['ambient', 'meeting', 'note'],
  LINK: { connecting: 0, ready: 1, unpaired: 2, unreachable: 3 },
  STATE: { unknown: 0, listening: 1, paused: 2, held: 3, meeting: 4, off: 5, locked: 6 },
  MEETING: { none: 0, recording: 1, paused: 2, finalizing: 3 },
  BUZZ: { none: 0, started: 1, stopped: 2, marked: 3, name: 4, room: 5, locked: 6, refused: 7, struck: 8 },

  // Each reason of WearableRefusal.swift, and the phone's own.
  WHY: {
    unreachable: 'Can’t reach your Mac',
    unpaired: 'Pair it in Yap’s settings',
    needs_setup: 'Paste the setup from Yap',
    bad_code: 'Wrong or expired setup',
    locked: 'Locked',
    ghost: 'Ghost Mode is on',
    held: 'Yap is paused',
    paused: 'Ambient is paused',
    ambient_off: 'Ambient is off',
    in_meeting: 'In a meeting',
    busy: 'Saved. Your Mac is busy',
    too_short: 'Too short',
    silent: 'Didn’t hear anything',
    too_long: 'Saved. That’s the longest it can be',
    gone: 'The recording ended',
    nothing_to_mark: 'Nothing to mark there',
    no_ghost: 'Your Mac needs Bluetooth for it',
    declined: 'Yap couldn’t do that',
  },
};
