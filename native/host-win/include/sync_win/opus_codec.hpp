#pragma once

#include <cstdint>
#include <vector>

struct OpusEncoder;
struct OpusDecoder;

namespace sync_win {

class OpusEncoderWrapper {
public:
  OpusEncoderWrapper() = default;
  ~OpusEncoderWrapper();

  OpusEncoderWrapper(const OpusEncoderWrapper&) = delete;
  OpusEncoderWrapper& operator=(const OpusEncoderWrapper&) = delete;

  bool init(int sampleRate = 48000, int channels = 2, int bitrate = 128000);
  void shutdown();

  // Encodes exactly `frameSize` stereo float samples (480 for 10 ms @ 48 kHz).
  int encode(const float* pcmInterleaved, int frameSize, uint8_t* outBytes, int maxOutBytes);

private:
  OpusEncoder* encoder_ = nullptr;
  int channels_ = 2;
};

class OpusDecoderWrapper {
public:
  OpusDecoderWrapper() = default;
  ~OpusDecoderWrapper();

  OpusDecoderWrapper(const OpusDecoderWrapper&) = delete;
  OpusDecoderWrapper& operator=(const OpusDecoderWrapper&) = delete;

  bool init(int sampleRate = 48000, int channels = 2);
  void shutdown();

  // Pass opusBytes == nullptr or opusLen == 0 to invoke Opus PLC.
  int decode(const uint8_t* opusBytes, int opusLen, float* outPcmInterleaved, int maxFrameSize);

private:
  OpusDecoder* decoder_ = nullptr;
  int channels_ = 2;
};

} // namespace sync_win
