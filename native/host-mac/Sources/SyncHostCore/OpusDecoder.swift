import CSyncOpus
import Foundation

public enum OpusDecoderError: Error {
  case createFailed(Int32)
}

/// Decodes 10 ms (480-frame) stereo 48 kHz Opus packets into Float32 PCM,
/// with Opus Packet Loss Concealment (PLC) when incoming sequence numbers skip.
public final class OpusStreamDecoder: @unchecked Sendable {
  public static let sampleRate: Int32 = 48_000
  public static let channels: Int32 = 2
  public static let maxFrameSize: Int32 = 960

  private var decoder: OpaquePointer?
  private var pcmBuffer = [Float](repeating: 0, count: Int(maxFrameSize) * Int(channels))

  public init() throws {
    var err: Int32 = 0
    guard let dec = sync_opus_decoder_create(Self.sampleRate, Self.channels, &err) else {
      throw OpusDecoderError.createFailed(err)
    }
    self.decoder = dec
  }

  deinit {
    if let dec = decoder {
      sync_opus_decoder_destroy(dec)
    }
  }

  public func reset() {
    if let dec = decoder {
      sync_opus_decoder_reset(dec)
    }
  }

  public func decodePacket(_ opusBytes: Data) -> [Float]? {
    guard let dec = decoder, !opusBytes.isEmpty else { return nil }
    let decodedFrames = opusBytes.withUnsafeBytes { rawBuf -> Int32 in
      guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return -1 }
      return pcmBuffer.withUnsafeMutableBufferPointer { outBuf in
        sync_opus_decode_float(dec, base, Int32(opusBytes.count), outBuf.baseAddress, Self.maxFrameSize)
      }
    }
    guard decodedFrames > 0 else { return nil }
    return Array(pcmBuffer[0 ..< Int(decodedFrames) * Int(Self.channels)])
  }

  public func concealLoss(frameCount: Int32 = 480) -> [Float]? {
    guard let dec = decoder else { return nil }
    let decodedFrames = pcmBuffer.withUnsafeMutableBufferPointer { outBuf in
      sync_opus_decode_float(dec, nil, 0, outBuf.baseAddress, min(Self.maxFrameSize, frameCount))
    }
    guard decodedFrames > 0 else { return nil }
    return Array(pcmBuffer[0 ..< Int(decodedFrames) * Int(Self.channels)])
  }

  /// Recover a lost frame using in-band LBRR FEC embedded inside the *next* Opus packet.
  public func decodeFec(nextPacketBytes: Data, frameCount: Int32 = 480) -> [Float]? {
    guard let dec = decoder, !nextPacketBytes.isEmpty else { return nil }
    let decodedFrames = nextPacketBytes.withUnsafeBytes { rawBuf -> Int32 in
      guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return -1 }
      return pcmBuffer.withUnsafeMutableBufferPointer { outBuf in
        sync_opus_decode_fec_float(
          dec,
          base,
          Int32(nextPacketBytes.count),
          outBuf.baseAddress,
          min(Self.maxFrameSize, frameCount)
        )
      }
    }
    guard decodedFrames > 0 else { return nil }
    return Array(pcmBuffer[0 ..< Int(decodedFrames) * Int(Self.channels)])
  }
}
