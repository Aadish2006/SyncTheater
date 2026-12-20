package com.synctheater.client

import java.net.Inet4Address
import java.net.NetworkInterface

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

class NativeSyncClient(
  private val onTelemetry: (NativeTelemetry) -> Unit,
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
        val name = parts[2].trim().ifEmpty { "SyncTheater Mac" }
        val streaming = parts[3] == "1"
        val nodes = parts[4].toIntOrNull() ?: 0
        DiscoveredHost(ip, replyPort, name, streaming, nodes)
      }
    }

    @JvmStatic
    private external fun nativeDiscoverHosts(
      broadcastIps: Array<String>,
      port: Int,
      timeoutMs: Int,
    ): Array<String>
  }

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

  // Invoked from C++ UDP worker thread via JNI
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
    onTelemetry(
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

  private external fun nativeStart(hostIp: String, port: Int, label: String): Boolean
  private external fun nativeStop()
  private external fun nativeSetManualOffsetMs(offsetMs: Int)
  private external fun nativeSetLocalMuted(muted: Boolean)
}
