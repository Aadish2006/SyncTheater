import AVFoundation
import Foundation

/// Continuous macOS AVAudioEngine output that renders both Phase N1 timed pulses
/// and Phase N2 live Host-as-a-Node delayed PCM ring buffer frames.
public final class HostTonePlayer: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private var sourceNode: AVAudioSourceNode?
  private let sampleRate: Double = 48_000.0
  private let lock = NSLock()

  private var renderedSamples: Int64 = 0
  private var lastCallbackUs: Int64 = 0
  private var lastDriftMs: Double = 0
  private var rmsLevel: Float = 0
  private var playedFrames: UInt64 = 0
  private var lateFrameDrops: UInt64 = 0

  // Phase N1 timed pulse state
  private var activePulseStartSample: Int64 = 0
  private var activePulseTotalSamples: Int64 = 0
  private var activeFreqHz: Double = 880.0

  // Phase N2 live Host-as-a-Node ring buffer (4 seconds stereo @ 48 kHz)
  private let liveCapacityFrames: Int = 48_000 * 4
  private var liveLeftRing: [Float]
  private var liveRightRing: [Float]
  private var expectedNextLiveWriteSample: Int64?
  private var isLiveMuted = false

  // Phase N3 Host spatial mix + HPF + volume
  private var spatialProcessor: SpatialAudioProcessor

  public init() {
    self.liveLeftRing = [Float](repeating: 0, count: liveCapacityFrames)
    self.liveRightRing = [Float](repeating: 0, count: liveCapacityFrames)
    self.spatialProcessor = SpatialAudioProcessor(
      config: DeviceConfigData(),
      sampleRate: sampleRate
    )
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

      self.lock.lock()
      let baseSample = self.renderedSamples
      let pulseStart = self.activePulseStartSample
      let pulseTotal = self.activePulseTotalSamples
      let freq = self.activeFreqHz
      let muted = self.isLiveMuted
      self.renderedSamples += Int64(frames)
      self.lastCallbackUs = MonotonicClock.nowUs()

      let fadeSamples = min(Int64(240), pulseTotal / 4)
      var sumSq: Double = 0

      for i in 0 ..< frames {
        let absSample = baseSample + Int64(i)
        let ringIdx = Int(((absSample % Int64(self.liveCapacityFrames)) + Int64(self.liveCapacityFrames)) % Int64(self.liveCapacityFrames))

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

      self.lock.unlock()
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
    lock.lock()
    isLiveMuted = muted
    if muted {
      spatialProcessor.resetFilterState()
    }
    lock.unlock()
  }

  public func setSpatialConfig(_ config: DeviceConfigData) {
    lock.lock()
    spatialProcessor.update(config: config)
    lock.unlock()
  }

  public func currentSpatialConfig() -> DeviceConfigData {
    lock.lock()
    defer { lock.unlock() }
    return spatialProcessor.config
  }

  public func updateSpatialConfig(_ mutate: (inout DeviceConfigData) -> Void) -> DeviceConfigData {
    lock.lock()
    var updated = spatialProcessor.config
    mutate(&updated)
    spatialProcessor.update(config: updated)
    lock.unlock()
    return updated
  }

  public func currentRmsLevel() -> Float {
    lock.lock()
    defer { lock.unlock() }
    return rmsLevel
  }

  public func currentDriftMs() -> Double {
    lock.lock()
    defer { lock.unlock() }
    return lastDriftMs
  }

  public func currentPlayedFrames() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return playedFrames
  }

  public func currentLateDrops() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    return lateFrameDrops
  }

  public func outputLatencyUs() -> Int64 {
    Int64(max(0.0, engine.outputNode.presentationLatency) * 1_000_000.0)
  }

  public func clearLiveBuffer() {
    lock.lock()
    liveLeftRing.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    liveRightRing.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    expectedNextLiveWriteSample = nil
    lastDriftMs = 0
    rmsLevel = 0
    playedFrames = 0
    lateFrameDrops = 0
    lock.unlock()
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
    let effectiveDelayUs = (targetPlayTimeUs - nowUs) - hwLatUs

    lock.lock()
    let elapsedCbUs = lastCallbackUs > 0 ? max(0, nowUs - lastCallbackUs) : 0
    let estimatedCurrent = renderedSamples + Int64((Double(elapsedCbUs) / 1_000_000.0) * sampleRate)
    let idealWriteStart = estimatedCurrent + Int64((Double(effectiveDelayUs) / 1_000_000.0) * sampleRate)

    var writeStart = idealWriteStart
    var writeFrames = frameCount
    var hardJump = false

    if let expected = expectedNextLiveWriteSample {
      let driftMs = Double(idealWriteStart - expected) * 1000.0 / sampleRate
      lastDriftMs = driftMs
      if abs(driftMs) > 75.0 {
        hardJump = true
      } else if abs(driftMs) <= 3.0 {
        writeStart = expected
      } else {
        let nudge = abs(driftMs) > 20.0 ? 2 : 1
        writeStart = expected
        writeFrames = driftMs > 0 ? (frameCount + nudge) : max(1, frameCount - nudge)
      }
    } else {
      hardJump = true
      if idealWriteStart + Int64(frameCount) <= renderedSamples {
        let lateUs = Int64(Double(renderedSamples - idealWriteStart) * 1_000_000.0 / sampleRate)
        if lateUs <= 35_000 {
          writeStart = renderedSamples + 240
        }
      }
    }

    if writeStart + Int64(writeFrames) <= renderedSamples {
      let lateSamples = renderedSamples - writeStart
      if lateSamples <= 1680 {
        writeStart = renderedSamples + 96
      } else {
        lateFrameDrops += 1
        lock.unlock()
        return
      }
    }

    if writeStart - renderedSamples < Int64(liveCapacityFrames - writeFrames - 256) {
      let fadeSamples = hardJump ? min(32, writeFrames / 4) : 0
      for i in 0 ..< writeFrames {
        let absSample = writeStart + Int64(i)
        if absSample < renderedSamples { continue }
        let srcIdx = min(frameCount - 1, (i * frameCount) / writeFrames)
        var l = interleavedStereo48k[srcIdx * 2]
        var r = interleavedStereo48k[srcIdx * 2 + 1]
        if fadeSamples > 0 && i < fadeSamples {
          let w = Float(i) / Float(fadeSamples)
          l *= w
          r *= w
        }
        let idx = Int(((absSample % Int64(liveCapacityFrames)) + Int64(liveCapacityFrames)) % Int64(liveCapacityFrames))
        liveLeftRing[idx] = l
        liveRightRing[idx] = r
      }
      expectedNextLiveWriteSample = writeStart + Int64(writeFrames)
      playedFrames += 1
    }
    lock.unlock()
  }

  public func schedulePulse(targetPlayTimeUs: Int64, frequencyHz: UInt16, durationMs: UInt16) {
    ensureRunning()
    let nowUs = MonotonicClock.nowUs()
    let delayUs = max(0, targetPlayTimeUs - nowUs)
    let delaySamples = Int64((Double(delayUs) / 1_000_000.0) * sampleRate)
    let totalSamples = Int64((Double(durationMs) / 1_000.0) * sampleRate)

    lock.lock()
    activePulseStartSample = renderedSamples + delaySamples
    activePulseTotalSamples = totalSamples
    activeFreqHz = Double(frequencyHz)
    lock.unlock()
  }

  public func stop() {
    engine.stop()
    if let node = sourceNode {
      engine.detach(node)
      sourceNode = nil
    }
  }
}
