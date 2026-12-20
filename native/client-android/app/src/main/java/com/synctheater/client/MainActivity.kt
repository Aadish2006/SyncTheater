package com.synctheater.client

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView

class MainActivity : Activity() {
  private var client: NativeSyncClient? = null
  private var isRunning = false
  private var manualOffsetMs = 0

  private lateinit var hostIpInput: EditText
  private lateinit var portInput: EditText
  private lateinit var labelInput: EditText
  private lateinit var offsetLabelText: TextView
  private lateinit var offsetSeekBar: SeekBar
  private lateinit var toggleButton: Button
  private lateinit var statusText: TextView

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)

    val prefs = getSharedPreferences("synctheater_prefs", Context.MODE_PRIVATE)
    manualOffsetMs = prefs.getInt("manual_offset_ms", 0).coerceIn(-150, 150)

    val root = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setBackgroundColor(Color.parseColor("#020617"))
      setPadding(48, 80, 48, 48)
    }

    val title = TextView(this).apply {
      text = "SyncTheater Native (Phase N3)"
      textSize = 22f
      setTextColor(Color.parseColor("#22D3EE"))
    }

    hostIpInput = EditText(this).apply {
      hint = "Host LAN IP (e.g. 192.168.14.186)"
      setText(prefs.getString("last_host_ip", "") ?: "")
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

    offsetLabelText = TextView(this).apply {
      text = formatOffsetLabel(manualOffsetMs)
      textSize = 14f
      setTextColor(Color.parseColor("#A5F3FC"))
      setPadding(0, 24, 0, 8)
    }

    offsetSeekBar = SeekBar(this).apply {
      max = 300
      progress = manualOffsetMs + 150
      setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
        override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
          manualOffsetMs = progress - 150
          offsetLabelText.text = formatOffsetLabel(manualOffsetMs)
          client?.setManualOffsetMs(manualOffsetMs)
          prefs.edit().putInt("manual_offset_ms", manualOffsetMs).apply()
        }

        override fun onStartTrackingTouch(seekBar: SeekBar?) {}
        override fun onStopTrackingTouch(seekBar: SeekBar?) {}
      })
    }

    statusText = TextView(this).apply {
      text = "Status: idle"
      textSize = 14f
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
    root.addView(offsetLabelText)
    root.addView(offsetSeekBar)
    root.addView(statusText)
    root.addView(toggleButton)
    setContentView(root)
  }

  private fun formatOffsetLabel(ms: Int): String {
    val sign = if (ms >= 0) "+" else ""
    return "Speaker Delay Fine-Tune: ${sign}${ms} ms (-150 early .. +150 late)"
  }

  private fun startSession() {
    val ip = hostIpInput.text.toString().trim()
    val port = portInput.text.toString().toIntOrNull() ?: 9000
    val label = labelInput.text.toString().trim().ifEmpty { "Android" }
    if (ip.isEmpty()) {
      statusText.text = "Status: Enter Host LAN IP first"
      return
    }

    getSharedPreferences("synctheater_prefs", Context.MODE_PRIVATE)
      .edit()
      .putString("last_host_ip", ip)
      .apply()

    val instance = NativeSyncClient { status, nodeId, acks, rttMs, offsetMs ->
      runOnUiThread {
        val rttFormatted = String.format("%.2f", rttMs)
        val offFormatted = String.format("%+.2f", offsetMs)
        statusText.text =
          "Status: $status · nodeId=$nodeId · acks=$acks\n" +
          "Median RTT: ${rttFormatted} ms · Clock Offset: ${offFormatted} ms"
      }
    }
    instance.setManualOffsetMs(manualOffsetMs)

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
