#ifndef CSYNC_OPUS_H
#define CSYNC_OPUS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SyncOpusEncoder SyncOpusEncoder;

SyncOpusEncoder* sync_opus_encoder_create(int32_t sample_rate,
                                          int32_t channels,
                                          int32_t bitrate_bps,
                                          int32_t* out_error);

int32_t sync_opus_encode_float(SyncOpusEncoder* encoder,
                               const float* interleaved_pcm,
                               int32_t frame_size,
                               uint8_t* out_bytes,
                               int32_t max_out_bytes);

void sync_opus_encoder_destroy(SyncOpusEncoder* encoder);

#ifdef __cplusplus
}
#endif

#endif /* CSYNC_OPUS_H */
