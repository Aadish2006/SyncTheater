#pragma once

#include "node_registry.hpp"
#include "opus_codec.hpp"
#include "platform_socket.hpp"

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace sync_win {

struct HostCallbacks {
  std::function<void(const ConnectedNode&)> onNodeJoined;
  std::function<void(const ConnectedNode&)> onNodeEvicted;
  std::function<void(const ConnectedNode&)> onNodeUnregistered;
  std::function<void(const std::string&)> onLog;
};

class UdpHostSession {
public:
  explicit UdpHostSession(uint16_t port = SYNC_DEFAULT_PORT,
                          std::string hostName = "Windows-Host");
  ~UdpHostSession();

  UdpHostSession(const UdpHostSession&) = delete;
  UdpHostSession& operator=(const UdpHostSession&) = delete;

  bool start(HostCallbacks callbacks = {});
  void stop();

  bool isRunning() const { return running_.load(); }
  uint16_t boundPort() const { return socket_.localPort(); }
  void setStreaming(bool streaming) { streaming_.store(streaming); }
  bool isStreaming() const { return streaming_.load(); }

  std::vector<ConnectedNode> nodes() const { return registry_.allNodes(); }
  size_t nodeCount() const { return registry_.count(); }

  // Broadcasts a timed TEST_TONE trigger and returns the scheduled targetPlayTimeUs.
  int64_t sendTestTone(uint16_t frequencyHz = 880,
                       uint16_t durationMs = 150,
                       int64_t leadTimeUs = 300000);

  // Encodes a 10 ms 48 kHz stereo float frame (960 floats) to Opus and sends to all nodes.
  bool broadcastPcmFrame(const float* pcm480Stereo,
                         int64_t targetPlayTimeUs);

  bool pushNodeConfig(uint32_t nodeId, const SyncDeviceConfigPayload& config);

private:
  void recvLoop();
  void handlePacket(const uint8_t* data, size_t len, const UdpEndpoint& sender, int64_t nowUs);

  uint16_t listenPort_;
  std::string hostName_;
  UdpSocket socket_;
  NodeRegistry registry_;
  OpusEncoderWrapper encoder_;
  std::mutex encodeMutex_;

  std::atomic<bool> running_{false};
  std::atomic<bool> streaming_{false};
  std::atomic<uint32_t> seq_{1};
  std::thread recvThread_;
  HostCallbacks callbacks_;
};

} // namespace sync_win
