#ifndef ATC_MP3_DECODER_H
#define ATC_MP3_DECODER_H

#include <stdint.h>

void *atc_mp3_decoder_create(void);
void atc_mp3_decoder_destroy(void *decoder);
int32_t atc_mp3_decode_frame(void *decoder,
                             const uint8_t *input,
                             int32_t input_bytes,
                             int16_t *pcm,
                             int32_t *bytes_consumed,
                             int32_t *channels,
                             int32_t *sample_rate);

#endif
