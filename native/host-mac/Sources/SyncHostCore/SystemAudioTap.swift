import CTapBridge
import Foundation

public enum SystemAudioTapError: Error, CustomStringConvertible {
  case startFailed(OSStatus)

  public var description: String {
    switch self {
    case let .startFailed(status):
      return "Core Audio Process Tap failed (OSStatus \(status)). Check System Settings -> Privacy & Security -> Screen & System Audio Recording permission for your terminal."
    }
  }
}

/// Captures macOS global system audio (excluding this Host process itself)
/// using AudioHardwareCreateProcessTap + CATapMutedWhenTapped.
public final class SystemAudioTap: @unchecked Sendable {
  private var session: OpaquePointer?
  private let lock = NSLock()
  private var handler: (@Sendable (UnsafePointer<Float>, Int, Double) -> Void)?

  public private(set) var sampleRate: Double = 48_000.0
  public var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return session != nil
  }

  public init() {}

  deinit {
    stop()
  }

  public func start(
    onAudio: @escaping @Sendable (UnsafePointer<Float>, Int, Double) -> Void
  ) throws {
    stop()

    lock.lock()
    self.handler = onAudio
    lock.unlock()

    var tapRate: Double = 48_000.0
    var status: Int32 = 0
    let userData = Unmanaged.passUnretained(self).toOpaque()

    let callback: SyncTapAudioCallback = { ptr, frames, rate, ctx in
      guard let ptr, let ctx else { return }
      let owner = Unmanaged<SystemAudioTap>.fromOpaque(ctx).takeUnretainedValue()
      owner.lock.lock()
      let fn = owner.handler
      owner.lock.unlock()
      fn?(ptr, Int(frames), rate)
    }

    guard let created = sync_tap_start(callback, userData, &tapRate, &status) else {
      lock.lock()
      self.handler = nil
      lock.unlock()
      throw SystemAudioTapError.startFailed(status)
    }

    lock.lock()
    self.session = created
    self.sampleRate = tapRate
    lock.unlock()
  }

  public func stop() {
    lock.lock()
    let existing = session
    session = nil
    handler = nil
    lock.unlock()

    if let existing {
      sync_tap_stop(existing)
    }
  }
}
