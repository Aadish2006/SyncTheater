import Darwin
import Foundation

public struct LanInterfaceCandidate: Sendable, Equatable, Hashable {
  public let interfaceName: String
  public let address: String
  public let priority: Int
}

public enum NetworkDiscovery {
  private static let virtualPrefixes = [
    "utun", "tun", "tap", "bridge", "docker", "veth",
    "vbox", "vmnet", "awdl", "llw", "anpi", "lo",
  ]

  public static func detectPrimaryLanIPv4() -> (primaryIp: String, candidates: [LanInterfaceCandidate]) {
    var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
      return ("127.0.0.1", [])
    }
    defer { freeifaddrs(ifaddrPtr) }

    var candidates: [LanInterfaceCandidate] = []
    var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

    while let current = cursor {
      let flags = Int32(current.pointee.ifa_flags)
      let isUp = (flags & IFF_UP) != 0
      let isLoopback = (flags & IFF_LOOPBACK) != 0

      if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
        let name = String(cString: current.pointee.ifa_name)
        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let res = getnameinfo(
          addr,
          socklen_t(addr.pointee.sa_len),
          &hostBuffer,
          socklen_t(hostBuffer.count),
          nil,
          0,
          NI_NUMERICHOST
        )
        if res == 0 {
          let ip = String(
            decoding: hostBuffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)),
            as: UTF8.self
          )
          candidates.append(
            LanInterfaceCandidate(
              interfaceName: name,
              address: ip,
              priority: score(interfaceName: name, ip: ip)
            )
          )
        }
      }

      cursor = current.pointee.ifa_next
    }

    candidates.sort { $0.priority > $1.priority }
    return (candidates.first?.address ?? "127.0.0.1", candidates)
  }

  private static func score(interfaceName: String, ip: String) -> Int {
    var value = 0
    let lower = interfaceName.lowercased()

    if lower == "en0" {
      value += 70
    } else if lower.hasPrefix("en") || lower.hasPrefix("eth") || lower.hasPrefix("wlan") {
      value += 50
    }

    if isPrivateLan(ip) {
      value += 30
    }
    if ip.hasPrefix("169.254.") {
      value -= 100
    }
    if virtualPrefixes.contains(where: { lower.hasPrefix($0) }) {
      value -= 80
    }

    return value
  }

  private static func isPrivateLan(_ ip: String) -> Bool {
    if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") {
      return true
    }
    let parts = ip.split(separator: ".")
    if parts.count == 4, parts[0] == "172", let second = Int(parts[1]) {
      return second >= 16 && second <= 31
    }
    return false
  }
}
