#include "haptics.h"

// Milliseconds on, off, on… Each is told from the others without looking.
static const uint32_t s_started[] = {60, 60, 180};
static const uint32_t s_stopped[] = {180, 60, 60};
static const uint32_t s_marked[] = {50, 80, 50};
static const uint32_t s_name[] = {90, 70, 90, 70, 90, 250, 350};
static const uint32_t s_room[] = {350, 150, 90};
static const uint32_t s_locked[] = {500};
static const uint32_t s_struck[] = {30, 30, 30, 30, 30, 30, 30, 30, 200};
static const uint32_t s_refused[] = {40, 40, 40, 40, 40};

static time_t s_played_at;

#define PATTERN(name) (VibePattern){.durations = name, .num_segments = ARRAY_LENGTH(name)}

void haptics_play(Buzz buzz) {
  VibePattern pattern;
  switch (buzz) {
    case BuzzStarted: pattern = PATTERN(s_started); break;
    case BuzzStopped: pattern = PATTERN(s_stopped); break;
    case BuzzMarked: pattern = PATTERN(s_marked); break;
    case BuzzName: pattern = PATTERN(s_name); break;
    case BuzzRoom: pattern = PATTERN(s_room); break;
    case BuzzLocked: pattern = PATTERN(s_locked); break;
    case BuzzRefused: pattern = PATTERN(s_refused); break;
    case BuzzStruck: pattern = PATTERN(s_struck); break;
    default: return;
  }
  s_played_at = time(NULL);
  vibes_cancel();
  vibes_enqueue_custom_pattern(pattern);
}

bool haptics_was_just_played(void) { return time(NULL) - s_played_at < 3; }
