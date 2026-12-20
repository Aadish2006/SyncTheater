#include "csync_opus.h"
#include <opus/opus.h>
#include <stdlib.h>

struct SyncOpusEncoder {
  OpusEncoder* enc;
};

SyncOpusEncoder* sync_opus_encoder_create(int32_t sample_rate,
                                          int32_t channels,
                                          int32_t bitrate_bps,
                                          int32_t* out_error) {
  int err = OPUS_OK;
  OpusEncoder* raw = opus_encoder_create(sample_rate, channels,
                                         OPUS_APPLICATION_AUDIO, &err);
  if (out_error) {
    *out_error = err;
  }
  if (!raw || err != OPUS_OK) {
    if (raw) opus_encoder_destroy(raw);
    return NULL;
  }

  opus_encoder_ctl(raw, OPUS_SET_BITRATE(bitrate_bps));
  opus_encoder_ctl(raw, OPUS_SET_COMPLEXITY(5));
  opus_encoder_ctl(raw, OPUS_SET_INBAND_FEC(1));
  opus_encoder_ctl(raw, OPUS_SET_SIGNAL(OPUS_SIGNAL_MUSIC));

  SyncOpusEncoder* wrapper =
      (SyncOpusEncoder*)calloc(1, sizeof(SyncOpusEncoder));
  if (!wrapper) {
    opus_encoder_destroy(raw);
    return NULL;
  }
  wrapper->enc = raw;
  return wrapper;
}

int32_t sync_opus_encode_float(SyncOpusEncoder* encoder,
                               const float* interleaved_pcm,
                               int32_t frame_size,
                               uint8_t* out_bytes,
                               int32_t max_out_bytes) {
  if (!encoder || !encoder->enc) return -1;
  return opus_encode_float(encoder->enc, interleaved_pcm, frame_size,
                           out_bytes, max_out_bytes);
}

void sync_opus_encoder_destroy(SyncOpusEncoder* encoder) {
  if (!encoder) return;
  if (encoder->enc) {
    opus_encoder_destroy(encoder->enc);
  }
  free(encoder);
}
