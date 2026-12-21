#include "sync_win/opus_codec.hpp"

#include <opus.h>

namespace sync_win {

OpusEncoderWrapper::~OpusEncoderWrapper() {
  shutdown();
}

bool OpusEncoderWrapper::init(int sampleRate, int channels, int bitrate) {
  shutdown();
  int err = OPUS_OK;
  encoder_ = opus_encoder_create(sampleRate, channels, OPUS_APPLICATION_AUDIO, &err);
  if (err != OPUS_OK || !encoder_) {
    encoder_ = nullptr;
    return false;
  }
  channels_ = channels;
  opus_encoder_ctl(encoder_, OPUS_SET_BITRATE(bitrate));
  opus_encoder_ctl(encoder_, OPUS_SET_COMPLEXITY(5));
  opus_encoder_ctl(encoder_, OPUS_SET_SIGNAL(OPUS_SIGNAL_MUSIC));
  opus_encoder_ctl(encoder_, OPUS_SET_INBAND_FEC(1));
  opus_encoder_ctl(encoder_, OPUS_SET_PACKET_LOSS_PERC(3));
  opus_encoder_ctl(encoder_, OPUS_SET_DTX(0));
  return true;
}

void OpusEncoderWrapper::shutdown() {
  if (encoder_) {
    opus_encoder_destroy(encoder_);
    encoder_ = nullptr;
  }
}

int OpusEncoderWrapper::encode(const float* pcmInterleaved,
                               int frameSize,
                               uint8_t* outBytes,
                               int maxOutBytes) {
  if (!encoder_ || !pcmInterleaved || !outBytes || maxOutBytes <= 0) {
    return -1;
  }
  return opus_encode_float(encoder_, pcmInterleaved, frameSize, outBytes, maxOutBytes);
}

OpusDecoderWrapper::~OpusDecoderWrapper() {
  shutdown();
}

bool OpusDecoderWrapper::init(int sampleRate, int channels) {
  shutdown();
  int err = OPUS_OK;
  decoder_ = opus_decoder_create(sampleRate, channels, &err);
  if (err != OPUS_OK || !decoder_) {
    decoder_ = nullptr;
    return false;
  }
  channels_ = channels;
  return true;
}

void OpusDecoderWrapper::shutdown() {
  if (decoder_) {
    opus_decoder_destroy(decoder_);
    decoder_ = nullptr;
  }
}

int OpusDecoderWrapper::decode(const uint8_t* opusBytes,
                               int opusLen,
                               float* outPcmInterleaved,
                               int maxFrameSize) {
  if (!decoder_ || !outPcmInterleaved || maxFrameSize <= 0) {
    return -1;
  }
  return opus_decode_float(decoder_, opusBytes, opusLen, outPcmInterleaved, maxFrameSize, 0);
}

} // namespace sync_win
