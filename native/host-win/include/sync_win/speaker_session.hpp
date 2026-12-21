#pragma once

#include "audio_dsp.hpp"
#include "clock_sync.hpp"
#include "opus_codec.hpp"
#include "platform_socket.hpp"
#include "sync_packet.h"

#include <atomic>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace sync_win {

struct DiscoveredHost {
  std::string ip;
  uint16_t port = SYNC_DEFAULT_PORT;
  std::string hostName;
  SyncHostPlatform platform = SYNC_PLATFORM_UNKNOWN;
  bool isStreaming = false;
  uint8_t nodeCount = 0;
};

struct ScheduledAudioFrame {
  uint32_t seq = 0;
  int64_t localPlayTimeUs = 0;
  std::vector<float> pcm480Stereo;
};

struct SpeakerStats {
  bool connected = false;
  bool clockSynced = false;
  uint32_t nodeId = 0;
  double medianRttMs = 0.0;
  int64_t clockOffsetUs = 0;
  int64_t lastDriftUs = 0;
  uint64_t packetsReceived = 0;
  uint64_t plcFrames = 0;
  uint64_t reconnectCount = 0;
  SyncDeviceConfigPayload config{
      SYNC_ROLE_FULL,
      0,
      220,
      1000,
      0,
      0,
  };
};

class UdpSpeakerSession {
public:
  UdpSpeakerSession() = default;
  ~UdpSpeakerSession();

  UdpSpeakerSession(const UdpSpeakerSession&) = delete;
  UdpSpeakerSession& operator=(const UdpSpeakerSession&) = delete;

  static std::vector<DiscoveredHost> discoverHosts(uint16_t port = SYNC_DEFAULT_PORT,
                                                   int timeoutMs = 700);

  bool start(const std::string& hostIp,
             uint16_t hostPort = SYNC_DEFAULT_PORT,
             std::string label = "Windows-Speaker");
  void stop();

  // Pulls up to `frameCount` stereo frames at `nowUs` for playback (handles jitter + drift + PLC).
  void renderOutputFrames(float* outInterleavedStereo, int frameCount, int64_t nowUs);

  void setLocalOffsetMs(int16_t offsetMs);
  void setMuted(bool muted) { localMuted_.store(muted); }
  bool isMuted() const { return localMuted_.load(); }
  SpeakerStats stats() const;

  void setLogCallback(std::function<void(const std::string&)> cb) { onLog_ = std::move(cb); }

private:
  void networkLoop();
  void sendClockSyncBurst();
  void handlePacket(const uint8_t* data, size_t len, int64_t nowUs);

  UdpEndpoint hostEndpoint_;
  std::string label_;
  UdpSocket socket_;
  OpusDecoderWrapper decoder_;
  ClockSyncEstimator clockSync_;
  BiquadHighPass hpf_;

  std::atomic<bool> running_{false};
  std::atomic<bool> connected_{false};
  std::atomic<bool> clockSynced_{false};
  std::atomic<bool> localMuted_{false};
  std::atomic<uint32_t> nodeId_{0};
  std::atomic<uint32_t> seq_{1};
  std::atomic<int16_t> localOffsetMs_{0};

  std::atomic<uint64_t> packetsReceived_{0};
  std::atomic<uint64_t> plcFrames_{0};
  std::atomic<uint64_t> reconnectCount_{0};
  std::atomic<int64_t> lastDriftUs_{0};
  std::atomic<int64_t> clockOffsetUs_{0};
  double medianRttMs_ = 0.0;

  mutable std::mutex stateMutex_;
  SyncDeviceConfigPayload deviceConfig_{
      SYNC_ROLE_FULL,
      0,
      220,
      1000,
      0,
      0,
  };
  std::deque<ScheduledAudioFrame> jitterQueue_;
  std::vector<float> activeFrame_;
  size_t activeOffsetSamples_ = 0;
  uint32_t lastAudioSeq_ = 0;
  bool hasLastAudioSeq_ = false;
  int64_t lastHostActivityUs_ = 0;
  int64_t lastHeartbeatSentUs_ = 0;
  int64_t lastSyncBurstUs_ = 0;

  std::thread netThread_;
  std::function<void(const std::string&)> onLog_;
};

} // namespace sync_win
