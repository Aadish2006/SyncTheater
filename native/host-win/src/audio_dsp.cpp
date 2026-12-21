#include "sync_win/audio_dsp.hpp"

#include <algorithm>
#include <cmath>

namespace sync_win {

namespace {
constexpr double kPi = 3.14159265358979323846;
} // namespace

void BiquadHighPass::configure(double sampleRate, double cutoffHz) {
  const double clampedCutoff = std::clamp(cutoffHz, 20.0, sampleRate * 0.45);
  const double w0 = 2.0 * kPi * clampedCutoff / sampleRate;
  const double cosW0 = std::cos(w0);
  const double sinW0 = std::sin(w0);
  const double alpha = sinW0 / std::sqrt(2.0); // Butterworth Q = 1/sqrt(2)

  const double a0 = 1.0 + alpha;
  b0_ = ((1.0 + cosW0) * 0.5) / a0;
  b1_ = (-(1.0 + cosW0)) / a0;
  b2_ = ((1.0 + cosW0) * 0.5) / a0;
  a1_ = (-2.0 * cosW0) / a0;
  a2_ = (1.0 - alpha) / a0;
}

void BiquadHighPass::reset() {
  z1L_ = z2L_ = 0.0;
  z1R_ = z2R_ = 0.0;
}

void BiquadHighPass::processInPlace(float* interleavedStereo, int frameCount) {
  if (!interleavedStereo || frameCount <= 0) {
    return;
  }
  for (int i = 0; i < frameCount; ++i) {
    const double xL = interleavedStereo[i * 2];
    const double yL = b0_ * xL + z1L_;
    z1L_ = b1_ * xL - a1_ * yL + z2L_;
    z2L_ = b2_ * xL - a2_ * yL;

    const double xR = interleavedStereo[i * 2 + 1];
    const double yR = b0_ * xR + z1R_;
    z1R_ = b1_ * xR - a1_ * yR + z2R_;
    z2R_ = b2_ * xR - a2_ * yR;

    interleavedStereo[i * 2] = static_cast<float>(yL);
    interleavedStereo[i * 2 + 1] = static_cast<float>(yR);
  }
}

void LinearStereoResampler::reset(double sourceSampleRate, int sourceChannels) {
  srcRate_ = sourceSampleRate > 0.0 ? sourceSampleRate : 48000.0;
  srcChannels_ = std::max(1, sourceChannels);
  step_ = srcRate_ / static_cast<double>(kSyncSampleRate);
  phase_ = 0.0;
  prevL_ = 0.0f;
  prevR_ = 0.0f;
  hasPrev_ = false;
}

std::vector<float> LinearStereoResampler::process(const float* input, int inputFrames) {
  std::vector<float> out;
  if (!input || inputFrames <= 0) {
    return out;
  }

  auto readFrame = [&](int idx, float& l, float& r) {
    const int base = idx * srcChannels_;
    l = input[base];
    r = (srcChannels_ >= 2) ? input[base + 1] : l;
  };

  if (std::abs(srcRate_ - static_cast<double>(kSyncSampleRate)) < 0.5) {
    out.reserve(static_cast<size_t>(inputFrames) * 2);
    for (int i = 0; i < inputFrames; ++i) {
      float l = 0.0f, r = 0.0f;
      readFrame(i, l, r);
      out.push_back(l);
      out.push_back(r);
    }
    return out;
  }

  while (phase_ < static_cast<double>(inputFrames)) {
    const int idx0 = static_cast<int>(std::floor(phase_));
    const double frac = phase_ - static_cast<double>(idx0);

    float l0 = 0.0f, r0 = 0.0f;
    if (idx0 < 0 && hasPrev_) {
      l0 = prevL_;
      r0 = prevR_;
    } else {
      readFrame(std::clamp(idx0, 0, inputFrames - 1), l0, r0);
    }

    float l1 = 0.0f, r1 = 0.0f;
    const int idx1 = std::min(idx0 + 1, inputFrames - 1);
    readFrame(idx1, l1, r1);

    out.push_back(static_cast<float>(l0 + (l1 - l0) * frac));
    out.push_back(static_cast<float>(r0 + (r1 - r0) * frac));
    phase_ += step_;
  }

  phase_ -= static_cast<double>(inputFrames);
  readFrame(inputFrames - 1, prevL_, prevR_);
  hasPrev_ = true;
  return out;
}

void AudioDsp::applyDeviceConfig(float* interleavedStereo,
                                 int frameCount,
                                 const SyncDeviceConfigPayload& config,
                                 BiquadHighPass& hpf) {
  if (!interleavedStereo || frameCount <= 0) {
    return;
  }

  const float gain = std::clamp(static_cast<float>(config.volumePermille) / 1000.0f, 0.0f, 2.0f);

  for (int i = 0; i < frameCount; ++i) {
    float l = interleavedStereo[i * 2];
    float r = interleavedStereo[i * 2 + 1];

    switch (config.speakerRole) {
      case SYNC_ROLE_LEFT:
      case SYNC_ROLE_REAR_LEFT: {
        const float monoL = (config.speakerRole == SYNC_ROLE_REAR_LEFT) ? (l * 0.85f) : l;
        l = monoL;
        r = monoL;
        break;
      }
      case SYNC_ROLE_RIGHT:
      case SYNC_ROLE_REAR_RIGHT: {
        const float monoR = (config.speakerRole == SYNC_ROLE_REAR_RIGHT) ? (r * 0.85f) : r;
        l = monoR;
        r = monoR;
        break;
      }
      case SYNC_ROLE_FULL:
      default:
        break;
    }

    interleavedStereo[i * 2] = l * gain;
    interleavedStereo[i * 2 + 1] = r * gain;
  }

  if (config.highPassEnabled != 0) {
    hpf.processInPlace(interleavedStereo, frameCount);
  }

  for (int i = 0; i < frameCount * 2; ++i) {
    interleavedStereo[i] = std::clamp(interleavedStereo[i], -0.99f, 0.99f);
  }
}

std::vector<float> AudioDsp::generateToneFrames(uint16_t frequencyHz,
                                                uint16_t durationMs,
                                                float amplitude) {
  const int totalFrames = (kSyncSampleRate * std::max<int>(10, durationMs)) / 1000;
  std::vector<float> out(static_cast<size_t>(totalFrames) * 2, 0.0f);
  const double freq = std::clamp<double>(frequencyHz, 80.0, 12000.0);
  const int fadeSamples = std::min(totalFrames / 4, kSyncSampleRate / 100); // 10 ms fade

  for (int i = 0; i < totalFrames; ++i) {
    float env = 1.0f;
    if (i < fadeSamples) {
      env = static_cast<float>(i) / static_cast<float>(fadeSamples);
    } else if (i > totalFrames - fadeSamples) {
      env = static_cast<float>(totalFrames - i) / static_cast<float>(fadeSamples);
    }
    const double t = static_cast<double>(i) / static_cast<double>(kSyncSampleRate);
    const float s = static_cast<float>(std::sin(2.0 * kPi * freq * t)) * amplitude * env;
    out[static_cast<size_t>(i) * 2] = s;
    out[static_cast<size_t>(i) * 2 + 1] = s;
  }
  return out;
}

float AudioDsp::computePeakAbs(const float* samples, size_t count) {
  float peak = 0.0f;
  for (size_t i = 0; i < count; ++i) {
    peak = std::max(peak, std::abs(samples[i]));
  }
  return peak;
}

} // namespace sync_win
