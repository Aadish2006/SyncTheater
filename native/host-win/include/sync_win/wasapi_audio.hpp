#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <thread>

namespace sync_win {

using Pcm48kStereoFrameCallback =
    std::function<void(const float* pcm480Stereo, int64_t captureNowUs)>;

using RenderPullCallback =
    std::function<void(float* outInterleavedStereo, int frameCount, int64_t playNowUs)>;

/**
 * Windows WASAPI System-Wide Loopback Capture (IMMDeviceEnumerator + IAudioClient
 * with AUDCLNT_STREAMFLAGS_LOOPBACK + MMCSS "Pro Audio" thread priority).
 * Automatically injects 10 ms silence frames when Windows audio engine is idle so
 * connected Android/Mac/Windows speakers never stall.
 */
class WasapiLoopbackCapture {
public:
  WasapiLoopbackCapture() = default;
  ~WasapiLoopbackCapture();

  WasapiLoopbackCapture(const WasapiLoopbackCapture&) = delete;
  WasapiLoopbackCapture& operator=(const WasapiLoopbackCapture&) = delete;

  bool start(Pcm48kStereoFrameCallback onFrame, std::string* outError = nullptr);
  void stop();
  bool isRunning() const { return running_.load(); }

private:
  void captureLoop();

  Pcm48kStereoFrameCallback onFrame_;
  std::atomic<bool> running_{false};
  std::thread thread_;
};

/**
 * Windows WASAPI Shared-Mode Low-Latency Output Player.
 * Used both for Host-as-a-Node delayed playback in Host Mode and for
 * jitter-buffered playback in Windows Speaker Mode.
 */
class WasapiOutputPlayer {
public:
  WasapiOutputPlayer() = default;
  ~WasapiOutputPlayer();

  WasapiOutputPlayer(const WasapiOutputPlayer&) = delete;
  WasapiOutputPlayer& operator=(const WasapiOutputPlayer&) = delete;

  bool start(RenderPullCallback onPull, std::string* outError = nullptr);
  void stop();
  bool isRunning() const { return running_.load(); }
  int deviceSampleRate() const { return sampleRate_.load(); }

private:
  void renderLoop();

  RenderPullCallback onPull_;
  std::atomic<bool> running_{false};
  std::atomic<int> sampleRate_{48000};
  std::thread thread_;
};

} // namespace sync_win
