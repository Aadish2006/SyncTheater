#include <aaudio/AAudio.h>
#include <arpa/inet.h>
#include <errno.h>
#include <jni.h>
#include <netinet/in.h>
#include <opus.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "sync_packet.h"

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kSyncBurstSize = 15;
constexpr int64_t kPingIntervalUs = 30000;
constexpr int64_t kBackgroundSyncIntervalUs = 8000000;
constexpr int32_t kOpusSampleRate = 48000;
constexpr int32_t kOpusChannels = 2;
constexpr int32_t kOpusMaxFrames = 960;

int64_t monotonicNowUs() {
  struct timespec ts {};
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000000LL +
         static_cast<int64_t>(ts.tv_nsec) / 1000LL;
}

struct SyncSample {
  int64_t rttUs;
  int64_t offsetUs;
};

struct DeviceAudioConfig {
  uint8_t speakerRole = SYNC_ROLE_FULL;
  bool highPassEnabled = false;
  uint16_t highPassCutoffHz = 220;
  uint16_t volumePermille = 1000;
  int16_t serverOffsetMs = 0;
};

struct StereoBiquad {
  float b0 = 1.0f;
  float b1 = 0.0f;
  float b2 = 0.0f;
  float a1 = 0.0f;
  float a2 = 0.0f;
  float z1L = 0.0f;
  float z2L = 0.0f;
  float z1R = 0.0f;
  float z2R = 0.0f;

  void ConfigureHighPass(double cutoffHz, double sampleRate) {
    const double clamped = std::clamp(cutoffHz, 20.0, sampleRate * 0.45);
    const double w0 = 2.0 * kPi * clamped / sampleRate;
    const double cosW0 = std::cos(w0);
    const double sinW0 = std::sin(w0);
    const double q = std::sqrt(0.5);
    const double alpha = sinW0 / (2.0 * q);
    const double a0 = 1.0 + alpha;

    b0 = static_cast<float>(((1.0 + cosW0) * 0.5) / a0);
    b1 = static_cast<float>((-(1.0 + cosW0)) / a0);
    b2 = static_cast<float>(((1.0 + cosW0) * 0.5) / a0);
    a1 = static_cast<float>((-2.0 * cosW0) / a0);
    a2 = static_cast<float>((1.0 - alpha) / a0);
  }

  void Reset() {
    z1L = 0.0f;
    z2L = 0.0f;
    z1R = 0.0f;
    z2R = 0.0f;
  }
};

class AAudioLivePlayer {
 public:
  ~AAudioLivePlayer() { Stop(); }

  bool Start() {
    if (stream_ != nullptr) return true;

    int opusErr = OPUS_OK;
    decoder_ = opus_decoder_create(kOpusSampleRate, kOpusChannels, &opusErr);
    if (!decoder_ || opusErr != OPUS_OK) {
      return false;
    }

    AAudioStreamBuilder* builder = nullptr;
    if (AAudio_createStreamBuilder(&builder) != AAUDIO_OK || !builder) {
      opus_decoder_destroy(decoder_);
      decoder_ = nullptr;
      return false;
    }

    AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setUsage(builder, AAUDIO_USAGE_MEDIA);
    AAudioStreamBuilder_setContentType(builder, AAUDIO_CONTENT_TYPE_MUSIC);
    AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setChannelCount(builder, 2);
    AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setDataCallback(builder, &AAudioLivePlayer::OnAudioReady, this);

    AAudioStream* stream = nullptr;
    aaudio_result_t res = AAudioStreamBuilder_openStream(builder, &stream);
    AAudioStreamBuilder_delete(builder);

    if (res != AAUDIO_OK || !stream) {
      opus_decoder_destroy(decoder_);
      decoder_ = nullptr;
      return false;
    }

    sampleRate_ = AAudioStream_getSampleRate(stream);
    ringCapacityFrames_ = sampleRate_ * 4;
    ringLeft_.assign(ringCapacityFrames_, 0);
    ringRight_.assign(ringCapacityFrames_, 0);
    expectedWriteSample_ = -1;
    lastOpusSeq_ = 0;
    hasOpusSeq_ = false;
    renderedSamples_ = 0;
    lastCallbackUs_ = monotonicNowUs();
    {
      std::lock_guard<std::mutex> lock(mutex_);
      hpf_.ConfigureHighPass(static_cast<double>(config_.highPassCutoffHz),
                             static_cast<double>(sampleRate_));
      hpf_.Reset();
    }

    if (AAudioStream_requestStart(stream) != AAUDIO_OK) {
      AAudioStream_close(stream);
      opus_decoder_destroy(decoder_);
      decoder_ = nullptr;
      return false;
    }

    stream_ = stream;
    return true;
  }

  int32_t SampleRate() const { return sampleRate_; }
  double LastDriftMs() const { return lastDriftMs_.load(); }
  float RmsLevel() const { return rmsLevel_.load(); }

  void SetLocalMuted(bool muted) { localMuted_.store(muted); }
  bool IsLocalMuted() const { return localMuted_.load(); }

  void ResetForReconnect() {
    std::lock_guard<std::mutex> lock(mutex_);
    std::fill(ringLeft_.begin(), ringLeft_.end(), 0);
    std::fill(ringRight_.begin(), ringRight_.end(), 0);
    expectedWriteSample_ = -1;
    hasOpusSeq_ = false;
    lastOpusSeq_ = 0;
    pulseTotalSamples_ = 0;
    hpf_.Reset();
    if (decoder_ != nullptr) {
      opus_decoder_ctl(decoder_, OPUS_RESET_STATE);
    }
  }

  void SetManualOffsetMs(int32_t offsetMs) {
    manualOffsetMs_.store(std::clamp<int32_t>(offsetMs, -150, 150));
  }

  int32_t ManualOffsetMs() const { return manualOffsetMs_.load(); }

  void UpdateDeviceConfig(const SyncDeviceConfigPayload& payload) {
    std::lock_guard<std::mutex> lock(mutex_);
    const bool prevHpf = config_.highPassEnabled;
    const uint16_t prevCutoff = config_.highPassCutoffHz;

    config_.speakerRole = payload.speakerRole <= SYNC_ROLE_REAR_RIGHT
                              ? payload.speakerRole
                              : SYNC_ROLE_FULL;
    config_.highPassEnabled = payload.highPassEnabled != 0;
    config_.highPassCutoffHz =
        payload.highPassCutoffHz >= 20 ? payload.highPassCutoffHz : 220;
    config_.volumePermille = std::min<uint16_t>(payload.volumePermille, 1000);
    config_.serverOffsetMs =
        std::clamp<int16_t>(payload.latencyOffsetMs, -150, 150);

    if (config_.highPassCutoffHz != prevCutoff ||
        (!prevHpf && config_.highPassEnabled)) {
      hpf_.ConfigureHighPass(static_cast<double>(config_.highPassCutoffHz),
                             static_cast<double>(sampleRate_));
      hpf_.Reset();
    } else if (!config_.highPassEnabled && prevHpf) {
      hpf_.Reset();
    }
  }

  DeviceAudioConfig CurrentConfig() {
    std::lock_guard<std::mutex> lock(mutex_);
    return config_;
  }

  void SchedulePulse(int64_t targetHostTimeUs, int64_t clockOffsetUs,
                     uint16_t frequencyHz, uint16_t durationMs) {
    std::lock_guard<std::mutex> lock(mutex_);
    const int64_t totalOffsetUs =
        (static_cast<int64_t>(config_.serverOffsetMs) +
         static_cast<int64_t>(manualOffsetMs_.load())) *
        1000LL;
    const int64_t targetLocalUs = targetHostTimeUs - clockOffsetUs + totalOffsetUs;
    const int64_t delayUs = std::max<int64_t>(0, targetLocalUs - monotonicNowUs());
    const int64_t delaySamples =
        (delayUs * static_cast<int64_t>(sampleRate_)) / 1000000LL;
    const int64_t totalSamples =
        (static_cast<int64_t>(durationMs) * static_cast<int64_t>(sampleRate_)) / 1000LL;

    pulseStartSample_ = renderedSamples_ + delaySamples;
    pulseTotalSamples_ = totalSamples;
    pulseFreqHz_ = static_cast<double>(frequencyHz);
  }

  bool EnqueueOpusPacket(const uint8_t* opusBytes, int32_t opusLen, uint32_t seq,
                         int64_t targetHostTimeUs, int64_t clockOffsetUs) {
    if (!decoder_ || !stream_ || ringCapacityFrames_ <= 0) return false;

    int16_t decoded48k[kOpusMaxFrames * kOpusChannels];

    // Conceal up to 3 dropped 10ms packets smoothly using Opus PLC
    if (hasOpusSeq_ && seq > lastOpusSeq_ + 1) {
      const uint32_t missing = std::min<uint32_t>(3, seq - lastOpusSeq_ - 1);
      for (uint32_t m = 0; m < missing; ++m) {
        int plcFrames = opus_decode(decoder_, nullptr, 0, decoded48k, 480, 0);
        if (plcFrames > 0) {
          const int64_t plcTarget =
              targetHostTimeUs - static_cast<int64_t>(missing - m) * 10000LL;
          WriteDecodedPcm(decoded48k, plcFrames, plcTarget, clockOffsetUs);
        }
      }
    }
    hasOpusSeq_ = true;
    lastOpusSeq_ = seq;

    int decodedFrames = opus_decode(decoder_, opusBytes, opusLen,
                                    decoded48k, kOpusMaxFrames, 0);
    if (decodedFrames <= 0) {
      return false;
    }

    return WriteDecodedPcm(decoded48k, decodedFrames, targetHostTimeUs, clockOffsetUs);
  }

  void Stop() {
    if (stream_ != nullptr) {
      AAudioStream_requestStop(stream_);
      AAudioStream_close(stream_);
      stream_ = nullptr;
    }
    if (decoder_ != nullptr) {
      opus_decoder_destroy(decoder_);
      decoder_ = nullptr;
    }
  }

 private:
  bool WriteDecodedPcm(const int16_t* decoded48k, int decodedFrames,
                       int64_t targetHostTimeUs, int64_t clockOffsetUs) {
    const int16_t* pcmPtr = decoded48k;
    int outFrames = decodedFrames;
    std::vector<int16_t> resampled;

    if (sampleRate_ != kOpusSampleRate) {
      const double ratio =
          static_cast<double>(kOpusSampleRate) / static_cast<double>(sampleRate_);
      outFrames = std::max(1, static_cast<int>(std::llround(decodedFrames / ratio)));
      resampled.resize(outFrames * 2);
      for (int i = 0; i < outFrames; ++i) {
        const double srcPos = i * ratio;
        const int idx0 = std::min(decodedFrames - 1, static_cast<int>(srcPos));
        const int idx1 = std::min(decodedFrames - 1, idx0 + 1);
        const double frac = srcPos - idx0;
        resampled[i * 2] = static_cast<int16_t>(
            decoded48k[idx0 * 2] + (decoded48k[idx1 * 2] - decoded48k[idx0 * 2]) * frac);
        resampled[i * 2 + 1] = static_cast<int16_t>(
            decoded48k[idx0 * 2 + 1] +
            (decoded48k[idx1 * 2 + 1] - decoded48k[idx0 * 2 + 1]) * frac);
      }
      pcmPtr = resampled.data();
    }

    int64_t serverOffsetUs = 0;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      serverOffsetUs = static_cast<int64_t>(config_.serverOffsetMs) * 1000LL;
    }
    const int64_t manualOffsetUs =
        static_cast<int64_t>(manualOffsetMs_.load()) * 1000LL;
    const int64_t nowUs = monotonicNowUs();
    const int64_t targetLocalUs =
        targetHostTimeUs - clockOffsetUs + serverOffsetUs + manualOffsetUs;
    const int64_t hwLatUs = hwLatencyUs_.load();
    const int64_t effectiveDelayUs = (targetLocalUs - nowUs) - hwLatUs;

    std::lock_guard<std::mutex> lock(mutex_);
    const int64_t elapsedCallbackUs = std::max<int64_t>(0, nowUs - lastCallbackUs_);
    const int64_t estimatedCurrent =
        renderedSamples_ + (elapsedCallbackUs * sampleRate_) / 1000000LL;
    const int64_t idealWriteStart =
        estimatedCurrent + (effectiveDelayUs * sampleRate_) / 1000000LL;

    if (idealWriteStart + outFrames <= renderedSamples_) {
      return false;
    }

    int64_t writeStart = idealWriteStart;
    int writeFrames = outFrames;
    bool hardJump = false;

    if (expectedWriteSample_ < 0) {
      hardJump = true;
    } else {
      const double driftMs =
          static_cast<double>(idealWriteStart - expectedWriteSample_) * 1000.0 /
          static_cast<double>(sampleRate_);
      lastDriftMs_.store(driftMs);

      // Generous 45ms smooth-nudge ceiling avoids Wi-Fi jitter triggering skips
      if (std::abs(driftMs) > 45.0) {
        hardJump = true;
      } else if (std::abs(driftMs) <= 3.0) {
        writeStart = expectedWriteSample_;
      } else {
        const int nudge = std::abs(driftMs) > 15.0 ? 2 : 1;
        writeStart = expectedWriteSample_;
        writeFrames = (driftMs > 0) ? (outFrames + nudge)
                                    : std::max(1, outFrames - nudge);
      }
    }

    if (writeStart - renderedSamples_ > ringCapacityFrames_ - writeFrames - 256) {
      return false;
    }

    const int fadeSamples = hardJump ? std::min(32, writeFrames / 4) : 0;
    for (int i = 0; i < writeFrames; ++i) {
      const int64_t absSample = writeStart + i;
      if (absSample < renderedSamples_) continue;

      const int srcIdx = std::min(outFrames - 1, (i * outFrames) / writeFrames);
      int16_t l = pcmPtr[srcIdx * 2];
      int16_t r = pcmPtr[srcIdx * 2 + 1];

      if (fadeSamples > 0 && i < fadeSamples) {
        l = static_cast<int16_t>((static_cast<int32_t>(l) * i) / fadeSamples);
        r = static_cast<int16_t>((static_cast<int32_t>(r) * i) / fadeSamples);
      }

      const int ringIdx = static_cast<int>(
          ((absSample % ringCapacityFrames_) + ringCapacityFrames_) % ringCapacityFrames_);
      ringLeft_[ringIdx] = l;
      ringRight_[ringIdx] = r;
    }

    expectedWriteSample_ = writeStart + writeFrames;
    return true;
  }

  static aaudio_data_callback_result_t OnAudioReady(
      AAudioStream* stream, void* userData, void* audioData, int32_t numFrames) {
    auto* self = static_cast<AAudioLivePlayer*>(userData);
    auto* out = static_cast<int16_t*>(audioData);
    const int64_t nowUs = monotonicNowUs();

    int64_t hwFramePos = 0;
    int64_t hwTimeNs = 0;
    if (AAudioStream_getTimestamp(stream, CLOCK_MONOTONIC, &hwFramePos, &hwTimeNs) ==
        AAUDIO_OK &&
        hwFramePos > 0) {
      const int64_t bufferedFrames =
          std::max<int64_t>(0, self->renderedSamples_ - hwFramePos);
      const int64_t measuredUs =
          (bufferedFrames * 1000000LL) / std::max<int32_t>(1, self->sampleRate_);
      if (measuredUs > 0 && measuredUs < 200000) {
        const int64_t prev = self->hwLatencyUs_.load();
        self->hwLatencyUs_.store(prev + ((measuredUs - prev) / 16));
      }
    }

    std::lock_guard<std::mutex> lock(self->mutex_);
    const int64_t baseSample = self->renderedSamples_;
    const int64_t pulseStart = self->pulseStartSample_;
    const int64_t pulseTotal = self->pulseTotalSamples_;
    const double freq = self->pulseFreqHz_;
    const int32_t sr = self->sampleRate_;
    const int32_t cap = self->ringCapacityFrames_;

    self->renderedSamples_ += numFrames;
    self->lastCallbackUs_ = nowUs;

    const int64_t fadeSamples = std::min<int64_t>(240, pulseTotal / 4);
    double sumSq = 0.0;
    const bool muted = self->localMuted_.load();

    for (int32_t i = 0; i < numFrames; ++i) {
      const int64_t absSample = baseSample + i;
      const int ringIdx = static_cast<int>(((absSample % cap) + cap) % cap);

      int32_t sampleL = self->ringLeft_[ringIdx];
      int32_t sampleR = self->ringRight_[ringIdx];
      self->ringLeft_[ringIdx] = 0;
      self->ringRight_[ringIdx] = 0;

      if (pulseTotal > 0 && absSample >= pulseStart &&
          absSample < pulseStart + pulseTotal) {
        const int64_t offset = absSample - pulseStart;
        double env = 1.0;
        if (fadeSamples > 0) {
          if (offset < fadeSamples) {
            env = static_cast<double>(offset) / static_cast<double>(fadeSamples);
          } else if (offset > pulseTotal - fadeSamples) {
            env = static_cast<double>(pulseTotal - offset) /
                  static_cast<double>(fadeSamples);
          }
        }
        const double phase =
            2.0 * kPi * freq * static_cast<double>(offset) / static_cast<double>(sr);
        const int32_t pulse = static_cast<int32_t>(std::sin(phase) * 0.35 * env * 32767.0);
        sampleL += pulse;
        sampleR += pulse;
      }

      const float rawL = static_cast<float>(sampleL);
      const float rawR = static_cast<float>(sampleR);
      float mixL = rawL;
      float mixR = rawR;
      switch (self->config_.speakerRole) {
        case SYNC_ROLE_LEFT:
          mixL = rawL;
          mixR = rawL;
          break;
        case SYNC_ROLE_RIGHT:
          mixL = rawR;
          mixR = rawR;
          break;
        case SYNC_ROLE_REAR_LEFT:
          mixL = rawL * 0.85f;
          mixR = rawL * 0.85f;
          break;
        case SYNC_ROLE_REAR_RIGHT:
          mixL = rawR * 0.85f;
          mixR = rawR * 0.85f;
          break;
        case SYNC_ROLE_FULL:
        default:
          break;
      }

      const float gain =
          static_cast<float>(std::min<uint16_t>(self->config_.volumePermille, 1000)) /
          1000.0f;
      float procL = mixL * gain;
      float procR = mixR * gain;

      if (self->config_.highPassEnabled) {
        const float yL = self->hpf_.b0 * procL + self->hpf_.z1L;
        self->hpf_.z1L =
            self->hpf_.b1 * procL - self->hpf_.a1 * yL + self->hpf_.z2L;
        self->hpf_.z2L = self->hpf_.b2 * procL - self->hpf_.a2 * yL;
        procL = yL;

        const float yR = self->hpf_.b0 * procR + self->hpf_.z1R;
        self->hpf_.z1R =
            self->hpf_.b1 * procR - self->hpf_.a1 * yR + self->hpf_.z2R;
        self->hpf_.z2R = self->hpf_.b2 * procR - self->hpf_.a2 * yR;
        procR = yR;
      }

      const int32_t clampedL =
          muted ? 0 : std::clamp(static_cast<int32_t>(std::llround(procL)), -32768, 32767);
      const int32_t clampedR =
          muted ? 0 : std::clamp(static_cast<int32_t>(std::llround(procR)), -32768, 32767);
      out[i * 2] = static_cast<int16_t>(clampedL);
      out[i * 2 + 1] = static_cast<int16_t>(clampedR);
      if (!muted) {
        const double nl = static_cast<double>(clampedL) / 32767.0;
        const double nr = static_cast<double>(clampedR) / 32767.0;
        sumSq += 0.5 * (nl * nl + nr * nr);
      }
    }

    const float instantRms =
        (muted || numFrames <= 0)
            ? 0.0f
            : static_cast<float>(std::sqrt(sumSq / static_cast<double>(numFrames)));
    const float prevRms = self->rmsLevel_.load();
    const float alpha = instantRms > prevRms ? 0.45f : 0.18f;
    self->rmsLevel_.store(prevRms + alpha * (instantRms - prevRms));

    return AAUDIO_CALLBACK_RESULT_CONTINUE;
  }

  AAudioStream* stream_ = nullptr;
  OpusDecoder* decoder_ = nullptr;
  int32_t sampleRate_ = 48000;
  int32_t ringCapacityFrames_ = 48000 * 4;
  std::vector<int16_t> ringLeft_;
  std::vector<int16_t> ringRight_;
  std::mutex mutex_;
  int64_t renderedSamples_ = 0;
  int64_t lastCallbackUs_ = 0;
  int64_t expectedWriteSample_ = -1;
  uint32_t lastOpusSeq_ = 0;
  bool hasOpusSeq_ = false;
  int64_t pulseStartSample_ = 0;
  int64_t pulseTotalSamples_ = 0;
  double pulseFreqHz_ = 880.0;
  DeviceAudioConfig config_{};
  StereoBiquad hpf_{};
  std::atomic<bool> localMuted_{false};
  std::atomic<float> rmsLevel_{0.0f};
  std::atomic<int32_t> manualOffsetMs_{0};
  std::atomic<int64_t> hwLatencyUs_{15000};
  std::atomic<double> lastDriftMs_{0.0};
};

class UdpClientSession {
 public:
  ~UdpClientSession() { Stop(); }

  bool Start(const std::string& hostIp, uint16_t port, const std::string& label,
             JavaVM* vm, jobject listenerGlobalRef) {
    Stop();

    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd < 0) return false;

    int rcvBuf = 256 * 1024;
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));

    struct timeval tv {};
    tv.tv_sec = 0;
    tv.tv_usec = 5000;  // 5ms poll + non-blocking drain below
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    sockaddr_in dest{};
    dest.sin_family = AF_INET;
    dest.sin_port = htons(port);
    if (inet_pton(AF_INET, hostIp.c_str(), &dest.sin_addr) != 1) {
      close(fd);
      return false;
    }

    audioInfo_ = livePlayer_.Start()
                     ? ("AAudio+Opus OK (" + std::to_string(livePlayer_.SampleRate()) + " Hz)")
                     : "AAudio+Opus FAILED";

    socketFd_ = fd;
    destAddr_ = dest;
    label_ = label.substr(0, SYNC_MAX_DEVICE_LABEL_BYTES);
    vm_ = vm;
    listenerRef_ = listenerGlobalRef;
    running_.store(true);
    worker_ = std::thread(&UdpClientSession::RunLoop, this);
    return true;
  }

  void Stop() {
    running_.store(false);
    if (worker_.joinable()) {
      worker_.join();
    }
    livePlayer_.Stop();
    if (socketFd_ >= 0) {
      SendControlPacket(SYNC_PKT_UNREGISTER, nodeId_, seq_++, nullptr, 0,
                        monotonicNowUs());
      close(socketFd_);
      socketFd_ = -1;
    }
    nodeId_ = 0;
    if (listenerRef_ != nullptr && vm_ != nullptr) {
      JNIEnv* env = nullptr;
      bool attached = false;
      if (vm_->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
        if (vm_->AttachCurrentThread(&env, nullptr) == JNI_OK) {
          attached = true;
        }
      }
      if (env != nullptr) {
        env->DeleteGlobalRef(listenerRef_);
      }
      if (attached) {
        vm_->DetachCurrentThread();
      }
      listenerRef_ = nullptr;
    }
  }

  void SetManualOffsetMs(int32_t offsetMs) {
    livePlayer_.SetManualOffsetMs(offsetMs);
  }

  void SetLocalMuted(bool muted) {
    livePlayer_.SetLocalMuted(muted);
  }

 private:
  void SendControlPacket(SyncPacketType type, uint32_t nodeId, uint32_t seq,
                         const void* payload, uint16_t payloadLen,
                         int64_t timestampUs) {
    if (socketFd_ < 0) return;

    std::vector<uint8_t> buf(sizeof(SyncPacketHeader) + payloadLen);
    SyncPacketHeader hdr{};
    hdr.magic = SYNC_PACKET_MAGIC;
    hdr.version = SYNC_PROTOCOL_VERSION;
    hdr.packetType = static_cast<uint8_t>(type);
    hdr.flags = SYNC_FLAG_NONE;
    hdr.nodeId = nodeId;
    hdr.seq = seq;
    hdr.timestampUs = timestampUs;
    hdr.payloadLen = payloadLen;
    hdr.meta = 0;

    std::memcpy(buf.data(), &hdr, sizeof(hdr));
    if (payload != nullptr && payloadLen > 0) {
      std::memcpy(buf.data() + sizeof(hdr), payload, payloadLen);
    }

    sendto(socketFd_, buf.data(), buf.size(), 0,
           reinterpret_cast<const sockaddr*>(&destAddr_), sizeof(destAddr_));
  }

  void NotifyStatus(const char* status, uint32_t nodeId, uint64_t acks,
                    double rttMs, double offsetMs) {
    if (!vm_ || !listenerRef_) return;
    JNIEnv* env = nullptr;
    bool attached = false;
    if (vm_->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
      if (vm_->AttachCurrentThread(&env, nullptr) != JNI_OK) return;
      attached = true;
    }

    jclass cls = env->GetObjectClass(listenerRef_);
    jmethodID mid = env->GetMethodID(
        cls, "onNativeSnapshot",
        "(Ljava/lang/String;IJDDDIIIZIJFZI)V");
    if (mid != nullptr) {
      const DeviceAudioConfig cfg = livePlayer_.CurrentConfig();
      const jstring jState = env->NewStringUTF(status);
      const jint jRole = static_cast<jint>(cfg.speakerRole);
      const jint jVolPct = static_cast<jint>(cfg.volumePermille / 10);
      const jint jHpfHz = static_cast<jint>(cfg.highPassCutoffHz);
      const jboolean jHpfOn = cfg.highPassEnabled ? JNI_TRUE : JNI_FALSE;
      const jint jHostOff = static_cast<jint>(cfg.serverOffsetMs);
      const jlong jOpus = static_cast<jlong>(opusFramesReceived_);
      const jfloat jRms = static_cast<jfloat>(livePlayer_.RmsLevel());
      const jboolean jMuted = livePlayer_.IsLocalMuted() ? JNI_TRUE : JNI_FALSE;
      const jint jSampleRate = static_cast<jint>(livePlayer_.SampleRate());

      env->CallVoidMethod(
          listenerRef_, mid, jState, static_cast<jint>(nodeId),
          static_cast<jlong>(acks), static_cast<jdouble>(rttMs),
          static_cast<jdouble>(offsetMs),
          static_cast<jdouble>(livePlayer_.LastDriftMs()), jRole, jVolPct,
          jHpfHz, jHpfOn, jHostOff, jOpus, jRms, jMuted, jSampleRate);
      env->DeleteLocalRef(jState);
    }
    env->DeleteLocalRef(cls);

    if (attached) {
      vm_->DetachCurrentThread();
    }
  }

  void FinalizeSyncBurst(std::vector<SyncSample>& samples) {
    if (samples.empty()) return;
    std::sort(samples.begin(), samples.end(),
              [](const SyncSample& a, const SyncSample& b) {
                return a.rttUs < b.rttUs;
              });
    const size_t keepCount =
        std::max<size_t>(1, (samples.size() * 7) / 10);

    std::vector<int64_t> keptOffsets;
    keptOffsets.reserve(keepCount);
    for (size_t i = 0; i < keepCount; ++i) {
      keptOffsets.push_back(samples[i].offsetUs);
    }
    std::sort(keptOffsets.begin(), keptOffsets.end());

    const int64_t newOffsetUs = keptOffsets[keptOffsets.size() / 2];
    if (isSynced_) {
      // Smooth clock offset updates gently so Wi-Fi bursts never trigger hard jumps
      const int64_t delta = newOffsetUs - clockOffsetUs_;
      if (std::abs(delta) < 30000) {
        clockOffsetUs_ += delta / 5;
      } else {
        clockOffsetUs_ = newOffsetUs;
      }
    } else {
      clockOffsetUs_ = newOffsetUs;
    }
    lastMedianRttMs_ = static_cast<double>(samples[keepCount / 2].rttUs) / 1000.0;
    isSynced_ = true;
    samples.clear();
  }

  void RunLoop() {
    uint16_t hbIntervalMs = SYNC_HEARTBEAT_INTERVAL_MS;
    uint64_t hbAcks = 0;
    int64_t lastRegOrHbTxUs = 0;
    int64_t lastServerPacketUs = monotonicNowUs();
    int64_t lastAudioRxUs = 0;
    int64_t lastUiNotifyUs = 0;
    int64_t lastBurstStartUs = 0;
    int64_t lastPingTxUs = 0;
    int pingsRemainingInBurst = 0;
    bool reconnecting = false;
    isSynced_ = false;
    opusFramesReceived_ = 0;
    lastMedianRttMs_ = 0.0;
    clockOffsetUs_ = 0;
    std::vector<SyncSample> syncSamples;

    NotifyStatus("registering", 0, 0, 0.0, 0.0);

    std::vector<uint8_t> rxBuf(1500);
    while (running_.load()) {
      const int64_t nowUs = monotonicNowUs();

      if (nodeId_ == 0) {
        const int64_t retryIntervalUs = reconnecting ? 1000000LL : 500000LL;
        if (nowUs - lastRegOrHbTxUs >= retryIntervalUs) {
          SendControlPacket(SYNC_PKT_REGISTER, 0, seq_++, label_.data(),
                            static_cast<uint16_t>(label_.size()), nowUs);
          lastRegOrHbTxUs = nowUs;
        }
      } else {
        if (nowUs - lastServerPacketUs > 7000000LL) {
          nodeId_ = 0;
          isSynced_ = false;
          hbAcks = 0;
          lastBurstStartUs = 0;
          lastPingTxUs = 0;
          pingsRemainingInBurst = 0;
          syncSamples.clear();
          reconnecting = true;
          livePlayer_.ResetForReconnect();
          NotifyStatus("reconnecting", 0, 0, 0.0, 0.0);
          continue;
        }

        if (nowUs - lastRegOrHbTxUs >= static_cast<int64_t>(hbIntervalMs) * 1000LL) {
          SendControlPacket(SYNC_PKT_HEARTBEAT, nodeId_, seq_++, nullptr, 0, nowUs);
          lastRegOrHbTxUs = nowUs;
        }

        if (pingsRemainingInBurst == 0 &&
            (lastBurstStartUs == 0 ||
             nowUs - lastBurstStartUs >= kBackgroundSyncIntervalUs)) {
          pingsRemainingInBurst = kSyncBurstSize;
          lastBurstStartUs = nowUs;
          syncSamples.clear();
        }

        if (pingsRemainingInBurst > 0 && nowUs - lastPingTxUs >= kPingIntervalUs) {
          SendControlPacket(SYNC_PKT_SYNC_PING, nodeId_, seq_++, nullptr, 0, nowUs);
          lastPingTxUs = nowUs;
          pingsRemainingInBurst -= 1;
        }

        if (isSynced_ && (nowUs - lastUiNotifyUs) >= 150000LL) {
          const bool activeAudio =
              lastAudioRxUs > 0 && (nowUs - lastAudioRxUs) < 1200000LL;
          NotifyStatus(activeAudio ? "streaming" : "synced", nodeId_, hbAcks,
                       lastMedianRttMs_,
                       static_cast<double>(clockOffsetUs_) / 1000.0);
          lastUiNotifyUs = nowUs;
        }
      }

      // First read waits up to 5ms; then drain any queued packets immediately
      int recvFlags = 0;
      while (running_.load()) {
        ssize_t n = recvfrom(socketFd_, rxBuf.data(), rxBuf.size(), recvFlags, nullptr, nullptr);
        if (n < static_cast<ssize_t>(sizeof(SyncPacketHeader))) {
          break;
        }
        recvFlags = MSG_DONTWAIT;

        SyncPacketHeader hdr{};
        std::memcpy(&hdr, rxBuf.data(), sizeof(hdr));
        if (hdr.magic != SYNC_PACKET_MAGIC || hdr.version != SYNC_PROTOCOL_VERSION) {
          continue;
        }
        if (n < static_cast<ssize_t>(sizeof(SyncPacketHeader) + hdr.payloadLen)) {
          continue;
        }

        if (hdr.packetType == SYNC_PKT_REGISTER_ACK &&
            hdr.payloadLen >= sizeof(SyncRegisterAckPayload)) {
          SyncRegisterAckPayload ack{};
          std::memcpy(&ack, rxBuf.data() + sizeof(SyncPacketHeader), sizeof(ack));
          nodeId_ = ack.assignedNodeId;
          reconnecting = false;
          hbIntervalMs = ack.heartbeatIntervalMs > 0 ? ack.heartbeatIntervalMs
                                                     : SYNC_HEARTBEAT_INTERVAL_MS;
          lastRegOrHbTxUs = nowUs;
          lastServerPacketUs = monotonicNowUs();
          NotifyStatus("connected", nodeId_, hbAcks, lastMedianRttMs_,
                       static_cast<double>(clockOffsetUs_) / 1000.0);
        } else if (hdr.packetType == SYNC_PKT_HEARTBEAT_ACK && nodeId_ != 0) {
          lastServerPacketUs = monotonicNowUs();
          hbAcks += 1;
          NotifyStatus(isSynced_ ? "connected" : "syncing", nodeId_, hbAcks, lastMedianRttMs_,
                       static_cast<double>(clockOffsetUs_) / 1000.0);
        } else if (hdr.packetType == SYNC_PKT_SYNC_PONG &&
                   hdr.payloadLen >= sizeof(SyncPongPayload)) {
          const int64_t clientRxUs = monotonicNowUs();
          lastServerPacketUs = clientRxUs;
          SyncPongPayload pong{};
          std::memcpy(&pong, rxBuf.data() + sizeof(SyncPacketHeader), sizeof(pong));
          const int64_t rttUs = std::max<int64_t>(0, clientRxUs - hdr.timestampUs);
          const int64_t offsetUs =
              ((pong.serverReceiveUs - hdr.timestampUs) +
               (pong.serverSendUs - clientRxUs)) / 2;
          syncSamples.push_back({rttUs, offsetUs});
          if (syncSamples.size() >= kSyncBurstSize) {
            FinalizeSyncBurst(syncSamples);
            NotifyStatus("synced", nodeId_, hbAcks, lastMedianRttMs_,
                         static_cast<double>(clockOffsetUs_) / 1000.0);
          }
        } else if (hdr.packetType == SYNC_PKT_TEST_TONE &&
                   hdr.payloadLen >= sizeof(SyncTestTonePayload) && isSynced_) {
          lastServerPacketUs = monotonicNowUs();
          SyncTestTonePayload tone{};
          std::memcpy(&tone, rxBuf.data() + sizeof(SyncPacketHeader), sizeof(tone));
          livePlayer_.SchedulePulse(hdr.timestampUs, clockOffsetUs_,
                                    tone.frequencyHz, tone.durationMs);
        } else if (hdr.packetType == SYNC_PKT_DEVICE_CONFIG &&
                   hdr.payloadLen >= sizeof(SyncDeviceConfigPayload)) {
          lastServerPacketUs = monotonicNowUs();
          SyncDeviceConfigPayload cfg{};
          std::memcpy(&cfg, rxBuf.data() + sizeof(SyncPacketHeader), sizeof(cfg));
          livePlayer_.UpdateDeviceConfig(cfg);
          NotifyStatus(isSynced_ ? "configured" : "connected", nodeId_, hbAcks,
                       lastMedianRttMs_,
                       static_cast<double>(clockOffsetUs_) / 1000.0);
        } else if (hdr.packetType == SYNC_PKT_AUDIO_OPUS &&
                   hdr.payloadLen > 0 && isSynced_) {
          const int64_t rxNowUs = monotonicNowUs();
          lastServerPacketUs = rxNowUs;
          lastAudioRxUs = rxNowUs;
          livePlayer_.EnqueueOpusPacket(
              rxBuf.data() + sizeof(SyncPacketHeader), hdr.payloadLen, hdr.seq,
              hdr.timestampUs, clockOffsetUs_);
          opusFramesReceived_ += 1;
          if (opusFramesReceived_ == 1 || (rxNowUs - lastUiNotifyUs) >= 150000LL) {
            lastUiNotifyUs = rxNowUs;
            NotifyStatus("streaming", nodeId_, hbAcks, lastMedianRttMs_,
                         static_cast<double>(clockOffsetUs_) / 1000.0);
          }
        }
      }
    }

    NotifyStatus("disconnected", 0, hbAcks, 0.0, 0.0);
  }

  AAudioLivePlayer livePlayer_;
  int socketFd_ = -1;
  sockaddr_in destAddr_{};
  std::string label_;
  std::atomic<bool> running_{false};
  std::thread worker_;
  uint32_t nodeId_ = 0;
  uint32_t seq_ = 1;
  int64_t clockOffsetUs_ = 0;
  double lastMedianRttMs_ = 0.0;
  bool isSynced_ = false;
  uint64_t opusFramesReceived_ = 0;
  std::string audioInfo_ = "AAudio pending";
  JavaVM* vm_ = nullptr;
  jobject listenerRef_ = nullptr;
};

UdpClientSession gSession;

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_synctheater_client_NativeSyncClient_nativeStart(
    JNIEnv* env, jobject thiz, jstring hostIp, jint port, jstring label) {
  const char* ipChars = env->GetStringUTFChars(hostIp, nullptr);
  const char* labelChars = env->GetStringUTFChars(label, nullptr);
  std::string ipStr(ipChars ? ipChars : "");
  std::string labelStr(labelChars ? labelChars : "Android");
  if (ipChars) env->ReleaseStringUTFChars(hostIp, ipChars);
  if (labelChars) env->ReleaseStringUTFChars(label, labelChars);

  JavaVM* vm = nullptr;
  env->GetJavaVM(&vm);
  jobject globalListener = env->NewGlobalRef(thiz);

  bool ok = gSession.Start(ipStr, static_cast<uint16_t>(port), labelStr, vm,
                           globalListener);
  if (!ok && globalListener != nullptr) {
    env->DeleteGlobalRef(globalListener);
  }
  return ok ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_synctheater_client_NativeSyncClient_nativeStop(JNIEnv*, jobject) {
  gSession.Stop();
}

extern "C" JNIEXPORT void JNICALL
Java_com_synctheater_client_NativeSyncClient_nativeSetManualOffsetMs(
    JNIEnv*, jobject, jint offsetMs) {
  gSession.SetManualOffsetMs(static_cast<int32_t>(offsetMs));
}

extern "C" JNIEXPORT void JNICALL
Java_com_synctheater_client_NativeSyncClient_nativeSetLocalMuted(
    JNIEnv*, jobject, jboolean muted) {
  gSession.SetLocalMuted(muted == JNI_TRUE);
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_synctheater_client_NativeSyncClient_nativeDiscoverHosts(
    JNIEnv* env, jobject, jobjectArray broadcastIps, jint port, jint timeoutMs) {
  jclass stringClass = env->FindClass("java/lang/String");
  std::vector<std::string> results;

  int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if (fd >= 0) {
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, sizeof(yes));

    struct timeval tv {};
    tv.tv_sec = 0;
    tv.tv_usec = 40000;  // 40 ms recv timeout slices
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    SyncPacketHeader hdr{};
    hdr.magic = SYNC_PACKET_MAGIC;
    hdr.version = SYNC_PROTOCOL_VERSION;
    hdr.packetType = SYNC_PKT_DISCOVER;
    hdr.flags = SYNC_FLAG_NONE;
    hdr.nodeId = 0;
    hdr.seq = 1;
    hdr.timestampUs = monotonicNowUs();
    hdr.payloadLen = 0;
    hdr.meta = 0;

    const jsize count = broadcastIps ? env->GetArrayLength(broadcastIps) : 0;
    for (jsize i = 0; i < count; ++i) {
      auto jIp = static_cast<jstring>(env->GetObjectArrayElement(broadcastIps, i));
      if (!jIp) continue;
      const char* chars = env->GetStringUTFChars(jIp, nullptr);
      if (chars) {
        sockaddr_in dst{};
        dst.sin_family = AF_INET;
        dst.sin_port = htons(static_cast<uint16_t>(port));
        if (inet_pton(AF_INET, chars, &dst.sin_addr) == 1) {
          sendto(fd, &hdr, sizeof(hdr), 0,
                 reinterpret_cast<const sockaddr*>(&dst), sizeof(dst));
        }
        env->ReleaseStringUTFChars(jIp, chars);
      }
      env->DeleteLocalRef(jIp);
    }

    const int64_t deadlineUs =
        monotonicNowUs() + static_cast<int64_t>(std::max(100, timeoutMs)) * 1000LL;
    std::vector<std::string> seenKeys;
    uint8_t rxBuf[512];
    while (monotonicNowUs() < deadlineUs) {
      sockaddr_in sender{};
      socklen_t senderLen = sizeof(sender);
      ssize_t n = recvfrom(fd, rxBuf, sizeof(rxBuf), 0,
                           reinterpret_cast<sockaddr*>(&sender), &senderLen);
      if (n < static_cast<ssize_t>(sizeof(SyncPacketHeader) + sizeof(SyncDiscoverAckPayload))) {
        continue;
      }

      SyncPacketHeader rxHdr{};
      std::memcpy(&rxHdr, rxBuf, sizeof(rxHdr));
      if (rxHdr.magic != SYNC_PACKET_MAGIC ||
          rxHdr.version != SYNC_PROTOCOL_VERSION ||
          rxHdr.packetType != SYNC_PKT_DISCOVER_ACK ||
          rxHdr.payloadLen < sizeof(SyncDiscoverAckPayload)) {
        continue;
      }

      SyncDiscoverAckPayload ack{};
      std::memcpy(&ack, rxBuf + sizeof(SyncPacketHeader), sizeof(ack));

      char ipStr[INET_ADDRSTRLEN] = {};
      inet_ntop(AF_INET, &sender.sin_addr, ipStr, sizeof(ipStr));
      const uint16_t replyPort = ack.hostPort > 0 ? ack.hostPort : static_cast<uint16_t>(port);
      const std::string key = std::string(ipStr) + ":" + std::to_string(replyPort);
      if (std::find(seenKeys.begin(), seenKeys.end(), key) != seenKeys.end()) {
        continue;
      }
      seenKeys.push_back(key);

      char safeName[33] = {};
      std::memcpy(safeName, ack.hostName, 32);
      safeName[32] = '\0';
      std::string hostName(safeName);
      for (char& ch : hostName) {
        if (ch == '|' || ch == '\n' || ch == '\r') ch = ' ';
      }
      if (hostName.empty()) hostName = "SyncTheater Mac";

      results.push_back(
          std::string(ipStr) + "|" + std::to_string(replyPort) + "|" +
          hostName + "|" + (ack.isStreaming ? "1" : "0") + "|" +
          std::to_string(static_cast<int>(ack.nodeCount)));
    }
    close(fd);
  }

  jobjectArray out =
      env->NewObjectArray(static_cast<jsize>(results.size()), stringClass, nullptr);
  for (size_t i = 0; i < results.size(); ++i) {
    jstring s = env->NewStringUTF(results[i].c_str());
    env->SetObjectArrayElement(out, static_cast<jsize>(i), s);
    env->DeleteLocalRef(s);
  }
  return out;
}
