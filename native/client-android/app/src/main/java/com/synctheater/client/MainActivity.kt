package com.synctheater.client

import android.app.Activity
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

class MainActivity : Activity() {
  private var client: NativeSyncClient? = null
  private var isRunning = false

  private lateinit var hostIpInput: EditText
  private lateinit var portInput: EditText
  private lateinit var labelInput: EditText
  private lateinit var toggleButton: Button
  private lateinit var statusText: TextView

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)

    val root = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setBackgroundColor(Color.parseColor("#020617"))
      setPadding(48, 80, 48, 48)
    }

    val title = TextView(this).apply {
      text = "SyncTheater Native (Phase N2)"
      textSize = 22f
      setTextColor(Color.parseColor("#22D3EE"))
    }

    hostIpInput = EditText(this).apply {
      hint = "Host LAN IP (e.g. 192.168.14.186)"
      setTextColor(Color.WHITE)
      setHintTextColor(Color.GRAY)
    }

    portInput = EditText(this).apply {
      setText("9000")
      hint = "UDP Port"
      setTextColor(Color.WHITE)
      setHintTextColor(Color.GRAY)
    }

    labelInput = EditText(this).apply {
      setText(Build.MODEL ?: "Android")
      hint = "Device Label"
      setTextColor(Color.WHITE)
      setHintTextColor(Color.GRAY)
    }

    statusText = TextView(this).apply {
      text = "Status: idle"
      textSize = 15f
      setTextColor(Color.parseColor("#CBD5E1"))
      setPadding(0, 28, 0, 28)
    }

    toggleButton = Button(this).apply {
      text = "Connect UDP Unicast"
      gravity = Gravity.CENTER
      setOnClickListener {
        if (isRunning) stopSession() else startSession()
      }
    }

    root.addView(title)
    root.addView(hostIpInput)
    root.addView(portInput)
    root.addView(labelInput)
    root.addView(statusText)
    root.addView(toggleButton)
    setContentView(root)
  }

  private fun startSession() {
    val ip = hostIpInput.text.toString().trim()
    val port = portInput.text.toString().toIntOrNull() ?: 9000
    val label = labelInput.text.toString().trim().ifEmpty { "Android" }
    if (ip.isEmpty()) {
      statusText.text = "Status: Enter Host LAN IP first"
      return
    }

    val instance = NativeSyncClient { status, nodeId, acks, rttMs, offsetMs ->
      runOnUiThread {
        val rttFormatted = String.format("%.2f", rttMs)
        val offFormatted = String.format("%+.2f", offsetMs)
        statusText.text =
          "Status: $status · nodeId=$nodeId · acks=$acks\n" +
          "Median RTT: ${rttFormatted} ms · Clock Offset: ${offFormatted} ms"
      }
    }

    if (instance.start(ip, port, label)) {
      client = instance
      isRunning = true
      toggleButton.text = "Disconnect"
    } else {
      statusText.text = "Status: Failed to open UDP socket for $ip:$port"
    }
  }

  private fun stopSession() {
    client?.stop()
    client = null
    isRunning = false
    toggleButton.text = "Connect UDP Unicast"
    statusText.text = "Status: disconnected"
  }

  override fun onDestroy() {
    stopSession()
    super.onDestroy()
  }
}
