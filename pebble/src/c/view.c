#include "view.h"

// Paper, ink, and the orange caret where the words go. Locked, ink on paper turns into paper on ink.
#define ACCENT GColorOrange
#define MARGIN 12
#define RING_WIDTH 10

static const Model *s_model;

typedef struct {
  const char *eyebrow;
  const char *headline;
  const char *detail;
  const char *hint;
  bool is_clock;  // `headline` is digits, for the numerals' font.
  bool is_live;   // Something is being recorded or heard: the caret and the ring are lit.
  int progress;   // Of a minute, in seconds, or -1 for all of the ring.
} Content;

static char s_clock[16];
static char s_eyebrow[40];

static void write_clock(int seconds) {
  if (seconds >= 3600) {
    snprintf(s_clock, sizeof(s_clock), "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60);
  } else {
    snprintf(s_clock, sizeof(s_clock), "%d:%02d", seconds / 60, seconds % 60);
  }
}

static Content prv_recording(const Model *m) {
  Content c = {.eyebrow = "On your watch", .progress = -1};
  switch (m->recording) {
    case RecordingLive:
      write_clock(m->recorded_seconds);
      c.headline = s_clock;
      c.is_clock = c.is_live = true;
      c.progress = m->recorded_seconds % 60;
      c.detail = m->recording_kind == PageNote ? "Speak now" : m->marks ? "Marked" : "Hold to mark. Turn your wrist to ask";
      c.hint = "Press to stop";
      break;
    case RecordingBroken:
      c.headline = "Interrupted";
      c.detail = "Goes on when you’re back here";
      c.hint = "Press to stop";
      break;
    case RecordingSaving:
      c.headline = m->recording_kind == PageNote ? "Writing" : "Saving";
      break;
    default:
      c.headline = "Starting";
      c.hint = "Press to cancel";
      break;
  }
  return c;
}

static Content prv_ambient(const Model *m) {
  Content c = {.eyebrow = "Ambient", .detail = m->line, .progress = -1};
  switch (m->state) {
    case StateListening:
      c.headline = "Listening";
      c.is_live = true;
      if (!m->line[0]) c.detail = "Hold Down for more";
      if (!m->ghost) c.hint = "Press to record here";
      break;
    case StatePaused:
      c.headline = "Paused";
      c.hint = "Press to resume";
      break;
    case StateHeld: c.headline = "Paused"; break;
    case StateMeeting:
      c.headline = "In a meeting";
      c.detail = "Ambient waits for it to end";
      break;
    case StateOff:
      c.headline = "Off";
      c.hint = "Press to turn on";
      break;
    default: c.headline = "…"; break;
  }
  return c;
}

static Content prv_meeting(const Model *m) {
  Content c = {.eyebrow = "Meeting", .detail = m->line, .progress = -1};
  switch (m->meeting) {
    case MeetingRecording: {
      int seconds = model_meeting_seconds(m);
      write_clock(seconds);
      c.headline = s_clock;
      c.is_clock = c.is_live = true;
      c.progress = seconds % 60;
      c.hint = "Press to stop";
      break;
    }
    case MeetingPaused:
      c.headline = "Paused";
      c.hint = "Press to stop";
      break;
    case MeetingFinalizing:
      c.headline = "Writing up";
      break;
    default:
      c.headline = "Ready";
      c.detail = "Hold Down to record on your watch";
      c.hint = "Press to start on Mac";
      break;
  }
  return c;
}

static Content prv_content(const Model *m) {
  if (model_is_locked(m)) {
    return (Content){.eyebrow = "Privacy Lock", .headline = "Locked",
                     .detail = m->owes_lock ? "Your Mac hears of it once it’s in reach" : "Unlock on your Mac", .progress = -1};
  }
  if (m->recording != RecordingNone) return prv_recording(m);
  Content c = {.eyebrow = "alo", .progress = -1};
  if (!m->has_phone) {
    c.headline = "No phone";
    c.detail = "Waiting for the Pebble app";
  } else if (m->link == LinkConnecting) {
    c.headline = "Connecting";
  } else if (m->link == LinkUnpaired) {
    c.headline = "Not paired";
    c.detail = "Open Yap → Settings → Pebble on your phone";
  } else if (m->link == LinkUnreachable) {
    c.headline = "No Mac";
    c.detail = m->owed_marks ? "Your marks are kept until it’s back" : "Is Yap open, on this Wi-Fi or Tailscale?";
  } else if (m->page == PageAmbient) {
    c = prv_ambient(m);
  } else if (m->page == PageMeeting) {
    c = prv_meeting(m);
  } else {
    c.eyebrow = "Voice note";
    c.headline = m->note[0] ? "Noted" : "Ready";
    c.detail = m->note[0] ? m->note : "Hold Up to lock";
    c.hint = m->note[0] ? "Press for another" : "Press to talk";
  }
  return c;
}

static void prv_text(GContext *ctx, const char *text, const char *font, GRect box, GTextAlignment alignment) {
  if (!text || !text[0]) return;
  graphics_draw_text(ctx, text, fonts_get_system_font(font), box, GTextOverflowModeTrailingEllipsis, alignment, NULL);
}

/** The headline, and the caret right after it. */
static void prv_headline(GContext *ctx, const Content *c, GRect box, GColor ink, GTextAlignment alignment) {
  GFont font = fonts_get_system_font(c->is_clock ? FONT_KEY_LECO_42_NUMBERS : FONT_KEY_DROID_SERIF_28_BOLD);
  GSize size = graphics_text_layout_get_content_size(
      c->headline, font, box, GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft);
  const int caret_width = 4, gap = 5;
  int x = box.origin.x;
  if (alignment == GTextAlignmentCenter) x += (box.size.w - size.w - gap - caret_width) / 2;
  graphics_context_set_text_color(ctx, ink);
  graphics_draw_text(ctx, c->headline, font, GRect(x, box.origin.y, size.w + 2, box.size.h),
                     GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft, NULL);
  graphics_context_set_fill_color(ctx, c->is_live ? ACCENT : PBL_IF_COLOR_ELSE(GColorLightGray, ink));
  graphics_fill_rect(ctx, GRect(x + size.w + gap, box.origin.y + (c->is_clock ? 9 : 6), caret_width, c->is_clock ? 32 : 28),
                     0, GCornerNone);
}

/** Turns all that was drawn upside down. */
static void prv_flip(GContext *ctx) {
  GBitmap *screen = graphics_capture_frame_buffer(ctx);
  if (!screen) return;
  const int height = gbitmap_get_bounds(screen).size.h;
  for (int y = 0; y < height / 2; y++) {
    const GBitmapDataRowInfo above = gbitmap_get_data_row_info(screen, y);
    const GBitmapDataRowInfo below = gbitmap_get_data_row_info(screen, height - 1 - y);
    for (int x = above.min_x, other = below.max_x; x <= above.max_x && other >= below.min_x; x++, other--) {
      const uint8_t pixel = above.data[x];
      above.data[x] = below.data[other];
      below.data[other] = pixel;
    }
  }
  graphics_release_frame_buffer(ctx, screen);
}

/** Said to somebody else, so in nothing but plain words, as large as they go. */
static void prv_ask(GContext *ctx, const Model *m, GRect bounds) {
  const bool stopped = m->ask == AskStopped;
  graphics_context_set_fill_color(ctx, stopped ? GColorWhite : ACCENT);
  graphics_fill_rect(ctx, bounds, 0, GCornerNone);
  graphics_context_set_text_color(ctx, GColorBlack);
  const int y = bounds.size.h / 2 - 44;
  prv_text(ctx, stopped ? "Stopped." : "Recording.", FONT_KEY_DROID_SERIF_28_BOLD, GRect(0, y, bounds.size.w, 40), GTextAlignmentCenter);
  const char *what = stopped ? "" : m->ask == AskStopping ? "Stopping…"
      : touch_service_is_enabled() ? "Tap to stop." : "Press the middle button to stop.";
  prv_text(ctx, what, FONT_KEY_GOTHIC_28_BOLD, GRect(24, y + 40, bounds.size.w - 48, 64), GTextAlignmentCenter);
  if (m->ask_is_flipped) prv_flip(ctx);
}

/** Round, a ring around the edge. Otherwise, the rule under the status bar. */
static void prv_progress(GContext *ctx, const Content *c, GRect bounds, GColor track) {
#if defined(PBL_ROUND)
  GRect ring = grect_inset(bounds, GEdgeInsets(4));
  graphics_context_set_fill_color(ctx, c->is_live && c->progress < 0 ? ACCENT : track);
  graphics_fill_radial(ctx, ring, GOvalScaleModeFitCircle, RING_WIDTH, 0, TRIG_MAX_ANGLE);
  if (c->progress > 0) {
    graphics_context_set_fill_color(ctx, ACCENT);
    graphics_fill_radial(ctx, ring, GOvalScaleModeFitCircle, RING_WIDTH, 0, TRIG_MAX_ANGLE * c->progress / 60);
  }
#else
  GRect rule = GRect(0, 26, bounds.size.w, 5);
  graphics_context_set_fill_color(ctx, c->is_live && c->progress < 0 ? ACCENT : track);
  graphics_fill_rect(ctx, rule, 0, GCornerNone);
  if (c->progress > 0) {
    rule.size.w = rule.size.w * c->progress / 60;
    graphics_context_set_fill_color(ctx, ACCENT);
    graphics_fill_rect(ctx, rule, 0, GCornerNone);
  }
#endif
}

static void prv_pages(GContext *ctx, const Model *m, GRect bounds, GColor ink, GColor track) {
  int x = bounds.size.w - PBL_IF_ROUND_ELSE(RING_WIDTH + 14, 8);
  int y = bounds.size.h / 2 - 12;
  for (int i = 0; i < PageCount; i++, y += 12) {
    graphics_context_set_fill_color(ctx, i == (int)m->page ? ink : track);
    graphics_fill_circle(ctx, GPoint(x, y), i == (int)m->page ? 4 : 3);
  }
}

static void prv_draw(Layer *layer, GContext *ctx) {
  const Model *m = s_model;
  const bool locked = model_is_locked(m);
  const GColor ink = locked ? GColorWhite : GColorBlack, paper = locked ? GColorBlack : GColorWhite;
  const GColor soft = locked ? GColorLightGray : GColorDarkGray, track = locked ? GColorDarkGray : GColorLightGray;
  const GRect bounds = layer_get_bounds(layer);
  // The system's Listening indicator covers the bottom while the microphone is on.
  const GRect free = layer_get_unobstructed_bounds(layer);
  if (m->ask != AskNone && !locked) return prv_ask(ctx, m, bounds);
  Content c = prv_content(m);
  if (m->toast[0] && !locked) c.detail = m->toast;

  graphics_context_set_fill_color(ctx, paper);
  graphics_fill_rect(ctx, bounds, 0, GCornerNone);
  prv_progress(ctx, &c, bounds, track);

  char now[8];
  clock_copy_time_string(now, sizeof(now));
  // It writes "9:41 AM" on a 12-hour watch, and the watch's own bar leaves that off too.
  char *space = strchr(now, ' ');
  if (space) *space = '\0';

  const bool ready = m->link == LinkReady && m->has_phone;
  if (!locked && ready && m->ghost) {
    snprintf(s_eyebrow, sizeof(s_eyebrow), "%s · Ghost", c.eyebrow);
    c.eyebrow = s_eyebrow;
  } else if (!locked && ready && m->marks > 0 && m->recording == RecordingNone && m->page != PageNote) {
    snprintf(s_eyebrow, sizeof(s_eyebrow), "%s · %d marked", c.eyebrow, m->marks);
    c.eyebrow = s_eyebrow;
  }

#if defined(PBL_ROUND)
  const GTextAlignment side = GTextAlignmentCenter;
  const int bottom = free.size.h < bounds.size.h ? free.size.h - 26 : 194;
  const GRect eyebrow = GRect(40, 48, 180, 24), headline = GRect(24, 70, 212, 48);
  const GRect detail = GRect(36, 118, 188, bottom - 122), hint = GRect(48, bottom, 164, 24);
  graphics_context_set_text_color(ctx, ink);
  prv_text(ctx, now, FONT_KEY_GOTHIC_18_BOLD, GRect(80, 20, 100, 24), side);
#else
  const GTextAlignment side = GTextAlignmentLeft;
  const int width = bounds.size.w - 2 * MARGIN, bottom = free.size.h - 30;
  const GRect eyebrow = GRect(MARGIN, 36, width, 24), headline = GRect(MARGIN, 56, width, 48);
  const GRect detail = GRect(MARGIN, 104, width - 6, bottom - 106), hint = GRect(MARGIN, bottom, width, 24);
  graphics_context_set_text_color(ctx, ink);
  prv_text(ctx, now, FONT_KEY_GOTHIC_18_BOLD, GRect(MARGIN, 0, 80, 24), GTextAlignmentLeft);
  prv_text(ctx, "alo", FONT_KEY_GOTHIC_18_BOLD, GRect(bounds.size.w - 60 - MARGIN, 0, 60, 24), GTextAlignmentRight);
#endif

  graphics_context_set_text_color(ctx, soft);
  prv_text(ctx, c.eyebrow, FONT_KEY_GOTHIC_18, eyebrow, side);
  prv_headline(ctx, &c, headline, ink, side);
  graphics_context_set_text_color(ctx, ink);
  // Whole lines only.
  GRect lines = detail;
  lines.size.h = detail.size.h / 20 * 20 + 4;
  prv_text(ctx, c.detail, FONT_KEY_GOTHIC_18, lines, side);
  graphics_context_set_text_color(ctx, soft);
  prv_text(ctx, c.hint, FONT_KEY_GOTHIC_18_BOLD, hint, side);
  if (!locked && ready && m->recording == RecordingNone) prv_pages(ctx, m, bounds, ink, track);
}

Layer *view_create(GRect frame, const Model *model) {
  s_model = model;
  Layer *layer = layer_create(frame);
  layer_set_update_proc(layer, prv_draw);
  return layer;
}
