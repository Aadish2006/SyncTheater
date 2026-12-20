package com.synctheater.client

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.core.content.ContextCompat
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.synctheater.client.ui.BottomDockBar
import com.synctheater.client.ui.JoinScreen
import com.synctheater.client.ui.SyncColors
import com.synctheater.client.ui.SyncTab
import com.synctheater.client.ui.SyncTheaterTheme
import com.synctheater.client.ui.TheaterScreen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
  private val snapshotState = mutableStateOf(SyncPlaybackService.currentSnapshot())
  private val bluetoothWarningState = mutableStateOf(false)
  private val manualOffsetState = mutableIntStateOf(0)
  private val keepScreenOnState = mutableStateOf(false)
  private val hostIpInputState = mutableStateOf("")
  private val portInputState = mutableStateOf("9000")
  private val speakerNameState = mutableStateOf("")
  private val recentHostsState = mutableStateOf<List<RecentHost>>(emptyList())
  private val errorBannerState = mutableStateOf<String?>(null)

  private lateinit var audioManager: AudioManager
  private val audioDeviceCallback = object : AudioDeviceCallback() {
    override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
      updateBluetoothWarning()
    }

    override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
      updateBluetoothWarning()
    }
  }

  private val snapshotListener: (SyncSnapshot) -> Unit = { snap ->
    snapshotState.value = snap
    if (!snap.errorMessage.isNullOrBlank()) {
      errorBannerState.value = snap.errorMessage
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    enableEdgeToEdge(
      statusBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
      navigationBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
    )
    super.onCreate(savedInstanceState)

    val prefs = getSharedPreferences("synctheater_prefs", Context.MODE_PRIVATE)
    manualOffsetState.intValue = prefs.getInt("manual_offset_ms", 0).coerceIn(-150, 150)
    keepScreenOnState.value = prefs.getBoolean("keep_screen_on", false)
    hostIpInputState.value = prefs.getString("last_host_ip", "") ?: ""
    portInputState.value = prefs.getInt("last_port", 9000).toString()
    speakerNameState.value = prefs.getString("device_label", null) ?: (Build.MODEL ?: "Android")
    recentHostsState.value = RecentHostsStore.load(this)

    applyKeepScreenOn(keepScreenOnState.value)
    audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
    audioManager.registerAudioDeviceCallback(audioDeviceCallback, null)
    updateBluetoothWarning()

    handleIncomingIntent(intent)

    setContent {
      val snapshot by snapshotState
      val btWarning by bluetoothWarningState
      val manualOffset by manualOffsetState
      val keepScreenOn by keepScreenOnState
      val hostIp by hostIpInputState
      val port by portInputState
      val speakerName by speakerNameState
      val recentHosts by recentHostsState
      val errorBanner by errorBannerState

      var selectedTab by remember { mutableStateOf(SyncTab.HOME) }
      var isDiscovering by remember { mutableStateOf(false) }
      var discoveredHosts by remember { mutableStateOf<List<DiscoveredHost>>(emptyList()) }
      val scope = rememberCoroutineScope()

      fun runDiscovery() {
        if (isDiscovering) return
        val probePort = portInputState.value.toIntOrNull()?.takeIf { it in 1..65535 } ?: 9000
        isDiscovering = true
        scope.launch {
          val found = withContext(Dispatchers.IO) {
            NativeSyncClient.discoverNearbyHosts(port = probePort, timeoutMs = 500)
          }
          discoveredHosts = found
          isDiscovering = false
        }
      }

      LaunchedEffect(snapshot.isRunning) {
        selectedTab = SyncTab.HOME
        if (!snapshot.isRunning) {
          recentHostsState.value = RecentHostsStore.load(this@MainActivity)
          runDiscovery()
        }
      }

      val qrLauncher = rememberLauncherForActivityResult(ScanContract()) { result ->
        val contents = result.contents ?: return@rememberLauncherForActivityResult
        val parsed = DeepLinkParser.parseInput(contents)
        if (parsed != null) {
          errorBannerState.value = null
          hostIpInputState.value = parsed.hostIp
          portInputState.value = parsed.port.toString()
          startSession(parsed.hostIp, parsed.port, parsed.hostName)
        } else {
          errorBannerState.value = "Unrecognized QR content: $contents"
        }
      }

      SyncTheaterTheme {
        Surface(color = SyncColors.DeepPine, modifier = Modifier.fillMaxSize()) {
          Box(modifier = Modifier.fillMaxSize()) {
            if (snapshot.isRunning) {
              TheaterScreen(
                selectedTab = selectedTab,
                snapshot = snapshot,
                manualOffsetMs = manualOffset,
                keepScreenOn = keepScreenOn,
                bluetoothWarning = btWarning,
                onManualOffsetChange = { next ->
                  manualOffsetState.intValue = next
                  SyncPlaybackService.setManualOffsetMs(next)
                  prefs.edit().putInt("manual_offset_ms", next).apply()
                },
                onKeepScreenOnChange = { checked ->
                  keepScreenOnState.value = checked
                  applyKeepScreenOn(checked)
                  prefs.edit().putBoolean("keep_screen_on", checked).apply()
                },
                onToggleMute = { SyncPlaybackService.toggleMute(this@MainActivity) },
                onDisconnect = { SyncPlaybackService.stopConnection(this@MainActivity) },
                onSelectTab = { selectedTab = it },
              )
            } else {
              JoinScreen(
                selectedTab = selectedTab,
                hostIp = hostIp,
                port = port,
                speakerName = speakerName,
                manualOffsetMs = manualOffset,
                keepScreenOn = keepScreenOn,
                isDiscovering = isDiscovering,
                discoveredHosts = discoveredHosts,
                recentHosts = recentHosts,
                bluetoothWarning = btWarning,
                errorBanner = errorBanner,
                onHostIpChange = {
                  hostIpInputState.value = it
                  errorBannerState.value = null
                },
                onPortChange = {
                  portInputState.value = it
                  errorBannerState.value = null
                },
                onSpeakerNameChange = {
                  speakerNameState.value = it
                  prefs.edit().putString("device_label", it).apply()
                },
                onManualOffsetChange = { next ->
                  manualOffsetState.intValue = next
                  SyncPlaybackService.setManualOffsetMs(next)
                  prefs.edit().putInt("manual_offset_ms", next).apply()
                },
                onKeepScreenOnChange = { checked ->
                  keepScreenOnState.value = checked
                  applyKeepScreenOn(checked)
                  prefs.edit().putBoolean("keep_screen_on", checked).apply()
                },
                onScanQrClick = {
                  val options = ScanOptions().apply {
                    setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                    setPrompt("Scan SyncTheater Host QR Code")
                    setBeepEnabled(false)
                    setOrientationLocked(false)
                  }
                  qrLauncher.launch(options)
                },
                onPasteLinkClick = {
                  val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                  val clipText = cm.primaryClip?.getItemAt(0)?.coerceToText(this@MainActivity)?.toString()
                  val parsed = DeepLinkParser.parseInput(clipText)
                  if (parsed != null) {
                    errorBannerState.value = null
                    hostIpInputState.value = parsed.hostIp
                    portInputState.value = parsed.port.toString()
                    startSession(parsed.hostIp, parsed.port, parsed.hostName)
                  } else {
                    errorBannerState.value = "Clipboard doesn't contain a synctheater:// link or Host IP."
                  }
                },
                onRefreshDiscovery = { runDiscovery() },
                onConnectDiscovered = { host ->
                  errorBannerState.value = null
                  hostIpInputState.value = host.hostIp
                  portInputState.value = host.port.toString()
                  startSession(host.hostIp, host.port, host.hostName)
                },
                onConnectRecent = { recent ->
                  errorBannerState.value = null
                  hostIpInputState.value = recent.hostIp
                  portInputState.value = recent.port.toString()
                  startSession(recent.hostIp, recent.port, recent.hostName)
                },
                onRemoveRecent = { recent ->
                  recentHostsState.value = RecentHostsStore.remove(this@MainActivity, recent.hostIp, recent.port)
                },
                onConnectManual = {
                  val ip = hostIpInputState.value.trim()
                  val parsedPort = portInputState.value.toIntOrNull() ?: 9000
                  if (ip.isEmpty()) {
                    errorBannerState.value = "Enter a Host LAN IP or select a Nearby Host."
                  } else {
                    errorBannerState.value = null
                    startSession(ip, parsedPort, "")
                  }
                },
                onAlertIconClick = { selectedTab = SyncTab.AUDIO },
              )
            }

            Box(modifier = Modifier.align(Alignment.BottomCenter)) {
              BottomDockBar(
                selectedTab = selectedTab,
                onSelectTab = { selectedTab = it },
              )
            }
          }
        }
      }
    }
  }

  override fun onStart() {
    super.onStart()
    SyncPlaybackService.addListener(snapshotListener)
  }

  override fun onStop() {
    SyncPlaybackService.removeListener(snapshotListener)
    super.onStop()
  }

  override fun onDestroy() {
    audioManager.unregisterAudioDeviceCallback(audioDeviceCallback)
    super.onDestroy()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    handleIncomingIntent(intent)
  }

  private fun handleIncomingIntent(intent: Intent?) {
    val target = DeepLinkParser.parse(intent?.data) ?: return
    hostIpInputState.value = target.hostIp
    portInputState.value = target.port.toString()
    errorBannerState.value = null
    startSession(target.hostIp, target.port, target.hostName)
  }

  private fun applyKeepScreenOn(enabled: Boolean) {
    if (enabled) {
      window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    } else {
      window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
  }

  private fun updateBluetoothWarning() {
    val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
    val hasBluetooth = outputs.any { dev ->
      dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
        dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
          (dev.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
            dev.type == AudioDeviceInfo.TYPE_BLE_SPEAKER))
    }
    bluetoothWarningState.value = hasBluetooth
  }

  private fun ensureNotificationPermissionIfNeeded() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
        PackageManager.PERMISSION_GRANTED
      ) {
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 101)
      }
    }
  }

  private fun startSession(ip: String, port: Int, hostName: String) {
    val label = speakerNameState.value.trim().ifEmpty { Build.MODEL ?: "Android" }
    ensureNotificationPermissionIfNeeded()
    getSharedPreferences("synctheater_prefs", Context.MODE_PRIVATE)
      .edit()
      .putString("last_host_ip", ip)
      .putInt("last_port", port)
      .putString("device_label", label)
      .apply()

    SyncPlaybackService.startConnection(
      context = this,
      hostIp = ip,
      port = port,
      label = label,
      manualOffsetMs = manualOffsetState.intValue,
      hostName = hostName,
    )
  }
}
