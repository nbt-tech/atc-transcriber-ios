#define MINIMP3_IMPLEMENTATION
#include "minimp3.h"
#include "MP3Decoder.h"

#include <stdlib.h>

typedef struct {
    mp3dec_t decoder;
} atc_mp3_decoder_t;

void *atc_mp3_decoder_create(void) {
    atc_mp3_decoder_t *context = (atc_mp3_decoder_t *)calloc(1, sizeof(atc_mp3_decoder_t));
    if (context) {
        mp3dec_init(&context->decoder);
    }
    return context;
}

void atc_mp3_decoder_destroy(void *decoder) {
    free(decoder);
}

int32_t atc_mp3_decode_frame(void *decoder,
                             const uint8_t *input,
                             int32_t input_bytes,
                             int16_t *pcm,
                             int32_t *bytes_consumed,
                             int32_t *channels,
                             int32_t *sample_rate) {
    if (!decoder || !input || input_bytes <= 0 || !pcm || !bytes_consumed || !channels || !sample_rate) {
        return 0;
    }

    mp3dec_frame_info_t info = {0};
    int samples = mp3dec_decode_frame(&((atc_mp3_decoder_t *)decoder)->decoder,
                                      input,
                                      input_bytes,
                                      pcm,
                                      &info);
    *bytes_consumed = info.frame_bytes;
    *channels = info.channels;
    *sample_rate = info.hz;
    return samples;
}
