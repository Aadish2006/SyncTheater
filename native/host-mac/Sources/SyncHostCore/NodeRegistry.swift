import CSyncProtocol
import Foundation

public struct UdpEndpoint: Hashable, Sendable {
  public let ip: String
  public let port: UInt16

  public init(ip: String, port: UInt16) {
    self.ip = ip
    self.port = port
  }

  public var description: String {
    "\(ip):\(port)"
  }
}

public struct RegisteredNode: Sendable, Equatable {
  public let nodeId: UInt32
  public var label: String
  public let endpoint: UdpEndpoint
  public let registeredAtUs: Int64
  public var lastSeenUs: Int64
  public var heartbeatCount: UInt64
  public var config: DeviceConfigData = DeviceConfigData()
}

/// Thread-safe registry of UDP Unicast guest endpoints and heartbeat liveness.
public final class NodeRegistry: @unchecked Sendable {
  private let lock = NSLock()
  private var nextNodeId: UInt32 = 1
  private var nodesByEndpoint: [UdpEndpoint: RegisteredNode] = [:]
  public let heartbeatTimeoutUs: Int64

  public init(heartbeatTimeoutMs: UInt32 = SYNC_HEARTBEAT_TIMEOUT_MS) {
    self.heartbeatTimeoutUs = Int64(heartbeatTimeoutMs) * 1_000
  }

  public func register(
    endpoint: UdpEndpoint,
    label: String,
    nowUs: Int64
  ) -> (node: RegisteredNode, isNew: Bool) {
    lock.lock()
    defer { lock.unlock() }

    let sanitizedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
    if var existing = nodesByEndpoint[endpoint] {
      if !sanitizedLabel.isEmpty {
        existing.label = sanitizedLabel
      }
      existing.lastSeenUs = nowUs
      nodesByEndpoint[endpoint] = existing
      return (existing, false)
    }

    let assignedId = nextNodeId
    nextNodeId += 1

    let displayLabel = sanitizedLabel.isEmpty ? "Android Node \(assignedId)" : sanitizedLabel
    let node = RegisteredNode(
      nodeId: assignedId,
      label: displayLabel,
      endpoint: endpoint,
      registeredAtUs: nowUs,
      lastSeenUs: nowUs,
      heartbeatCount: 0
    )
    nodesByEndpoint[endpoint] = node
    return (node, true)
  }

  public func recordHeartbeat(
    endpoint: UdpEndpoint,
    nodeId: UInt32,
    nowUs: Int64
  ) -> RegisteredNode? {
    lock.lock()
    defer { lock.unlock() }

    guard var existing = nodesByEndpoint[endpoint] else {
      return nil
    }
    if nodeId != 0 && existing.nodeId != nodeId {
      return nil
    }

    existing.lastSeenUs = nowUs
    existing.heartbeatCount += 1
    nodesByEndpoint[endpoint] = existing
    return existing
  }

  public func unregister(endpoint: UdpEndpoint, nodeId: UInt32) -> RegisteredNode? {
    lock.lock()
    defer { lock.unlock() }

    guard let existing = nodesByEndpoint[endpoint] else {
      return nil
    }
    if nodeId != 0 && existing.nodeId != nodeId {
      return nil
    }
    nodesByEndpoint.removeValue(forKey: endpoint)
    return existing
  }

  public func evictExpired(nowUs: Int64) -> [RegisteredNode] {
    lock.lock()
    defer { lock.unlock() }

    var evicted: [RegisteredNode] = []
    for (endpoint, node) in nodesByEndpoint {
      if (nowUs - node.lastSeenUs) > heartbeatTimeoutUs {
        nodesByEndpoint.removeValue(forKey: endpoint)
        evicted.append(node)
      }
    }
    return evicted.sorted { $0.nodeId < $1.nodeId }
  }

  public func allNodes() -> [RegisteredNode] {
    lock.lock()
    defer { lock.unlock() }
    return nodesByEndpoint.values.sorted { $0.nodeId < $1.nodeId }
  }

  public func node(forNodeId nodeId: UInt32) -> RegisteredNode? {
    lock.lock()
    defer { lock.unlock() }
    return nodesByEndpoint.values.first { $0.nodeId == nodeId }
  }

  @discardableResult
  public func updateConfig(
    nodeId: UInt32,
    _ mutate: (inout DeviceConfigData) -> Void
  ) -> RegisteredNode? {
    lock.lock()
    defer { lock.unlock() }
    guard let match = nodesByEndpoint.first(where: { $0.value.nodeId == nodeId }) else {
      return nil
    }
    var updated = match.value
    mutate(&updated.config)
    nodesByEndpoint[match.key] = updated
    return updated
  }
}
