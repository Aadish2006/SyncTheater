#include "sync_win/node_registry.hpp"

#include <algorithm>

namespace sync_win {

NodeRegistry::NodeRegistry(int64_t heartbeatTimeoutMs)
    : timeoutUs_(heartbeatTimeoutMs * 1000) {}

NodeRegistry::RegistrationResult NodeRegistry::registerOrRefresh(const UdpEndpoint& endpoint,
                                                                 const std::string& rawLabel,
                                                                 int64_t nowUs) {
  std::lock_guard<std::mutex> lock(mutex_);
  std::string label = rawLabel.empty() ? endpoint.ip : rawLabel;
  if (label.size() > SYNC_MAX_DEVICE_LABEL_BYTES) {
    label.resize(SYNC_MAX_DEVICE_LABEL_BYTES);
  }

  const std::string key = endpoint.key();
  auto epIt = nodeIdByEndpoint_.find(key);
  if (epIt != nodeIdByEndpoint_.end()) {
    auto nodeIt = nodesById_.find(epIt->second);
    if (nodeIt != nodesById_.end()) {
      nodeIt->second.label = label;
      nodeIt->second.lastSeenUs = nowUs;
      return {nodeIt->second, false};
    }
  }

  ConnectedNode node;
  node.nodeId = nextNodeId_++;
  node.label = label;
  node.endpoint = endpoint;
  node.joinedAtUs = nowUs;
  node.lastSeenUs = nowUs;
  node.heartbeatCount = 0;

  nodeIdByEndpoint_[key] = node.nodeId;
  nodesById_[node.nodeId] = node;
  return {node, true};
}

std::optional<ConnectedNode> NodeRegistry::recordHeartbeat(uint32_t nodeId,
                                                           const UdpEndpoint& endpoint,
                                                           int64_t nowUs) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = nodesById_.find(nodeId);
  if (it == nodesById_.end() || !(it->second.endpoint == endpoint)) {
    return std::nullopt;
  }
  it->second.lastSeenUs = nowUs;
  it->second.heartbeatCount += 1;
  return it->second;
}

std::optional<ConnectedNode> NodeRegistry::unregister(uint32_t nodeId,
                                                      const UdpEndpoint& endpoint) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = nodesById_.find(nodeId);
  if (it == nodesById_.end() || !(it->second.endpoint == endpoint)) {
    return std::nullopt;
  }
  ConnectedNode removed = it->second;
  nodeIdByEndpoint_.erase(removed.endpoint.key());
  nodesById_.erase(it);
  return removed;
}

std::vector<ConnectedNode> NodeRegistry::evictExpired(int64_t nowUs) {
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<ConnectedNode> evicted;
  for (auto it = nodesById_.begin(); it != nodesById_.end();) {
    if (nowUs - it->second.lastSeenUs > timeoutUs_) {
      evicted.push_back(it->second);
      nodeIdByEndpoint_.erase(it->second.endpoint.key());
      it = nodesById_.erase(it);
    } else {
      ++it;
    }
  }
  return evicted;
}

bool NodeRegistry::updateConfig(uint32_t nodeId, const SyncDeviceConfigPayload& config) {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = nodesById_.find(nodeId);
  if (it == nodesById_.end()) {
    return false;
  }
  it->second.config = config;
  return true;
}

std::optional<ConnectedNode> NodeRegistry::getNode(uint32_t nodeId) const {
  std::lock_guard<std::mutex> lock(mutex_);
  auto it = nodesById_.find(nodeId);
  if (it == nodesById_.end()) {
    return std::nullopt;
  }
  return it->second;
}

std::vector<ConnectedNode> NodeRegistry::allNodes() const {
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<ConnectedNode> out;
  out.reserve(nodesById_.size());
  for (const auto& kv : nodesById_) {
    out.push_back(kv.second);
  }
  std::sort(out.begin(), out.end(), [](const ConnectedNode& a, const ConnectedNode& b) {
    return a.nodeId < b.nodeId;
  });
  return out;
}

size_t NodeRegistry::count() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return nodesById_.size();
}

} // namespace sync_win
