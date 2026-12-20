#include "tap_bridge.h"

#import <CoreAudio/AudioHardware.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <Foundation/Foundation.h>

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct SyncTapSession {
  AudioObjectID tapID;
  AudioObjectID aggregateDeviceID;
  AudioDeviceIOProcID ioProcID;
  AudioStreamBasicDescription format;
  SyncTapAudioCallback callback;
  void* userData;
  float* scratchInterleaved;
  uint32_t scratchCapacityFrames;
};

static OSStatus TapIOProc(AudioObjectID inDevice,
                          const AudioTimeStamp* inNow,
                          const AudioBufferList* inInputData,
                          const AudioTimeStamp* inInputTime,
                          AudioBufferList* outOutputData,
                          const AudioTimeStamp* inOutputTime,
                          void* inClientData) {
  (void)inDevice;
  (void)inNow;
  (void)inInputTime;
  (void)outOutputData;
  (void)inOutputTime;

  SyncTapSession* session = (SyncTapSession*)inClientData;
  if (!session || !session->callback || !inInputData || inInputData->mNumberBuffers == 0) {
    return noErr;
  }

  const AudioBuffer* buf0 = &inInputData->mBuffers[0];
  if (!buf0->mData || buf0->mDataByteSize == 0) {
    return noErr;
  }

  const uint32_t channels = buf0->mNumberChannels > 0 ? buf0->mNumberChannels : 1;
  const bool isNonInterleaved =
      (session->format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;

  uint32_t frameCount = 0;
  if (isNonInterleaved) {
    frameCount = buf0->mDataByteSize / sizeof(float);
  } else {
    frameCount = buf0->mDataByteSize / (sizeof(float) * channels);
  }
  if (frameCount == 0) return noErr;

  if (frameCount > session->scratchCapacityFrames) {
    float* grown = (float*)realloc(session->scratchInterleaved,
                                   sizeof(float) * frameCount * 2);
    if (!grown) return noErr;
    session->scratchInterleaved = grown;
    session->scratchCapacityFrames = frameCount;
  }

  float* dst = session->scratchInterleaved;

  if (isNonInterleaved) {
    const float* left = (const float*)buf0->mData;
    const float* right = (inInputData->mNumberBuffers > 1 && inInputData->mBuffers[1].mData)
                             ? (const float*)inInputData->mBuffers[1].mData
                             : left;
    for (uint32_t i = 0; i < frameCount; ++i) {
      dst[i * 2] = left[i];
      dst[i * 2 + 1] = right[i];
    }
  } else if (channels >= 2) {
    const float* src = (const float*)buf0->mData;
    if (channels == 2) {
      memcpy(dst, src, sizeof(float) * frameCount * 2);
    } else {
      for (uint32_t i = 0; i < frameCount; ++i) {
        dst[i * 2] = src[i * channels];
        dst[i * 2 + 1] = src[i * channels + 1];
      }
    }
  } else {
    const float* src = (const float*)buf0->mData;
    for (uint32_t i = 0; i < frameCount; ++i) {
      dst[i * 2] = src[i];
      dst[i * 2 + 1] = src[i];
    }
  }

  session->callback(dst, frameCount, session->format.mSampleRate, session->userData);
  return noErr;
}

static AudioObjectID TranslateSelfProcessObject(void) {
  pid_t pid = getpid();
  AudioObjectPropertyAddress addr = {
      kAudioHardwarePropertyTranslatePIDToProcessObject,
      kAudioObjectPropertyScopeGlobal,
      kAudioObjectPropertyElementMain,
  };
  AudioObjectID procObj = kAudioObjectUnknown;
  UInt32 size = sizeof(procObj);
  OSStatus status = AudioObjectGetPropertyData(
      kAudioObjectSystemObject, &addr, sizeof(pid), &pid, &size, &procObj);
  return (status == noErr) ? procObj : kAudioObjectUnknown;
}

static NSString* CopyDefaultOutputDeviceUID(void) {
  AudioObjectPropertyAddress defaultAddr = {
      kAudioHardwarePropertyDefaultOutputDevice,
      kAudioObjectPropertyScopeGlobal,
      kAudioObjectPropertyElementMain,
  };
  AudioObjectID outputDev = kAudioObjectUnknown;
  UInt32 size = sizeof(outputDev);
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &defaultAddr, 0, NULL,
                                 &size, &outputDev) != noErr ||
      outputDev == kAudioObjectUnknown) {
    return nil;
  }

  AudioObjectPropertyAddress uidAddr = {
      kAudioDevicePropertyDeviceUID,
      kAudioObjectPropertyScopeGlobal,
      kAudioObjectPropertyElementMain,
  };
  CFStringRef uidRef = NULL;
  UInt32 uidSize = sizeof(uidRef);
  if (AudioObjectGetPropertyData(outputDev, &uidAddr, 0, NULL, &uidSize,
                                 &uidRef) != noErr ||
      !uidRef) {
    return nil;
  }
  return (__bridge_transfer NSString*)uidRef;
}

SyncTapSession* sync_tap_start(SyncTapAudioCallback callback,
                               void* user_data,
                               double* out_sample_rate,
                               int32_t* out_status) {
  if (@available(macOS 14.2, *)) {
    @autoreleasepool {
      NSMutableArray<NSNumber*>* exclude = [NSMutableArray array];
      AudioObjectID selfObj = TranslateSelfProcessObject();
      if (selfObj != kAudioObjectUnknown) {
        [exclude addObject:@(selfObj)];
      }

      CATapDescription* tapDesc =
          [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:exclude];
      tapDesc.name = @"SyncTheater System Tap";
      tapDesc.muteBehavior = CATapMutedWhenTapped;
      tapDesc.privateTap = YES;

      AudioObjectID tapID = kAudioObjectUnknown;
      OSStatus status = AudioHardwareCreateProcessTap(tapDesc, &tapID);
      if (status != noErr || tapID == kAudioObjectUnknown) {
        if (out_status) *out_status = status;
        return NULL;
      }

      AudioStreamBasicDescription tapFormat = {0};
      UInt32 fmtSize = sizeof(tapFormat);
      AudioObjectPropertyAddress fmtAddr = {
          kAudioTapPropertyFormat,
          kAudioObjectPropertyScopeGlobal,
          kAudioObjectPropertyElementMain,
      };
      status = AudioObjectGetPropertyData(tapID, &fmtAddr, 0, NULL, &fmtSize, &tapFormat);
      if (status != noErr) {
        AudioHardwareDestroyProcessTap(tapID);
        if (out_status) *out_status = status;
        return NULL;
      }

      NSString* tapUUID = tapDesc.UUID.UUIDString;
      NSString* outputUID = CopyDefaultOutputDeviceUID();
      NSString* aggUID = [NSString stringWithFormat:@"com.synctheater.tap.%@",
                                                    [[NSUUID UUID] UUIDString]];

      NSMutableDictionary* aggDesc = [NSMutableDictionary dictionaryWithDictionary:@{
          @kAudioAggregateDeviceNameKey : @"SyncTheater Tap Aggregate",
          @kAudioAggregateDeviceUIDKey : aggUID,
          @kAudioAggregateDeviceIsPrivateKey : @YES,
          @kAudioAggregateDeviceTapAutoStartKey : @NO,
          @kAudioAggregateDeviceTapListKey : @[
            @{
              @kAudioSubTapUIDKey : tapUUID,
              @kAudioSubTapDriftCompensationKey : @YES,
            }
          ],
      }];
      if (outputUID) {
        aggDesc[@kAudioAggregateDeviceMainSubDeviceKey] = outputUID;
        aggDesc[@kAudioAggregateDeviceClockDeviceKey] = outputUID;
        aggDesc[@kAudioAggregateDeviceSubDeviceListKey] = @[
          @{ @kAudioSubDeviceUIDKey : outputUID }
        ];
      }

      fprintf(stderr, "[SyncTap] Format: %.0f Hz, ch=%u, flags=0x%x, nonInterleaved=%d, tapID=%u\n",
              tapFormat.mSampleRate,
              (unsigned int)tapFormat.mChannelsPerFrame,
              (unsigned int)tapFormat.mFormatFlags,
              (tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0,
              (unsigned int)tapID);

      AudioObjectID aggID = kAudioObjectUnknown;
      status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggDesc, &aggID);
      if (status != noErr || aggID == kAudioObjectUnknown) {
        AudioHardwareDestroyProcessTap(tapID);
        if (out_status) *out_status = status;
        return NULL;
      }

      SyncTapSession* session = (SyncTapSession*)calloc(1, sizeof(SyncTapSession));
      session->tapID = tapID;
      session->aggregateDeviceID = aggID;
      session->format = tapFormat;
      session->callback = callback;
      session->userData = user_data;
      session->scratchCapacityFrames = 4096;
      session->scratchInterleaved = (float*)calloc(4096 * 2, sizeof(float));

      status = AudioDeviceCreateIOProcID(aggID, TapIOProc, session, &session->ioProcID);
      if (status != noErr) {
        AudioHardwareDestroyAggregateDevice(aggID);
        AudioHardwareDestroyProcessTap(tapID);
        free(session->scratchInterleaved);
        free(session);
        if (out_status) *out_status = status;
        return NULL;
      }

      status = AudioDeviceStart(aggID, session->ioProcID);
      if (status != noErr) {
        AudioDeviceDestroyIOProcID(aggID, session->ioProcID);
        AudioHardwareDestroyAggregateDevice(aggID);
        AudioHardwareDestroyProcessTap(tapID);
        free(session->scratchInterleaved);
        free(session);
        if (out_status) *out_status = status;
        return NULL;
      }

      if (out_sample_rate) *out_sample_rate = tapFormat.mSampleRate;
      if (out_status) *out_status = noErr;
      return session;
    }
  } else {
    if (out_status) *out_status = -1;
    return NULL;
  }
}

void sync_tap_stop(SyncTapSession* session) {
  if (!session) return;
  if (session->aggregateDeviceID != kAudioObjectUnknown && session->ioProcID) {
    AudioDeviceStop(session->aggregateDeviceID, session->ioProcID);
    AudioDeviceDestroyIOProcID(session->aggregateDeviceID, session->ioProcID);
  }
  if (session->aggregateDeviceID != kAudioObjectUnknown) {
    AudioHardwareDestroyAggregateDevice(session->aggregateDeviceID);
  }
  if (session->tapID != kAudioObjectUnknown) {
    if (@available(macOS 14.2, *)) {
      AudioHardwareDestroyProcessTap(session->tapID);
    }
  }
  free(session->scratchInterleaved);
  free(session);
}
