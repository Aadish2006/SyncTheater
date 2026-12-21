#pragma once

#include "platform_socket.hpp"
#include "sync_packet.h"

#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace sync_win {

struct ConnectedNode {
  uint32_t nodeId = 0;
  std::string label;
  UdpEndpoint endpoint;
  int64_t joinedAtUs = 0;
  int64_t lastSeenUs = 0;
  uint64_t heartbeatCount = 0;
  SyncDeviceConfigPayload config{
      SYNC_ROLE_FULL,
      0,
      220,
      1000,
      0,
      0,
  };
};

class NodeRegistry {
public:
  explicit NodeRegistry(int64_t heartbeatTimeoutMs = SYNC_HEARTBEAT_TIMEOUT_MS);

  struct RegistrationResult {
    ConnectedNode node;
    bool isNew = false;
  };

  RegistrationResult registerOrRefresh(const UdpEndpoint& endpoint,
                                       const std::string& rawLabel,
                                       int64_t nowUs);

  std::optional<ConnectedNode> recordHeartbeat(uint32_t nodeId,
                                               const UdpEndpoint& endpoint,
                                               int64_t nowUs);

  std::optional<ConnectedNode> unregister(uint32_t nodeId, const UdpEndpoint& endpoint);

  std::vector<ConnectedNode> evictExpired(int64_t nowUs);

  bool updateConfig(uint32_t nodeId, const SyncDeviceConfigPayload& config);
  std::optional<ConnectedNode> getNode(uint32_t nodeId) const;
  std::vector<ConnectedNode> allNodes() const;
  size_t count() const;

private:
  int64_t timeoutUs_;
  mutable std::mutex mutex_;
  uint32_t nextNodeId_ = 1;
  std::unordered_map<uint32_t, ConnectedNode> nodesById_;
  std::unordered_map<std::string, uint32_t> nodeIdByEndpoint_;
};

} // namespace sync_win
