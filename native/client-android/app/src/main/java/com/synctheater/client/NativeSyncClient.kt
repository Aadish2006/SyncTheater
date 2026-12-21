package com.synctheater.client

import java.net.Inet4Address
import java.net.NetworkInterface

enum class HostPlatformUi(val code: Int, val label: String) {
  UNKNOWN(0, "SyncTheater"),
  MACOS(1, "macOS"),
  ANDROID(2, "Android"),
  WINDOWS(3, "Windows");

  companion object {
    fun fromCode(code: Int): HostPlatformUi =
      entries.firstOrNull { it.code == code } ?: UNKNOWN
  }
}

enum class SpeakerRoleUi(val code: Int, val label: String, val subtitle: String) {
  FULL(0, "FULL", "Full Stereo Mix"),
  LEFT(1, "LEFT", "Front Left Channel"),
  RIGHT(2, "RIGHT", "Front Right Channel"),
  REAR_LEFT(3, "REAR-LEFT", "Surround Left (0.85x)"),
  REAR_RIGHT(4, "REAR-RIGHT", "Surround Right (0.85x)");

  companion object {
    fun fromCode(code: Int): SpeakerRoleUi =
      entries.firstOrNull { it.code == code } ?: FULL
  }
}

data class DiscoveredHost(
  val hostIp: String,
  val port: Int,
  val hostName: String,
  val isStreaming: Boolean,
  val nodeCount: Int,
  val platform: HostPlatformUi = HostPlatformUi.UNKNOWN,
)

data class NativeTelemetry(
  val state: String,
  val nodeId: Int,
  val heartbeatAcks: Long,
  val rttMs: Double,
  val clockOffsetMs: Double,
  val driftMs: Double,
  val speakerRole: SpeakerRoleUi,
  val volumePct: Int,
  val hpfCutoffHz: Int,
  val hpfEnabled: Boolean,
  val hostOffsetMs: Int,
  val opusFrames: Long,
  val rmsLevel: Float,
  val localMuted: Boolean,
  val sampleRateHz: Int,
)

data class HostNodeInfo(
  val nodeId: Int,
  val label: String,
  val ip: String,
  val port: Int,
  val heartbeatCount: Long,
  val speakerRole: SpeakerRoleUi,
  val volumePct: Int,
  val hpfEnabled: Boolean,
  val offsetMs: Int,
)

data class NativeHostTelemetry(
  val isHosting: Boolean,
  val isStreaming: Boolean,
  val hostMuted: Boolean,
  val port: Int,
  val leadTimeMs: Int,
  val hostRole: SpeakerRoleUi,
  val hostVolPct: Int,
  val hostHpfEnabled: Boolean,
  val packetsSent: Long,
  val rmsLevel: Float,
  val nodes: List<HostNodeInfo>,
)

class NativeSyncClient(
  private val onTelemetry: ((NativeTelemetry) -> Unit)? = null,
  private val onHostTelemetry: ((NativeHostTelemetry) -> Unit)? = null,
) {
  companion object {
    init {
      System.loadLibrary("synctheater_native")
    }

    fun discoverNearbyHosts(port: Int = 9000, timeoutMs: Int = 450): List<DiscoveredHost> {
      val probeIps = linkedSetOf("255.255.255.255")
      runCatching {
        val ifaces = NetworkInterface.getNetworkInterfaces()
        while (ifaces != null && ifaces.hasMoreElements()) {
          val iface = ifaces.nextElement()
          if (!iface.isUp || iface.isLoopback) continue
          for (addr in iface.interfaceAddresses) {
            val bcast = addr.broadcast
            if (bcast is Inet4Address) {
              bcast.hostAddress?.let { probeIps.add(it) }
            }
          }
        }
      }

      val raw = nativeDiscoverHosts(probeIps.toTypedArray(), port, timeoutMs)
      return raw.mapNotNull { entry ->
        val parts = entry.split('|')
        if (parts.size < 5) return@mapNotNull null
        val ip = parts[0].trim()
        val replyPort = parts[1].toIntOrNull() ?: return@mapNotNull null
        val name = parts[2].trim().ifEmpty { "SyncTheater Host" }
        val streaming = parts[3] == "1"
        val nodes = parts[4].toIntOrNull() ?: 0
        val platformCode = parts.getOrNull(5)?.toIntOrNull() ?: 0
        DiscoveredHost(ip, replyPort, name, streaming, nodes, HostPlatformUi.fromCode(platformCode))
      }
    }

    @JvmStatic
    private external fun nativeDiscoverHosts(
      broadcastIps: Array<String>,
      port: Int,
      timeoutMs: Int,
    ): Array<String>
  }

  // Client APIs
  fun start(hostIp: String, port: Int, deviceLabel: String): Boolean =
    nativeStart(hostIp, port, deviceLabel)

  fun stop() {
    nativeStop()
  }

  fun setManualOffsetMs(offsetMs: Int) {
    nativeSetManualOffsetMs(offsetMs)
  }

  fun setLocalMuted(muted: Boolean) {
    nativeSetLocalMuted(muted)
  }

  // Host APIs
  fun startHost(port: Int, hostName: String): Boolean =
    nativeHostStart(port, hostName)

  fun stopHost() {
    nativeHostStop()
  }

  fun pushHostPcm48k(pcm: ShortArray, frames: Int) {
    nativeHostPushPcm48k(pcm, frames)
  }

  fun setHostStreaming(active: Boolean) {
    nativeHostSetStreaming(active)
  }

  fun setHostMuted(muted: Boolean) {
    nativeHostSetMuted(muted)
  }

  fun setHostLeadTimeMs(leadTimeMs: Int) {
    nativeHostSetLeadTimeMs(leadTimeMs)
  }

  fun fireHostTestPulse(): Int = nativeHostFireTestPulse()

  fun setHostConfig(role: SpeakerRoleUi, hpfEnabled: Boolean, volPct: Int) {
    nativeHostSetHostConfig(role.code, hpfEnabled, volPct)
  }

  fun setHostNodeConfig(
    nodeId: Int,
    role: SpeakerRoleUi,
    hpfEnabled: Boolean,
    volPct: Int,
    offsetMs: Int,
  ) {
    nativeHostSetNodeConfig(nodeId, role.code, hpfEnabled, volPct, offsetMs)
  }

  // Invoked from C++ UDP client thread via JNI
  @Suppress("unused")
  fun onNativeSnapshot(
    state: String,
    nodeId: Int,
    heartbeatAcks: Long,
    rttMs: Double,
    clockOffsetMs: Double,
    driftMs: Double,
    speakerRole: Int,
    volumePct: Int,
    hpfCutoffHz: Int,
    hpfEnabled: Boolean,
    hostOffsetMs: Int,
    opusFrames: Long,
    rmsLevel: Float,
    localMuted: Boolean,
    sampleRateHz: Int,
  ) {
    onTelemetry?.invoke(
      NativeTelemetry(
        state = state,
        nodeId = nodeId,
        heartbeatAcks = heartbeatAcks,
        rttMs = rttMs,
        clockOffsetMs = clockOffsetMs,
        driftMs = driftMs,
        speakerRole = SpeakerRoleUi.fromCode(speakerRole),
        volumePct = volumePct.coerceIn(0, 100),
        hpfCutoffHz = hpfCutoffHz,
        hpfEnabled = hpfEnabled,
        hostOffsetMs = hostOffsetMs,
        opusFrames = opusFrames,
        rmsLevel = rmsLevel.coerceIn(0f, 1f),
        localMuted = localMuted,
        sampleRateHz = sampleRateHz,
      )
    )
  }

  // Invoked from C++ UDP host thread via JNI
  @Suppress("unused")
  fun onNativeHostSnapshot(
    isHosting: Boolean,
    isStreaming: Boolean,
    hostMuted: Boolean,
    port: Int,
    leadTimeMs: Int,
    hostRole: Int,
    hostVolPct: Int,
    hostHpfEnabled: Boolean,
    packetsSent: Long,
    rmsLevel: Float,
    nodesEncoded: Array<String>,
  ) {
    val parsedNodes = nodesEncoded.mapNotNull { raw ->
      val p = raw.split('|')
      if (p.size < 9) return@mapNotNull null
      val nid = p[0].toIntOrNull() ?: return@mapNotNull null
      HostNodeInfo(
        nodeId = nid,
        label = p[1],
        ip = p[2],
        port = p[3].toIntOrNull() ?: 0,
        heartbeatCount = p[4].toLongOrNull() ?: 0L,
        speakerRole = SpeakerRoleUi.fromCode(p[5].toIntOrNull() ?: 0),
        volumePct = (p[6].toIntOrNull() ?: 100).coerceIn(0, 100),
        hpfEnabled = p[7] == "1",
        offsetMs = (p[8].toIntOrNull() ?: 0).coerceIn(-150, 150),
      )
    }

    onHostTelemetry?.invoke(
      NativeHostTelemetry(
        isHosting = isHosting,
        isStreaming = isStreaming,
        hostMuted = hostMuted,
        port = port,
        leadTimeMs = leadTimeMs,
        hostRole = SpeakerRoleUi.fromCode(hostRole),
        hostVolPct = hostVolPct.coerceIn(0, 100),
        hostHpfEnabled = hostHpfEnabled,
        packetsSent = packetsSent,
        rmsLevel = rmsLevel.coerceIn(0f, 1f),
        nodes = parsedNodes,
      )
    )
  }

  private external fun nativeStart(hostIp: String, port: Int, label: String): Boolean
  private external fun nativeStop()
  private external fun nativeSetManualOffsetMs(offsetMs: Int)
  private external fun nativeSetLocalMuted(muted: Boolean)

  private external fun nativeHostStart(port: Int, hostName: String): Boolean
  private external fun nativeHostStop()
  private external fun nativeHostPushPcm48k(pcm: ShortArray, frames: Int)
  private external fun nativeHostSetStreaming(active: Boolean)
  private external fun nativeHostSetMuted(muted: Boolean)
  private external fun nativeHostSetLeadTimeMs(leadTimeMs: Int)
  private external fun nativeHostFireTestPulse(): Int
  private external fun nativeHostSetHostConfig(role: Int, hpfEnabled: Boolean, volPct: Int)
  private external fun nativeHostSetNodeConfig(
    nodeId: Int,
    role: Int,
    hpfEnabled: Boolean,
    volPct: Int,
    offsetMs: Int,
  )
}
