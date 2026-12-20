import AVFoundation
import Foundation

/// Continuous macOS AVAudioEngine output that renders timed sine-wave pulses
/// at exact Host monotonic timestamps for Phase N1 acoustic verification.
public final class HostTonePlayer: @unchecked Sendable {
  private let engine = AVAudioEngine()
  private var sourceNode: AVAudioSourceNode?
  private let sampleRate: Double = 48_000.0
  private let lock = NSLock()

  private var renderedSamples: Int64 = 0
  private var activePulseStartSample: Int64 = 0
  private var activePulseTotalSamples: Int64 = 0
  private var activeFreqHz: Double = 880.0

  public init() {}

  public func start() throws {
    guard sourceNode == nil else { return }

    let format = AVAudioFormat(
      standardFormatWithSampleRate: sampleRate,
      channels: 2
    )!

    let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
      guard let self else { return noErr }
      let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
      let frames = Int64(frameCount)

      self.lock.lock()
      let baseSample = self.renderedSamples
      let pulseStart = self.activePulseStartSample
      let pulseTotal = self.activePulseTotalSamples
      let freq = self.activeFreqHz
      self.renderedSamples += frames
      self.lock.unlock()

      let fadeSamples = min(Int64(240), pulseTotal / 4) // 5ms fade-in/out

      for i in 0 ..< Int(frames) {
        let absSample = baseSample + Int64(i)
        var sampleValue: Float = 0.0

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
          sampleValue = Float(sin(phase) * 0.35 * env)
        }

        for buf in abl {
          if let ptr = buf.mData?.assumingMemoryBound(to: Float.self) {
            ptr[i] = sampleValue
          }
        }
      }

      return noErr
    }

    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    try engine.start()
    self.sourceNode = node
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
