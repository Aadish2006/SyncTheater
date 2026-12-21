#ifndef CSYNC_OPUS_H
#define CSYNC_OPUS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SyncOpusEncoder SyncOpusEncoder;
typedef struct SyncOpusDecoder SyncOpusDecoder;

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

SyncOpusDecoder* sync_opus_decoder_create(int32_t sample_rate,
                                          int32_t channels,
                                          int32_t* out_error);

int32_t sync_opus_decode_float(SyncOpusDecoder* decoder,
                               const uint8_t* in_bytes,
                               int32_t in_len,
                               float* out_interleaved_pcm,
                               int32_t max_frame_size);

int32_t sync_opus_decode_fec_float(SyncOpusDecoder* decoder,
                                   const uint8_t* next_bytes,
                                   int32_t next_len,
                                   float* out_interleaved_pcm,
                                   int32_t frame_size);

void sync_opus_decoder_reset(SyncOpusDecoder* decoder);

void sync_opus_decoder_destroy(SyncOpusDecoder* decoder);

// Wait-free atomic sample cursor for CoreAudio SPSC ring decoupling
typedef struct SyncAtomicCursor SyncAtomicCursor;
SyncAtomicCursor* sync_cursor_create(void);
void sync_cursor_destroy(SyncAtomicCursor* cursor);
int64_t sync_cursor_load_rendered(const SyncAtomicCursor* cursor);
void sync_cursor_store_rendered(SyncAtomicCursor* cursor, int64_t rendered, int64_t callback_us);
int64_t sync_cursor_load_callback_us(const SyncAtomicCursor* cursor);
void sync_cursor_release_fence(void);

#ifdef __cplusplus
}
#endif

#endif /* CSYNC_OPUS_H */
