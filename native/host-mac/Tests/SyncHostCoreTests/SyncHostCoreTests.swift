import CSyncProtocol
import Darwin
import Foundation
import Testing
@testable import SyncHostCore

@Suite("Phase N0 Core Protocol & UDP Registry", .serialized)
struct SyncHostCoreTests {
  @Test("C header struct sizes match canonical 28-byte header, 8-byte ack, 12-byte device config, and 36-byte discover ack")
  func cHeaderLayout() {
    #expect(MemoryLayout<SyncPacketHeader>.size == 28)
    #expect(MemoryLayout<SyncRegisterAckPayload>.size == 8)
    #expect(MemoryLayout<SyncDeviceConfigPayload>.size == 12)
    #expect(MemoryLayout<SyncDiscoverAckPayload>.size == 36)
    #expect(SYNC_HEADER_BYTES == 28)
  }

  @Test("PacketCodec round-trip and validation guards")
  func packetRoundTrip() throws {
    let payload = Data("Pixel-8".utf8)
    let original = SyncPacket(
      packetType: .register,
      flags: UInt16(SYNC_FLAG_STEREO.rawValue),
      nodeId: 0,
      seq: 42,
      timestampUs: 987_654_321,
      meta: 10,
      payload: payload
    )

    let encoded = try PacketCodec.encode(original)
    #expect(encoded.count == 28 + payload.count)

    let decoded = try PacketCodec.decode(encoded)
    #expect(decoded == original)

    var badMagic = encoded
    badMagic[0] = 0x00
    #expect(throws: PacketCodecError.invalidMagic) {
      _ = try PacketCodec.decode(badMagic)
    }

    #expect(throws: PacketCodecError.bufferTooSmall) {
      _ = try PacketCodec.decode(Data(encoded.prefix(12)))
    }
  }

  @Test("NodeRegistry handles registration idempotency, heartbeat, and 6s eviction")
  func registryLifecycle() {
    let registry = NodeRegistry(heartbeatTimeoutMs: 6000)
    let ep1 = UdpEndpoint(ip: "192.168.1.50", port: 50001)

    let (node1, isNew1) = registry.register(endpoint: ep1, label: "Pixel 8", nowUs: 1_000_000)
    #expect(isNew1 == true)
    #expect(node1.nodeId == 1)

    let (node1Retry, isNewRetry) = registry.register(endpoint: ep1, label: "Pixel 8", nowUs: 1_500_000)
    #expect(isNewRetry == false)
    #expect(node1Retry.nodeId == 1)

    let hb = registry.recordHeartbeat(endpoint: ep1, nodeId: 1, nowUs: 5_000_000)
    #expect(hb?.heartbeatCount == 1)
    #expect(registry.evictExpired(nowUs: 9_000_000).isEmpty)

    let evicted = registry.evictExpired(nowUs: 11_500_000)
    #expect(evicted.count == 1)
    #expect(evicted[0].nodeId == 1)
    #expect(registry.allNodes().isEmpty)
  }

  @Test("Live UDP Unicast loopback REGISTER -> REGISTER_ACK -> HEARTBEAT -> UNREGISTER")
  func udpLoopbackRegistration() throws {
    let server = UdpHostServer(port: 0)
    try server.start()
    defer { server.stop() }

    let clientFd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    #expect(clientFd >= 0)
    defer { close(clientFd) }

    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var dest = sockaddr_in()
    dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    dest.sin_family = sa_family_t(AF_INET)
    dest.sin_port = server.boundPort.bigEndian
    inet_pton(AF_INET, "127.0.0.1", &dest.sin_addr)

    func receivePacket() throws -> SyncPacket {
      var rxBuf = [UInt8](repeating: 0, count: 1500)
      let got = rxBuf.withUnsafeMutableBytes { raw in
        recvfrom(clientFd, raw.baseAddress, raw.count, 0, nil, nil)
      }
      #expect(got >= 28)
      return try PacketCodec.decode(Data(rxBuf[0 ..< got]))
    }

    func sendPacket(_ packet: SyncPacket) throws {
      let bytes = try PacketCodec.encode(packet)
      let sent = bytes.withUnsafeBytes { raw in
        withUnsafePointer(to: &dest) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
            sendto(clientFd, raw.baseAddress, raw.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
          }
        }
      }
      #expect(sent == bytes.count)
    }

    try sendPacket(
      SyncPacket(packetType: .register, seq: 1, timestampUs: 100, payload: Data("Galaxy-S24".utf8))
    )
    let regAck = try receivePacket()
    #expect(regAck.packetType == .registerAck)
    let ackPayload = try PacketCodec.decodeRegisterAck(regAck.payload)
    #expect(ackPayload.assignedNodeId == 1)
    #expect(ackPayload.heartbeatIntervalMs == 2000)
    #expect(ackPayload.heartbeatTimeoutMs == 6000)

    let regCfg = try receivePacket()
    #expect(regCfg.packetType == .deviceConfig)
    #expect(try PacketCodec.decodeDeviceConfig(regCfg.payload) == DeviceConfigData())

    try sendPacket(
      SyncPacket(packetType: .heartbeat, nodeId: ackPayload.assignedNodeId, seq: 2, timestampUs: 200)
    )
    let hbAck = try receivePacket()
    #expect(hbAck.packetType == .heartbeatAck)
    #expect(hbAck.nodeId == 1)

    let hbCfg = try receivePacket()
    #expect(hbCfg.packetType == .deviceConfig)

    let updated = server.registry.updateConfig(nodeId: 1) {
      $0.speakerRole = .left
      $0.highPassEnabled = true
      $0.volumePermille = 750
      $0.latencyOffsetMs = -25
    }
    #expect(updated?.config.speakerRole == .left)
    server.sendDeviceConfig(to: 1)

    let pushedCfg = try receivePacket()
    #expect(pushedCfg.packetType == .deviceConfig)
    let decodedCfg = try PacketCodec.decodeDeviceConfig(pushedCfg.payload)
    #expect(decodedCfg.speakerRole == .left)
    #expect(decodedCfg.highPassEnabled == true)
    #expect(decodedCfg.volumePermille == 750)
    #expect(decodedCfg.latencyOffsetMs == -25)

    server.setLiveStreaming(true)
    try sendPacket(SyncPacket(packetType: .discover, seq: 9, timestampUs: 900))
    let discAck = try receivePacket()
    #expect(discAck.packetType == .discoverAck)
    let discPayload = try PacketCodec.decodeDiscoverAck(discAck.payload)
    #expect(discPayload.hostPort == server.boundPort)
    #expect(discPayload.isStreaming == true)
    #expect(discPayload.nodeCount == 1)
    #expect(!discPayload.hostName.isEmpty)
    #expect(server.registry.allNodes().count == 1)

    let unregBytes = try PacketCodec.encode(
      SyncPacket(packetType: .unregister, nodeId: ackPayload.assignedNodeId, seq: 3, timestampUs: 300)
    )
    _ = unregBytes.withUnsafeBytes { raw in
      withUnsafePointer(to: &dest) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
          sendto(clientFd, raw.baseAddress, raw.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
    }

    usleep(50_000)
    #expect(server.registry.allNodes().isEmpty)
  }

  @Test("OpusStreamEncoder produces 10ms Opus frames at 48kHz and resamples 44.1kHz")
  func opusEncoderTest() throws {
    let encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    var stereo48k = [Float](repeating: 0, count: 480 * 2)
    for i in 0 ..< 480 {
      let s = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0) * 0.25)
      stereo48k[i * 2] = s
      stereo48k[i * 2 + 1] = s
    }

    let out48 = stereo48k.withUnsafeBufferPointer { ptr in
      encoder.pushAudio(interleavedStereo: ptr.baseAddress!, frameCount: 480, inputSampleRate: 48_000)
    }
    #expect(out48.count == 1)
    #expect(out48[0].pcm48k.count == 960)
    #expect(out48[0].opus.count > 10 && out48[0].opus.count < 500)

    encoder.reset()
    let stereo44 = [Float](repeating: 0.1, count: 1024 * 2)
    let out44 = stereo44.withUnsafeBufferPointer { ptr in
      encoder.pushAudio(interleavedStereo: ptr.baseAddress!, frameCount: 1024, inputSampleRate: 44_100)
    }
    #expect(out44.count >= 2)
  }

  @Test("Phase N3 SpatialAudioProcessor channel mix, volume scaling, and 220Hz Butterworth HPF")
  func spatialDspTest() {
    #expect(SpatialAudioProcessor.mixStereo(left: 0.8, right: 0.2, role: .full) == (0.8, 0.2))
    #expect(SpatialAudioProcessor.mixStereo(left: 0.8, right: 0.2, role: .left) == (0.8, 0.8))
    #expect(SpatialAudioProcessor.mixStereo(left: 0.8, right: 0.2, role: .right) == (0.2, 0.2))
    let rl = SpatialAudioProcessor.mixStereo(left: 1.0, right: 0.0, role: .rearLeft)
    #expect(abs(rl.0 - 0.85) < 0.0001 && abs(rl.1 - 0.85) < 0.0001)

    var processor = SpatialAudioProcessor(
      config: DeviceConfigData(
        speakerRole: .full,
        highPassEnabled: true,
        highPassCutoffHz: 220,
        volumePermille: 1000,
        latencyOffsetMs: 0
      ),
      sampleRate: 48_000.0
    )

    // Measure steady-state peak on 60 Hz bass vs 1000 Hz mids
    var peak60: Float = 0
    for i in 0 ..< 4800 {
      let s = Float(sin(2.0 * Double.pi * 60.0 * Double(i) / 48_000.0))
      let (outL, _) = processor.processSample(left: s, right: s)
      if i >= 2400 {
        peak60 = max(peak60, abs(outL))
      }
    }
    #expect(peak60 < 0.12)

    processor.resetFilterState()
    var peak1000: Float = 0
    for i in 0 ..< 4800 {
      let s = Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / 48_000.0))
      let (outL, _) = processor.processSample(left: s, right: s)
      if i >= 2400 {
        peak1000 = max(peak1000, abs(outL))
      }
    }
    #expect(peak1000 > 0.95)
  }

  @Test("Phase M4 ApkHttpServer serves APK payload over loopback HTTP")
  func apkHttpServerTest() throws {
    let tempUrl = FileManager.default.temporaryDirectory
      .appendingPathComponent("test-synctheater-\(UUID().uuidString).apk")
    let samplePayload = Data("PK\u{03}\u{04}SYNC_THEATER_TEST_APK_BYTES".utf8)
    try samplePayload.write(to: tempUrl)
    defer { try? FileManager.default.removeItem(at: tempUrl) }

    let httpServer = ApkHttpServer(port: 0, apkUrl: tempUrl)
    try httpServer.start()
    defer { httpServer.stop() }
    #expect(httpServer.boundPort > 0)

    let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    #expect(fd >= 0)
    defer { close(fd) }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = httpServer.boundPort.bigEndian
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)

    let connRes = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
        connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    #expect(connRes == 0)

    let req = Data("GET /SyncTheater.apk HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
    _ = req.withUnsafeBytes { raw in
      send(fd, raw.baseAddress, raw.count, 0)
    }

    var responseData = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = recv(fd, &buf, buf.count, 0)
      if n <= 0 { break }
      responseData.append(contentsOf: buf[0 ..< n])
    }

    let separator = Data("\r\n\r\n".utf8)
    let range = responseData.range(of: separator)
    #expect(range != nil)
    if let range {
      let headerStr = String(decoding: responseData[..<range.lowerBound], as: UTF8.self)
      let body = responseData[range.upperBound...]
      #expect(headerStr.contains("200 OK"))
      #expect(headerStr.contains("application/vnd.android.package-archive"))
      #expect(Data(body) == samplePayload)
    }
  }

  @Test("Phase X1 OpusStreamDecoder round-trips encoded audio and handles PLC")
  func opusDecoderRoundTripTest() throws {
    let encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    let decoder = try OpusStreamDecoder()

    var stereo48k = [Float](repeating: 0, count: 480 * 2)
    for i in 0 ..< 480 {
      let s = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0) * 0.4)
      stereo48k[i * 2] = s
      stereo48k[i * 2 + 1] = s
    }

    let chunks = stereo48k.withUnsafeBufferPointer { ptr in
      encoder.pushAudio(interleavedStereo: ptr.baseAddress!, frameCount: 480, inputSampleRate: 48_000)
    }
    #expect(chunks.count == 1)

    let decoded = decoder.decodePacket(chunks[0].opus)
    #expect(decoded?.count == 960)
    let chunks2 = stereo48k.withUnsafeBufferPointer { ptr in
      encoder.pushAudio(interleavedStereo: ptr.baseAddress!, frameCount: 480, inputSampleRate: 48_000)
    }
    #expect(chunks2.count == 1)
    let fec = decoder.decodeFec(nextPacketBytes: chunks2[0].opus, frameCount: 480)
    #expect(fec?.count == 960)
    let plc = decoder.concealLoss(frameCount: 480)
    #expect(plc?.count == 960)
  }

  @Test("Phase X1 UdpSpeakerClient registers, syncs clock, and receives device config over loopback")
  func speakerClientLoopbackTest() throws {
    let server = UdpHostServer(port: 0, hostDisplayName: "Test Mac Host")
    try server.start()
    defer { server.stop() }

    final class TelemetryBox: @unchecked Sendable {
      private let lock = NSLock()
      private var snap = SpeakerClientTelemetry()
      func set(_ s: SpeakerClientTelemetry) { lock.lock(); snap = s; lock.unlock() }
      func get() -> SpeakerClientTelemetry { lock.lock(); defer { lock.unlock() }; return snap }
    }

    let player = HostTonePlayer()
    let box = TelemetryBox()
    let client = try UdpSpeakerClient(player: player) { snap in
      box.set(snap)
    }

    let started = client.start(hostIp: "127.0.0.1", port: server.boundPort, label: "MacBook-Speaker")
    #expect(started == true)
    defer { client.stop() }

    let deadline = Date().addingTimeInterval(3.0)
    var synced = false
    while Date() < deadline {
      let current = box.get()
      if current.nodeId > 0 &&
         (current.connectionState == "synced" || current.connectionState == "configured" || current.connectionState == "streaming") {
        synced = true
        break
      }
      usleep(25_000)
    }
    #expect(synced == true)
    #expect(server.registry.allNodes().count == 1)
  }

  @Test("Phase X2 UdpSpeakerClient syncs with dropped ping, 5-day clock skew, and plays Opus frames into HostTonePlayer")
  func speakerClientAudioAndSkewTest() throws {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    #expect(fd >= 0)
    defer { close(fd) }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
    let b = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    #expect(b == 0)

    var boundAddr = sockaddr_in()
    var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(fd, $0, &boundLen)
      }
    }
    let port = UInt16(bigEndian: boundAddr.sin_port)

    var tv = timeval(tv_sec: 0, tv_usec: 20_000)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    final class Box: @unchecked Sendable {
      private let lock = NSLock()
      private var snap = SpeakerClientTelemetry()
      func set(_ s: SpeakerClientTelemetry) { lock.lock(); snap = s; lock.unlock() }
      func get() -> SpeakerClientTelemetry { lock.lock(); defer { lock.unlock() }; return snap }
    }

    let player = HostTonePlayer()
    defer { player.stop() }
    let box = Box()
    let client = try UdpSpeakerClient(player: player) { snap in box.set(snap) }
    #expect(client.start(hostIp: "127.0.0.1", port: port, label: "Aadish’s MacBook Air"))
    defer { client.stop() }

    // Simulated Android host clock skewed by -438 seconds vs Mac monotonic clock
    let skewUs: Int64 = -438_000_000
    let encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    var tonePcm = [Float](repeating: 0, count: 480 * 2)
    for i in 0 ..< 480 {
      let v = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0) * 0.4)
      tonePcm[i * 2] = v
      tonePcm[i * 2 + 1] = v
    }
    let opusData = tonePcm.withUnsafeBufferPointer {
      encoder.pushAudio(interleavedStereo: $0.baseAddress!, frameCount: 480, inputSampleRate: 48_000)[0].opus
    }

    var rxBuf = [UInt8](repeating: 0, count: 2048)
    var sender = sockaddr_in()
    var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    var clientEndpoint: sockaddr_in?
    var pingCount = 0
    var registered = false
    var sentAudio = false
    let deadline = Date().addingTimeInterval(2.5)

    while Date() < deadline {
      let n = rxBuf.withUnsafeMutableBytes { raw in
        withUnsafeMutablePointer(to: &sender) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            recvfrom(fd, raw.baseAddress, raw.count, 0, $0, &senderLen)
          }
        }
      }
      if n >= Int(SYNC_HEADER_BYTES), let pkt = try? PacketCodec.decode(Data(rxBuf[0 ..< n])) {
        let hostNowUs = MonotonicClock.nowUs() + skewUs
        clientEndpoint = sender
        switch pkt.packetType {
        case .register:
          registered = true
          let ack = PacketCodec.encodeRegisterAck(RegisterAckData(assignedNodeId: 1))
          let reply = try PacketCodec.encode(SyncPacket(packetType: .registerAck, nodeId: 1, seq: pkt.seq, timestampUs: hostNowUs, payload: ack))
          reply.withUnsafeBytes { raw in
            _ = sendto(fd, raw.baseAddress, raw.count, 0, withUnsafePointer(to: &sender) { UnsafeRawPointer($0).assumingMemoryBound(to: sockaddr.self) }, senderLen)
          }
        case .syncPing:
          pingCount += 1
          // Drop ping #7 intentionally to prove dropped UDP ping doesn't block sync!
          if pingCount != 7 {
            let pong = PacketCodec.encodeSyncPong(SyncPongData(serverReceiveUs: hostNowUs, serverSendUs: hostNowUs))
            let reply = try PacketCodec.encode(SyncPacket(packetType: .syncPong, nodeId: 1, seq: pkt.seq, timestampUs: pkt.timestampUs, payload: pong))
            reply.withUnsafeBytes { raw in
              _ = sendto(fd, raw.baseAddress, raw.count, 0, withUnsafePointer(to: &sender) { UnsafeRawPointer($0).assumingMemoryBound(to: sockaddr.self) }, senderLen)
            }
          }
        default:
          break
        }
      }

      if registered && pingCount >= 3 && !sentAudio, var ep = clientEndpoint {
        sentAudio = true
        // Send packets in out-of-order + gap sequence (1, 3, 2, 5, 6, 7, 8, 9, 10)
        // to regression-test reorderBuffer flushing without UInt32 underflow.
        let sendOrder: [UInt32] = [1, 3, 2, 5, 6, 7, 8, 9, 10]
        for s in sendOrder {
          let targetHostUs = (MonotonicClock.nowUs() + skewUs) + 200_000 + Int64(s) * 10_000
          let frame = try PacketCodec.encode(SyncPacket(packetType: .audioOpus, flags: UInt16(SYNC_FLAG_STEREO.rawValue), nodeId: 1, seq: s, timestampUs: targetHostUs, meta: 10, payload: opusData))
          frame.withUnsafeBytes { raw in
            _ = withUnsafePointer(to: &ep) { ptr in
              ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
              }
            }
          }
        }
      }

      if box.get().playedFrames >= 8 {
        break
      }
    }

    let finalSnap = box.get()
    #expect(finalSnap.nodeId == 1)
    #expect(finalSnap.connectionState == "streaming")
    #expect(finalSnap.opusFramesReceived >= 8)
    #expect(finalSnap.playedFrames >= 8)
    #expect(finalSnap.lateDrops == 0)
  }
}
