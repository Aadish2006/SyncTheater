import AVFoundation
import CSyncOpus
import Foundation

/// Continuous macOS AVAudioEngine output that renders both Phase N1 timed pulses
/// and live delayed PCM ring buffer frames using a wait-free atomic ring cursor
/// so the real-time CoreAudio callback never contends with network packet writes.
public final class HostTonePlayer: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private var sourceNode: AVAudioSourceNode?
  private let sampleRate: Double = 48_000.0
  private let configLock = NSLock()
  private let producerLock = NSLock()

  // Wait-free atomic sample/callback clock shared between CoreAudio callback and network writer
  private let cursor: OpaquePointer // SyncAtomicCursor*

  // Pre-allocated raw stereo ring buffers (4 seconds @ 48 kHz)
  private let liveCapacityFrames: Int = 48_000 * 4
  private let liveLeftRing: UnsafeMutablePointer<Float>
  private let liveRightRing: UnsafeMutablePointer<Float>

  // Producer-only stream state (never touched by CoreAudio callback)
  private var expectedNextLiveWriteSample: Int64?
  private var lastDriftMs: Double = 0
  private var playedFrames: UInt64 = 0
  private var lateFrameDrops: UInt64 = 0
  private var adaptiveExtraDelayMs: Int64 = 0
  private var cleanFramesStreak: Int = 0

  // Consumer / config state
  private var rmsLevel: Float = 0
  private var isLiveMuted = false
  private var activePulseStartSample: Int64 = 0
  private var activePulseTotalSamples: Int64 = 0
  private var activeFreqHz: Double = 880.0
  private var spatialProcessor: SpatialAudioProcessor

  public init() {
    self.cursor = sync_cursor_create()!
    self.liveLeftRing = .allocate(capacity: liveCapacityFrames)
    self.liveRightRing = .allocate(capacity: liveCapacityFrames)
    self.liveLeftRing.initialize(repeating: 0, count: liveCapacityFrames)
    self.liveRightRing.initialize(repeating: 0, count: liveCapacityFrames)
    self.spatialProcessor = SpatialAudioProcessor(
      config: DeviceConfigData(),
      sampleRate: sampleRate
    )
  }

  deinit {
    stop()
    liveLeftRing.deinitialize(count: liveCapacityFrames)
    liveLeftRing.deallocate()
    liveRightRing.deinitialize(count: liveCapacityFrames)
    liveRightRing.deallocate()
    sync_cursor_destroy(cursor)
  }

  public func start() throws {
    if sourceNode == nil {
      let format = AVAudioFormat(
        standardFormatWithSampleRate: sampleRate,
        channels: 2
      )!

      let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
        guard let self else { return noErr }
        let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let frames = Int(frameCount)

        let baseSample = sync_cursor_load_rendered(self.cursor)
        sync_cursor_store_rendered(self.cursor, baseSample + Int64(frames), MonotonicClock.nowUs())

        self.configLock.lock()
        let pulseStart = self.activePulseStartSample
        let pulseTotal = self.activePulseTotalSamples
        let freq = self.activeFreqHz
        let muted = self.isLiveMuted

        let fadeSamples = min(Int64(240), pulseTotal / 4)
        var sumSq: Double = 0
        let cap = Int64(self.liveCapacityFrames)

        for i in 0 ..< frames {
          let absSample = baseSample + Int64(i)
          let ringIdx = Int(((absSample % cap) + cap) % cap)

          var outL = muted ? 0.0 as Float : self.liveLeftRing[ringIdx]
          var outR = muted ? 0.0 as Float : self.liveRightRing[ringIdx]
          self.liveLeftRing[ringIdx] = 0
          self.liveRightRing[ringIdx] = 0

          if !muted {
            (outL, outR) = self.spatialProcessor.processSample(left: outL, right: outR)
          }

          if pulseTotal > 0 && absSample >= pulseStart && absSample < pulseStart + pulseTotal {
            let offset = absSample - pulseStart
            var env: Double = 1.0
            if fadeSamples > 0 {
              if offset < fadeSamples {
                env = Double(offset) / Double(fadeSamples)
              } else if offset > pulseTotal - fadeSamples {
                env = Double(pulseTotal - offset) / Double(fadeSamples)
              }
            }
            let phase = 2.0 * Double.pi * freq * Double(offset) / self.sampleRate
            let pulseVal = Float(sin(phase) * 0.35 * env)
            outL += pulseVal
            outR += pulseVal
          }

          if !muted {
            sumSq += 0.5 * (Double(outL * outL) + Double(outR * outR))
          }

          if abl.count >= 2 {
            abl[0].mData?.assumingMemoryBound(to: Float.self)[i] = outL
            abl[1].mData?.assumingMemoryBound(to: Float.self)[i] = outR
          } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
            ptr[i] = (outL + outR) * 0.5
          }
        }

        if frames > 0 {
          let instantRms = muted ? Float(0) : Float(sqrt(sumSq / Double(frames)))
          let alpha: Float = instantRms > self.rmsLevel ? 0.45 : 0.18
          self.rmsLevel = self.rmsLevel + alpha * (instantRms - self.rmsLevel)
        }
        self.configLock.unlock()

        return noErr
      }

      engine.attach(node)
      engine.connect(node, to: engine.mainMixerNode, format: format)
      self.sourceNode = node
    }
    if !engine.isRunning {
      try engine.start()
    }
  }

  public func ensureRunning() {
    if sourceNode == nil {
      try? start()
    } else if !engine.isRunning {
      try? engine.start()
    }
  }

  public func setLiveMuted(_ muted: Bool) {
    configLock.lock()
    isLiveMuted = muted
    if muted {
      spatialProcessor.resetFilterState()
    }
    configLock.unlock()
  }

  public func setSpatialConfig(_ config: DeviceConfigData) {
    configLock.lock()
    spatialProcessor.update(config: config)
    configLock.unlock()
  }

  public func currentSpatialConfig() -> DeviceConfigData {
    configLock.lock()
    defer { configLock.unlock() }
    return spatialProcessor.config
  }

  public func updateSpatialConfig(_ mutate: (inout DeviceConfigData) -> Void) -> DeviceConfigData {
    configLock.lock()
    var updated = spatialProcessor.config
    mutate(&updated)
    spatialProcessor.update(config: updated)
    configLock.unlock()
    return updated
  }

  public func currentRmsLevel() -> Float {
    configLock.lock()
    defer { configLock.unlock() }
    return rmsLevel
  }

  public func currentDriftMs() -> Double {
    producerLock.lock()
    defer { producerLock.unlock() }
    return lastDriftMs
  }

  public func currentPlayedFrames() -> UInt64 {
    producerLock.lock()
    defer { producerLock.unlock() }
    return playedFrames
  }

  public func currentLateDrops() -> UInt64 {
    producerLock.lock()
    defer { producerLock.unlock() }
    return lateFrameDrops
  }

  public func outputLatencyUs() -> Int64 {
    Int64(max(0.0, engine.outputNode.presentationLatency) * 1_000_000.0)
  }

  public func clearLiveBuffer() {
    producerLock.lock()
    liveLeftRing.update(repeating: 0, count: liveCapacityFrames)
    liveRightRing.update(repeating: 0, count: liveCapacityFrames)
    sync_cursor_release_fence()
    expectedNextLiveWriteSample = nil
    lastDriftMs = 0
    playedFrames = 0
    lateFrameDrops = 0
    adaptiveExtraDelayMs = 0
    cleanFramesStreak = 0
    producerLock.unlock()

    configLock.lock()
    rmsLevel = 0
    configLock.unlock()
  }

  public func enqueueLiveFrame(
    interleavedStereo48k: [Float],
    targetPlayTimeUs: Int64,
    subtractOutputLatency: Bool = false
  ) {
    let frameCount = interleavedStereo48k.count / 2
    guard frameCount > 0 else { return }
    ensureRunning()

    let nowUs = MonotonicClock.nowUs()
    let hwLatUs = subtractOutputLatency ? outputLatencyUs() : 0
    let renderedSnapshot = sync_cursor_load_rendered(cursor)
    let cbUs = sync_cursor_load_callback_us(cursor)
    let elapsedCbUs = cbUs > 0 ? max(0, nowUs - cbUs) : 0
    let estimatedCurrent = renderedSnapshot + Int64((Double(elapsedCbUs) / 1_000_000.0) * sampleRate)

    producerLock.lock()
    let effectiveDelayUs = (targetPlayTimeUs - nowUs) - hwLatUs + (adaptiveExtraDelayMs * 1_000)
    let idealWriteStart = estimatedCurrent + Int64((Double(effectiveDelayUs) / 1_000_000.0) * sampleRate)

    var writeStart = idealWriteStart
    var writeFrames = frameCount
    var hardJump = false
    var hadJitterEvent = false

    if let expected = expectedNextLiveWriteSample {
      let driftMs = Double(idealWriteStart - expected) * 1000.0 / sampleRate
      lastDriftMs = driftMs
      if abs(driftMs) > 22.0 {
        hadJitterEvent = true
      }
      if abs(driftMs) > 75.0 {
        hardJump = true
      } else if abs(driftMs) <= 6.0 {
        writeStart = expected
      } else {
        writeStart = expected
        writeFrames = driftMs > 0 ? (frameCount + 1) : max(1, frameCount - 1)
      }
    } else {
      hardJump = true
      if idealWriteStart + Int64(frameCount) <= renderedSnapshot + 96 {
        let lateUs = Int64(Double((renderedSnapshot + 96) - idealWriteStart) * 1_000_000.0 / sampleRate)
        if lateUs <= 35_000 {
          writeStart = renderedSnapshot + 240
          hadJitterEvent = true
        }
      }
    }

    if writeStart < renderedSnapshot + 96 {
      let lateSamples = (renderedSnapshot + 96) - writeStart
      if lateSamples <= 1680 {
        writeStart = renderedSnapshot + 96
        hadJitterEvent = true
      } else {
        lateFrameDrops += 1
        adaptiveExtraDelayMs = min(25, adaptiveExtraDelayMs + 3)
        cleanFramesStreak = 0
        producerLock.unlock()
        return
      }
    }

    if hadJitterEvent {
      adaptiveExtraDelayMs = min(25, adaptiveExtraDelayMs + 3)
      cleanFramesStreak = 0
    } else {
      cleanFramesStreak += 1
      if cleanFramesStreak >= 200 {
        cleanFramesStreak = 0
        if adaptiveExtraDelayMs > 0 {
          adaptiveExtraDelayMs -= 1
        }
      }
    }

    if writeStart - renderedSnapshot < Int64(liveCapacityFrames - writeFrames - 256) {
      let fadeSamples = hardJump ? min(32, writeFrames / 4) : 0
      let useInterp = (writeFrames != frameCount && frameCount > 1 && writeFrames > 1)
      let cap = Int64(liveCapacityFrames)
      for i in 0 ..< writeFrames {
        let absSample = writeStart + Int64(i)
        var l: Float
        var r: Float
        if useInterp {
          let srcPos = Double(i) * Double(frameCount - 1) / Double(writeFrames - 1)
          let idx0 = min(frameCount - 1, Int(srcPos))
          let idx1 = min(frameCount - 1, idx0 + 1)
          let frac = Float(srcPos - Double(idx0))
          l = interleavedStereo48k[idx0 * 2] + (interleavedStereo48k[idx1 * 2] - interleavedStereo48k[idx0 * 2]) * frac
          r = interleavedStereo48k[idx0 * 2 + 1] + (interleavedStereo48k[idx1 * 2 + 1] - interleavedStereo48k[idx0 * 2 + 1]) * frac
        } else {
          let srcIdx = min(frameCount - 1, (i * frameCount) / writeFrames)
          l = interleavedStereo48k[srcIdx * 2]
          r = interleavedStereo48k[srcIdx * 2 + 1]
        }
        if fadeSamples > 0 && i < fadeSamples {
          let w = Float(i) / Float(fadeSamples)
          l *= w
          r *= w
        }
        let idx = Int(((absSample % cap) + cap) % cap)
        liveLeftRing[idx] = l
        liveRightRing[idx] = r
      }
      sync_cursor_release_fence()
      expectedNextLiveWriteSample = writeStart + Int64(writeFrames)
      playedFrames += 1
    }
    producerLock.unlock()
  }

  public func schedulePulse(targetPlayTimeUs: Int64, frequencyHz: UInt16, durationMs: UInt16) {
    ensureRunning()
    let nowUs = MonotonicClock.nowUs()
    let delayUs = max(0, targetPlayTimeUs - nowUs)
    let delaySamples = Int64((Double(delayUs) / 1_000_000.0) * sampleRate)
    let totalSamples = Int64((Double(durationMs) / 1_000.0) * sampleRate)
    let curRendered = sync_cursor_load_rendered(cursor)

    configLock.lock()
    activePulseStartSample = curRendered + delaySamples
    activePulseTotalSamples = totalSamples
    activeFreqHz = Double(frequencyHz)
    configLock.unlock()
  }

  public func stop() {
    engine.stop()
    if let node = sourceNode {
      engine.detach(node)
      sourceNode = nil
    }
  }
}
