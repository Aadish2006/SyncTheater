package com.synctheater.client

class NativeSyncClient(
  private val onStatusChanged: (status: String, nodeId: Int, heartbeatAcks: Long) -> Unit,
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

  // Invoked from C++ UDP worker thread via JNI
  @Suppress("unused")
  fun onNativeStatus(status: String, nodeId: Int, heartbeatAcks: Long) {
    onStatusChanged(status, nodeId, heartbeatAcks)
  }

  private external fun nativeStart(hostIp: String, port: Int, label: String): Boolean
  private external fun nativeStop()
}
