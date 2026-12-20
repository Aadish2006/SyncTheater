import CSyncProtocol
import Dispatch
import Foundation
import SyncHostCore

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
  coordinator = try LiveStreamCoordinator(
    server: server,
    hostOutput: tonePlayer,
    onLog: { print($0) }
  )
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
