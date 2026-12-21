import CSyncProtocol
import Darwin
import Foundation

public enum HostEvent: Sendable {
  case nodeRegistered(RegisteredNode, isNew: Bool)
  case nodeHeartbeat(RegisteredNode)
  case nodeUnregistered(RegisteredNode)
  case nodeTimedOut(RegisteredNode)
  case malformedPacket(UdpEndpoint, String)
}

public enum UdpServerError: Error {
  case socketCreateFailed(Int32)
  case bindFailed(Int32)
  case getsocknameFailed(Int32)
}

/// Non-blocking POSIX UDP Unicast server managing client registration and heartbeats.
public final class UdpHostServer: @unchecked Sendable {
  private let requestedPort: UInt16
  public private(set) var boundPort: UInt16 = 0
  public let registry: NodeRegistry

  private var socketFd: Int32 = -1
  private var readSource: DispatchSourceRead?
  private var evictionTimer: DispatchSourceTimer?
  private var toneSeq: UInt32 = 1
  private var configSeq: UInt32 = 1
  private let hostDisplayName: String
  private let stateLock = NSLock()
  private var liveStreamingActive = false
  private let ioQueue = DispatchQueue(label: "synctheater.udp.host", qos: .userInteractive)
  private let onEvent: (@Sendable (HostEvent) -> Void)?

  public init(
    port: UInt16 = UInt16(SYNC_DEFAULT_PORT),
    hostDisplayName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
    registry: NodeRegistry = NodeRegistry(),
    onEvent: (@Sendable (HostEvent) -> Void)? = nil
  ) {
    self.requestedPort = port
    let cleanName = hostDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.hostDisplayName = cleanName.isEmpty ? "SyncTheater Mac" : cleanName
    self.registry = registry
    self.onEvent = onEvent
  }

  public func setLiveStreaming(_ active: Bool) {
    stateLock.lock()
    liveStreamingActive = active
    stateLock.unlock()
  }

  public var isLiveStreaming: Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    return liveStreamingActive
  }

  public func start() throws {
    guard socketFd == -1 else { return }

    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else {
      throw UdpServerError.socketCreateFailed(errno)
    }

    var reuse: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

    var tos: Int32 = 0xB8 // DSCP EF / IPTOS_LOWDELAY
    setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, socklen_t(MemoryLayout<Int32>.size))

    let flags = fcntl(fd, F_GETFL, 0)
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = requestedPort.bigEndian
    addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

    let bindResult = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
        bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      let err = errno
      close(fd)
      throw UdpServerError.bindFailed(err)
    }

    var boundAddr = sockaddr_in()
    var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
        getsockname(fd, saPtr, &boundLen)
      }
    }
    guard nameRes == 0 else {
      let err = errno
      close(fd)
      throw UdpServerError.getsocknameFailed(err)
    }

    self.socketFd = fd
    self.boundPort = UInt16(bigEndian: boundAddr.sin_port)

    let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
    reader.setEventHandler { [weak self] in
      self?.drainSocket()
    }
    reader.resume()
    self.readSource = reader

    let timer = DispatchSource.makeTimerSource(queue: ioQueue)
    timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
    timer.setEventHandler { [weak self] in
      self?.sweepExpiredNodes()
    }
    timer.resume()
    self.evictionTimer = timer
  }

  public func stop() {
    ioQueue.sync {
      evictionTimer?.cancel()
      evictionTimer = nil
      readSource?.cancel()
      readSource = nil
      if socketFd >= 0 {
        close(socketFd)
        socketFd = -1
      }
    }
  }

  @discardableResult
  public func broadcastOpusFrame(
    opusData: Data,
    targetPlayTimeUs: Int64,
    seq: UInt32
  ) -> Int {
    let nodes = registry.allNodes()
    guard !nodes.isEmpty else { return 0 }

    var sentCount = 0
    for node in nodes {
      let packet = SyncPacket(
        packetType: .audioOpus,
        flags: UInt16(SYNC_FLAG_STEREO.rawValue),
        nodeId: node.nodeId,
        seq: seq,
        timestampUs: targetPlayTimeUs,
        meta: 10, // 10ms frame duration
        payload: opusData
      )
      if sendPacket(packet, to: node.endpoint) {
        sentCount += 1
      }
    }
    return sentCount
  }

  @discardableResult
  public func broadcastTestTone(
    leadTimeUs: Int64 = 300_000,
    frequencyHz: UInt16 = 880,
    durationMs: UInt16 = 250
  ) -> (targetPlayTimeUs: Int64, nodeCount: Int) {
    let targetPlayTimeUs = MonotonicClock.nowUs() + leadTimeUs
    let payload = PacketCodec.encodeTestTone(
      TestToneData(frequencyHz: frequencyHz, durationMs: durationMs)
    )
    let nodes = registry.allNodes()
    let seq = toneSeq
    toneSeq &+= 1

    for node in nodes {
      let packet = SyncPacket(
        packetType: .testTone,
        nodeId: node.nodeId,
        seq: seq,
        timestampUs: targetPlayTimeUs,
        payload: payload
      )
      sendPacket(packet, to: node.endpoint)
    }
    return (targetPlayTimeUs, nodes.count)
  }

  @discardableResult
  public func sendDeviceConfig(to nodeId: UInt32) -> RegisteredNode? {
    guard let node = registry.node(forNodeId: nodeId) else {
      return nil
    }
    sendDeviceConfig(for: node)
    return node
  }

  private func sendDeviceConfig(for node: RegisteredNode, timestampUs: Int64 = MonotonicClock.nowUs()) {
    let seq = configSeq
    configSeq &+= 1
    let packet = SyncPacket(
      packetType: .deviceConfig,
      nodeId: node.nodeId,
      seq: seq,
      timestampUs: timestampUs,
      payload: PacketCodec.encodeDeviceConfig(node.config)
    )
    sendPacket(packet, to: node.endpoint)
  }

  @discardableResult
  public func sendPacket(_ packet: SyncPacket, to endpoint: UdpEndpoint) -> Bool {
    guard socketFd >= 0 else { return false }
    guard let data = try? PacketCodec.encode(packet) else { return false }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = endpoint.port.bigEndian
    guard inet_pton(AF_INET, endpoint.ip, &addr.sin_addr) == 1 else {
      return false
    }

    let sent = data.withUnsafeBytes { rawBuf in
      withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
          sendto(
            socketFd,
            rawBuf.baseAddress,
            rawBuf.count,
            0,
            saPtr,
            socklen_t(MemoryLayout<sockaddr_in>.size)
          )
        }
      }
    }
    return sent == data.count
  }

  private func drainSocket() {
    var buffer = [UInt8](repeating: 0, count: 2048)

    while true {
      var senderAddr = sockaddr_in()
      var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)

      let received = buffer.withUnsafeMutableBytes { rawBuf in
        withUnsafeMutablePointer(to: &senderAddr) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
            recvfrom(socketFd, rawBuf.baseAddress, rawBuf.count, 0, saPtr, &senderLen)
          }
        }
      }

      if received < 0 {
        if errno == EAGAIN || errno == EWOULDBLOCK {
          break
        }
        break
      }

      let endpoint = extractEndpoint(from: senderAddr)
      let packetData = Data(buffer[0 ..< received])
      handleDatagram(packetData, from: endpoint)
    }
  }

  private func handleDatagram(_ data: Data, from endpoint: UdpEndpoint) {
    let nowUs = MonotonicClock.nowUs()
    let packet: SyncPacket
    do {
      packet = try PacketCodec.decode(data)
    } catch {
      onEvent?(.malformedPacket(endpoint, "\(error)"))
      return
    }

    switch packet.packetType {
    case .register:
      let rawLabel = String(data: packet.payload, encoding: .utf8) ?? ""
      let (node, isNew) = registry.register(
        endpoint: endpoint,
        label: rawLabel,
        nowUs: nowUs
      )
      let ackPayload = PacketCodec.encodeRegisterAck(
        RegisterAckData(assignedNodeId: node.nodeId)
      )
      let ackPacket = SyncPacket(
        packetType: .registerAck,
        nodeId: node.nodeId,
        seq: packet.seq,
        timestampUs: nowUs,
        payload: ackPayload
      )
      sendPacket(ackPacket, to: endpoint)
      sendDeviceConfig(for: node, timestampUs: nowUs)
      onEvent?(.nodeRegistered(node, isNew: isNew))

    case .heartbeat:
      if let node = registry.recordHeartbeat(
        endpoint: endpoint,
        nodeId: packet.nodeId,
        nowUs: nowUs
      ) {
        let ack = SyncPacket(
          packetType: .heartbeatAck,
          nodeId: node.nodeId,
          seq: packet.seq,
          timestampUs: nowUs
        )
        sendPacket(ack, to: endpoint)
        sendDeviceConfig(for: node, timestampUs: nowUs)
        onEvent?(.nodeHeartbeat(node))
      } else {
        let unreg = SyncPacket(
          packetType: .unregister,
          nodeId: packet.nodeId,
          seq: packet.seq,
          timestampUs: nowUs
        )
        sendPacket(unreg, to: endpoint)
      }

    case .unregister:
      if let removed = registry.unregister(endpoint: endpoint, nodeId: packet.nodeId) {
        onEvent?(.nodeUnregistered(removed))
      }

    case .discover:
      let nodeCount = UInt8(min(255, registry.allNodes().count))
      let ackPayload = PacketCodec.encodeDiscoverAck(
        DiscoverAckData(
          hostPort: boundPort,
          isStreaming: isLiveStreaming,
          nodeCount: nodeCount,
          hostName: hostDisplayName
        )
      )
      let reply = SyncPacket(
        packetType: .discoverAck,
        nodeId: 0,
        seq: packet.seq,
        timestampUs: nowUs,
        meta: UInt16(SYNC_PLATFORM_MACOS.rawValue),
        payload: ackPayload
      )
      sendPacket(reply, to: endpoint)

    case .syncPing:
      _ = registry.recordHeartbeat(endpoint: endpoint, nodeId: packet.nodeId, nowUs: nowUs)
      let pongPayload = PacketCodec.encodeSyncPong(
        SyncPongData(
          serverReceiveUs: nowUs,
          serverSendUs: MonotonicClock.nowUs()
        )
      )
      let pong = SyncPacket(
        packetType: .syncPong,
        nodeId: packet.nodeId,
        seq: packet.seq,
        timestampUs: packet.timestampUs,
        payload: pongPayload
      )
      sendPacket(pong, to: endpoint)

    default:
      break
    }
  }

  private func sweepExpiredNodes() {
    let nowUs = MonotonicClock.nowUs()
    let evicted = registry.evictExpired(nowUs: nowUs)
    for node in evicted {
      onEvent?(.nodeTimedOut(node))
    }
  }

  private func extractEndpoint(from addr: sockaddr_in) -> UdpEndpoint {
    var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    var inAddr = addr.sin_addr
    inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(ipBuf.count))
    let ip = String(
      decoding: ipBuf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)),
      as: UTF8.self
    )
    let port = UInt16(bigEndian: addr.sin_port)
    return UdpEndpoint(ip: ip, port: port)
  }
}
