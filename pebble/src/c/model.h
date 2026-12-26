#pragma once
#include <pebble.h>

// What crosses to the phone, as numbers. The same lists are in src/pkjs/protocol.js.
typedef enum {
  CommandHello, CommandRecordStart, CommandRecordStop, CommandRecordCancel, CommandMark,
  CommandPause, CommandResume, CommandMeetingStart, CommandMeetingStop, CommandLock,
} Command;
typedef enum { PageAmbient, PageMeeting, PageNote, PageCount } Page;  // Also the kind of a recording.
typedef enum { LinkConnecting, LinkReady, LinkUnpaired, LinkUnreachable } Link;
typedef enum {
  StateUnknown, StateListening, StatePaused, StateHeld, StateMeeting, StateOff, StateYapOff, StateLocked,
} State;
typedef enum { MeetingNone, MeetingRecording, MeetingPaused, MeetingFinalizing } Meeting;
typedef enum {
  BuzzNone, BuzzStarted, BuzzStopped, BuzzMarked, BuzzName, BuzzRoom, BuzzLocked, BuzzRefused,
} Buzz;

typedef enum {
  RecordingNone,
  RecordingAsking,   // The Mac was asked. The microphone is off until it says yes.
  RecordingOpening,  // The microphone was asked for.
  RecordingLive,
  RecordingBroken,   // Something covered the app, which ends the microphone. Goes on when it is gone.
  RecordingSaving,
} Recording;

typedef struct {
  Page page;
  Link link;
  State state;
  bool ghost;
  bool has_phone;
  Meeting meeting;
  int meeting_seconds;    // As of `meeting_as_of`.
  time_t meeting_as_of;
  int marks;
  Recording recording;
  Page recording_kind;
  int recorded_seconds;
  char line[256];         // The last thing said, as far as the Mac tells.
  char note[512];         // The last voice note.
  char toast[80];
} Model;

static inline bool model_is_locked(const Model *m) { return m->state == StateLocked; }
int model_meeting_seconds(const Model *m);
