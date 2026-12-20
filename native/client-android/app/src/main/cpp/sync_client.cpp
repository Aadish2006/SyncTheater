#include <aaudio/AAudio.h>
#include <arpa/inet.h>
#include <errno.h>
#include <jni.h>
#include <netinet/in.h>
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
constexpr int64_t kBackgroundSyncIntervalUs = 5000000;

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

class AAudioTonePlayer {
 public:
  ~AAudioTonePlayer() { Stop(); }

  bool Start() {
    if (stream_ != nullptr) return true;

    AAudioStreamBuilder* builder = nullptr;
    if (AAudio_createStreamBuilder(&builder) != AAUDIO_OK || !builder) {
      return false;
    }

    AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setUsage(builder, AAUDIO_USAGE_MEDIA);
    AAudioStreamBuilder_setContentType(builder, AAUDIO_CONTENT_TYPE_MUSIC);
    AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setChannelCount(builder, 2);
    AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setDataCallback(builder, &AAudioTonePlayer::OnAudioReady, this);

    AAudioStream* stream = nullptr;
    aaudio_result_t res = AAudioStreamBuilder_openStream(builder, &stream);
    AAudioStreamBuilder_delete(builder);

    if (res != AAUDIO_OK || !stream) {
      return false;
    }

    sampleRate_ = AAudioStream_getSampleRate(stream);
    if (AAudioStream_requestStart(stream) != AAUDIO_OK) {
      AAudioStream_close(stream);
      return false;
    }

    stream_ = stream;
    return true;
  }

  bool IsRunning() const { return stream_ != nullptr; }
  int32_t SampleRate() const { return sampleRate_; }

  void SchedulePulse(int64_t targetHostTimeUs, int64_t clockOffsetUs,
                     uint16_t frequencyHz, uint16_t durationMs) {
    const int64_t targetLocalUs = targetHostTimeUs - clockOffsetUs;
    const int64_t delayUs = std::max<int64_t>(0, targetLocalUs - monotonicNowUs());
    const int64_t delaySamples =
        (delayUs * static_cast<int64_t>(sampleRate_)) / 1000000LL;
    const int64_t totalSamples =
        (static_cast<int64_t>(durationMs) * static_cast<int64_t>(sampleRate_)) / 1000LL;

    std::lock_guard<std::mutex> lock(mutex_);
    pulseStartSample_ = renderedSamples_ + delaySamples;
    pulseTotalSamples_ = totalSamples;
    pulseFreqHz_ = static_cast<double>(frequencyHz);
  }

  void Stop() {
    if (stream_ != nullptr) {
      AAudioStream_requestStop(stream_);
      AAudioStream_close(stream_);
      stream_ = nullptr;
    }
  }

 private:
  static aaudio_data_callback_result_t OnAudioReady(
      AAudioStream* /*stream*/, void* userData, void* audioData, int32_t numFrames) {
    auto* self = static_cast<AAudioTonePlayer*>(userData);
    auto* out = static_cast<int16_t*>(audioData);

    int64_t baseSample = 0;
    int64_t pulseStart = 0;
    int64_t pulseTotal = 0;
    double freq = 880.0;
    int32_t sr = self->sampleRate_;

    {
      std::lock_guard<std::mutex> lock(self->mutex_);
      baseSample = self->renderedSamples_;
      pulseStart = self->pulseStartSample_;
      pulseTotal = self->pulseTotalSamples_;
      freq = self->pulseFreqHz_;
      self->renderedSamples_ += numFrames;
    }

    const int64_t fadeSamples = std::min<int64_t>(240, pulseTotal / 4);

    for (int32_t i = 0; i < numFrames; ++i) {
      const int64_t absSample = baseSample + i;
      float val = 0.0f;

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
        val = static_cast<float>(std::sin(phase) * 0.35 * env);
      }

      out[i * 2] = static_cast<int16_t>(val * 32767.0f);
      out[i * 2 + 1] = static_cast<int16_t>(val * 32767.0f);
    }

    return AAUDIO_CALLBACK_RESULT_CONTINUE;
  }

  AAudioStream* stream_ = nullptr;
  int32_t sampleRate_ = 48000;
  std::mutex mutex_;
  int64_t renderedSamples_ = 0;
  int64_t pulseStartSample_ = 0;
  int64_t pulseTotalSamples_ = 0;
  double pulseFreqHz_ = 880.0;
};

class UdpClientSession {
 public:
  ~UdpClientSession() { Stop(); }

  bool Start(const std::string& hostIp, uint16_t port, const std::string& label,
             JavaVM* vm, jobject listenerGlobalRef) {
    Stop();

    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd < 0) return false;

    struct timeval tv {};
    tv.tv_sec = 0;
    tv.tv_usec = 20000;  // 20ms poll for responsive 30ms sync pings
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    sockaddr_in dest{};
    dest.sin_family = AF_INET;
    dest.sin_port = htons(port);
    if (inet_pton(AF_INET, hostIp.c_str(), &dest.sin_addr) != 1) {
      close(fd);
      return false;
    }

    const std::string audioInfo =
        tonePlayer_.Start()
            ? ("AAudio OK (" + std::to_string(tonePlayer_.SampleRate()) + " Hz)")
            : "AAudio FAILED";
    audioInfo_ = audioInfo;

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
    tonePlayer_.Stop();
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
    jmethodID mid = env->GetMethodID(cls, "onNativeStatus",
                                     "(Ljava/lang/String;IJDD)V");
    if (mid != nullptr) {
      const std::string fullStatus =
          std::string(status) + " · " + audioInfo_ +
          " · pulses=" + std::to_string(pulsesReceived_);
      jstring jStatus = env->NewStringUTF(fullStatus.c_str());
      env->CallVoidMethod(listenerRef_, mid, jStatus, static_cast<jint>(nodeId),
                          static_cast<jlong>(acks), static_cast<jdouble>(rttMs),
                          static_cast<jdouble>(offsetMs));
      env->DeleteLocalRef(jStatus);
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

    clockOffsetUs_ = keptOffsets[keptOffsets.size() / 2];
    lastMedianRttMs_ = static_cast<double>(samples[keepCount / 2].rttUs) / 1000.0;
    isSynced_ = true;
    samples.clear();
  }

  void RunLoop() {
    uint16_t hbIntervalMs = SYNC_HEARTBEAT_INTERVAL_MS;
    uint64_t hbAcks = 0;
    int64_t lastRegOrHbTxUs = 0;
    int64_t lastBurstStartUs = 0;
    int64_t lastPingTxUs = 0;
    int pingsRemainingInBurst = 0;
    std::vector<SyncSample> syncSamples;

    NotifyStatus("registering", 0, 0, 0.0, 0.0);

    std::vector<uint8_t> rxBuf(1500);
    while (running_.load()) {
      const int64_t nowUs = monotonicNowUs();

      if (nodeId_ == 0) {
        if (nowUs - lastRegOrHbTxUs >= 500000) {
          SendControlPacket(SYNC_PKT_REGISTER, 0, seq_++, label_.data(),
                            static_cast<uint16_t>(label_.size()), nowUs);
          lastRegOrHbTxUs = nowUs;
        }
      } else {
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
      }

      ssize_t n = recvfrom(socketFd_, rxBuf.data(), rxBuf.size(), 0, nullptr, nullptr);
      if (n < static_cast<ssize_t>(sizeof(SyncPacketHeader))) {
        continue;
      }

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
        hbIntervalMs = ack.heartbeatIntervalMs > 0 ? ack.heartbeatIntervalMs
                                                   : SYNC_HEARTBEAT_INTERVAL_MS;
        lastRegOrHbTxUs = nowUs;
        NotifyStatus("connected", nodeId_, hbAcks, lastMedianRttMs_,
                     static_cast<double>(clockOffsetUs_) / 1000.0);
      } else if (hdr.packetType == SYNC_PKT_HEARTBEAT_ACK && nodeId_ != 0) {
        hbAcks += 1;
        NotifyStatus("connected", nodeId_, hbAcks, lastMedianRttMs_,
                     static_cast<double>(clockOffsetUs_) / 1000.0);
      } else if (hdr.packetType == SYNC_PKT_SYNC_PONG &&
                 hdr.payloadLen >= sizeof(SyncPongPayload)) {
        const int64_t clientRxUs = monotonicNowUs();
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
        SyncTestTonePayload tone{};
        std::memcpy(&tone, rxBuf.data() + sizeof(SyncPacketHeader), sizeof(tone));
        pulsesReceived_ += 1;
        tonePlayer_.SchedulePulse(hdr.timestampUs, clockOffsetUs_,
                                  tone.frequencyHz, tone.durationMs);
        NotifyStatus("synced", nodeId_, hbAcks, lastMedianRttMs_,
                     static_cast<double>(clockOffsetUs_) / 1000.0);
      }
    }

    NotifyStatus("disconnected", 0, hbAcks, 0.0, 0.0);
  }

  AAudioTonePlayer tonePlayer_;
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
  uint64_t pulsesReceived_ = 0;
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
