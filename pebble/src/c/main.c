#include <pebble.h>

#include "haptics.h"
#include "model.h"
#include "view.h"

#define HOLD_MS 600
#define TOAST_MS 4000
#define ASK_SECONDS 12        // For the Mac and then the phone to answer.
#define SAVE_SECONDS 130      // The phone waits 120 for a transcript.
#define SILENCE_SECONDS 20    // Without a word from the phone, what the watch shows may be wrong.
#define UNHEARD_SECONDS 40    // Audio that nobody takes is not worth an open microphone.
#define BROKEN_SECONDS 60
#define FLICK_MS 1200
#define QUICK_SECONDS 7       // The longest an app that was opened for one thing stays,
#define QUICK_SHOWN_SECONDS 2 // and the least, so it can be seen.
#define AGAIN_SECONDS 5       // Between two tries to tell the Mac of a lock or a mark.
#define TURNED 550            // Of 1000: how far 12 o'clock points down when the watch faces somebody else.
#define SAME_FLICK_MS 250      // One sharp flick is reported two or three times, up to 150 ms apart.

static Window *s_window;
static Layer *s_view;
static Model s_model = {.has_phone = true};
static AppTimer *s_toast_timer;
static time_t s_told_at;       // When the phone last said how things are.
static time_t s_recording_at;  // When `recording` last changed.
static time_t s_heard_at;
static uint64_t s_flicked_at;
static int s_quick_seconds;    // Until this closes by itself, or 0.
static int s_turned;           // Readings in a row that say the watch is turned to somebody else.

// What the Mac has yet to hear of. It outlives the app, and goes only when the Mac says it has it.
enum { PersistOwesLock = 1, PersistMarks = 2 };
#define MAX_MARKS ((int)(PERSIST_DATA_MAX_LENGTH / sizeof(uint32_t)))
static uint32_t s_marks[MAX_MARKS];

static void prv_recording_stop(void);
static void prv_retime(void);

int model_meeting_seconds(const Model *m) {
  return m->meeting_seconds + (m->meeting == MeetingRecording ? (int)(time(NULL) - m->meeting_as_of) : 0);
}

static void prv_redraw(void) { if (s_view) layer_mark_dirty(s_view); }

/** Copies as much of `text` as fits, and never half a character. */
static void prv_copy(char *to, size_t size, const char *text) {
  size_t length = strlen(text);
  if (length >= size) {
    length = size - 1;
    while (length > 0 && ((uint8_t)text[length] & 0xC0) == 0x80) length--;
  }
  memcpy(to, text, length);
  to[length] = '\0';
}

static void prv_toast_over(void *context) {
  s_toast_timer = NULL;
  s_model.toast[0] = '\0';
  prv_redraw();
}

static void prv_toast(const char *text) {
  prv_copy(s_model.toast, sizeof(s_model.toast), text);
  if (s_toast_timer) app_timer_cancel(s_toast_timer);
  s_toast_timer = app_timer_register(TOAST_MS, prv_toast_over, NULL);
  prv_redraw();
}

// MARK: To the phone

typedef struct { uint8_t command, kind; uint32_t at; } Outgoing;
static Outgoing s_queue[8];
static int s_queued;
static bool s_sending;
static int s_tries;

static void prv_flush(void *context) {
  if (s_sending || s_queued == 0) return;
  DictionaryIterator *out;
  if (app_message_outbox_begin(&out) == APP_MSG_OK) {
    dict_write_uint8(out, MESSAGE_KEY_Command, s_queue[0].command);
    dict_write_uint8(out, MESSAGE_KEY_Kind, s_queue[0].kind);
    if (s_queue[0].at) dict_write_uint32(out, MESSAGE_KEY_At, s_queue[0].at);
    s_sending = app_message_outbox_send() == APP_MSG_OK;
  }
  // Without a phone nothing leaves. What must not be lost is kept, and said again.
  if (!s_sending) app_timer_register(300, prv_flush, NULL);
}

static void prv_next(void) {
  s_sending = false;
  s_tries = 0;
  s_queued--;
  memmove(s_queue, s_queue + 1, s_queued * sizeof(Outgoing));
  prv_flush(NULL);
}

static void prv_sent(DictionaryIterator *sent, void *context) { prv_next(); }

static void prv_not_sent(DictionaryIterator *failed, AppMessageResult reason, void *context) {
  if (++s_tries >= 3) return prv_next();
  s_sending = false;
  app_timer_register(300, prv_flush, NULL);
}

static void prv_send_at(Command command, uint32_t at) {
  // A lock goes ahead of everything that has not left yet.
  if (command == CommandLock && s_queued > (s_sending ? 1 : 0)) s_queued = s_sending ? 1 : 0;
  if (s_queued == ARRAY_LENGTH(s_queue)) return;
  s_queue[s_queued++] = (Outgoing){command, s_model.recording_kind, at};
  prv_flush(NULL);
}

static void prv_send(Command command) { prv_send_at(command, 0); }

// MARK: What the Mac has yet to hear

static void prv_owe_lock(bool owes) {
  s_model.owes_lock = owes;
  if (owes) persist_write_bool(PersistOwesLock, true);
  else persist_delete(PersistOwesLock);
}

static void prv_save_marks(void) {
  if (s_model.owed_marks) persist_write_data(PersistMarks, s_marks, s_model.owed_marks * sizeof(uint32_t));
  else persist_delete(PersistMarks);
}

/** The lock before anything else, then the oldest mark. Said again until there is an answer. */
static void prv_send_owed(void) {
  if (s_model.owes_lock) prv_send(CommandLock);
  else if (s_model.owed_marks) prv_send_at(CommandMark, s_marks[0]);
}

static void prv_read_owed(void) {
  s_model.owes_lock = persist_exists(PersistOwesLock);
  if (s_model.owes_lock) s_model.state = StateLocked;
  const int bytes = persist_read_data(PersistMarks, s_marks, sizeof(s_marks));
  s_model.owed_marks = bytes > 0 ? bytes / sizeof(uint32_t) : 0;
}

/** Kept and felt at once, whether or not anyone is there to hear of it. */
static void prv_mark_now(void) {
  // Full, the oldest makes room.
  if (s_model.owed_marks == MAX_MARKS) memmove(s_marks, s_marks + 1, --s_model.owed_marks * sizeof(uint32_t));
  s_marks[s_model.owed_marks++] = time(NULL);
  prv_save_marks();
  haptics_play(BuzzMarked);
  prv_toast("Marked");
  prv_send_owed();
}

static void prv_mark_done(uint32_t at) {
  for (int i = 0; i < s_model.owed_marks; i++) {
    if (s_marks[i] != at) continue;
    s_model.owed_marks--;
    memmove(s_marks + i, s_marks + i + 1, (s_model.owed_marks - i) * sizeof(uint32_t));
    prv_save_marks();
    return prv_send_owed();
  }
}

// MARK: Recording

static void prv_tick(struct tm *now, TimeUnits changed);
static void prv_watch_wrist(void);

static bool prv_is_recording(void) { return s_model.recording == RecordingLive || s_model.meeting == MeetingRecording; }

/** Every second while something counts them, and otherwise every minute. */
static void prv_retime(void) {
  prv_watch_wrist();
  static TimeUnits s_unit;
  const bool counts = s_model.recording != RecordingNone || s_model.meeting == MeetingRecording || s_quick_seconds ||
                      s_model.owes_lock || s_model.owed_marks || s_model.ask != AskNone;
  const TimeUnits unit = counts ? SECOND_UNIT : MINUTE_UNIT;
  if (unit != s_unit) tick_timer_service_subscribe(s_unit = unit, prv_tick);
}

static void prv_set_recording(Recording recording) {
  s_model.recording = recording;
  s_recording_at = s_heard_at = time(NULL);
  if (recording != RecordingLive && recording != RecordingOpening) mic_stream_to_phone_stop();
  prv_retime();
  prv_redraw();
}

static void prv_mic_started(void *context) {
  if (s_model.recording != RecordingOpening) return mic_stream_to_phone_stop();
  prv_set_recording(RecordingLive);
  haptics_play(BuzzStarted);
}

static void prv_mic_stopped(MicStreamStopReason reason, void *context) {
  if (reason == MicStreamStopReasonFocusLost && s_model.recording_kind != PageNote &&
      (s_model.recording == RecordingLive || s_model.recording == RecordingOpening)) {
    return prv_set_recording(RecordingBroken);
  }
  if (s_model.recording == RecordingOpening && s_model.recorded_seconds == 0) {
    prv_send(CommandRecordCancel);
    prv_set_recording(RecordingNone);
    haptics_play(BuzzRefused);
    // It does not say why. Nearly always, the phone has yet to be asked.
    return prv_toast(reason == MicStreamStopReasonPhone ? "Allow the microphone in the Pebble app" : "The microphone is in use");
  }
  prv_recording_stop();
}

static void prv_open_mic(void) {
  const MicStreamHandlers handlers = {.started = prv_mic_started, .stopped = prv_mic_stopped};
  const MicStreamStartResult result = mic_stream_to_phone_start(handlers, NULL);
  if (result == MicStreamStartOk) return prv_set_recording(RecordingOpening);
  if (result == MicStreamStartErrNotForeground && s_model.recorded_seconds > 0) return prv_set_recording(RecordingBroken);
  APP_LOG(APP_LOG_LEVEL_WARNING, "microphone: %d", result);
  if (s_model.recorded_seconds > 0) return prv_recording_stop();
  prv_send(CommandRecordCancel);
  prv_set_recording(RecordingNone);
  haptics_play(BuzzRefused);
  prv_toast(result == MicStreamStartErrUnavailable ? "This watch can’t record" : "The microphone is in use");
}

static void prv_recording_start(Page kind) {
  if (s_model.recording != RecordingNone || s_model.link != LinkReady || model_is_locked(&s_model)) return;
  s_model.recording_kind = s_model.page = kind;
  s_model.recorded_seconds = 0;
  s_model.note[0] = '\0';
  s_model.marks = 0;
  prv_set_recording(RecordingAsking);
  prv_send(CommandRecordStart);
}

static void prv_recording_stop(void) {
  switch (s_model.recording) {
    case RecordingAsking:
    case RecordingOpening:
      if (s_model.recorded_seconds == 0) {
        prv_set_recording(RecordingNone);
        return prv_send(CommandRecordCancel);
      }
      break;
    case RecordingLive:
    case RecordingBroken: break;
    default: return;
  }
  // The microphone first: the rest of the audio is then on its way before the phone is told.
  prv_set_recording(RecordingSaving);
  haptics_play(BuzzStopped);
  prv_send(CommandRecordStop);
}

/** Nothing that was said stays on the watch. */
static void prv_forget(void) {
  s_model.line[0] = s_model.note[0] = s_model.toast[0] = '\0';
  s_model.marks = s_model.meeting_seconds = 0;
  s_model.meeting = MeetingNone;
}

static void prv_locked(void) {
  s_model.state = StateLocked;
  s_model.ask = AskNone;
  prv_set_recording(RecordingNone);
  prv_forget();
  prv_redraw();
}

// MARK: From the phone

static void prv_received(DictionaryIterator *in, void *context) {
  Tuple *t;
  if (dict_find(in, MESSAGE_KEY_LockDone)) prv_owe_lock(false);
  if ((t = dict_find(in, MESSAGE_KEY_MarkDone))) prv_mark_done(t->value->uint32);
  if ((t = dict_find(in, MESSAGE_KEY_Link))) {
    s_told_at = time(NULL);
    const Link before_link = s_model.link;
    s_model.link = t->value->int32;
    if (s_model.link == LinkReady && before_link != LinkReady) prv_send_owed();
  }
  // Until the Mac has heard of a lock, what it says of itself is from before.
  if ((t = dict_find(in, MESSAGE_KEY_Link)) && !s_model.owes_lock) {
    const State before = s_model.state;
    s_model.state = (t = dict_find(in, MESSAGE_KEY_State)) ? t->value->int32 : StateUnknown;
    s_model.ghost = (t = dict_find(in, MESSAGE_KEY_Ghost)) && t->value->int32;
    s_model.meeting = (t = dict_find(in, MESSAGE_KEY_Meeting)) ? t->value->int32 : MeetingNone;
    s_model.meeting_seconds = (t = dict_find(in, MESSAGE_KEY_Elapsed)) ? t->value->int32 : 0;
    s_model.meeting_as_of = s_told_at;
    s_model.marks = (t = dict_find(in, MESSAGE_KEY_Marks)) ? t->value->int32 : 0;
    prv_copy(s_model.line, sizeof(s_model.line), (t = dict_find(in, MESSAGE_KEY_Line)) ? t->value->cstring : "");
    if (s_model.state == StateLocked) {
      if (before != StateLocked) haptics_play(BuzzLocked);
      prv_locked();
    }
    // The other end of The Ask, for a meeting on the Mac: said only once it is so.
    if (s_model.ask == AskStopping && s_model.meeting != MeetingRecording) {
      s_model.ask = AskStopped;
      s_recording_at = time(NULL);
    }
  }
  if ((t = dict_find(in, MESSAGE_KEY_Heard))) s_heard_at = time(NULL);
  if ((t = dict_find(in, MESSAGE_KEY_Permit))) {
    if (!t->value->int32) prv_set_recording(RecordingNone);
    else if (s_model.recording == RecordingAsking && !model_is_locked(&s_model)) prv_open_mic();
  }
  if ((t = dict_find(in, MESSAGE_KEY_Buzz))) haptics_play(t->value->int32);
  if (!model_is_locked(&s_model)) {
    if ((t = dict_find(in, MESSAGE_KEY_Note))) prv_copy(s_model.note, sizeof(s_model.note), t->value->cstring);
    if ((t = dict_find(in, MESSAGE_KEY_Toast))) prv_toast(t->value->cstring);
  }
  prv_retime();
  prv_redraw();
}

static void prv_tick(struct tm *now_tm, TimeUnits changed) {
  const time_t now = time(NULL);
  const int since = now - s_recording_at;
  switch (s_model.recording) {
    case RecordingLive:
      s_model.recorded_seconds++;
      if (now - s_heard_at > UNHEARD_SECONDS) prv_recording_stop();
      break;
    case RecordingAsking:
    case RecordingOpening:
      if (since > ASK_SECONDS) {
        prv_recording_stop();
        prv_toast("No answer from your Mac");
      }
      break;
    case RecordingBroken:
      if (since > BROKEN_SECONDS) prv_recording_stop();
      break;
    case RecordingSaving:
      if (since > SAVE_SECONDS) prv_set_recording(RecordingNone);
      break;
    default: break;
  }
  static int s_again;
  if ((s_model.owes_lock || s_model.owed_marks) && ++s_again >= AGAIN_SECONDS) {
    s_again = 0;
    prv_send_owed();
  }
  if (s_model.ask == AskStopped && since > 3) s_model.ask = AskNone;
  // Opened for one thing, it leaves again. A lock stays until the Mac has it, or somebody closes it.
  if (s_quick_seconds && !s_model.owes_lock &&
      (--s_quick_seconds == 0 || (!s_model.owed_marks && s_quick_seconds <= QUICK_SECONDS - QUICK_SHOWN_SECONDS))) {
    s_quick_seconds = 0;
    exit_reason_set(APP_EXIT_ACTION_PERFORMED_SUCCESSFULLY);
    return window_stack_pop_all(true);
  }
  // A lock stands until the Mac says otherwise. Nothing else is shown on old news.
  if (now - s_told_at > SILENCE_SECONDS && s_model.link == LinkReady && !model_is_locked(&s_model)) {
    s_model.link = LinkUnreachable;
    prv_forget();
  }
  prv_retime();
  prv_redraw();
}

static void prv_phone_changed(bool connected) {
  s_model.has_phone = connected;
  if (!connected) {
    prv_recording_stop();
    prv_set_recording(RecordingNone);
    prv_forget();
    s_model.ask = AskNone;
  } else {
    prv_send(CommandHello);
    prv_send_owed();
  }
  prv_redraw();
}

static void prv_focus_changed(bool in_focus) {
  if (in_focus && s_model.recording == RecordingBroken) prv_open_mic();
}

// MARK: The Ask

/** Whoever it is turned to taps it, and what is being recorded stops. */
static void prv_ask_stop(void) {
  if (s_model.ask != AskShown) return;
  if (s_model.recording == RecordingLive) {
    // The microphone is off when this returns, so it can be said.
    prv_recording_stop();
    s_model.ask = AskStopped;
  } else {
    s_model.ask = AskStopping;
    prv_send(CommandMeetingStop);
  }
  s_recording_at = time(NULL);
  prv_redraw();
}

static void prv_tilted(AccelData *data, uint32_t count) {
  int y = 0;
  for (uint32_t i = 0; i < count; i++) y += data[i].y;
  y /= (int)count;
  s_turned = y > TURNED ? s_turned + 1 : 0;
  if (s_turned == 2 && s_model.ask == AskNone) {
    s_model.ask = AskShown;
    s_model.ask_is_flipped = true;
    light_enable_interaction();
    prv_redraw();
  } else if (s_turned == 0 && s_model.ask == AskShown && s_model.ask_is_flipped && y < TURNED / 2) {
    s_model.ask = AskNone;
    prv_redraw();
  }
}

/** The accelerometer is read only while there is something to ask about. */
static void prv_watch_wrist(void) {
  static bool s_watching;
  const bool watch = prv_is_recording() && !model_is_locked(&s_model);
  if (!watch && s_model.ask == AskShown) s_model.ask = AskNone;
  if (watch == s_watching) return;
  s_watching = watch;
  s_turned = 0;
  if (!watch) return accel_data_service_unsubscribe();
  accel_data_service_subscribe(5, prv_tilted);
  accel_service_set_sampling_rate(ACCEL_SAMPLING_10HZ);
}

// MARK: More

static ActionMenuLevel *s_menu;

static void prv_menu_send(ActionMenu *menu, const ActionMenuItem *item, void *context) {
  prv_send((Command)(uintptr_t)action_menu_item_get_action_data(item));
}

static void prv_menu_record(ActionMenu *menu, const ActionMenuItem *item, void *context) { prv_recording_start(PageMeeting); }

static void prv_menu_ask(ActionMenu *menu, const ActionMenuItem *item, void *context) {
  s_model.ask = AskShown;
  s_model.ask_is_flipped = false;
}

static void prv_menu_closed(ActionMenu *menu, const ActionMenuItem *item, void *context) {
  action_menu_hierarchy_destroy(s_menu, NULL, NULL);
  s_menu = NULL;
  prv_retime();
  prv_redraw();
}

static void prv_menu_add(const char *label, Command command) {
  action_menu_level_add_action(s_menu, label, prv_menu_send, (void *)(uintptr_t)command);
}

static void prv_menu_open(void) {
  if (s_menu) return;
  s_menu = action_menu_level_create(5);
  if (prv_is_recording() || s_model.state == StateListening) prv_menu_add("Forget the last minute", CommandStrike);
  if (prv_is_recording()) action_menu_level_add_action(s_menu, "Let them stop it", prv_menu_ask, NULL);
  if (s_model.recording == RecordingNone) {
    if (s_model.meeting == MeetingNone && !s_model.ghost && s_model.state != StatePaused) {
      action_menu_level_add_action(s_menu, "Record on this watch", prv_menu_record, NULL);
    }
    if (s_model.state == StateListening) prv_menu_add("Pause Ambient", CommandPause);
    if (s_model.state == StatePaused) prv_menu_add("Resume Ambient", CommandResume);
    if (s_model.state == StateOff) prv_menu_add("Turn on Ambient", CommandResume);
  }
  prv_menu_add(s_model.ghost ? "Turn off Ghost Mode" : "Turn on Ghost Mode", s_model.ghost ? CommandGhostOff : CommandGhostOn);
  ActionMenuConfig config = {
    .root_level = s_menu,
    .colors = {.background = GColorOrange, .foreground = GColorBlack},
    .align = ActionMenuAlignCenter,
    .did_close = prv_menu_closed,
  };
  action_menu_open(&config);
}

// MARK: Buttons

static bool prv_can_steer(void) { return s_model.link == LinkReady && s_model.has_phone && !model_is_locked(&s_model); }

static void prv_select(ClickRecognizerRef recognizer, void *context) {
  s_quick_seconds = 0;
  if (s_model.ask != AskNone) return prv_ask_stop();
  if (s_model.recording != RecordingNone) return prv_recording_stop();
  if (!prv_can_steer()) return prv_send(CommandHello);
  if (s_model.page == PageMeeting) {
    if (s_model.meeting == MeetingFinalizing) return;
    prv_send(s_model.meeting == MeetingNone ? CommandMeetingStart : CommandMeetingStop);
  } else if (s_model.page == PageAmbient && (s_model.state == StatePaused || s_model.state == StateOff)) {
    prv_send(CommandResume);
  } else {
    prv_recording_start(s_model.page);
  }
}

static void prv_mark(void) {
  if (model_is_locked(&s_model) || (s_model.recording != RecordingNone && s_model.recording_kind == PageNote)) return;
  prv_mark_now();
}

static void prv_select_held(ClickRecognizerRef recognizer, void *context) { prv_mark(); }

static void prv_turn(int by) {
  s_quick_seconds = 0;
  if (s_model.recording != RecordingNone || s_model.ask != AskNone) return;
  s_model.page = (s_model.page + PageCount + by) % PageCount;
  prv_redraw();
}

static void prv_up(ClickRecognizerRef recognizer, void *context) { prv_turn(-1); }
static void prv_down(ClickRecognizerRef recognizer, void *context) { prv_turn(1); }

/** Locks at once, here, whether or not anyone answers. Only the Mac can undo it. */
static void prv_lock(void) {
  prv_owe_lock(true);
  prv_locked();
  haptics_play(BuzzLocked);
  prv_send_owed();
}

static void prv_up_held(ClickRecognizerRef recognizer, void *context) {
  if (!s_model.owes_lock) prv_lock();
}

static void prv_down_held(ClickRecognizerRef recognizer, void *context) {
  s_quick_seconds = 0;
  if (prv_can_steer() && s_model.ask == AskNone && (s_model.recording == RecordingNone || s_model.recording == RecordingLive)) prv_menu_open();
}

/** Back ends a recording before it leaves the app, so none is cut off. */
static void prv_back(ClickRecognizerRef recognizer, void *context) {
  if (s_model.ask == AskShown) {
    s_model.ask = AskNone;
    return prv_redraw();
  }
  if (s_model.recording == RecordingNone || s_model.recording == RecordingSaving) window_stack_pop(true);
  else prv_recording_stop();
}

static void prv_clicks(void *context) {
  window_single_click_subscribe(BUTTON_ID_SELECT, prv_select);
  window_single_click_subscribe(BUTTON_ID_UP, prv_up);
  window_single_click_subscribe(BUTTON_ID_DOWN, prv_down);
  window_single_click_subscribe(BUTTON_ID_BACK, prv_back);
  window_long_click_subscribe(BUTTON_ID_SELECT, HOLD_MS, prv_select_held, NULL);
  window_long_click_subscribe(BUTTON_ID_UP, HOLD_MS, prv_up_held, NULL);
  window_long_click_subscribe(BUTTON_ID_DOWN, HOLD_MS, prv_down_held, NULL);
}

/** Two flicks of the wrist mark the moment, while there is a recording to mark. */
static void prv_flicked(AccelAxisType axis, int32_t direction) {
  if (!prv_is_recording() || haptics_was_just_played()) return;
  time_t seconds;
  uint16_t milliseconds;
  time_ms(&seconds, &milliseconds);
  const uint64_t now = (uint64_t)seconds * 1000 + milliseconds;
  const uint64_t since = now - s_flicked_at;
  s_flicked_at = now;
  if (since < SAME_FLICK_MS || since > FLICK_MS) return;
  s_flicked_at = 0;
  prv_mark();
}

static void prv_swiped(const Recognizer *recognizer, RecognizerEvent event) {
  if (event != RecognizerEvent_Completed) return;
  prv_turn(swipe_recognizer_get_direction(recognizer) == SwipeDirection_Up ? 1 : -1);
}

static void prv_tapped(const Recognizer *recognizer, RecognizerEvent event) {
  if (event == RecognizerEvent_Completed) prv_ask_stop();
}

// MARK: Life

static void prv_load(Window *window) {
  Layer *root = window_get_root_layer(window);
  s_view = view_create(layer_get_bounds(root), &s_model);
  layer_add_child(root, s_view);
  window_set_touch_bridge_disabled(window, true);
  window_attach_recognizer(window, tap_recognizer_create(prv_tapped, NULL));
  window_attach_recognizer(window, swipe_recognizer_create(prv_swiped, NULL, SwipeDirection_Up | SwipeDirection_Down));
}

static void prv_unload(Window *window) {
  layer_destroy(s_view);
  s_view = NULL;
}

static void prv_unobstructed(AnimationProgress progress, void *context) { prv_redraw(); }

int main(void) {
  prv_read_owed();
  s_model.has_phone = connection_service_peek_pebble_app_connection();
  s_told_at = time(NULL);

  s_window = window_create();
  window_set_click_config_provider(s_window, prv_clicks);
  window_set_window_handlers(s_window, (WindowHandlers){.load = prv_load, .unload = prv_unload});
  app_message_register_inbox_received(prv_received);
  app_message_register_outbox_sent(prv_sent);
  app_message_register_outbox_failed(prv_not_sent);
  app_message_open(2048, 64);
  connection_service_subscribe((ConnectionHandlers){.pebble_app_connection_handler = prv_phone_changed});
  app_focus_service_subscribe_handlers((AppFocusHandlers){.did_focus = prv_focus_changed});
  unobstructed_area_service_subscribe((UnobstructedAreaHandlers){.change = prv_unobstructed}, NULL);
  accel_tap_service_subscribe(prv_flicked);
  // Without it, no touch reaches the recognizers this app attaches either.
  app_touch_navigation_enable(true);
  window_stack_push(s_window, true);
  // From any face: one button marks the moment, two held together lock.
  const AppQuickLaunchAction quick = launch_get_quick_launch_action();
  if (quick != APP_QUICK_LAUNCH_ACTION_NONE) s_quick_seconds = QUICK_SECONDS;
  if (quick == APP_QUICK_LAUNCH_ACTION_COMBO) prv_lock();
  else if (quick != APP_QUICK_LAUNCH_ACTION_NONE) prv_mark_now();
  prv_retime();

  app_event_loop();

  mic_stream_to_phone_stop();
  accel_data_service_unsubscribe();
  accel_tap_service_unsubscribe();
  window_destroy(s_window);
}
