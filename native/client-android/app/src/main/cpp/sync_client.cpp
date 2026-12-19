#include <arpa/inet.h>
#include <errno.h>
#include <jni.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#include "sync_packet.h"

namespace {

int64_t monotonicNowUs() {
  struct timespec ts {};
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000000LL +
         static_cast<int64_t>(ts.tv_nsec) / 1000LL;
}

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
    tv.tv_usec = 250000;  // 250ms poll timeout for responsive shutdown
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    sockaddr_in dest{};
    dest.sin_family = AF_INET;
    dest.sin_port = htons(port);
    if (inet_pton(AF_INET, hostIp.c_str(), &dest.sin_addr) != 1) {
      close(fd);
      return false;
    }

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
    if (socketFd_ >= 0) {
      SendControlPacket(SYNC_PKT_UNREGISTER, nodeId_, seq_++, nullptr, 0);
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
                         const void* payload, uint16_t payloadLen) {
    if (socketFd_ < 0) return;

    std::vector<uint8_t> buf(sizeof(SyncPacketHeader) + payloadLen);
    SyncPacketHeader hdr{};
    hdr.magic = SYNC_PACKET_MAGIC;
    hdr.version = SYNC_PROTOCOL_VERSION;
    hdr.packetType = static_cast<uint8_t>(type);
    hdr.flags = SYNC_FLAG_NONE;
    hdr.nodeId = nodeId;
    hdr.seq = seq;
    hdr.timestampUs = monotonicNowUs();
    hdr.payloadLen = payloadLen;
    hdr.meta = 0;

    std::memcpy(buf.data(), &hdr, sizeof(hdr));
    if (payload != nullptr && payloadLen > 0) {
      std::memcpy(buf.data() + sizeof(hdr), payload, payloadLen);
    }

    sendto(socketFd_, buf.data(), buf.size(), 0,
           reinterpret_cast<const sockaddr*>(&destAddr_), sizeof(destAddr_));
  }

  void NotifyStatus(const char* status, uint32_t nodeId, uint64_t acks) {
    if (!vm_ || !listenerRef_) return;
    JNIEnv* env = nullptr;
    bool attached = false;
    if (vm_->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
      if (vm_->AttachCurrentThread(&env, nullptr) != JNI_OK) return;
      attached = true;
    }

    jclass cls = env->GetObjectClass(listenerRef_);
    jmethodID mid = env->GetMethodID(cls, "onNativeStatus", "(Ljava/lang/String;IJ)V");
    if (mid != nullptr) {
      jstring jStatus = env->NewStringUTF(status);
      env->CallVoidMethod(listenerRef_, mid, jStatus, static_cast<jint>(nodeId),
                          static_cast<jlong>(acks));
      env->DeleteLocalRef(jStatus);
    }
    env->DeleteLocalRef(cls);

    if (attached) {
      vm_->DetachCurrentThread();
    }
  }

  void RunLoop() {
    uint16_t hbIntervalMs = SYNC_HEARTBEAT_INTERVAL_MS;
    uint64_t hbAcks = 0;
    int64_t lastTxUs = 0;

    NotifyStatus("registering", 0, 0);

    std::vector<uint8_t> rxBuf(1500);
    while (running_.load()) {
      const int64_t nowUs = monotonicNowUs();

      if (nodeId_ == 0) {
        if (nowUs - lastTxUs >= 500000) {
          SendControlPacket(SYNC_PKT_REGISTER, 0, seq_++, label_.data(),
                            static_cast<uint16_t>(label_.size()));
          lastTxUs = nowUs;
        }
      } else if (nowUs - lastTxUs >= static_cast<int64_t>(hbIntervalMs) * 1000LL) {
        SendControlPacket(SYNC_PKT_HEARTBEAT, nodeId_, seq_++, nullptr, 0);
        lastTxUs = nowUs;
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
        lastTxUs = nowUs;
        NotifyStatus("connected", nodeId_, hbAcks);
      } else if (hdr.packetType == SYNC_PKT_HEARTBEAT_ACK && nodeId_ != 0) {
        hbAcks += 1;
        NotifyStatus("connected", nodeId_, hbAcks);
      }
    }

    NotifyStatus("disconnected", 0, hbAcks);
  }

  int socketFd_ = -1;
  sockaddr_in destAddr_{};
  std::string label_;
  std::atomic<bool> running_{false};
  std::thread worker_;
  uint32_t nodeId_ = 0;
  uint32_t seq_ = 1;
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
