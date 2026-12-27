#ifndef C_SPEEX_DECODER_H
#define C_SPEEX_DECODER_H

#include <stddef.h>
#include <stdint.h>

// Speex wideband, decoding only: 16 kHz, mono, 20 ms a frame. All that Swift sees of Speex.

#define ALO_SPEEX_FRAME_SAMPLES 320
#define ALO_SPEEX_FRAME_BYTES_MAX 255

typedef struct alo_speex_decoder alo_speex_decoder;

/// NULL without memory. One for a whole recording: every frame leans on the ones before it.
alo_speex_decoder *_Nullable alo_speex_decoder_create(void);
void alo_speex_decoder_destroy(alo_speex_decoder *_Nullable decoder);

/// Decodes one frame into ALO_SPEEX_FRAME_SAMPLES samples from -1 to 1, or, without `data`, makes up for one that was
/// lost. Returns 0, or -1 for something that is no frame; `samples` is then silence.
int alo_speex_decode(
    alo_speex_decoder *_Nonnull decoder, const uint8_t *_Nullable data, size_t length, float *_Nonnull samples);

#endif
