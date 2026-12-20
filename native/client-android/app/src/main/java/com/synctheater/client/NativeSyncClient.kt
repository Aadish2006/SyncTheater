package com.synctheater.client

class NativeSyncClient(
  private val onStatusChanged: (
    status: String,
    nodeId: Int,
    heartbeatAcks: Long,
    rttMs: Double,
    offsetMs: Double,
  ) -> Unit,
) {
  companion object {
    init {
      System.loadLibrary("synctheater_native")
    }
  }

  fun start(hostIp: String, port: Int, deviceLabel: String): Boolean =
    nativeStart(hostIp, port, deviceLabel)

  fun stop() {
    nativeStop()
  }

  fun setManualOffsetMs(offsetMs: Int) {
    nativeSetManualOffsetMs(offsetMs)
  }

  // Invoked from C++ UDP worker thread via JNI
  @Suppress("unused")
  fun onNativeStatus(
    status: String,
    nodeId: Int,
    heartbeatAcks: Long,
    rttMs: Double,
    offsetMs: Double,
  ) {
    onStatusChanged(status, nodeId, heartbeatAcks, rttMs, offsetMs)
  }

  private external fun nativeStart(hostIp: String, port: Int, label: String): Boolean
  private external fun nativeStop()
  private external fun nativeSetManualOffsetMs(offsetMs: Int)
}
