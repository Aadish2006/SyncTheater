#pragma once

#include "sync_packet.h"

#include <cstdint>
#include <vector>

namespace sync_win {

constexpr int kSyncSampleRate = 48000;
constexpr int kSyncChannels = 2;
constexpr int kSyncFrameMs = 10;
constexpr int kSyncFrameSamples = (kSyncSampleRate * kSyncFrameMs) / 1000; // 480 frames/ch

class BiquadHighPass {
public:
  void configure(double sampleRate, double cutoffHz);
  void reset();
  void processInPlace(float* interleavedStereo, int frameCount);

private:
  double b0_ = 1.0, b1_ = 0.0, b2_ = 0.0;
  double a1_ = 0.0, a2_ = 0.0;
  double z1L_ = 0.0, z2L_ = 0.0;
  double z1R_ = 0.0, z2R_ = 0.0;
};

class LinearStereoResampler {
public:
  void reset(double sourceSampleRate, int sourceChannels);

  // Appends arbitrary source stereo/mono float frames and outputs whole 10 ms (480-frame)
  // 48 kHz stereo blocks via callback/vector.
  std::vector<float> process(const float* input, int inputFrames);

private:
  double srcRate_ = 48000.0;
  int srcChannels_ = 2;
  double step_ = 1.0;
  double phase_ = 0.0;
  float prevL_ = 0.0f;
  float prevR_ = 0.0f;
  bool hasPrev_ = false;
};

class AudioDsp {
public:
  static void applyDeviceConfig(float* interleavedStereo,
                                int frameCount,
                                const SyncDeviceConfigPayload& config,
                                BiquadHighPass& hpf);

  static std::vector<float> generateToneFrames(uint16_t frequencyHz,
                                               uint16_t durationMs,
                                               float amplitude = 0.25f);

  static float computePeakAbs(const float* samples, size_t count);
};

} // namespace sync_win
