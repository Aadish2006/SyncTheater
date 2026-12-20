import CSyncProtocol
import Dispatch
import Foundation
import SyncHostCore

final class LiveStreamCoordinator: @unchecked Sendable {
  private let tap = SystemAudioTap()
  private let encoder: OpusStreamEncoder
  private let server: UdpHostServer
  private let hostOutput: HostTonePlayer
  private let lock = NSLock()

  private var seq: UInt32 = 1
  private var nextStampUs: Int64?
  private var leadTimeUs: Int64 = 200_000
  private var hostMuted = false
  private var packetsSent: UInt64 = 0
  private var recentPeak: Float = 0
  private var lastPeakLogUs: Int64 = 0

  init(server: UdpHostServer, hostOutput: HostTonePlayer) throws {
    self.encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    self.server = server
    self.hostOutput = hostOutput
  }

  var isStreaming: Bool {
    tap.isRunning
  }

  func setLeadTimeMs(_ ms: Int64) {
    let clamped = max(40, min(400, ms))
    lock.lock()
    leadTimeUs = clamped * 1_000
    nextStampUs = nil
    lock.unlock()
    print("[LIVE] Lead time set to \(clamped) ms")
  }

  func toggleHostMute() {
    lock.lock()
    hostMuted.toggle()
    let muted = hostMuted
    lock.unlock()
    hostOutput.setLiveMuted(muted)
    print("[LIVE] Host speaker: \(muted ? "MUTED" : "ACTIVE (Host-as-a-Node)")")
  }

  func start() {
    guard !tap.isRunning else {
      print("[LIVE] Already streaming.")
      return
    }

    lock.lock()
    encoder.reset()
    seq = 1
    nextStampUs = nil
    packetsSent = 0
    recentPeak = 0
    lastPeakLogUs = MonotonicClock.nowUs()
    lock.unlock()
    hostOutput.clearLiveBuffer()

    do {
      try tap.start { [weak self] ptr, frames, rate in
        self?.handleCapturedAudio(ptr: ptr, frames: frames, sampleRate: rate)
      }
      print("[LIVE] Started Core Audio Process Tap @ \(Int(tap.sampleRate)) Hz -> 10 ms Opus @ 128 kbps")
      print("[LIVE] Other macOS apps muted when tapped; Host plays through synced \(leadTimeUs / 1000) ms buffer.")
    } catch {
      print("[ERROR] \(error)")
    }
  }

  func stop() {
    guard tap.isRunning else { return }
    tap.stop()
    hostOutput.clearLiveBuffer()
    print("[LIVE] Stopped system audio stream (sent \(packetsSent) Opus frames).")
  }

  private func handleCapturedAudio(ptr: UnsafePointer<Float>, frames: Int, sampleRate: Double) {
    lock.lock()
    let chunks = encoder.pushAudio(
      interleavedStereo: ptr,
      frameCount: frames,
      inputSampleRate: sampleRate
    )
    if chunks.isEmpty {
      lock.unlock()
      return
    }

    let currentLead = leadTimeUs
    let nowUs = MonotonicClock.nowUs()
    let idealFirstStamp = nowUs + currentLead
    if nextStampUs == nil || abs(idealFirstStamp - nextStampUs!) > 50_000 {
      nextStampUs = idealFirstStamp
    }

    var localPackets: [(pcm: [Float], opus: Data, stamp: Int64, seq: UInt32)] = []
    localPackets.reserveCapacity(chunks.count)

    for chunk in chunks {
      let stamp = nextStampUs!
      nextStampUs = stamp + 10_000 // exact 10 ms step
      let currentSeq = seq
      seq &+= 1
      packetsSent += 1
      localPackets.append((chunk.pcm48k, chunk.opus, stamp, currentSeq))
    }

    for i in 0 ..< min(frames * 2, 1920) {
      let a = abs(ptr[i])
      if a > recentPeak { recentPeak = a }
    }
    var logMessage: String?
    if nowUs - lastPeakLogUs >= 3_000_000 {
      let pk = recentPeak
      recentPeak = 0
      lastPeakLogUs = nowUs
      if pk < 0.00001 {
        let termApp = ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? "your editor terminal"
        logMessage =
          "[WARN] Tap captured silence (peak=0.0) while running inside '\(termApp)'.\n" +
          "[WARN] Run SyncHostCLI in macOS Terminal.app (already allowed in Settings), OR grant '\(termApp)' permission in System Settings -> Privacy & Security -> Screen & System Audio Recording."
      } else {
        logMessage = String(format: "[LIVE] Capturing audio cleanly (peak=%.4f, packets=%llu)", pk, packetsSent)
      }
    }
    lock.unlock()

    if let logMessage {
      print(logMessage)
    }

    for pkt in localPackets {
      _ = server.broadcastOpusFrame(
        opusData: pkt.opus,
        targetPlayTimeUs: pkt.stamp,
        seq: pkt.seq
      )
      hostOutput.enqueueLiveFrame(
        interleavedStereo48k: pkt.pcm,
        targetPlayTimeUs: pkt.stamp
      )
    }
  }
}

let envPort = ProcessInfo.processInfo.environment["SYNC_PORT"].flatMap(UInt16.init)
let argPort = CommandLine.arguments.dropFirst().first.flatMap(UInt16.init)
let port = argPort ?? envPort ?? UInt16(SYNC_DEFAULT_PORT)

let (primaryIp, candidates) = NetworkDiscovery.detectPrimaryLanIPv4()
let tonePlayer = HostTonePlayer()

let server = UdpHostServer(port: port) { event in
  switch event {
  case let .nodeRegistered(node, isNew):
    let tag = isNew ? "JOINED" : "RE-REGISTERED"
    print("[\(tag)] nodeId=\(node.nodeId) label=\"\(node.label)\" endpoint=\(node.endpoint.description)")
  case let .nodeHeartbeat(node):
    if node.heartbeatCount % 10 == 1 {
      print("[HEARTBEAT] nodeId=\(node.nodeId) (\(node.label)) beats=\(node.heartbeatCount)")
    }
  case let .nodeUnregistered(node):
    print("[LEFT] nodeId=\(node.nodeId) label=\"\(node.label)\" endpoint=\(node.endpoint.description)")
  case let .nodeTimedOut(node):
    print("[TIMEOUT] Evicted nodeId=\(node.nodeId) label=\"\(node.label)\" after missing heartbeats")
  case let .malformedPacket(endpoint, reason):
    print("[WARN] Malformed packet from \(endpoint.description): \(reason)")
  }
}

let coordinator: LiveStreamCoordinator
do {
  try tonePlayer.start()
  try server.start()
  coordinator = try LiveStreamCoordinator(server: server, hostOutput: tonePlayer)
} catch {
  fputs("Failed to start SyncHostCLI: \(error)\n", stderr)
  exit(1)
}

print("============================================================")
print(" SyncTheater Native Host (Phase N3 · Spatial Home Theater)")
print("============================================================")
print(" Listening UDP : 0.0.0.0:\(server.boundPort)")
print(" Primary LAN   : \(primaryIp):\(server.boundPort)")
if candidates.count > 1 {
  let others = candidates.map { "\($0.interfaceName)=\($0.address)" }.joined(separator: ", ")
  print(" Interfaces    : \(others)")
}
print(" Commands      : 's'               -> Start/Stop Live System Audio Stream")
print("                 'p'               -> Fire +300ms 880Hz Test Pulse")
print("                 'm'               -> Mute/Unmute Host Laptop Speaker")
print("                 'd 200'           -> Set Live Lead Buffer (40..400 ms)")
print("                 'nodes'           -> List Host & Guest Spatial Settings")
print("                 'role <id|host> <full|left|right|rear-left|rear-right>'")
print("                 'vol <id|host> <0..100>'")
print("                 'hpf <id|host> <on|off>'")
print("                 'offset <id> <-150..150>'")
print("                 Ctrl+C            -> Quit")
print("------------------------------------------------------------")

func printNodesSummary() {
  let hostCfg = tonePlayer.currentSpatialConfig()
  print(
    "[HOST]  role=\(hostCfg.speakerRole.displayName) vol=\(hostCfg.volumePermille / 10)% " +
      "hpf=\(hostCfg.highPassEnabled ? "\(hostCfg.highPassCutoffHz)Hz" : "OFF")"
  )
  let nodes = server.registry.allNodes()
  if nodes.isEmpty {
    print("[NODES] No guest nodes connected.")
    return
  }
  for n in nodes {
    let c = n.config
    let sign = c.latencyOffsetMs >= 0 ? "+" : ""
    print(
      "[NODE \(n.nodeId)] \"\(n.label)\" (\(n.endpoint.description)) " +
        "role=\(c.speakerRole.displayName) vol=\(c.volumePermille / 10)% " +
        "hpf=\(c.highPassEnabled ? "\(c.highPassCutoffHz)Hz" : "OFF") " +
        "offset=\(sign)\(c.latencyOffsetMs)ms"
    )
  }
}

func formatConfigSummary(_ c: DeviceConfigData) -> String {
  let sign = c.latencyOffsetMs >= 0 ? "+" : ""
  return "role=\(c.speakerRole.displayName) vol=\(c.volumePermille / 10)% " +
    "hpf=\(c.highPassEnabled ? "\(c.highPassCutoffHz)Hz" : "OFF") " +
    "offset=\(sign)\(c.latencyOffsetMs)ms"
}

DispatchQueue.global(qos: .userInitiated).async {
  while let line = readLine() {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    let cmd = trimmed.lowercased()
    let parts = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if parts.isEmpty { continue }

    let op = parts[0].lowercased()
    if cmd == "s" {
      if coordinator.isStreaming {
        coordinator.stop()
      } else {
        coordinator.start()
      }
    } else if cmd == "p" {
      let result = server.broadcastTestTone(
        leadTimeUs: 300_000,
        frequencyHz: 880,
        durationMs: 250
      )
      tonePlayer.schedulePulse(
        targetPlayTimeUs: result.targetPlayTimeUs,
        frequencyHz: 880,
        durationMs: 250
      )
      print("[PULSE] Scheduled 880 Hz (250 ms) at +300 ms -> sent to \(result.nodeCount) node(s)")
    } else if cmd == "m" {
      coordinator.toggleHostMute()
    } else if op == "d", parts.count >= 2, let ms = Int64(parts[1]) {
      coordinator.setLeadTimeMs(ms)
    } else if op == "nodes" {
      printNodesSummary()
    } else if op == "role", parts.count == 3 {
      guard let role = SpeakerRole(cliName: parts[2]) else {
        print("[ERR] Unknown role '\(parts[2])'. Use: full, left, right, rear-left, rear-right")
        continue
      }
      if parts[1].lowercased() == "host" {
        let cfg = tonePlayer.updateSpatialConfig { $0.speakerRole = role }
        print("[HOST] Updated -> \(formatConfigSummary(cfg))")
      } else if let nodeId = UInt32(parts[1]),
                let updated = server.registry.updateConfig(nodeId: nodeId, { $0.speakerRole = role }) {
        server.sendDeviceConfig(to: nodeId)
        print("[NODE \(nodeId)] Updated -> \(formatConfigSummary(updated.config))")
      } else {
        print("[ERR] Unknown node '\(parts[1])'. Run 'nodes' to check IDs.")
      }
    } else if op == "vol", parts.count == 3, let pct = Int(parts[2]) {
      let clamped = max(0, min(100, pct))
      let permille = UInt16(clamped * 10)
      if parts[1].lowercased() == "host" {
        let cfg = tonePlayer.updateSpatialConfig { $0.volumePermille = permille }
        print("[HOST] Updated -> \(formatConfigSummary(cfg))")
      } else if let nodeId = UInt32(parts[1]),
                let updated = server.registry.updateConfig(nodeId: nodeId, { $0.volumePermille = permille }) {
        server.sendDeviceConfig(to: nodeId)
        print("[NODE \(nodeId)] Updated -> \(formatConfigSummary(updated.config))")
      } else {
        print("[ERR] Unknown node '\(parts[1])'. Run 'nodes' to check IDs.")
      }
    } else if op == "hpf", parts.count == 3 {
      let arg = parts[2].lowercased()
      let enable: Bool
      if arg == "on" || arg == "1" || arg == "true" {
        enable = true
      } else if arg == "off" || arg == "0" || arg == "false" {
        enable = false
      } else {
        print("[ERR] Usage: hpf <id|host> <on|off>")
        continue
      }
      if parts[1].lowercased() == "host" {
        let cfg = tonePlayer.updateSpatialConfig { $0.highPassEnabled = enable }
        print("[HOST] Updated -> \(formatConfigSummary(cfg))")
      } else if let nodeId = UInt32(parts[1]),
                let updated = server.registry.updateConfig(nodeId: nodeId, { $0.highPassEnabled = enable }) {
        server.sendDeviceConfig(to: nodeId)
        print("[NODE \(nodeId)] Updated -> \(formatConfigSummary(updated.config))")
      } else {
        print("[ERR] Unknown node '\(parts[1])'. Run 'nodes' to check IDs.")
      }
    } else if op == "offset", parts.count == 3, let ms = Int(parts[2]) {
      let clamped = Int16(max(-150, min(150, ms)))
      if let nodeId = UInt32(parts[1]),
         let updated = server.registry.updateConfig(nodeId: nodeId, { $0.latencyOffsetMs = clamped }) {
        server.sendDeviceConfig(to: nodeId)
        print("[NODE \(nodeId)] Updated -> \(formatConfigSummary(updated.config))")
      } else {
        print("[ERR] Unknown guest node '\(parts[1])'. Run 'nodes' to check IDs.")
      }
    } else {
      print("[ERR] Unknown command '\(trimmed)'.")
    }
  }
}

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)

let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)

let shutdown: () -> Void = {
  print("\nShutting down SyncHostCLI...")
  coordinator.stop()
  tonePlayer.stop()
  server.stop()
  exit(0)
}

sigInt.setEventHandler(handler: shutdown)
sigTerm.setEventHandler(handler: shutdown)
sigInt.resume()
sigTerm.resume()

dispatchMain()
