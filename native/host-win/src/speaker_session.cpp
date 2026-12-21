#include "sync_win/speaker_session.hpp"
#include "sync_win/packet_codec.hpp"

#include <algorithm>
#include <array>
#include <cstring>
#include <set>

namespace sync_win {

UdpSpeakerSession::~UdpSpeakerSession() {
  stop();
}

std::vector<DiscoveredHost> UdpSpeakerSession::discoverHosts(uint16_t port, int timeoutMs) {
  std::vector<DiscoveredHost> hosts;
  UdpSocket sock;
  if (!sock.open(0, true)) {
    return hosts;
  }

  const auto pkt = PacketCodec::buildDiscover(1, monotonicNowUs());
  std::set<std::string> bcastTargets{"255.255.255.255", "127.0.0.1"};
  for (const auto& iface : UdpSocket::listIPv4Interfaces()) {
    if (!iface.broadcastIp.empty()) {
      bcastTargets.insert(iface.broadcastIp);
    }
  }
  for (const auto& target : bcastTargets) {
    sock.sendTo(pkt.data(), pkt.size(), UdpEndpoint{target, port});
  }

  const int64_t deadlineUs = monotonicNowUs() + static_cast<int64_t>(timeoutMs) * 1000;
  std::set<std::string> seenIps;
  std::array<uint8_t, 512> buf{};

  while (true) {
    const int64_t remUs = deadlineUs - monotonicNowUs();
    if (remUs <= 0) {
      break;
    }
    const int waitMs = std::max(10, static_cast<int>(remUs / 1000));
    UdpEndpoint sender;
    const int n = sock.recvFrom(buf.data(), buf.size(), sender, waitMs);
    if (n <= 0) {
      break;
    }
    const auto decoded = PacketCodec::decode(buf.data(), static_cast<size_t>(n));
    if (!decoded.has_value()) {
      continue;
    }
    const auto ack = PacketCodec::parseDiscoverAck(*decoded);
    if (!ack.has_value()) {
      continue;
    }
    const std::string key = sender.ip + ":" + std::to_string(ack->hostPort);
    if (!seenIps.insert(key).second) {
      continue;
    }

    DiscoveredHost h;
    h.ip = sender.ip;
    h.port = ack->hostPort;
    h.isStreaming = ack->isStreaming != 0;
    h.nodeCount = ack->nodeCount;
    h.platform = static_cast<SyncHostPlatform>(decoded->header.meta);
    h.hostName = std::string(ack->hostName, strnlen(ack->hostName, sizeof(ack->hostName)));
    hosts.push_back(std::move(h));
  }

  return hosts;
}

bool UdpSpeakerSession::start(const std::string& hostIp, uint16_t hostPort, std::string label) {
  stop();
  hostEndpoint_ = UdpEndpoint{hostIp, hostPort};
  label_ = std::move(label);

  if (!decoder_.init(kSyncSampleRate, kSyncChannels)) {
    return false;
  }
  if (!socket_.open(0, false)) {
    decoder_.shutdown();
    return false;
  }

  hpf_.configure(kSyncSampleRate, 220.0);
  hpf_.reset();
  clockSync_.reset();

  {
    std::lock_guard<std::mutex> lock(stateMutex_);
    jitterQueue_.clear();
    activeFrame_.clear();
    activeOffsetSamples_ = 0;
    hasLastAudioSeq_ = false;
    lastAudioSeq_ = 0;
  }

  connected_.store(false);
  clockSynced_.store(false);
  nodeId_.store(0);
  packetsReceived_.store(0);
  plcFrames_.store(0);
  reconnectCount_.store(0);
  lastDriftUs_.store(0);
  clockOffsetUs_.store(0);
  medianRttMs_ = 0.0;

  const int64_t nowUs = monotonicNowUs();
  lastHostActivityUs_ = nowUs;
  lastHeartbeatSentUs_ = 0;
  lastSyncBurstUs_ = 0;

  running_.store(true);
  const auto reg = PacketCodec::buildRegister(seq_.fetch_add(1), nowUs, label_);
  socket_.sendTo(reg.data(), reg.size(), hostEndpoint_);

  netThread_ = std::thread(&UdpSpeakerSession::networkLoop, this);
  return true;
}

void UdpSpeakerSession::stop() {
  if (!running_.exchange(false)) {
    return;
  }
  if (connected_.load() && nodeId_.load() > 0) {
    const auto bye =
        PacketCodec::buildUnregister(nodeId_.load(), seq_.fetch_add(1), monotonicNowUs());
    socket_.sendTo(bye.data(), bye.size(), hostEndpoint_);
  }
  socket_.close();
  if (netThread_.joinable()) {
    netThread_.join();
  }
  connected_.store(false);
  clockSynced_.store(false);
  decoder_.shutdown();
}

void UdpSpeakerSession::setLocalOffsetMs(int16_t offsetMs) {
  localOffsetMs_.store(std::clamp<int16_t>(offsetMs, -150, 150));
}

SpeakerStats UdpSpeakerSession::stats() const {
  std::lock_guard<std::mutex> lock(stateMutex_);
  SpeakerStats s;
  s.connected = connected_.load();
  s.clockSynced = clockSynced_.load();
  s.nodeId = nodeId_.load();
  s.medianRttMs = medianRttMs_;
  s.clockOffsetUs = clockOffsetUs_.load();
  s.lastDriftUs = lastDriftUs_.load();
  s.packetsReceived = packetsReceived_.load();
  s.plcFrames = plcFrames_.load();
  s.reconnectCount = reconnectCount_.load();
  s.config = deviceConfig_;
  return s;
}

void UdpSpeakerSession::sendClockSyncBurst() {
  clockSync_.reset();
  for (int i = 0; i < 15; ++i) {
    const auto ping =
        PacketCodec::buildSyncPing(nodeId_.load(), seq_.fetch_add(1), monotonicNowUs());
    socket_.sendTo(ping.data(), ping.size(), hostEndpoint_);
  }
}

void UdpSpeakerSession::networkLoop() {
  std::array<uint8_t, 2048> buf{};

  while (running_.load()) {
    UdpEndpoint sender;
    const int n = socket_.recvFrom(buf.data(), buf.size(), sender, 50);
    const int64_t nowUs = monotonicNowUs();
    if (n > 0 && sender.ip == hostEndpoint_.ip) {
      handlePacket(buf.data(), static_cast<size_t>(n), nowUs);
    }

    if (!connected_.load()) {
      if (nowUs - lastHeartbeatSentUs_ >= 1000000) {
        lastHeartbeatSentUs_ = nowUs;
        const auto reg = PacketCodec::buildRegister(seq_.fetch_add(1), nowUs, label_);
        socket_.sendTo(reg.data(), reg.size(), hostEndpoint_);
      }
      continue;
    }

    if (nowUs - lastHostActivityUs_ > static_cast<int64_t>(SYNC_HEARTBEAT_TIMEOUT_MS) * 1000) {
      connected_.store(false);
      clockSynced_.store(false);
      reconnectCount_.fetch_add(1);
      if (onLog_) {
        onLog_("[SPEAKER] Host heartbeat timeout -> reconnecting...");
      }
      const auto reg = PacketCodec::buildRegister(seq_.fetch_add(1), nowUs, label_);
      socket_.sendTo(reg.data(), reg.size(), hostEndpoint_);
      lastHostActivityUs_ = nowUs;
      lastHeartbeatSentUs_ = nowUs;
      continue;
    }

    if (nowUs - lastHeartbeatSentUs_ >= static_cast<int64_t>(SYNC_HEARTBEAT_INTERVAL_MS) * 1000) {
      lastHeartbeatSentUs_ = nowUs;
      const auto hb = PacketCodec::buildHeartbeat(nodeId_.load(), seq_.fetch_add(1), nowUs);
      socket_.sendTo(hb.data(), hb.size(), hostEndpoint_);
    }

    if (nowUs - lastSyncBurstUs_ >= 10000000) {
      lastSyncBurstUs_ = nowUs;
      sendClockSyncBurst();
    }
  }
}

void UdpSpeakerSession::handlePacket(const uint8_t* data, size_t len, int64_t nowUs) {
  const auto decoded = PacketCodec::decode(data, len);
  if (!decoded.has_value()) {
    return;
  }
  lastHostActivityUs_ = nowUs;
  const auto& hdr = decoded->header;

  switch (hdr.packetType) {
    case SYNC_PKT_REGISTER_ACK: {
      const auto ack = PacketCodec::parseRegisterAck(*decoded);
      if (ack.has_value()) {
        nodeId_.store(ack->assignedNodeId);
        connected_.store(true);
        lastSyncBurstUs_ = nowUs;
        sendClockSyncBurst();
        if (onLog_) {
          onLog_("[SPEAKER] Registered as nodeId=" + std::to_string(ack->assignedNodeId));
        }
      }
      break;
    }

    case SYNC_PKT_HEARTBEAT_ACK:
      break;

    case SYNC_PKT_SYNC_PONG: {
      const auto pong = PacketCodec::parseSyncPong(*decoded);
      if (pong.has_value()) {
        clockSync_.addSample(hdr.timestampUs, pong->serverReceiveUs, pong->serverSendUs, nowUs);
        const auto summary = clockSync_.summarize();
        if (summary.valid) {
          clockOffsetUs_.store(summary.medianOffsetUs);
          clockSynced_.store(true);
          std::lock_guard<std::mutex> lock(stateMutex_);
          medianRttMs_ = summary.medianRttMs;
        }
      }
      break;
    }

    case SYNC_PKT_DEVICE_CONFIG: {
      const auto cfg = PacketCodec::parseDeviceConfig(*decoded);
      if (cfg.has_value()) {
        std::lock_guard<std::mutex> lock(stateMutex_);
        deviceConfig_ = *cfg;
        if (cfg->highPassCutoffHz > 0) {
          hpf_.configure(kSyncSampleRate, cfg->highPassCutoffHz);
        }
      }
      break;
    }

    case SYNC_PKT_TEST_TONE: {
      const auto tone = PacketCodec::parseTestTone(*decoded);
      if (!tone.has_value() || !clockSynced_.load()) {
        break;
      }
      auto pcm = AudioDsp::generateToneFrames(tone->frequencyHz, tone->durationMs, 0.25f);
      const int64_t localPlayUs = hdr.timestampUs - clockOffsetUs_.load();
      std::lock_guard<std::mutex> lock(stateMutex_);
      ScheduledAudioFrame frame;
      frame.seq = hdr.seq;
      frame.localPlayTimeUs = localPlayUs;
      frame.pcm480Stereo = std::move(pcm);
      jitterQueue_.push_back(std::move(frame));
      break;
    }

    case SYNC_PKT_AUDIO_OPUS: {
      if (!clockSynced_.load() || decoded->payload.empty()) {
        break;
      }
      packetsReceived_.fetch_add(1);
      std::lock_guard<std::mutex> lock(stateMutex_);

      // Conceal up to 3 missing 10 ms frames via Opus PLC.
      if (hasLastAudioSeq_ && hdr.seq > lastAudioSeq_ + 1) {
        const uint32_t missed = std::min<uint32_t>(3, hdr.seq - lastAudioSeq_ - 1);
        for (uint32_t m = 0; m < missed; ++m) {
          std::vector<float> plcPcm(kSyncFrameSamples * kSyncChannels, 0.0f);
          const int plcSamples = decoder_.decode(nullptr, 0, plcPcm.data(), kSyncFrameSamples);
          if (plcSamples > 0) {
            plcPcm.resize(static_cast<size_t>(plcSamples) * kSyncChannels);
            AudioDsp::applyDeviceConfig(plcPcm.data(), plcSamples, deviceConfig_, hpf_);
            ScheduledAudioFrame plcFrame;
            plcFrame.seq = lastAudioSeq_ + 1 + m;
            plcFrame.localPlayTimeUs =
                (hdr.timestampUs - clockOffsetUs_.load()) - static_cast<int64_t>(missed - m) * 10000;
            plcFrame.pcm480Stereo = std::move(plcPcm);
            jitterQueue_.push_back(std::move(plcFrame));
            plcFrames_.fetch_add(1);
          }
        }
      }
      hasLastAudioSeq_ = true;
      lastAudioSeq_ = hdr.seq;

      std::vector<float> pcm(kSyncFrameSamples * kSyncChannels, 0.0f);
      const int decodedSamples = decoder_.decode(
          decoded->payload.data(), static_cast<int>(decoded->payload.size()), pcm.data(), kSyncFrameSamples);
      if (decodedSamples <= 0) {
        break;
      }
      pcm.resize(static_cast<size_t>(decodedSamples) * kSyncChannels);
      AudioDsp::applyDeviceConfig(pcm.data(), decodedSamples, deviceConfig_, hpf_);

      const int64_t offsetTotalMs =
          static_cast<int64_t>(deviceConfig_.latencyOffsetMs) + static_cast<int64_t>(localOffsetMs_.load());
      const int64_t localPlayUs =
          (hdr.timestampUs - clockOffsetUs_.load()) + offsetTotalMs * 1000;

      ScheduledAudioFrame frame;
      frame.seq = hdr.seq;
      frame.localPlayTimeUs = localPlayUs;
      frame.pcm480Stereo = std::move(pcm);
      jitterQueue_.push_back(std::move(frame));

      while (jitterQueue_.size() > 64) {
        jitterQueue_.pop_front();
      }
      break;
    }

    default:
      break;
  }
}

void UdpSpeakerSession::renderOutputFrames(float* outInterleavedStereo, int frameCount, int64_t nowUs) {
  if (!outInterleavedStereo || frameCount <= 0) {
    return;
  }
  const size_t neededSamples = static_cast<size_t>(frameCount) * kSyncChannels;
  std::fill(outInterleavedStereo, outInterleavedStereo + neededSamples, 0.0f);

  if (localMuted_.load()) {
    return;
  }

  std::lock_guard<std::mutex> lock(stateMutex_);

  // Drop stale frames more than 15 ms behind nowUs.
  while (!jitterQueue_.empty() && jitterQueue_.front().localPlayTimeUs < nowUs - 15000) {
    jitterQueue_.pop_front();
  }

  if (activeOffsetSamples_ >= activeFrame_.size()) {
    if (jitterQueue_.empty()) {
      return;
    }
    const int64_t targetUs = jitterQueue_.front().localPlayTimeUs;
    const int64_t driftUs = nowUs - targetUs;
    if (targetUs > nowUs + 4000) {
      return; // Wait until scheduled play window.
    }
    lastDriftUs_.store(driftUs);
    activeFrame_ = std::move(jitterQueue_.front().pcm480Stereo);
    activeOffsetSamples_ = 0;
    jitterQueue_.pop_front();
  }

  size_t outIdx = 0;
  while (outIdx < neededSamples) {
    if (activeOffsetSamples_ >= activeFrame_.size()) {
      if (jitterQueue_.empty()) {
        break;
      }
      activeFrame_ = std::move(jitterQueue_.front().pcm480Stereo);
      activeOffsetSamples_ = 0;
      jitterQueue_.pop_front();
    }
    const size_t avail = activeFrame_.size() - activeOffsetSamples_;
    const size_t copyCount = std::min(neededSamples - outIdx, avail);
    std::memcpy(outInterleavedStereo + outIdx,
                activeFrame_.data() + activeOffsetSamples_,
                copyCount * sizeof(float));
    outIdx += copyCount;
    activeOffsetSamples_ += copyCount;
  }
}

} // namespace sync_win
