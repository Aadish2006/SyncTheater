#include "sync_win/packet_codec.hpp"

#include <algorithm>
#include <cstring>

namespace sync_win {

std::vector<uint8_t> PacketCodec::encode(uint8_t packetType,
                                         uint16_t flags,
                                         uint32_t nodeId,
                                         uint32_t seq,
                                         int64_t timestampUs,
                                         uint16_t meta,
                                         const uint8_t* payload,
                                         uint16_t payloadLen) {
  if (payloadLen > SYNC_MAX_PAYLOAD_BYTES) {
    return {};
  }

  SyncPacketHeader hdr{};
  hdr.magic = SYNC_PACKET_MAGIC;
  hdr.version = SYNC_PROTOCOL_VERSION;
  hdr.packetType = packetType;
  hdr.flags = flags;
  hdr.nodeId = nodeId;
  hdr.seq = seq;
  hdr.timestampUs = timestampUs;
  hdr.payloadLen = payloadLen;
  hdr.meta = meta;

  std::vector<uint8_t> out(SYNC_HEADER_BYTES + payloadLen);
  std::memcpy(out.data(), &hdr, SYNC_HEADER_BYTES);
  if (payloadLen > 0 && payload != nullptr) {
    std::memcpy(out.data() + SYNC_HEADER_BYTES, payload, payloadLen);
  }
  return out;
}

std::optional<DecodedPacket> PacketCodec::decode(const uint8_t* data, size_t len) {
  if (!data || len < SYNC_HEADER_BYTES) {
    return std::nullopt;
  }

  SyncPacketHeader hdr{};
  std::memcpy(&hdr, data, SYNC_HEADER_BYTES);

  if (hdr.magic != SYNC_PACKET_MAGIC || hdr.version != SYNC_PROTOCOL_VERSION) {
    return std::nullopt;
  }
  if (hdr.payloadLen > SYNC_MAX_PAYLOAD_BYTES) {
    return std::nullopt;
  }
  if (len != static_cast<size_t>(SYNC_HEADER_BYTES) + hdr.payloadLen) {
    return std::nullopt;
  }

  DecodedPacket pkt;
  pkt.header = hdr;
  if (hdr.payloadLen > 0) {
    pkt.payload.assign(data + SYNC_HEADER_BYTES, data + SYNC_HEADER_BYTES + hdr.payloadLen);
  }
  return pkt;
}

std::vector<uint8_t> PacketCodec::buildRegister(uint32_t seq,
                                                int64_t clientNowUs,
                                                const std::string& label) {
  const size_t n = std::min<size_t>(label.size(), SYNC_MAX_DEVICE_LABEL_BYTES);
  return encode(SYNC_PKT_REGISTER,
                SYNC_FLAG_NONE,
                0,
                seq,
                clientNowUs,
                0,
                reinterpret_cast<const uint8_t*>(label.data()),
                static_cast<uint16_t>(n));
}

std::vector<uint8_t> PacketCodec::buildRegisterAck(uint32_t seq,
                                                   int64_t hostNowUs,
                                                   uint32_t assignedNodeId) {
  SyncRegisterAckPayload ack{};
  ack.assignedNodeId = assignedNodeId;
  ack.heartbeatIntervalMs = SYNC_HEARTBEAT_INTERVAL_MS;
  ack.heartbeatTimeoutMs = SYNC_HEARTBEAT_TIMEOUT_MS;
  return encode(SYNC_PKT_REGISTER_ACK,
                SYNC_FLAG_NONE,
                assignedNodeId,
                seq,
                hostNowUs,
                0,
                reinterpret_cast<const uint8_t*>(&ack),
                sizeof(ack));
}

std::vector<uint8_t> PacketCodec::buildHeartbeat(uint32_t nodeId,
                                                 uint32_t seq,
                                                 int64_t clientNowUs) {
  return encode(SYNC_PKT_HEARTBEAT, SYNC_FLAG_NONE, nodeId, seq, clientNowUs, 0, nullptr, 0);
}

std::vector<uint8_t> PacketCodec::buildHeartbeatAck(uint32_t nodeId,
                                                    uint32_t seq,
                                                    int64_t hostNowUs) {
  return encode(SYNC_PKT_HEARTBEAT_ACK, SYNC_FLAG_NONE, nodeId, seq, hostNowUs, 0, nullptr, 0);
}

std::vector<uint8_t> PacketCodec::buildUnregister(uint32_t nodeId,
                                                  uint32_t seq,
                                                  int64_t nowUs) {
  return encode(SYNC_PKT_UNREGISTER, SYNC_FLAG_NONE, nodeId, seq, nowUs, 0, nullptr, 0);
}

std::vector<uint8_t> PacketCodec::buildDiscover(uint32_t seq, int64_t nowUs) {
  return encode(SYNC_PKT_DISCOVER, SYNC_FLAG_NONE, 0, seq, nowUs, 0, nullptr, 0);
}

std::vector<uint8_t> PacketCodec::buildDiscoverAck(uint32_t seq,
                                                   int64_t hostNowUs,
                                                   uint16_t hostPort,
                                                   bool isStreaming,
                                                   uint8_t nodeCount,
                                                   const std::string& hostName,
                                                   SyncHostPlatform platform) {
  SyncDiscoverAckPayload p{};
  p.hostPort = hostPort;
  p.isStreaming = isStreaming ? 1 : 0;
  p.nodeCount = nodeCount;
  const size_t n = std::min<size_t>(hostName.size(), sizeof(p.hostName) - 1);
  if (n > 0) {
    std::memcpy(p.hostName, hostName.data(), n);
  }
  return encode(SYNC_PKT_DISCOVER_ACK,
                SYNC_FLAG_NONE,
                0,
                seq,
                hostNowUs,
                static_cast<uint16_t>(platform),
                reinterpret_cast<const uint8_t*>(&p),
                sizeof(p));
}

std::vector<uint8_t> PacketCodec::buildSyncPing(uint32_t nodeId,
                                                uint32_t seq,
                                                int64_t clientSendUs) {
  return encode(SYNC_PKT_SYNC_PING, SYNC_FLAG_NONE, nodeId, seq, clientSendUs, 0, nullptr, 0);
}

std::vector<uint8_t> PacketCodec::buildSyncPong(uint32_t nodeId,
                                                uint32_t seq,
                                                int64_t clientSendUs,
                                                int64_t serverReceiveUs,
                                                int64_t serverSendUs) {
  SyncPongPayload pong{};
  pong.serverReceiveUs = serverReceiveUs;
  pong.serverSendUs = serverSendUs;
  return encode(SYNC_PKT_SYNC_PONG,
                SYNC_FLAG_NONE,
                nodeId,
                seq,
                clientSendUs,
                0,
                reinterpret_cast<const uint8_t*>(&pong),
                sizeof(pong));
}

std::vector<uint8_t> PacketCodec::buildTestTone(uint32_t seq,
                                                int64_t targetPlayTimeUs,
                                                uint16_t frequencyHz,
                                                uint16_t durationMs) {
  SyncTestTonePayload tone{};
  tone.frequencyHz = frequencyHz;
  tone.durationMs = durationMs;
  return encode(SYNC_PKT_TEST_TONE,
                SYNC_FLAG_NONE,
                0,
                seq,
                targetPlayTimeUs,
                0,
                reinterpret_cast<const uint8_t*>(&tone),
                sizeof(tone));
}

std::vector<uint8_t> PacketCodec::buildDeviceConfig(uint32_t nodeId,
                                                    uint32_t seq,
                                                    int64_t hostNowUs,
                                                    const SyncDeviceConfigPayload& config) {
  return encode(SYNC_PKT_DEVICE_CONFIG,
                SYNC_FLAG_NONE,
                nodeId,
                seq,
                hostNowUs,
                static_cast<uint16_t>(config.speakerRole),
                reinterpret_cast<const uint8_t*>(&config),
                sizeof(config));
}

std::vector<uint8_t> PacketCodec::buildAudioOpus(uint32_t seq,
                                                 int64_t targetPlayTimeUs,
                                                 uint16_t frameMs,
                                                 bool stereo,
                                                 const uint8_t* opusData,
                                                 uint16_t opusLen) {
  return encode(SYNC_PKT_AUDIO_OPUS,
                stereo ? SYNC_FLAG_STEREO : SYNC_FLAG_NONE,
                0,
                seq,
                targetPlayTimeUs,
                frameMs,
                opusData,
                opusLen);
}

std::optional<SyncRegisterAckPayload> PacketCodec::parseRegisterAck(const DecodedPacket& pkt) {
  if (pkt.header.packetType != SYNC_PKT_REGISTER_ACK ||
      pkt.payload.size() != sizeof(SyncRegisterAckPayload)) {
    return std::nullopt;
  }
  SyncRegisterAckPayload ack{};
  std::memcpy(&ack, pkt.payload.data(), sizeof(ack));
  return ack;
}

std::optional<SyncPongPayload> PacketCodec::parseSyncPong(const DecodedPacket& pkt) {
  if (pkt.header.packetType != SYNC_PKT_SYNC_PONG ||
      pkt.payload.size() != sizeof(SyncPongPayload)) {
    return std::nullopt;
  }
  SyncPongPayload pong{};
  std::memcpy(&pong, pkt.payload.data(), sizeof(pong));
  return pong;
}

std::optional<SyncTestTonePayload> PacketCodec::parseTestTone(const DecodedPacket& pkt) {
  if (pkt.header.packetType != SYNC_PKT_TEST_TONE ||
      pkt.payload.size() != sizeof(SyncTestTonePayload)) {
    return std::nullopt;
  }
  SyncTestTonePayload tone{};
  std::memcpy(&tone, pkt.payload.data(), sizeof(tone));
  return tone;
}

std::optional<SyncDeviceConfigPayload> PacketCodec::parseDeviceConfig(const DecodedPacket& pkt) {
  if (pkt.header.packetType != SYNC_PKT_DEVICE_CONFIG ||
      pkt.payload.size() != sizeof(SyncDeviceConfigPayload)) {
    return std::nullopt;
  }
  SyncDeviceConfigPayload cfg{};
  std::memcpy(&cfg, pkt.payload.data(), sizeof(cfg));
  return cfg;
}

std::optional<SyncDiscoverAckPayload> PacketCodec::parseDiscoverAck(const DecodedPacket& pkt) {
  if (pkt.header.packetType != SYNC_PKT_DISCOVER_ACK ||
      pkt.payload.size() != sizeof(SyncDiscoverAckPayload)) {
    return std::nullopt;
  }
  SyncDiscoverAckPayload ack{};
  std::memcpy(&ack, pkt.payload.data(), sizeof(ack));
  return ack;
}

} // namespace sync_win
