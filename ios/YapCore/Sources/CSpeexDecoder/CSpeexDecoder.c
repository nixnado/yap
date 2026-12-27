#include "CSpeexDecoder.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "speex/speex.h"
#include "speex/speex_bits.h"

struct alo_speex_decoder {
    void *state;
    SpeexBits bits;
};

alo_speex_decoder *alo_speex_decoder_create(void) {
    alo_speex_decoder *decoder = calloc(1, sizeof(*decoder));
    if (decoder == NULL) return NULL;
    decoder->state = speex_decoder_init(&speex_wb_mode);
    speex_bits_init(&decoder->bits);
    int samples = 0;
    if (decoder->state != NULL) speex_decoder_ctl(decoder->state, SPEEX_GET_FRAME_SIZE, &samples);
    if (samples != ALO_SPEEX_FRAME_SAMPLES || decoder->bits.chars == NULL) {
        alo_speex_decoder_destroy(decoder);
        return NULL;
    }
    return decoder;
}

void alo_speex_decoder_destroy(alo_speex_decoder *decoder) {
    if (decoder == NULL) return;
    if (decoder->state != NULL) speex_decoder_destroy(decoder->state);
    if (decoder->bits.chars != NULL) {
        // The last of what was said.
        memset(decoder->bits.chars, 0, (size_t)decoder->bits.buf_size);
        speex_bits_destroy(&decoder->bits);
    }
    free(decoder);
}

int alo_speex_decode(alo_speex_decoder *decoder, const uint8_t *data, size_t length, float *samples) {
    int result = -1;
    if (data == NULL) {
        result = speex_decode(decoder->state, NULL, samples);
    } else if (length > 0 && length <= ALO_SPEEX_FRAME_BYTES_MAX) {
        speex_bits_read_from(&decoder->bits, (const char *)data, (int)length);
        result = speex_decode(decoder->state, &decoder->bits, samples);
        // It read more than there was.
        if (speex_bits_remaining(&decoder->bits) < 0) result = -1;
    }
    if (result != 0) {
        memset(samples, 0, ALO_SPEEX_FRAME_SAMPLES * sizeof(float));
        return -1;
    }
    for (int i = 0; i < ALO_SPEEX_FRAME_SAMPLES; i++) {
        const float sample = samples[i] / 32768.0f;
        samples[i] = isfinite(sample) ? fmaxf(-1.0f, fminf(1.0f, sample)) : 0.0f;
    }
    return 0;
}
