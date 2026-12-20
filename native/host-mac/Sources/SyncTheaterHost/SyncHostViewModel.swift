import AppKit
import CSyncProtocol
import Foundation
import SwiftUI
import SyncHostCore

public enum QrShareMode: String, CaseIterable, Hashable {
  case joinRoom = "Join Room"
  case getAndroidApp = "Get Android App"
}

@MainActor
public final class SyncHostViewModel: ObservableObject {
  @Published public var selectedAddress: String
  @Published public var interfaceCandidates: [LanInterfaceCandidate]
  @Published public var hostConfig: DeviceConfigData = DeviceConfigData()
  @Published public var nodes: [RegisteredNode] = []
  @Published public var telemetry: LiveStreamTelemetry = LiveStreamTelemetry()
  @Published public var startupError: String?
  @Published public var pulseStatusText: String?
  @Published public var showQrSheet: Bool = false
  @Published public var qrMode: QrShareMode = .joinRoom
  @Published public var apkShareAvailable: Bool = false
  @Published public var apkPort: UInt16 = 9001

  public let port: UInt16
  private let tonePlayer = HostTonePlayer()
  private var server: UdpHostServer?
  private var coordinator: LiveStreamCoordinator?
  private var apkServer: ApkHttpServer?
  private var refreshTimer: Timer?

  public init(port: UInt16 = UInt16(SYNC_DEFAULT_PORT)) {
    self.port = port
    let detected = NetworkDiscovery.detectPrimaryLanIPv4()
    self.selectedAddress = detected.primaryIp
    self.interfaceCandidates = detected.candidates
    bootEngine()
  }

  public var joinDeepLink: String {
    "synctheater://\(selectedAddress):\(activePort)"
  }

  public var apkShareLink: String {
    "http://\(selectedAddress):\(apkPort)/"
  }

  public var activeQrPayload: String {
    (qrMode == .getAndroidApp && apkShareAvailable) ? apkShareLink : joinDeepLink
  }

  public var activePort: UInt16 {
    let p = server?.boundPort ?? 0
    return p > 0 ? p : port
  }

  private func bootEngine() {
    let srv = UdpHostServer(port: port) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.refreshNodes()
      }
    }
    do {
      try tonePlayer.start()
      try srv.start()
      let coord = try LiveStreamCoordinator(
        server: srv,
        hostOutput: tonePlayer,
        onTelemetry: { [weak self] snap in
          Task { @MainActor [weak self] in
            self?.telemetry = snap
          }
        }
      )
      self.server = srv
      self.coordinator = coord
      self.telemetry = coord.currentTelemetry()
      self.hostConfig = tonePlayer.currentSpatialConfig()
      self.refreshNodes()

      refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.refreshNodes()
        }
      }

      if let apkUrl = locateBundledOrDevApk() {
        let http = ApkHttpServer(port: 9001, apkUrl: apkUrl)
        try? http.start()
        if http.boundPort > 0 {
          self.apkServer = http
          self.apkPort = http.boundPort
          self.apkShareAvailable = true
        }
      }
    } catch {
      startupError = "Could not start UDP/\(port) or audio engine: \(error.localizedDescription)"
    }
  }

  private func locateBundledOrDevApk() -> URL? {
    var candidates: [URL] = []
    if let resUrl = Bundle.main.resourceURL {
      candidates.append(resUrl.appendingPathComponent("SyncTheater.apk"))
    }
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    candidates.append(cwd.appendingPathComponent("native/client-android/dist/SyncTheater-1.0.0-mvp.apk"))
    candidates.append(cwd.appendingPathComponent("client-android/dist/SyncTheater-1.0.0-mvp.apk"))
    candidates.append(cwd.appendingPathComponent("dist/SyncTheater.apk"))
    return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
  }

  public func shutdown() {
    refreshTimer?.invalidate()
    refreshTimer = nil
    coordinator?.stop()
    tonePlayer.stop()
    server?.stop()
    apkServer?.stop()
  }

  public func refreshNetwork() {
    let detected = NetworkDiscovery.detectPrimaryLanIPv4()
    interfaceCandidates = detected.candidates
    if !interfaceCandidates.contains(where: { $0.address == selectedAddress }) {
      selectedAddress = detected.primaryIp
    }
  }

  public func refreshNodes() {
    guard let server else { return }
    nodes = server.registry.allNodes()
  }

  public func toggleStreaming() {
    guard let coordinator else { return }
    if coordinator.isStreaming {
      coordinator.stop()
    } else {
      coordinator.start()
    }
    telemetry = coordinator.currentTelemetry()
  }

  public func toggleHostMute() {
    coordinator?.toggleHostMute()
  }

  public func setLeadTimeMs(_ ms: Double) {
    coordinator?.setLeadTimeMs(Int64(ms.rounded()))
  }

  public func fireTestPulse() {
    guard let server else { return }
    let res = server.broadcastTestTone(leadTimeUs: 300_000, frequencyHz: 880, durationMs: 250)
    tonePlayer.schedulePulse(targetPlayTimeUs: res.targetPlayTimeUs, frequencyHz: 880, durationMs: 250)
    pulseStatusText = "Fired 880 Hz pulse -> \(res.nodeCount) speaker(s)"
  }

  // MARK: - Host Spatial Config

  public func setHostRole(_ role: SpeakerRole) {
    hostConfig = tonePlayer.updateSpatialConfig { $0.speakerRole = role }
  }

  public func setHostVolumePct(_ pct: Double) {
    let clamped = UInt16(max(0, min(100, Int(pct.rounded()))))
    hostConfig = tonePlayer.updateSpatialConfig { $0.volumePermille = clamped * 10 }
  }

  public func setHostHpf(_ enabled: Bool) {
    hostConfig = tonePlayer.updateSpatialConfig { $0.highPassEnabled = enabled }
  }

  // MARK: - Guest Node Spatial Config

  public func setNodeRole(_ nodeId: UInt32, _ role: SpeakerRole) {
    guard let server else { return }
    server.registry.updateConfig(nodeId: nodeId) { $0.speakerRole = role }
    server.sendDeviceConfig(to: nodeId)
    refreshNodes()
  }

  public func setNodeVolumePct(_ nodeId: UInt32, _ pct: Double) {
    guard let server else { return }
    let clamped = UInt16(max(0, min(100, Int(pct.rounded()))))
    server.registry.updateConfig(nodeId: nodeId) { $0.volumePermille = clamped * 10 }
    server.sendDeviceConfig(to: nodeId)
    refreshNodes()
  }

  public func setNodeHpf(_ nodeId: UInt32, _ enabled: Bool) {
    guard let server else { return }
    server.registry.updateConfig(nodeId: nodeId) { $0.highPassEnabled = enabled }
    server.sendDeviceConfig(to: nodeId)
    refreshNodes()
  }

  public func setNodeOffsetMs(_ nodeId: UInt32, _ ms: Double) {
    guard let server else { return }
    let clamped = Int16(max(-150, min(150, Int(ms.rounded()))))
    server.registry.updateConfig(nodeId: nodeId) { $0.latencyOffsetMs = clamped }
    server.sendDeviceConfig(to: nodeId)
    refreshNodes()
  }

  // MARK: - One-Click Room Presets

  public func applyPresetPartyAllFull() {
    hostConfig = tonePlayer.updateSpatialConfig {
      $0.speakerRole = .full
      $0.highPassEnabled = false
      $0.volumePermille = 1000
    }
    guard let server else { return }
    for n in server.registry.allNodes() {
      server.registry.updateConfig(nodeId: n.nodeId) {
        $0.speakerRole = .full
        $0.highPassEnabled = false
        $0.volumePermille = 1000
      }
      server.sendDeviceConfig(to: n.nodeId)
    }
    refreshNodes()
  }

  public func applyPresetStereoPair() {
    hostConfig = tonePlayer.updateSpatialConfig {
      $0.speakerRole = .left
      $0.highPassEnabled = false
      $0.volumePermille = 900
    }
    guard let server else { return }
    let current = server.registry.allNodes()
    for (idx, n) in current.enumerated() {
      let role: SpeakerRole = (idx % 2 == 0) ? .right : .left
      server.registry.updateConfig(nodeId: n.nodeId) {
        $0.speakerRole = role
        $0.highPassEnabled = true
        $0.volumePermille = 900
      }
      server.sendDeviceConfig(to: n.nodeId)
    }
    refreshNodes()
  }

  public func applyPresetMovieTheater() {
    hostConfig = tonePlayer.updateSpatialConfig {
      $0.speakerRole = .full
      $0.highPassEnabled = false
      $0.volumePermille = 900
    }
    guard let server else { return }
    let theaterOrder: [SpeakerRole] = [.right, .left, .rearRight, .rearLeft]
    for (idx, n) in server.registry.allNodes().enumerated() {
      let role = theaterOrder[idx % theaterOrder.count]
      server.registry.updateConfig(nodeId: n.nodeId) {
        $0.speakerRole = role
        $0.highPassEnabled = true
        $0.volumePermille = 850
      }
      server.sendDeviceConfig(to: n.nodeId)
    }
    refreshNodes()
  }

  public func copyJoinLinkToClipboard() {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(activeQrPayload, forType: .string)
    pulseStatusText = "Copied \(activeQrPayload)"
  }

  public func openAudioPrivacySettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
      NSWorkspace.shared.open(url)
    }
  }
}
