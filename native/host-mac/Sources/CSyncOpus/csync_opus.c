#include "csync_opus.h"
#include <opus/opus.h>
#include <stdatomic.h>
#include <stdlib.h>

struct SyncOpusEncoder {
  OpusEncoder* enc;
};

struct SyncOpusDecoder {
  OpusDecoder* dec;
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
  opus_encoder_ctl(raw, OPUS_SET_PACKET_LOSS_PERC(10));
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

SyncOpusDecoder* sync_opus_decoder_create(int32_t sample_rate,
                                          int32_t channels,
                                          int32_t* out_error) {
  int err = OPUS_OK;
  OpusDecoder* raw = opus_decoder_create(sample_rate, channels, &err);
  if (out_error) {
    *out_error = err;
  }
  if (!raw || err != OPUS_OK) {
    if (raw) opus_decoder_destroy(raw);
    return NULL;
  }

  SyncOpusDecoder* wrapper =
      (SyncOpusDecoder*)calloc(1, sizeof(SyncOpusDecoder));
  if (!wrapper) {
    opus_decoder_destroy(raw);
    return NULL;
  }
  wrapper->dec = raw;
  return wrapper;
}

int32_t sync_opus_decode_float(SyncOpusDecoder* decoder,
                               const uint8_t* in_bytes,
                               int32_t in_len,
                               float* out_interleaved_pcm,
                               int32_t max_frame_size) {
  if (!decoder || !decoder->dec || !out_interleaved_pcm) return -1;
  return opus_decode_float(decoder->dec, in_bytes, in_len,
                           out_interleaved_pcm, max_frame_size, 0);
}

int32_t sync_opus_decode_fec_float(SyncOpusDecoder* decoder,
                                   const uint8_t* next_bytes,
                                   int32_t next_len,
                                   float* out_interleaved_pcm,
                                   int32_t frame_size) {
  if (!decoder || !decoder->dec || !out_interleaved_pcm || !next_bytes || next_len <= 0) {
    return -1;
  }
  return opus_decode_float(decoder->dec, next_bytes, next_len,
                           out_interleaved_pcm, frame_size, 1);
}

void sync_opus_decoder_reset(SyncOpusDecoder* decoder) {
  if (!decoder || !decoder->dec) return;
  opus_decoder_ctl(decoder->dec, OPUS_RESET_STATE);
}

void sync_opus_decoder_destroy(SyncOpusDecoder* decoder) {
  if (!decoder) return;
  if (decoder->dec) {
    opus_decoder_destroy(decoder->dec);
  }
  free(decoder);
}

struct SyncAtomicCursor {
  _Atomic int64_t rendered_samples;
  _Atomic int64_t last_callback_us;
};

SyncAtomicCursor* sync_cursor_create(void) {
  SyncAtomicCursor* c = (SyncAtomicCursor*)calloc(1, sizeof(SyncAtomicCursor));
  if (c) {
    atomic_init(&c->rendered_samples, 0);
    atomic_init(&c->last_callback_us, 0);
  }
  return c;
}

void sync_cursor_destroy(SyncAtomicCursor* cursor) {
  free(cursor);
}

int64_t sync_cursor_load_rendered(const SyncAtomicCursor* cursor) {
  if (!cursor) return 0;
  return atomic_load_explicit(&((SyncAtomicCursor*)cursor)->rendered_samples, memory_order_acquire);
}

void sync_cursor_store_rendered(SyncAtomicCursor* cursor, int64_t rendered, int64_t callback_us) {
  if (!cursor) return;
  atomic_store_explicit(&cursor->last_callback_us, callback_us, memory_order_relaxed);
  atomic_store_explicit(&cursor->rendered_samples, rendered, memory_order_release);
}

int64_t sync_cursor_load_callback_us(const SyncAtomicCursor* cursor) {
  if (!cursor) return 0;
  return atomic_load_explicit(&((SyncAtomicCursor*)cursor)->last_callback_us, memory_order_acquire);
}

void sync_cursor_release_fence(void) {
  atomic_thread_fence(memory_order_release);
}
