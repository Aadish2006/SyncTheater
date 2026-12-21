import CSyncProtocol
import Darwin
import Foundation

public enum HostPlatform: UInt16, Sendable, Equatable {
  case unknown = 0
  case macOS = 1
  case android = 2
  case windows = 3

  public var displayName: String {
    switch self {
    case .macOS: return "macOS"
    case .android: return "Android"
    case .windows: return "Windows"
    case .unknown: return "SyncTheater"
    }
  }
}

public struct DiscoveredSyncHost: Sendable, Equatable, Identifiable {
  public var id: String { "\(hostIp):\(port)" }
  public let hostIp: String
  public let port: UInt16
  public let hostName: String
  public let isStreaming: Bool
  public let nodeCount: Int
  public let platform: HostPlatform
}

public struct SpeakerClientTelemetry: Sendable, Equatable {
  public var isRunning: Bool = false
  public var connectionState: String = "idle"
  public var hostIp: String = ""
  public var port: UInt16 = UInt16(SYNC_DEFAULT_PORT)
  public var hostName: String = ""
  public var nodeId: UInt32 = 0
  public var heartbeatAcks: UInt64 = 0
  public var medianRttMs: Double = 0
  public var clockOffsetMs: Double = 0
  public var driftMs: Double = 0
  public var config: DeviceConfigData = DeviceConfigData()
  public var manualOffsetMs: Int = 0
  public var opusFramesReceived: UInt64 = 0
  public var playedFrames: UInt64 = 0
  public var lateDrops: UInt64 = 0
  public var rmsLevel: Float = 0
  public var localMuted: Bool = false

  public init(
    isRunning: Bool = false,
    connectionState: String = "idle",
    hostIp: String = "",
    port: UInt16 = UInt16(SYNC_DEFAULT_PORT),
    hostName: String = "",
    nodeId: UInt32 = 0,
    heartbeatAcks: UInt64 = 0,
    medianRttMs: Double = 0,
    clockOffsetMs: Double = 0,
    driftMs: Double = 0,
    config: DeviceConfigData = DeviceConfigData(),
    manualOffsetMs: Int = 0,
    opusFramesReceived: UInt64 = 0,
    playedFrames: UInt64 = 0,
    lateDrops: UInt64 = 0,
    rmsLevel: Float = 0,
    localMuted: Bool = false
  ) {
    self.isRunning = isRunning
    self.connectionState = connectionState
    self.hostIp = hostIp
    self.port = port
    self.hostName = hostName
    self.nodeId = nodeId
    self.heartbeatAcks = heartbeatAcks
    self.medianRttMs = medianRttMs
    self.clockOffsetMs = clockOffsetMs
    self.driftMs = driftMs
    self.config = config
    self.manualOffsetMs = manualOffsetMs
    self.opusFramesReceived = opusFramesReceived
    self.playedFrames = playedFrames
    self.lateDrops = lateDrops
    self.rmsLevel = rmsLevel
    self.localMuted = localMuted
  }
}

/// UDP Unicast speaker client allowing macOS to join any SyncTheater Host
/// (macOS, Android, or Windows) as a synchronized room speaker.
public final class UdpSpeakerClient: @unchecked Sendable {
  private static let syncBurstSize = 15
  private static let pingIntervalUs: Int64 = 30_000
  private static let backgroundSyncIntervalUs: Int64 = 8_000_000

  private let player: HostTonePlayer
  private let decoder: OpusStreamDecoder
  private let lock = NSLock()

  private var socketFd: Int32 = -1
  private var destAddr = sockaddr_in()
  private var hostIp: String = ""
  private var hostPort: UInt16 = UInt16(SYNC_DEFAULT_PORT)
  private var hostName: String = ""
  private var label: String = "Mac Speaker"
  private var running = false
  private var workerThread: Thread?

  private var nodeId: UInt32 = 0
  private var seq: UInt32 = 1
  private var clockOffsetUs: Int64 = 0
  private var isSynced = false
  private var hasFullSyncBurst = false
  private var lastMedianRttMs: Double = 0
  private var opusFramesReceived: UInt64 = 0
  private var hasOpusSeq = false
  private var expectedOpusSeq: UInt32 = 0
  private var reorderBuffer: [UInt32: (packet: SyncPacket, rxNowUs: Int64)] = [:]
  private var manualOffsetMs: Int = 0
  private var localMuted: Bool = false
  private var currentConfig = DeviceConfigData()
  private var onTelemetry: (@Sendable (SpeakerClientTelemetry) -> Void)?

  public init(player: HostTonePlayer, onTelemetry: (@Sendable (SpeakerClientTelemetry) -> Void)? = nil) throws {
    self.player = player
    self.decoder = try OpusStreamDecoder()
    self.onTelemetry = onTelemetry
  }

  public static func discoverHosts(
    port: UInt16 = UInt16(SYNC_DEFAULT_PORT),
    timeoutMs: Int = 450
  ) -> [DiscoveredSyncHost] {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { return [] }
    defer { close(fd) }

    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

    var tv = timeval(tv_sec: 0, tv_usec: 40_000)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    guard let probeData = try? PacketCodec.encode(
      SyncPacket(packetType: .discover, seq: 1, timestampUs: MonotonicClock.nowUs())
    ) else {
      return []
    }

    var broadcastTargets = Set<String>(["255.255.255.255"])
    var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
      defer { freeifaddrs(ifaddrPtr) }
      var cursor: UnsafeMutablePointer<ifaddrs>? = first
      while let cur = cursor {
        let flags = Int32(cur.pointee.ifa_flags)
        if (flags & IFF_UP) != 0,
           (flags & IFF_LOOPBACK) == 0,
           (flags & IFF_BROADCAST) != 0,
           let bcast = cur.pointee.ifa_dstaddr,
           bcast.pointee.sa_family == UInt8(AF_INET) {
          var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          bcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sinPtr in
            var inAddr = sinPtr.pointee.sin_addr
            if inet_ntop(AF_INET, &inAddr, &buf, socklen_t(buf.count)) != nil {
              let ip = String(decoding: buf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
              if !ip.isEmpty { broadcastTargets.insert(ip) }
            }
          }
        }
        cursor = cur.pointee.ifa_next
      }
    }

    for ip in broadcastTargets {
      var dst = sockaddr_in()
      dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      dst.sin_family = sa_family_t(AF_INET)
      dst.sin_port = port.bigEndian
      if inet_pton(AF_INET, ip, &dst.sin_addr) == 1 {
        probeData.withUnsafeBytes { raw in
          withUnsafePointer(to: &dst) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
              _ = sendto(fd, raw.baseAddress, raw.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
          }
        }
      }
    }

    let deadlineUs = MonotonicClock.nowUs() + Int64(max(100, timeoutMs)) * 1_000
    var seenKeys = Set<String>()
    var results: [DiscoveredSyncHost] = []
    var rxBuf = [UInt8](repeating: 0, count: 1024)

    while MonotonicClock.nowUs() < deadlineUs {
      var sender = sockaddr_in()
      var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
      let got = rxBuf.withUnsafeMutableBytes { raw in
        withUnsafeMutablePointer(to: &sender) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
            recvfrom(fd, raw.baseAddress, raw.count, 0, saPtr, &senderLen)
          }
        }
      }
      if got < Int(SYNC_HEADER_BYTES) + 36 { continue }

      guard let packet = try? PacketCodec.decode(Data(rxBuf[0 ..< got])),
            packet.packetType == .discoverAck,
            let ack = try? PacketCodec.decodeDiscoverAck(packet.payload) else {
        continue
      }

      var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      var inAddr = sender.sin_addr
      inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(ipBuf.count))
      let ip = String(decoding: ipBuf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
      let replyPort = ack.hostPort > 0 ? ack.hostPort : port
      let key = "\(ip):\(replyPort)"
      if seenKeys.contains(key) { continue }
      seenKeys.insert(key)

      let platform = HostPlatform(rawValue: packet.meta) ?? .unknown
      results.append(
        DiscoveredSyncHost(
          hostIp: ip,
          port: replyPort,
          hostName: ack.hostName.isEmpty ? "SyncTheater Host" : ack.hostName,
          isStreaming: ack.isStreaming,
          nodeCount: Int(ack.nodeCount),
          platform: platform
        )
      )
    }

    return results
  }

  public func start(hostIp: String, port: UInt16, label: String, hostName: String = "") -> Bool {
    stop()

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    guard inet_pton(AF_INET, hostIp, &addr.sin_addr) == 1 else {
      return false
    }

    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { return false }

    var rcvBuf: Int32 = 256 * 1024
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

    var tos: Int32 = 0xB8 // DSCP EF / IPTOS_LOWDELAY for Wi-Fi WMM audio priority
    setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, socklen_t(MemoryLayout<Int32>.size))

    var tv = timeval(tv_sec: 0, tv_usec: 5_000)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    decoder.reset()
    player.clearLiveBuffer()
    player.ensureRunning()

    let normalizedLabel = label
      .replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: "‘", with: "'")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanLabel = normalizedLabel.isEmpty ? "MacBook Speaker" : normalizedLabel

    lock.lock()
    self.socketFd = fd
    self.destAddr = addr
    self.hostIp = hostIp
    self.hostPort = port
    self.hostName = hostName.isEmpty ? hostIp : hostName
    self.label = String(cleanLabel.prefix(Int(SYNC_MAX_DEVICE_LABEL_BYTES)))
    self.nodeId = 0
    self.seq = 1
    self.clockOffsetUs = 0
    self.isSynced = false
    self.hasFullSyncBurst = false
    self.lastMedianRttMs = 0
    self.opusFramesReceived = 0
    self.hasOpusSeq = false
    self.expectedOpusSeq = 0
    self.reorderBuffer.removeAll(keepingCapacity: true)
    self.currentConfig = DeviceConfigData()
    self.running = true
    lock.unlock()

    player.setSpatialConfig(DeviceConfigData())
    player.setLiveMuted(localMuted)

    let thread = Thread { [weak self] in
      self?.runLoop()
    }
    thread.name = "synctheater.speaker.client"
    thread.qualityOfService = .userInteractive
    lock.lock()
    self.workerThread = thread
    lock.unlock()
    thread.start()
    return true
  }

  public func stop() {
    lock.lock()
    let wasRunning = running
    running = false
    let fd = socketFd
    let currentNodeId = nodeId
    let nextSeq = seq
    seq &+= 1
    lock.unlock()

    if wasRunning && fd >= 0 && currentNodeId != 0 {
      sendControl(type: .unregister, nodeId: currentNodeId, seq: nextSeq, timestampUs: MonotonicClock.nowUs())
    }

    if fd >= 0 {
      shutdown(fd, SHUT_RDWR)
      close(fd)
    }

    lock.lock()
    socketFd = -1
    nodeId = 0
    isSynced = false
    hasFullSyncBurst = false
    opusFramesReceived = 0
    hasOpusSeq = false
    reorderBuffer.removeAll(keepingCapacity: true)
    let thread = workerThread
    workerThread = nil
    lock.unlock()

    if let thread {
      while !thread.isFinished {
        usleep(5_000)
      }
    }

    player.clearLiveBuffer()
    player.setLiveMuted(false)
    player.setSpatialConfig(DeviceConfigData())
    emitTelemetry(state: "idle", heartbeatAcks: 0)
  }

  public func setManualOffsetMs(_ ms: Int) {
    lock.lock()
    manualOffsetMs = max(-250, min(250, ms))
    lock.unlock()
  }

  public func setLocalMuted(_ muted: Bool) {
    lock.lock()
    localMuted = muted
    lock.unlock()
    player.setLiveMuted(muted)
  }

  private func runLoop() {
    var hbIntervalMs = Int64(SYNC_HEARTBEAT_INTERVAL_MS)
    var hbAcks: UInt64 = 0
    var lastRegOrHbTxUs: Int64 = 0
    var lastServerPacketUs = MonotonicClock.nowUs()
    var lastAudioRxUs: Int64 = 0
    var lastUiNotifyUs: Int64 = 0
    var lastBurstStartUs: Int64 = 0
    var lastPingTxUs: Int64 = 0
    var pingsRemaining = 0
    var reconnecting = false
    var syncSamples: [(rttUs: Int64, offsetUs: Int64)] = []
    var rxBuf = [UInt8](repeating: 0, count: 1500)

    emitTelemetry(state: "registering", heartbeatAcks: 0)

    while true {
      lock.lock()
      let isActive = running
      let fd = socketFd
      let curNodeId = nodeId
      let curLabel = label
      lock.unlock()
      if !isActive || fd < 0 { break }

      let nowUs = MonotonicClock.nowUs()

      if curNodeId == 0 {
        let retryUs: Int64 = reconnecting ? 1_000_000 : 500_000
        if nowUs - lastRegOrHbTxUs >= retryUs {
          let s = nextSeq()
          sendControl(type: .register, nodeId: 0, seq: s, payload: Data(curLabel.utf8), timestampUs: nowUs)
          lastRegOrHbTxUs = nowUs
        }
      } else {
        if nowUs - lastServerPacketUs > 7_000_000 {
          lock.lock()
          nodeId = 0
          isSynced = false
          hasFullSyncBurst = false
          hasOpusSeq = false
          reorderBuffer.removeAll(keepingCapacity: true)
          lock.unlock()
          hbAcks = 0
          lastBurstStartUs = 0
          lastPingTxUs = 0
          pingsRemaining = 0
          syncSamples.removeAll(keepingCapacity: true)
          reconnecting = true
          decoder.reset()
          player.clearLiveBuffer()
          emitTelemetry(state: "reconnecting", heartbeatAcks: 0)
          continue
        }

        let effectiveHbUs = min(1_500_000, hbIntervalMs * 1_000)
        if nowUs - lastRegOrHbTxUs >= effectiveHbUs {
          sendControl(type: .heartbeat, nodeId: curNodeId, seq: nextSeq(), timestampUs: nowUs)
          lastRegOrHbTxUs = nowUs
        }

        let retryBurstAfterUs: Int64 = isSynced ? Self.backgroundSyncIntervalUs : 1_500_000
        if pingsRemaining == 0 && syncSamples.isEmpty &&
           (lastBurstStartUs == 0 || nowUs - lastBurstStartUs >= retryBurstAfterUs) {
          pingsRemaining = Self.syncBurstSize
          lastBurstStartUs = nowUs
          syncSamples.removeAll(keepingCapacity: true)
        }

        if pingsRemaining > 0 && nowUs - lastPingTxUs >= Self.pingIntervalUs {
          sendControl(type: .syncPing, nodeId: curNodeId, seq: nextSeq(), timestampUs: nowUs)
          lastPingTxUs = nowUs
          pingsRemaining -= 1
        }

        if pingsRemaining == 0 && !syncSamples.isEmpty && (nowUs - lastBurstStartUs) >= 550_000 {
          finalizeSyncBurst(&syncSamples)
          let activeAudio = lastAudioRxUs > 0 && (nowUs - lastAudioRxUs) < 1_200_000
          emitTelemetry(state: activeAudio ? "streaming" : "synced", heartbeatAcks: hbAcks)
        }

        if isSynced && (nowUs - lastUiNotifyUs) >= 150_000 {
          let activeAudio = lastAudioRxUs > 0 && (nowUs - lastAudioRxUs) < 1_200_000
          emitTelemetry(state: activeAudio ? "streaming" : "synced", heartbeatAcks: hbAcks)
          lastUiNotifyUs = nowUs
        }
      }

      var recvFlags: Int32 = 0
      while true {
        lock.lock()
        let stillRunning = running
        let curFd = socketFd
        lock.unlock()
        if !stillRunning || curFd < 0 { break }

        let got = rxBuf.withUnsafeMutableBytes { raw in
          recv(curFd, raw.baseAddress, raw.count, recvFlags)
        }
        if got < Int(SYNC_HEADER_BYTES) { break }
        recvFlags = MSG_DONTWAIT

        guard let packet = try? PacketCodec.decode(Data(rxBuf[0 ..< got])) else {
          continue
        }

        switch packet.packetType {
        case .registerAck:
          if let ack = try? PacketCodec.decodeRegisterAck(packet.payload) {
            lock.lock()
            nodeId = ack.assignedNodeId
            lock.unlock()
            reconnecting = false
            hbIntervalMs = Int64(ack.heartbeatIntervalMs > 0 ? ack.heartbeatIntervalMs : UInt16(SYNC_HEARTBEAT_INTERVAL_MS))
            lastRegOrHbTxUs = nowUs
            lastServerPacketUs = MonotonicClock.nowUs()
            emitTelemetry(state: "connected", heartbeatAcks: hbAcks)
          }

        case .heartbeatAck:
          if curNodeId != 0 {
            let ackNowUs = MonotonicClock.nowUs()
            lastServerPacketUs = ackNowUs
            hbAcks += 1
            let activeAudio = lastAudioRxUs > 0 && (ackNowUs - lastAudioRxUs) < 1_200_000
            let nextState = activeAudio ? "streaming" : (isSynced ? "connected" : "syncing")
            emitTelemetry(state: nextState, heartbeatAcks: hbAcks)
          }

        case .unregister:
          if curNodeId != 0 {
            lock.lock()
            nodeId = 0
            hasOpusSeq = false
            reorderBuffer.removeAll(keepingCapacity: true)
            lock.unlock()
            hbAcks = 0
            lastBurstStartUs = 0
            lastPingTxUs = 0
            pingsRemaining = 0
            syncSamples.removeAll(keepingCapacity: true)
            reconnecting = true
            decoder.reset()
            player.clearLiveBuffer()
            emitTelemetry(state: "reconnecting", heartbeatAcks: 0)
          }

        case .syncPong:
          if let pong = try? PacketCodec.decodeSyncPong(packet.payload) {
            let clientRxUs = MonotonicClock.nowUs()
            lastServerPacketUs = clientRxUs
            let rttUs = max(0, clientRxUs - packet.timestampUs)
            let offsetUs = ((pong.serverReceiveUs - packet.timestampUs) + (pong.serverSendUs - clientRxUs)) / 2
            syncSamples.append((rttUs, offsetUs))
            if !isSynced {
              clockOffsetUs = offsetUs
              lastMedianRttMs = Double(rttUs) / 1000.0
              isSynced = true
            }
            if syncSamples.count >= Self.syncBurstSize {
              finalizeSyncBurst(&syncSamples)
              let activeAudio = lastAudioRxUs > 0 && (clientRxUs - lastAudioRxUs) < 1_200_000
              emitTelemetry(state: activeAudio ? "streaming" : "synced", heartbeatAcks: hbAcks)
            }
          }

        case .testTone:
          if isSynced, let tone = try? PacketCodec.decodeTestTone(packet.payload) {
            lastServerPacketUs = MonotonicClock.nowUs()
            let totalOffUs = totalCalibrationOffsetUs()
            let targetLocalUs = packet.timestampUs - clockOffsetUs + totalOffUs
            let hostPlayTimeUs = MonotonicClock.nowUs() + max(0, targetLocalUs - MonotonicClock.nowUs())
            player.schedulePulse(targetPlayTimeUs: hostPlayTimeUs, frequencyHz: tone.frequencyHz, durationMs: tone.durationMs)
          }

        case .deviceConfig:
          if let cfg = try? PacketCodec.decodeDeviceConfig(packet.payload) {
            lastServerPacketUs = MonotonicClock.nowUs()
            lock.lock()
            currentConfig = cfg
            lock.unlock()
            player.setSpatialConfig(cfg)
            emitTelemetry(state: isSynced ? "configured" : "connected", heartbeatAcks: hbAcks)
          }

        case .audioOpus:
          if isSynced && !packet.payload.isEmpty {
            let rxNowUs = MonotonicClock.nowUs()
            lastServerPacketUs = rxNowUs
            lastAudioRxUs = rxNowUs
            handleAudioOpus(packet: packet, rxNowUs: rxNowUs)
            opusFramesReceived += 1
            if opusFramesReceived == 1 || (rxNowUs - lastUiNotifyUs) >= 150_000 {
              lastUiNotifyUs = rxNowUs
              emitTelemetry(state: "streaming", heartbeatAcks: hbAcks)
            }
          }

        default:
          break
        }
      }
    }

    emitTelemetry(state: "disconnected", heartbeatAcks: hbAcks)
  }

  private func handleAudioOpus(packet: SyncPacket, rxNowUs: Int64) {
    if !hasOpusSeq {
      hasOpusSeq = true
      expectedOpusSeq = packet.seq
    }

    // If host reset sequence (e.g. stopped and started new track/capture), re-anchor cleanly
    if packet.seq < expectedOpusSeq && (expectedOpusSeq &- packet.seq) > 50 {
      reorderBuffer.removeAll(keepingCapacity: true)
      decoder.reset()
      expectedOpusSeq = packet.seq
    }

    // Drop duplicate or stale out-of-order packets already passed
    if packet.seq < expectedOpusSeq {
      return
    }

    if packet.seq == expectedOpusSeq {
      decodeAndEnqueue(packet: packet, rxNowUs: rxNowUs)
      expectedOpusSeq &+= 1
      while let next = reorderBuffer.removeValue(forKey: expectedOpusSeq) {
        decodeAndEnqueue(packet: next.packet, rxNowUs: next.rxNowUs)
        expectedOpusSeq &+= 1
      }
      return
    }

    // Out-of-order future packet: buffer up to 3 frames (30 ms) to allow late packets to arrive cleanly
    reorderBuffer[packet.seq] = (packet, rxNowUs)
    while expectedOpusSeq < packet.seq &&
          (reorderBuffer.count > 3 || (Int64(packet.seq) - Int64(expectedOpusSeq)) > 3) {
      let gap = Int64(packet.seq) - Int64(expectedOpusSeq)
      let nextSeq = expectedOpusSeq &+ 1
      let nextPacket = (nextSeq == packet.seq) ? packet : reorderBuffer[nextSeq]?.packet
      let recoveredPcm: [Float]? = if let recoverySource = nextPacket {
        decoder.decodeFec(nextPacketBytes: recoverySource.payload, frameCount: 480)
          ?? decoder.concealLoss(frameCount: 480)
      } else {
        decoder.concealLoss(frameCount: 480)
      }
      if let pcm = recoveredPcm {
        let calUs = totalCalibrationOffsetUs()
        let plcHostTarget = packet.timestampUs - gap * 10_000
        let localDelayUs = (plcHostTarget - clockOffsetUs + calUs) - MonotonicClock.nowUs()
        player.enqueueLiveFrame(
          interleavedStereo48k: pcm,
          targetPlayTimeUs: MonotonicClock.nowUs() + localDelayUs,
          subtractOutputLatency: true
        )
      }
      expectedOpusSeq &+= 1
      while let next = reorderBuffer.removeValue(forKey: expectedOpusSeq) {
        decodeAndEnqueue(packet: next.packet, rxNowUs: next.rxNowUs)
        expectedOpusSeq &+= 1
      }
    }
  }

  private func decodeAndEnqueue(packet: SyncPacket, rxNowUs: Int64) {
    let calUs = totalCalibrationOffsetUs()
    if let pcm = decoder.decodePacket(packet.payload) {
      let localTargetUs = packet.timestampUs - clockOffsetUs + calUs
      _ = rxNowUs
      player.enqueueLiveFrame(
        interleavedStereo48k: pcm,
        targetPlayTimeUs: localTargetUs,
        subtractOutputLatency: true
      )
    }
  }

  private func totalCalibrationOffsetUs() -> Int64 {
    lock.lock()
    let srvMs = Int64(currentConfig.latencyOffsetMs)
    let manMs = Int64(manualOffsetMs)
    lock.unlock()
    return (srvMs + manMs) * 1_000
  }

  private func finalizeSyncBurst(_ samples: inout [(rttUs: Int64, offsetUs: Int64)]) {
    guard !samples.isEmpty else { return }
    samples.sort { $0.rttUs < $1.rttUs }
    let keepCount = max(1, (samples.count * 7) / 10)
    let keptOffsets = samples[0 ..< keepCount].map(\.offsetUs).sorted()
    let newOffsetUs = keptOffsets[keptOffsets.count / 2]

    if hasFullSyncBurst {
      let delta = newOffsetUs - clockOffsetUs
      if abs(delta) < 30_000 {
        clockOffsetUs += delta / 5
      } else {
        clockOffsetUs = newOffsetUs
      }
    } else {
      clockOffsetUs = newOffsetUs
      hasFullSyncBurst = true
    }
    lastMedianRttMs = Double(samples[keepCount / 2].rttUs) / 1000.0
    isSynced = true
    samples.removeAll(keepingCapacity: true)
  }

  private func nextSeq() -> UInt32 {
    lock.lock()
    let s = seq
    seq &+= 1
    lock.unlock()
    return s
  }

  private func sendControl(
    type: PacketType,
    nodeId: UInt32,
    seq: UInt32,
    payload: Data = Data(),
    timestampUs: Int64
  ) {
    lock.lock()
    let fd = socketFd
    var addr = destAddr
    lock.unlock()
    guard fd >= 0,
          let bytes = try? PacketCodec.encode(
            SyncPacket(packetType: type, nodeId: nodeId, seq: seq, timestampUs: timestampUs, payload: payload)
          ) else {
      return
    }

    _ = bytes.withUnsafeBytes { raw in
      withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
          sendto(fd, raw.baseAddress, raw.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
    }
  }

  private func emitTelemetry(state: String, heartbeatAcks: UInt64) {
    lock.lock()
    let snap = SpeakerClientTelemetry(
      isRunning: running && state != "disconnected" && state != "idle",
      connectionState: state,
      hostIp: hostIp,
      port: hostPort,
      hostName: hostName,
      nodeId: nodeId,
      heartbeatAcks: heartbeatAcks,
      medianRttMs: lastMedianRttMs,
      clockOffsetMs: Double(clockOffsetUs) / 1000.0,
      driftMs: player.currentDriftMs(),
      config: currentConfig,
      manualOffsetMs: manualOffsetMs,
      opusFramesReceived: opusFramesReceived,
      playedFrames: player.currentPlayedFrames(),
      lateDrops: player.currentLateDrops(),
      rmsLevel: player.currentRmsLevel(),
      localMuted: localMuted
    )
    lock.unlock()
    onTelemetry?(snap)
  }
}
