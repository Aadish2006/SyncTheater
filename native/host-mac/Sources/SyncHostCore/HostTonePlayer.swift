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
    guard sourceNode == nil else { return }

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

      let fadeSamples = min(Int64(240), pulseTotal / 4)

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

        if abl.count >= 2 {
          abl[0].mData?.assumingMemoryBound(to: Float.self)[i] = outL
          abl[1].mData?.assumingMemoryBound(to: Float.self)[i] = outR
        } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
          ptr[i] = (outL + outR) * 0.5
        }
      }

      self.lock.unlock()
      return noErr
    }

    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    try engine.start()
    self.sourceNode = node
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

  public func clearLiveBuffer() {
    lock.lock()
    liveLeftRing.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    liveRightRing.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    expectedNextLiveWriteSample = nil
    lock.unlock()
  }

  public func enqueueLiveFrame(interleavedStereo48k: [Float], targetPlayTimeUs: Int64) {
    let frameCount = interleavedStereo48k.count / 2
    guard frameCount > 0 else { return }

    let nowUs = MonotonicClock.nowUs()
    let delayUs = max(0, targetPlayTimeUs - nowUs)
    let delaySamples = Int64((Double(delayUs) / 1_000_000.0) * sampleRate)
    let snapToleranceSamples = Int64(sampleRate * 0.015)

    lock.lock()
    let current = renderedSamples
    var writeStart = current + delaySamples
    if let expected = expectedNextLiveWriteSample,
       abs(writeStart - expected) <= snapToleranceSamples {
      writeStart = expected
    }

    if writeStart - current < Int64(liveCapacityFrames - frameCount - 256) {
      for i in 0 ..< frameCount {
        let absSample = writeStart + Int64(i)
        if absSample < current { continue }
        let idx = Int(((absSample % Int64(liveCapacityFrames)) + Int64(liveCapacityFrames)) % Int64(liveCapacityFrames))
        liveLeftRing[idx] = interleavedStereo48k[i * 2]
        liveRightRing[idx] = interleavedStereo48k[i * 2 + 1]
      }
      expectedNextLiveWriteSample = writeStart + Int64(frameCount)
    }
    lock.unlock()
  }

  public func schedulePulse(targetPlayTimeUs: Int64, frequencyHz: UInt16, durationMs: UInt16) {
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
