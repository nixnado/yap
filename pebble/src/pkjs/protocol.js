// What crosses to the watch, as numbers. The same lists are in src/c/model.h.

module.exports = {
  COMMAND: { hello: 0, recordStart: 1, recordStop: 2, recordCancel: 3, mark: 4, pause: 5, resume: 6, meetingStart: 7, meetingStop: 8, lock: 9 },
  KIND: ['ambient', 'meeting', 'note'],
  LINK: { connecting: 0, ready: 1, unpaired: 2, unreachable: 3 },
  STATE: { unknown: 0, listening: 1, paused: 2, held: 3, meeting: 4, off: 5, yap_off: 6, locked: 7 },
  MEETING: { none: 0, recording: 1, paused: 2, finalizing: 3 },
  BUZZ: { none: 0, started: 1, stopped: 2, marked: 3, name: 4, room: 5, locked: 6, refused: 7 },

  WHY: {
    unreachable: 'Can’t reach your Mac',
    unpaired: 'Pair in the Pebble app',
    locked: 'Locked',
    ghost: 'Ghost Mode is on',
    held: 'Yap is paused',
    paused: 'Ambient is paused',
    ambient_off: 'Ambient is off',
    in_meeting: 'In a meeting',
    yap_off: 'Yap isn’t running',
    too_short: 'Too short',
    silent: 'Didn’t hear anything',
    too_long: 'Saved. That’s the longest it can be',
    gone: 'The recording ended',
    needs_yap: 'Run connect-yap on your Mac',
    nothing_to_mark: 'Nothing to mark yet',
    declined: 'Yap said no',
    bad_code: 'Wrong or expired code',
  },
};
