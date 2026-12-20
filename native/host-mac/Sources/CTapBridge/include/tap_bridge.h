#ifndef SYNCTHEATER_TAP_BRIDGE_H
#define SYNCTHEATER_TAP_BRIDGE_H

#include <CoreAudio/AudioHardware.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*SyncTapAudioCallback)(const float* interleaved_stereo,
                                     uint32_t frame_count,
                                     double sample_rate,
                                     void* user_data);

typedef struct SyncTapSession SyncTapSession;

SyncTapSession* sync_tap_start(SyncTapAudioCallback callback,
                               void* user_data,
                               double* out_sample_rate,
                               int32_t* out_status);

void sync_tap_stop(SyncTapSession* session);

#ifdef __cplusplus
}
#endif

#endif /* SYNCTHEATER_TAP_BRIDGE_H */
