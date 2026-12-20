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
    if node.heartbeatCount % 5 == 1 {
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

do {
  try tonePlayer.start()
  try server.start()
} catch {
  fputs("Failed to start SyncHostCLI: \(error)\n", stderr)
  exit(1)
}

print("============================================================")
print(" SyncTheater Native Host (Phase N1 · Clock Sync + Pulse)")
print("============================================================")
print(" Listening UDP : 0.0.0.0:\(server.boundPort)")
print(" Primary LAN   : \(primaryIp):\(server.boundPort)")
if candidates.count > 1 {
  let others = candidates.map { "\($0.interfaceName)=\($0.address)" }.joined(separator: ", ")
  print(" Interfaces    : \(others)")
}
print(" Commands      : Press 'p' + Enter to fire +300ms 880Hz sync pulse")
print("                 Press Ctrl+C to stop.")
print("------------------------------------------------------------")

// Background stdin listener for interactive 'p' + Enter pulse trigger
DispatchQueue.global(qos: .userInitiated).async {
  while let line = readLine() {
    let cmd = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if cmd == "p" || cmd.isEmpty {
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
    }
  }
}

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)

let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)

let shutdown: () -> Void = {
  print("\nShutting down SyncHostCLI...")
  tonePlayer.stop()
  server.stop()
  exit(0)
}

sigInt.setEventHandler(handler: shutdown)
sigTerm.setEventHandler(handler: shutdown)
sigInt.resume()
sigTerm.resume()

dispatchMain()
