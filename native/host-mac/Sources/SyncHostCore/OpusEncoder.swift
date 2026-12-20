import CSyncOpus
import Foundation

public enum OpusEncoderError: Error {
  case createFailed(Int32)
  case encodeFailed(Int32)
}

/// Encodes 48 kHz interleaved stereo Float32 audio into 10 ms (480-frame) Opus packets.
/// Linearly resamples on the fly if the macOS audio device runs at another rate (e.g. 44.1 kHz).
public final class OpusStreamEncoder: @unchecked Sendable {
  public static let targetSampleRate: Int32 = 48_000
  public static let channels: Int32 = 2
  public static let frameSize: Int32 = 480 // 10 ms @ 48 kHz

  private var encoder: OpaquePointer?
  private var resampleAccumulator: [Float] = []
  private var resampleCursor: Double = 0
  private var encodedPacketBuffer = [UInt8](repeating: 0, count: 1200)

  public init(bitrateBps: Int32 = 128_000) throws {
    var err: Int32 = 0
    guard let enc = sync_opus_encoder_create(
      Self.targetSampleRate,
      Self.channels,
      bitrateBps,
      &err
    ) else {
      throw OpusEncoderError.createFailed(err)
    }
    self.encoder = enc
  }

  deinit {
    if let enc = encoder {
      sync_opus_encoder_destroy(enc)
    }
  }

  public func reset() {
    resampleAccumulator.removeAll(keepingCapacity: true)
    resampleCursor = 0
  }

  /// Accepts interleaved stereo Float32 samples at `inputSampleRate` and emits
  /// 10 ms (480-frame @ 48 kHz) stereo PCM chunks + their encoded Opus payloads.
  public func pushAudio(
    interleavedStereo: UnsafePointer<Float>,
    frameCount: Int,
    inputSampleRate: Double
  ) -> [(pcm48k: [Float], opus: Data)] {
    guard frameCount > 0, let enc = encoder else { return [] }

    if abs(inputSampleRate - Double(Self.targetSampleRate)) < 1.0 {
      let totalFloats = frameCount * 2
      resampleAccumulator.append(
        contentsOf: UnsafeBufferPointer(start: interleavedStereo, count: totalFloats)
      )
    } else {
      let step = inputSampleRate / Double(Self.targetSampleRate)
      let maxInIndex = frameCount - 1
      var pos = resampleCursor

      while pos < Double(maxInIndex) {
        let i0 = Int(pos)
        let i1 = min(maxInIndex, i0 + 1)
        let frac = Float(pos - Double(i0))

        let l0 = interleavedStereo[i0 * 2]
        let l1 = interleavedStereo[i1 * 2]
        let r0 = interleavedStereo[i0 * 2 + 1]
        let r1 = interleavedStereo[i1 * 2 + 1]

        resampleAccumulator.append(l0 + (l1 - l0) * frac)
        resampleAccumulator.append(r0 + (r1 - r0) * frac)
        pos += step
      }
      resampleCursor = pos - Double(maxInIndex)
    }

    let floatsPerPacket = Int(Self.frameSize) * Int(Self.channels)
    var outputs: [(pcm48k: [Float], opus: Data)] = []

    while resampleAccumulator.count >= floatsPerPacket {
      let pcmChunk = Array(resampleAccumulator[0 ..< floatsPerPacket])
      resampleAccumulator.removeFirst(floatsPerPacket)

      let encodedBytes = pcmChunk.withUnsafeBufferPointer { pcmPtr in
        encodedPacketBuffer.withUnsafeMutableBufferPointer { outPtr in
          sync_opus_encode_float(
            enc,
            pcmPtr.baseAddress,
            Self.frameSize,
            outPtr.baseAddress,
            Int32(outPtr.count)
          )
        }
      }

      if encodedBytes > 0 {
        let opusData = Data(encodedPacketBuffer[0 ..< Int(encodedBytes)])
        outputs.append((pcm48k: pcmChunk, opus: opusData))
      }
    }

    return outputs
  }
}
