import Foundation

public struct LiveStreamTelemetry: Sendable, Equatable {
  public let isStreaming: Bool
  public let hostMuted: Bool
  public let leadTimeMs: Int64
  public let packetsSent: UInt64
  public let sampleRateHz: Int
  public let recentPeak: Float
  public let silenceDetected: Bool

  public init(
    isStreaming: Bool = false,
    hostMuted: Bool = false,
    leadTimeMs: Int64 = 200,
    packetsSent: UInt64 = 0,
    sampleRateHz: Int = 48_000,
    recentPeak: Float = 0,
    silenceDetected: Bool = false
  ) {
    self.isStreaming = isStreaming
    self.hostMuted = hostMuted
    self.leadTimeMs = leadTimeMs
    self.packetsSent = packetsSent
    self.sampleRateHz = sampleRateHz
    self.recentPeak = recentPeak
    self.silenceDetected = silenceDetected
  }
}

/// Shared coordinator managing macOS Core Audio Process Tap, Opus encoding,
/// Host-as-a-Node delayed ring buffer playback, and UDP Opus fan-out.
public final class LiveStreamCoordinator: @unchecked Sendable {
  private let tap = SystemAudioTap()
  private let encoder: OpusStreamEncoder
  private let server: UdpHostServer
  private let hostOutput: HostTonePlayer
  private let lock = NSLock()
  private let onLog: (@Sendable (String) -> Void)?
  private let onTelemetry: (@Sendable (LiveStreamTelemetry) -> Void)?

  private var seq: UInt32 = 1
  private var nextStampUs: Int64?
  private var leadTimeUs: Int64 = 200_000
  private var hostMuted = false
  private var packetsSent: UInt64 = 0
  private var recentPeak: Float = 0
  private var uiPeak: Float = 0
  private var silenceDetected = false
  private var lastPeakLogUs: Int64 = 0
  private var lastUiUpdateUs: Int64 = 0

  public init(
    server: UdpHostServer,
    hostOutput: HostTonePlayer,
    onLog: (@Sendable (String) -> Void)? = nil,
    onTelemetry: (@Sendable (LiveStreamTelemetry) -> Void)? = nil
  ) throws {
    self.encoder = try OpusStreamEncoder(bitrateBps: 128_000)
    self.server = server
    self.hostOutput = hostOutput
    self.onLog = onLog
    self.onTelemetry = onTelemetry
  }

  public var isStreaming: Bool {
    tap.isRunning
  }

  public func currentTelemetry() -> LiveStreamTelemetry {
    lock.lock()
    defer { lock.unlock() }
    return makeTelemetryLocked()
  }

  public func setLeadTimeMs(_ ms: Int64) {
    let clamped = max(40, min(400, ms))
    lock.lock()
    leadTimeUs = clamped * 1_000
    nextStampUs = nil
    let snap = makeTelemetryLocked()
    lock.unlock()
    onLog?("[LIVE] Lead time set to \(clamped) ms")
    onTelemetry?(snap)
  }

  public func setHostMuted(_ muted: Bool) {
    lock.lock()
    hostMuted = muted
    let snap = makeTelemetryLocked()
    lock.unlock()
    hostOutput.setLiveMuted(muted)
    onLog?("[LIVE] Host speaker: \(muted ? "MUTED" : "ACTIVE (Host-as-a-Node)")")
    onTelemetry?(snap)
  }

  public func toggleHostMute() {
    lock.lock()
    let next = !hostMuted
    lock.unlock()
    setHostMuted(next)
  }

  public func start() {
    guard !tap.isRunning else {
      onLog?("[LIVE] Already streaming.")
      return
    }

    let now = MonotonicClock.nowUs()
    lock.lock()
    encoder.reset()
    seq = 1
    nextStampUs = nil
    packetsSent = 0
    recentPeak = 0
    uiPeak = 0
    silenceDetected = false
    lastPeakLogUs = now
    lastUiUpdateUs = now
    lock.unlock()
    hostOutput.clearLiveBuffer()

    do {
      try tap.start { [weak self] ptr, frames, rate in
        self?.handleCapturedAudio(ptr: ptr, frames: frames, sampleRate: rate)
      }
      server.setLiveStreaming(true)
      let leadMs = leadTimeUs / 1_000
      onLog?("[LIVE] Started Core Audio Process Tap @ \(Int(tap.sampleRate)) Hz -> 10 ms Opus @ 128 kbps")
      onLog?("[LIVE] Other macOS apps muted when tapped; Host plays through synced \(leadMs) ms buffer.")
      lock.lock()
      let snap = makeTelemetryLocked()
      lock.unlock()
      onTelemetry?(snap)
    } catch {
      onLog?("[ERROR] \(error)")
    }
  }

  public func stop() {
    guard tap.isRunning else { return }
    tap.stop()
    server.setLiveStreaming(false)
    hostOutput.clearLiveBuffer()
    lock.lock()
    let sent = packetsSent
    uiPeak = 0
    silenceDetected = false
    let snap = makeTelemetryLocked()
    lock.unlock()
    onLog?("[LIVE] Stopped system audio stream (sent \(sent) Opus frames).")
    onTelemetry?(snap)
  }

  private func makeTelemetryLocked() -> LiveStreamTelemetry {
    LiveStreamTelemetry(
      isStreaming: tap.isRunning,
      hostMuted: hostMuted,
      leadTimeMs: leadTimeUs / 1_000,
      packetsSent: packetsSent,
      sampleRateHz: Int(tap.sampleRate > 0 ? tap.sampleRate : 48_000),
      recentPeak: uiPeak,
      silenceDetected: silenceDetected
    )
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
      nextStampUs = stamp + 10_000
      let currentSeq = seq
      seq &+= 1
      packetsSent += 1
      localPackets.append((chunk.pcm48k, chunk.opus, stamp, currentSeq))
    }

    var blockPeak: Float = 0
    for i in 0 ..< min(frames * 2, 1920) {
      let a = abs(ptr[i])
      if a > blockPeak { blockPeak = a }
    }
    if blockPeak > recentPeak { recentPeak = blockPeak }
    uiPeak = uiPeak * 0.65 + blockPeak * 0.35

    var logMessage: String?
    if nowUs - lastPeakLogUs >= 3_000_000 {
      let pk = recentPeak
      recentPeak = 0
      lastPeakLogUs = nowUs
      silenceDetected = pk < 0.00001
      if silenceDetected {
        let termApp = ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? "this app"
        logMessage =
          "[WARN] Tap captured silence (peak=0.0) inside '\(termApp)'.\n" +
          "[WARN] Check System Settings -> Privacy & Security -> Screen & System Audio Recording."
      } else {
        logMessage = String(format: "[LIVE] Capturing audio cleanly (peak=%.4f, packets=%llu)", pk, packetsSent)
      }
    }

    var uiSnapshot: LiveStreamTelemetry?
    if nowUs - lastUiUpdateUs >= 120_000 {
      lastUiUpdateUs = nowUs
      uiSnapshot = makeTelemetryLocked()
    }
    lock.unlock()

    if let logMessage {
      onLog?(logMessage)
    }
    if let uiSnapshot {
      onTelemetry?(uiSnapshot)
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
