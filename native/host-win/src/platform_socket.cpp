#include "sync_win/platform_socket.hpp"

#include <chrono>
#include <cstring>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#else
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

namespace sync_win {

namespace {
#ifdef _WIN32
struct WinsockInit {
  WinsockInit() {
    WSADATA wsa{};
    WSAStartup(MAKEWORD(2, 2), &wsa);
  }
  ~WinsockInit() {
    WSACleanup();
  }
};
void ensureWinsock() {
  static WinsockInit init;
}
#endif
} // namespace

int64_t monotonicNowUs() {
  const auto now = std::chrono::steady_clock::now().time_since_epoch();
  return std::chrono::duration_cast<std::chrono::microseconds>(now).count();
}

UdpSocket::UdpSocket() {
#ifdef _WIN32
  ensureWinsock();
#endif
}

UdpSocket::~UdpSocket() {
  close();
}

bool UdpSocket::open(uint16_t bindPort, bool enableBroadcast) {
  close();

#ifdef _WIN32
  SOCKET s = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) {
    return false;
  }
  if (enableBroadcast) {
    BOOL bcast = TRUE;
    ::setsockopt(s, SOL_SOCKET, SO_BROADCAST, reinterpret_cast<const char*>(&bcast), sizeof(bcast));
  }
  BOOL reuse = TRUE;
  ::setsockopt(s, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&reuse), sizeof(reuse));

  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_ANY);
  addr.sin_port = htons(bindPort);

  if (::bind(s, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == SOCKET_ERROR) {
    ::closesocket(s);
    return false;
  }

  sockaddr_in bound{};
  int boundLen = sizeof(bound);
  if (::getsockname(s, reinterpret_cast<sockaddr*>(&bound), &boundLen) == 0) {
    localPort_ = ntohs(bound.sin_port);
  }
  sock_ = static_cast<uintptr_t>(s);
  return true;
#else
  int s = ::socket(AF_INET, SOCK_DGRAM, 0);
  if (s < 0) {
    return false;
  }
  if (enableBroadcast) {
    int bcast = 1;
    ::setsockopt(s, SOL_SOCKET, SO_BROADCAST, &bcast, sizeof(bcast));
  }
  int reuse = 1;
  ::setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_ANY);
  addr.sin_port = htons(bindPort);

  if (::bind(s, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr)) < 0) {
    ::close(s);
    return false;
  }

  sockaddr_in bound{};
  socklen_t boundLen = sizeof(bound);
  if (::getsockname(s, reinterpret_cast<sockaddr*>(&bound), &boundLen) == 0) {
    localPort_ = ntohs(bound.sin_port);
  }
  sock_ = s;
  return true;
#endif
}

void UdpSocket::close() {
#ifdef _WIN32
  if (sock_ != ~uintptr_t(0)) {
    ::closesocket(static_cast<SOCKET>(sock_));
    sock_ = ~uintptr_t(0);
  }
#else
  if (sock_ >= 0) {
    ::close(sock_);
    sock_ = -1;
  }
#endif
  localPort_ = 0;
}

bool UdpSocket::isOpen() const {
#ifdef _WIN32
  return sock_ != ~uintptr_t(0);
#else
  return sock_ >= 0;
#endif
}

uint16_t UdpSocket::localPort() const {
  return localPort_;
}

bool UdpSocket::sendTo(const uint8_t* data, size_t size, const UdpEndpoint& dest) const {
  if (!isOpen() || !data || size == 0) {
    return false;
  }
  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_port = htons(dest.port);
  if (::inet_pton(AF_INET, dest.ip.c_str(), &addr.sin_addr) != 1) {
    return false;
  }
#ifdef _WIN32
  int sent = ::sendto(static_cast<SOCKET>(sock_),
                      reinterpret_cast<const char*>(data),
                      static_cast<int>(size),
                      0,
                      reinterpret_cast<const sockaddr*>(&addr),
                      sizeof(addr));
  return sent == static_cast<int>(size);
#else
  ssize_t sent = ::sendto(sock_,
                          data,
                          size,
                          0,
                          reinterpret_cast<const sockaddr*>(&addr),
                          sizeof(addr));
  return sent == static_cast<ssize_t>(size);
#endif
}

int UdpSocket::recvFrom(uint8_t* buffer, size_t maxSize, UdpEndpoint& outSender, int timeoutMs) const {
  if (!isOpen() || !buffer || maxSize == 0) {
    return -1;
  }

  fd_set readSet;
  FD_ZERO(&readSet);
#ifdef _WIN32
  SOCKET s = static_cast<SOCKET>(sock_);
  FD_SET(s, &readSet);
#else
  FD_SET(sock_, &readSet);
#endif

  timeval tv{};
  tv.tv_sec = timeoutMs / 1000;
  tv.tv_usec = (timeoutMs % 1000) * 1000;

#ifdef _WIN32
  int ready = ::select(0, &readSet, nullptr, nullptr, timeoutMs >= 0 ? &tv : nullptr);
#else
  int ready = ::select(sock_ + 1, &readSet, nullptr, nullptr, timeoutMs >= 0 ? &tv : nullptr);
#endif
  if (ready <= 0) {
    return ready; // 0 = timeout, -1 = error
  }

  sockaddr_in from{};
#ifdef _WIN32
  int fromLen = sizeof(from);
  int recvd = ::recvfrom(s,
                         reinterpret_cast<char*>(buffer),
                         static_cast<int>(maxSize),
                         0,
                         reinterpret_cast<sockaddr*>(&from),
                         &fromLen);
#else
  socklen_t fromLen = sizeof(from);
  ssize_t recvd = ::recvfrom(sock_,
                             buffer,
                             maxSize,
                             0,
                             reinterpret_cast<sockaddr*>(&from),
                             &fromLen);
#endif
  if (recvd <= 0) {
    return static_cast<int>(recvd);
  }

  char ipBuf[INET_ADDRSTRLEN]{};
  ::inet_ntop(AF_INET, &from.sin_addr, ipBuf, sizeof(ipBuf));
  outSender.ip = ipBuf;
  outSender.port = ntohs(from.sin_port);
  return static_cast<int>(recvd);
}

std::vector<NetworkInterfaceInfo> UdpSocket::listIPv4Interfaces() {
  std::vector<NetworkInterfaceInfo> result;
#ifdef _WIN32
  ensureWinsock();
  ULONG bufSize = 16384;
  std::vector<uint8_t> buffer(bufSize);
  auto* adapters = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  if (::GetAdaptersAddresses(AF_INET,
                             GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER,
                             nullptr,
                             adapters,
                             &bufSize) == ERROR_BUFFER_OVERFLOW) {
    buffer.resize(bufSize);
    adapters = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  }
  if (::GetAdaptersAddresses(AF_INET,
                             GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER,
                             nullptr,
                             adapters,
                             &bufSize) == NO_ERROR) {
    for (auto* a = adapters; a != nullptr; a = a->Next) {
      if (a->OperStatus != IfOperStatusUp || a->IfType == IF_TYPE_SOFTWARE_LOOPBACK) {
        continue;
      }
      for (auto* ua = a->FirstUnicastAddress; ua != nullptr; ua = ua->Next) {
        if (!ua->Address.lpSockaddr || ua->Address.lpSockaddr->sa_family != AF_INET) {
          continue;
        }
        auto* sin = reinterpret_cast<sockaddr_in*>(ua->Address.lpSockaddr);
        char ipBuf[INET_ADDRSTRLEN]{};
        ::inet_ntop(AF_INET, &sin->sin_addr, ipBuf, sizeof(ipBuf));
        uint32_t ipHost = ntohl(sin->sin_addr.s_addr);
        uint32_t mask = (ua->OnLinkPrefixLength == 0)
                            ? 0
                            : (~uint32_t(0) << (32 - ua->OnLinkPrefixLength));
        uint32_t bcastHost = (ipHost & mask) | (~mask);
        in_addr bcastAddr{};
        bcastAddr.s_addr = htonl(bcastHost);
        char bcastBuf[INET_ADDRSTRLEN]{};
        ::inet_ntop(AF_INET, &bcastAddr, bcastBuf, sizeof(bcastBuf));

        NetworkInterfaceInfo info;
        info.name = a->AdapterName ? a->AdapterName : "eth";
        info.ip = ipBuf;
        info.broadcastIp = bcastBuf;
        result.push_back(std::move(info));
      }
    }
  }
#else
  ifaddrs* ifaList = nullptr;
  if (::getifaddrs(&ifaList) == 0) {
    for (auto* ifa = ifaList; ifa != nullptr; ifa = ifa->ifa_next) {
      if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) {
        continue;
      }
      if ((ifa->ifa_flags & IFF_UP) == 0 || (ifa->ifa_flags & IFF_LOOPBACK) != 0) {
        continue;
      }
      auto* sin = reinterpret_cast<sockaddr_in*>(ifa->ifa_addr);
      char ipBuf[INET_ADDRSTRLEN]{};
      ::inet_ntop(AF_INET, &sin->sin_addr, ipBuf, sizeof(ipBuf));

      std::string bcast = "255.255.255.255";
      if (ifa->ifa_netmask && ifa->ifa_netmask->sa_family == AF_INET) {
        auto* maskSin = reinterpret_cast<sockaddr_in*>(ifa->ifa_netmask);
        in_addr bcastAddr{};
        bcastAddr.s_addr = (sin->sin_addr.s_addr & maskSin->sin_addr.s_addr) | (~maskSin->sin_addr.s_addr);
        char bcastBuf[INET_ADDRSTRLEN]{};
        ::inet_ntop(AF_INET, &bcastAddr, bcastBuf, sizeof(bcastBuf));
        bcast = bcastBuf;
      }

      NetworkInterfaceInfo info;
      info.name = ifa->ifa_name ? ifa->ifa_name : "if";
      info.ip = ipBuf;
      info.broadcastIp = std::move(bcast);
      result.push_back(std::move(info));
    }
    ::freeifaddrs(ifaList);
  }
#endif
  return result;
}

std::string UdpSocket::primaryLanIPv4() {
  const auto list = listIPv4Interfaces();
  for (const auto& iface : list) {
    if (iface.ip.rfind("192.168.", 0) == 0 || iface.ip.rfind("10.", 0) == 0 || iface.ip.rfind("172.", 0) == 0) {
      return iface.ip;
    }
  }
  return list.empty() ? "127.0.0.1" : list.front().ip;
}

} // namespace sync_win
