#pragma once

#include "sync_packet.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace sync_win {

struct DecodedPacket {
  SyncPacketHeader header{};
  std::vector<uint8_t> payload;
};

class PacketCodec {
public:
  static std::vector<uint8_t> encode(uint8_t packetType,
                                     uint16_t flags,
                                     uint32_t nodeId,
                                     uint32_t seq,
                                     int64_t timestampUs,
                                     uint16_t meta,
                                     const uint8_t* payload,
                                     uint16_t payloadLen);

  static std::optional<DecodedPacket> decode(const uint8_t* data, size_t len);

  static std::vector<uint8_t> buildRegister(uint32_t seq,
                                            int64_t clientNowUs,
                                            const std::string& label);

  static std::vector<uint8_t> buildRegisterAck(uint32_t seq,
                                               int64_t hostNowUs,
                                               uint32_t assignedNodeId);

  static std::vector<uint8_t> buildHeartbeat(uint32_t nodeId,
                                             uint32_t seq,
                                             int64_t clientNowUs);

  static std::vector<uint8_t> buildHeartbeatAck(uint32_t nodeId,
                                                uint32_t seq,
                                                int64_t hostNowUs);

  static std::vector<uint8_t> buildUnregister(uint32_t nodeId,
                                              uint32_t seq,
                                              int64_t nowUs);

  static std::vector<uint8_t> buildDiscover(uint32_t seq, int64_t nowUs);

  static std::vector<uint8_t> buildDiscoverAck(uint32_t seq,
                                               int64_t hostNowUs,
                                               uint16_t hostPort,
                                               bool isStreaming,
                                               uint8_t nodeCount,
                                               const std::string& hostName,
                                               SyncHostPlatform platform = SYNC_PLATFORM_WINDOWS);

  static std::vector<uint8_t> buildSyncPing(uint32_t nodeId,
                                            uint32_t seq,
                                            int64_t clientSendUs);

  static std::vector<uint8_t> buildSyncPong(uint32_t nodeId,
                                            uint32_t seq,
                                            int64_t clientSendUs,
                                            int64_t serverReceiveUs,
                                            int64_t serverSendUs);

  static std::vector<uint8_t> buildTestTone(uint32_t seq,
                                            int64_t targetPlayTimeUs,
                                            uint16_t frequencyHz = 880,
                                            uint16_t durationMs = 150);

  static std::vector<uint8_t> buildDeviceConfig(uint32_t nodeId,
                                                uint32_t seq,
                                                int64_t hostNowUs,
                                                const SyncDeviceConfigPayload& config);

  static std::vector<uint8_t> buildAudioOpus(uint32_t seq,
                                             int64_t targetPlayTimeUs,
                                             uint16_t frameMs,
                                             bool stereo,
                                             const uint8_t* opusData,
                                             uint16_t opusLen);

  static std::optional<SyncRegisterAckPayload> parseRegisterAck(const DecodedPacket& pkt);
  static std::optional<SyncPongPayload> parseSyncPong(const DecodedPacket& pkt);
  static std::optional<SyncTestTonePayload> parseTestTone(const DecodedPacket& pkt);
  static std::optional<SyncDeviceConfigPayload> parseDeviceConfig(const DecodedPacket& pkt);
  static std::optional<SyncDiscoverAckPayload> parseDiscoverAck(const DecodedPacket& pkt);
};

} // namespace sync_win
