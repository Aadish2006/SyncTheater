package com.synctheater.client

import java.net.Inet4Address
import java.net.NetworkInterface

data class LocalIpCandidate(
  val interfaceName: String,
  val address: String,
  val priority: Int,
)

object PhoneIpDiscovery {
  fun detectLanIps(): Pair<String, List<LocalIpCandidate>> {
    val candidates = mutableListOf<LocalIpCandidate>()
    runCatching {
      val ifaces = NetworkInterface.getNetworkInterfaces()
      while (ifaces != null && ifaces.hasMoreElements()) {
        val iface = ifaces.nextElement()
        if (!iface.isUp || iface.isLoopback) continue
        val name = iface.name.orEmpty()
        val addrs = iface.inetAddresses
        while (addrs.hasMoreElements()) {
          val addr = addrs.nextElement()
          if (addr is Inet4Address && !addr.isLoopbackAddress) {
            val ip = addr.hostAddress ?: continue
            candidates.add(LocalIpCandidate(name, ip, score(name, ip)))
          }
        }
      }
    }
    candidates.sortByDescending { it.priority }
    val primary = candidates.firstOrNull()?.address ?: "127.0.0.1"
    return primary to candidates
  }

  private fun score(name: String, ip: String): Int {
    var v = 0
    val lower = name.lowercase()
    if (lower.startsWith("ap") || lower.startsWith("swlan") || lower.startsWith("wlan")) {
      v += 70
    } else if (lower.startsWith("eth") || lower.startsWith("rndis")) {
      v += 50
    }
    if (ip.startsWith("192.168.") || ip.startsWith("10.")) {
      v += 30
    } else {
      val parts = ip.split('.')
      if (parts.size == 4 && parts[0] == "172") {
        val second = parts[1].toIntOrNull() ?: 0
        if (second in 16..31) v += 30
      }
    }
    if (lower.startsWith("tun") || lower.startsWith("utun") || lower.startsWith("rmnet") || lower.startsWith("ccmni")) {
      v -= 60
    }
    if (ip.startsWith("169.254.")) {
      v -= 100
    }
    return v
  }
}
