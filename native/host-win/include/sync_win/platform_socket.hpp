#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace sync_win {

struct UdpEndpoint {
  std::string ip;
  uint16_t port = 0;

  bool operator==(const UdpEndpoint& other) const {
    return ip == other.ip && port == other.port;
  }

  std::string key() const {
    return ip + ":" + std::to_string(port);
  }
};

struct NetworkInterfaceInfo {
  std::string name;
  std::string ip;
  std::string broadcastIp;
};

int64_t monotonicNowUs();

class UdpSocket {
public:
  UdpSocket();
  ~UdpSocket();

  UdpSocket(const UdpSocket&) = delete;
  UdpSocket& operator=(const UdpSocket&) = delete;

  bool open(uint16_t bindPort, bool enableBroadcast = true);
  void close();

  bool isOpen() const;
  uint16_t localPort() const;

  bool sendTo(const uint8_t* data, size_t size, const UdpEndpoint& dest) const;
  int recvFrom(uint8_t* buffer, size_t maxSize, UdpEndpoint& outSender, int timeoutMs) const;

  static std::vector<NetworkInterfaceInfo> listIPv4Interfaces();
  static std::string primaryLanIPv4();

private:
#ifdef _WIN32
  uintptr_t sock_ = ~uintptr_t(0);
#else
  int sock_ = -1;
#endif
  uint16_t localPort_ = 0;
};

} // namespace sync_win
