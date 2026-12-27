#include <pebble.h>

// The day as one stroke of ink around the face: midnight at the bottom, noon at the top, thick where
// something was heard and a hair where it was quiet. What it is drawn from says no more than that.

#define SLOTS 144              // Of ten minutes, as WearableDay in yap-helper has them.
#define STALE_SECONDS (25 * 60)
#define STEPS 3                // To a slot, so that nothing in the stroke has corners.
#define REACH 13               // How many steps to either side the brush takes to swell and lift.
#define STROKE 26
#define HAIRS 11

typedef enum { StyleEnso, StyleDryBrush, StyleNight, StyleCount } Style;

static Window *s_window;
static Layer *s_layer;
static char s_beats[SLOTS + 1];
static time_t s_drawn_from;    // When the beats came, or 0 for none.
static int s_style;
static bool s_is_paired = true;

/** The same for the same place every time, so the ink does not crawl. */
static uint32_t prv_chance(uint32_t a, uint32_t b) {
  uint32_t n = a * 374761393u + b * 668265263u;
  n = (n ^ (n >> 13)) * 1274126177u;
  return n ^ (n >> 16);
}

static int prv_beat(int slot) { return slot < 0 || slot >= SLOTS || !s_beats[0] ? 0 : s_beats[slot] - '0'; }

/** How hard the brush is pressed at `step`, of 1000. It swells and lifts over what is next to it. */
static int prv_press(int step) {
  int sum = 0, weight = 0;
  for (int i = -REACH; i <= REACH; i++) {
    const int near = REACH + 1 - abs(i), beat = prv_beat((step + i) / STEPS);
    sum += near * (step + i < 0 ? 0 : beat == 2 ? 1000 : beat == 1 ? 640 : 0);
    weight += near;
  }
  return sum / weight;
}

/** Chance that changes slowly along the stroke, 0 to 255. */
static int prv_drift(int step, int length, uint32_t salt) {
  const int knot = step / length, part = step % length;
  const int from = prv_chance(knot, salt) & 255, to = prv_chance(knot + 1, salt) & 255;
  return from + (to - from) * part / length;
}

static GPoint prv_at(GPoint center, int radius, int step) {
  // Midnight at the bottom.
  const int32_t angle = TRIG_MAX_ANGLE / 2 + TRIG_MAX_ANGLE * step / (SLOTS * STEPS);
  return GPoint(center.x + (sin_lookup(angle) * radius + TRIG_MAX_RATIO / 2) / TRIG_MAX_RATIO,
                center.y - (cos_lookup(angle) * radius + TRIG_MAX_RATIO / 2) / TRIG_MAX_RATIO);
}

/** Hair by hair, each one the whole length of the day: that is what makes it a brush. */
static void prv_stroke(GContext *ctx, GPoint center, int radius, int last, GColor ink, GColor wash) {
  graphics_context_set_antialiased(ctx, true);
  graphics_context_set_stroke_color(ctx, wash);
  graphics_context_set_stroke_width(ctx, 3);
  for (int step = 0; step < last; step++) graphics_draw_line(ctx, prv_at(center, radius, step), prv_at(center, radius, step + 1));

  graphics_context_set_stroke_color(ctx, ink);
  graphics_context_set_stroke_width(ctx, 3);
  const int dryness = s_style == StyleDryBrush ? 128 : 58;
  for (int hair = 0; hair < HAIRS; hair++) {
    const int side = hair * 2 - (HAIRS - 1);  // From one edge of the brush to the other.
    GPoint before = GPointZero;
    bool was_down = false;
    for (int step = 0; step <= last; step++) {
      const int press = prv_press(step);
      // The outer hairs run dry first, and all of them where the brush lifts.
      const int need = dryness + abs(side) * 9 - press / 14;
      const bool is_down = press > 40 + abs(side) * 18 && prv_drift(step, 9, hair) > need;
      const int wander = prv_drift(step, 40, 99) / 64 - 2;
      const GPoint point = prv_at(center, radius + wander + side * STROKE * press / 1000 / (2 * HAIRS), step);
      if (is_down && was_down) graphics_draw_line(ctx, before, point);
      before = point;
      was_down = is_down;
    }
  }
}

static void prv_draw(Layer *layer, GContext *ctx) {
  const GRect bounds = layer_get_bounds(layer);
  const bool night = s_style == StyleNight;
  const GColor paper = night ? GColorBlack : GColorWhite, ink = night ? GColorWhite : GColorBlack;
  graphics_context_set_fill_color(ctx, paper);
  graphics_fill_rect(ctx, bounds, 0, GCornerNone);

  const time_t stamp = time(NULL);
  const struct tm *now = localtime(&stamp);
  const GPoint center = GPoint(bounds.size.w / 2, bounds.size.h / 2);
  const int radius = (bounds.size.w < bounds.size.h ? bounds.size.w : bounds.size.h) / 2 - 20;
  if (s_drawn_from) {
    const int step = (now->tm_hour * 60 + now->tm_min) * STEPS / 10;
    prv_stroke(ctx, center, radius, step, ink, night ? GColorDarkGray : GColorLightGray);
    graphics_context_set_stroke_color(ctx, GColorOrange);
    graphics_context_set_stroke_width(ctx, 5);
    graphics_draw_line(ctx, prv_at(center, radius - 13, step), prv_at(center, radius + 13, step));
  }

  char clock[8], date[16];
  strftime(clock, sizeof(clock), clock_is_24h_style() ? "%H:%M" : "%I:%M", now);
  strftime(date, sizeof(date), "%a %e", now);
  graphics_context_set_text_color(ctx, ink);
  const int y = bounds.size.h / 2 - 36;
  graphics_draw_text(ctx, clock[0] == '0' && !clock_is_24h_style() ? clock + 1 : clock, fonts_get_system_font(FONT_KEY_BITHAM_42_LIGHT),
                     GRect(0, y, bounds.size.w, 50), GTextOverflowModeFill, GTextAlignmentCenter, NULL);
  graphics_context_set_text_color(ctx, night ? GColorLightGray : GColorDarkGray);
  graphics_draw_text(ctx, s_is_paired ? date : "Connect in Yap", fonts_get_system_font(FONT_KEY_GOTHIC_18),
                     GRect(0, y + 48, bounds.size.w, 24), GTextOverflowModeFill, GTextAlignmentCenter, NULL);
}

static void prv_forget(void) {
  memset(s_beats, 0, sizeof(s_beats));
  s_drawn_from = 0;
}

static void prv_ask(void) {
  DictionaryIterator *out;
  if (app_message_outbox_begin(&out) != APP_MSG_OK) return;
  dict_write_uint8(out, MESSAGE_KEY_Refresh, 1);
  app_message_outbox_send();
}

static void prv_received(DictionaryIterator *in, void *context) {
  Tuple *t;
  if ((t = dict_find(in, MESSAGE_KEY_IsPaired))) s_is_paired = t->value->int32;
  if ((t = dict_find(in, MESSAGE_KEY_Style))) s_style = t->value->int32 >= 0 && t->value->int32 < StyleCount ? t->value->int32 : StyleEnso;
  if ((t = dict_find(in, MESSAGE_KEY_Beats))) {
    prv_forget();
    if (strlen(t->value->cstring) == SLOTS) {
      strncpy(s_beats, t->value->cstring, SLOTS);
      s_drawn_from = time(NULL);
    }
  }
  layer_mark_dirty(s_layer);
}

static void prv_tick(struct tm *now, TimeUnits changed) {
  // Yesterday's, or from a Mac that has not been heard of since: it may be locked by now.
  if ((changed & DAY_UNIT) || (s_drawn_from && time(NULL) - s_drawn_from > STALE_SECONDS)) prv_forget();
  if (now->tm_min % 10 == 0 || (!s_drawn_from && now->tm_min % 2 == 0)) prv_ask();
  layer_mark_dirty(s_layer);
}

static void prv_connected(bool is_connected) { if (is_connected) prv_ask(); }

int main(void) {
  s_window = window_create();
  Layer *root = window_get_root_layer(s_window);
  s_layer = layer_create(layer_get_bounds(root));
  layer_set_update_proc(s_layer, prv_draw);
  layer_add_child(root, s_layer);
  app_message_register_inbox_received(prv_received);
  app_message_open(256, 32);
  tick_timer_service_subscribe(MINUTE_UNIT, prv_tick);
  connection_service_subscribe((ConnectionHandlers){.pebble_app_connection_handler = prv_connected});
  window_stack_push(s_window, true);
  app_event_loop();
  layer_destroy(s_layer);
  window_destroy(s_window);
}
