#include "sync_win/host_session.hpp"
#include "sync_win/audio_dsp.hpp"
#include "sync_win/packet_codec.hpp"

#include <algorithm>
#include <array>

namespace sync_win {

UdpHostSession::UdpHostSession(uint16_t port, std::string hostName)
    : listenPort_(port), hostName_(std::move(hostName)) {}

UdpHostSession::~UdpHostSession() {
  stop();
}

bool UdpHostSession::start(HostCallbacks callbacks) {
  if (running_.load()) {
    return true;
  }
  callbacks_ = std::move(callbacks);
  if (!encoder_.init(kSyncSampleRate, kSyncChannels, 128000)) {
    return false;
  }
  if (!socket_.open(listenPort_, true)) {
    encoder_.shutdown();
    return false;
  }
  running_.store(true);
  recvThread_ = std::thread(&UdpHostSession::recvLoop, this);
  return true;
}

void UdpHostSession::stop() {
  if (!running_.exchange(false)) {
    return;
  }
  socket_.close();
  if (recvThread_.joinable()) {
    recvThread_.join();
  }
  streaming_.store(false);
  encoder_.shutdown();
}

int64_t UdpHostSession::sendTestTone(uint16_t frequencyHz,
                                     uint16_t durationMs,
                                     int64_t leadTimeUs) {
  const int64_t targetPlayTimeUs = monotonicNowUs() + leadTimeUs;
  const uint32_t s = seq_.fetch_add(1);
  const auto pkt = PacketCodec::buildTestTone(s, targetPlayTimeUs, frequencyHz, durationMs);
  for (const auto& node : registry_.allNodes()) {
    socket_.sendTo(pkt.data(), pkt.size(), node.endpoint);
  }
  return targetPlayTimeUs;
}

bool UdpHostSession::broadcastPcmFrame(const float* pcm480Stereo, int64_t targetPlayTimeUs) {
  if (!running_.load() || !pcm480Stereo) {
    return false;
  }

  std::array<uint8_t, SYNC_MAX_PAYLOAD_BYTES> opusBuf{};
  int encodedLen = 0;
  {
    std::lock_guard<std::mutex> lock(encodeMutex_);
    encodedLen = encoder_.encode(
        pcm480Stereo, kSyncFrameSamples, opusBuf.data(), static_cast<int>(opusBuf.size()));
  }
  if (encodedLen <= 0) {
    return false;
  }

  const uint32_t s = seq_.fetch_add(1);
  const auto pkt = PacketCodec::buildAudioOpus(
      s, targetPlayTimeUs, kSyncFrameMs, true, opusBuf.data(), static_cast<uint16_t>(encodedLen));

  for (const auto& node : registry_.allNodes()) {
    socket_.sendTo(pkt.data(), pkt.size(), node.endpoint);
  }
  return true;
}

bool UdpHostSession::pushNodeConfig(uint32_t nodeId, const SyncDeviceConfigPayload& config) {
  if (!registry_.updateConfig(nodeId, config)) {
    return false;
  }
  auto node = registry_.getNode(nodeId);
  if (!node.has_value()) {
    return false;
  }
  const uint32_t s = seq_.fetch_add(1);
  const auto pkt = PacketCodec::buildDeviceConfig(nodeId, s, monotonicNowUs(), config);
  return socket_.sendTo(pkt.data(), pkt.size(), node->endpoint);
}

void UdpHostSession::recvLoop() {
  std::array<uint8_t, 2048> buf{};
  int64_t lastEvictCheckUs = monotonicNowUs();

  while (running_.load()) {
    UdpEndpoint sender;
    const int n = socket_.recvFrom(buf.data(), buf.size(), sender, 200);
    const int64_t nowUs = monotonicNowUs();
    if (n > 0) {
      handlePacket(buf.data(), static_cast<size_t>(n), sender, nowUs);
    }

    if (nowUs - lastEvictCheckUs >= 1000000) {
      lastEvictCheckUs = nowUs;
      const auto evicted = registry_.evictExpired(nowUs);
      for (const auto& node : evicted) {
        if (callbacks_.onNodeEvicted) {
          callbacks_.onNodeEvicted(node);
        }
      }
    }
  }
}

void UdpHostSession::handlePacket(const uint8_t* data,
                                  size_t len,
                                  const UdpEndpoint& sender,
                                  int64_t nowUs) {
  const auto decoded = PacketCodec::decode(data, len);
  if (!decoded.has_value()) {
    return;
  }
  const auto& hdr = decoded->header;

  switch (hdr.packetType) {
    case SYNC_PKT_DISCOVER: {
      const uint8_t count = static_cast<uint8_t>(std::min<size_t>(registry_.count(), 255));
      const auto ack = PacketCodec::buildDiscoverAck(
          hdr.seq, nowUs, boundPort(), streaming_.load(), count, hostName_, SYNC_PLATFORM_WINDOWS);
      socket_.sendTo(ack.data(), ack.size(), sender);
      break;
    }

    case SYNC_PKT_REGISTER: {
      const std::string label(decoded->payload.begin(), decoded->payload.end());
      const auto res = registry_.registerOrRefresh(sender, label, nowUs);
      const auto ack = PacketCodec::buildRegisterAck(hdr.seq, nowUs, res.node.nodeId);
      socket_.sendTo(ack.data(), ack.size(), sender);

      const auto cfgPkt =
          PacketCodec::buildDeviceConfig(res.node.nodeId, seq_.fetch_add(1), nowUs, res.node.config);
      socket_.sendTo(cfgPkt.data(), cfgPkt.size(), sender);

      if (res.isNew && callbacks_.onNodeJoined) {
        callbacks_.onNodeJoined(res.node);
      }
      break;
    }

    case SYNC_PKT_HEARTBEAT: {
      if (registry_.recordHeartbeat(hdr.nodeId, sender, nowUs).has_value()) {
        const auto ack = PacketCodec::buildHeartbeatAck(hdr.nodeId, hdr.seq, nowUs);
        socket_.sendTo(ack.data(), ack.size(), sender);
      }
      break;
    }

    case SYNC_PKT_UNREGISTER: {
      const auto removed = registry_.unregister(hdr.nodeId, sender);
      if (removed.has_value() && callbacks_.onNodeUnregistered) {
        callbacks_.onNodeUnregistered(*removed);
      }
      break;
    }

    case SYNC_PKT_SYNC_PING: {
      const int64_t sendUs = monotonicNowUs();
      const auto pong = PacketCodec::buildSyncPong(hdr.nodeId, hdr.seq, hdr.timestampUs, nowUs, sendUs);
      socket_.sendTo(pong.data(), pong.size(), sender);
      break;
    }

    default:
      break;
  }
}

} // namespace sync_win
