import Foundation

public struct ButterworthBiquadCoefficients: Sendable, Equatable {
  public let b0: Float
  public let b1: Float
  public let b2: Float
  public let a1: Float
  public let a2: Float

  /// Computes Audio EQ Cookbook 2nd-order Butterworth high-pass coefficients (Q = 1 / sqrt(2)).
  public static func highPass(cutoffHz: Double, sampleRate: Double) -> ButterworthBiquadCoefficients {
    let clampedCutoff = max(20.0, min(sampleRate * 0.45, cutoffHz))
    let w0 = 2.0 * Double.pi * clampedCutoff / sampleRate
    let cosW0 = cos(w0)
    let sinW0 = sin(w0)
    let q = sqrt(0.5)
    let alpha = sinW0 / (2.0 * q)
    let a0 = 1.0 + alpha

    return ButterworthBiquadCoefficients(
      b0: Float(((1.0 + cosW0) * 0.5) / a0),
      b1: Float((-(1.0 + cosW0)) / a0),
      b2: Float(((1.0 + cosW0) * 0.5) / a0),
      a1: Float((-2.0 * cosW0) / a0),
      a2: Float((1.0 - alpha) / a0)
    )
  }
}

/// Real-time safe Direct Form II Transposed stereo biquad filter + spatial channel mixer.
public struct SpatialAudioProcessor: Sendable {
  public private(set) var config: DeviceConfigData
  public private(set) var sampleRate: Double
  public private(set) var coeffs: ButterworthBiquadCoefficients

  private var z1L: Float = 0
  private var z2L: Float = 0
  private var z1R: Float = 0
  private var z2R: Float = 0

  public init(config: DeviceConfigData = DeviceConfigData(), sampleRate: Double = 48_000.0) {
    self.config = config
    self.sampleRate = sampleRate
    self.coeffs = ButterworthBiquadCoefficients.highPass(
      cutoffHz: Double(config.highPassCutoffHz),
      sampleRate: sampleRate
    )
  }

  public mutating func update(config newConfig: DeviceConfigData) {
    let wasHpfEnabled = config.highPassEnabled
    let oldCutoff = config.highPassCutoffHz
    config = newConfig
    if newConfig.highPassCutoffHz != oldCutoff || (!wasHpfEnabled && newConfig.highPassEnabled) {
      coeffs = ButterworthBiquadCoefficients.highPass(
        cutoffHz: Double(newConfig.highPassCutoffHz),
        sampleRate: sampleRate
      )
      resetFilterState()
    } else if !newConfig.highPassEnabled {
      resetFilterState()
    }
  }

  public mutating func resetFilterState() {
    z1L = 0
    z2L = 0
    z1R = 0
    z2R = 0
  }

  @inline(__always)
  public static func mixStereo(left inL: Float, right inR: Float, role: SpeakerRole) -> (Float, Float) {
    switch role {
    case .full:
      return (inL, inR)
    case .left:
      return (inL, inL)
    case .right:
      return (inR, inR)
    case .rearLeft:
      let rear = inL * 0.85
      return (rear, rear)
    case .rearRight:
      let rear = inR * 0.85
      return (rear, rear)
    }
  }

  @inline(__always)
  public mutating func processSample(left inL: Float, right inR: Float) -> (Float, Float) {
    let (mixedL, mixedR) = Self.mixStereo(left: inL, right: inR, role: config.speakerRole)
    let gain = Float(min(config.volumePermille, 1000)) / 1000.0
    var outL = mixedL * gain
    var outR = mixedR * gain

    if config.highPassEnabled {
      let yL = coeffs.b0 * outL + z1L
      z1L = coeffs.b1 * outL - coeffs.a1 * yL + z2L
      z2L = coeffs.b2 * outL - coeffs.a2 * yL
      outL = yL

      let yR = coeffs.b0 * outR + z1R
      z1R = coeffs.b1 * outR - coeffs.a1 * yR + z2R
      z2R = coeffs.b2 * outR - coeffs.a2 * yR
      outR = yR
    }

    return (max(-1.0, min(1.0, outL)), max(-1.0, min(1.0, outR)))
  }
}
