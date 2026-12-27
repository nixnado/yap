#pragma once
#include "model.h"

void haptics_play(Buzz buzz);
// The motor shakes the watch, which must not be taken for a flick of the wrist.
bool haptics_was_just_played(void);
