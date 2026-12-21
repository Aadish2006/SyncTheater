package com.synctheater.client

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat

data class SyncSnapshot(
  val isRunning: Boolean = false,
  val isMuted: Boolean = false,
  val connectionState: String = "idle",
  val hostIp: String = "",
  val port: Int = 9000,
  val hostName: String = "",
  val nodeId: Int = 0,
  val heartbeatAcks: Long = 0L,
  val rttMs: Double = 0.0,
  val clockOffsetMs: Double = 0.0,
  val driftMs: Double = 0.0,
  val speakerRole: SpeakerRoleUi = SpeakerRoleUi.FULL,
  val volumePct: Int = 100,
  val hpfCutoffHz: Int = 220,
  val hpfEnabled: Boolean = false,
  val hostOffsetMs: Int = 0,
  val opusFrames: Long = 0L,
  val rmsLevel: Float = 0f,
  val sampleRateHz: Int = 48000,
  val errorMessage: String? = null,
)

data class HostSnapshot(
  val isHosting: Boolean = false,
  val isStreaming: Boolean = false,
  val captureSource: String = "idle", // "idle" | "system" | "file"
  val hostMuted: Boolean = false,
  val port: Int = 9000,
  val apkPort: Int = 9001,
  val apkShareAvailable: Boolean = false,
  val leadTimeMs: Int = 200,
  val hostRole: SpeakerRoleUi = SpeakerRoleUi.FULL,
  val hostVolPct: Int = 100,
  val hostHpfEnabled: Boolean = false,
  val packetsSent: Long = 0L,
  val rmsLevel: Float = 0f,
  val silenceWarning: Boolean = false,
  val trackState: LocalTrackState = LocalTrackState(),
  val nodes: List<HostNodeInfo> = emptyList(),
  val pulseMessage: String? = null,
  val errorMessage: String? = null,
)

data class JoinTarget(
  val hostIp: String,
  val port: Int,
  val hostName: String = "",
)

data class RecentHost(
  val hostIp: String,
  val port: Int,
  val hostName: String,
  val lastUsedMs: Long,
)

object RecentHostsStore {
  private const val PREF_NAME = "synctheater_prefs"
  private const val KEY_RECENT = "recent_hosts_v1"
  private const val MAX_ITEMS = 5

  fun load(context: Context): List<RecentHost> {
    val raw = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
      .getString(KEY_RECENT, "") ?: ""
    if (raw.isBlank()) return emptyList()
    return raw.lineSequence()
      .mapNotNull { line ->
        val parts = line.split('|')
        if (parts.size < 4) return@mapNotNull null
        val ip = parts[0].trim()
        val port = parts[1].toIntOrNull() ?: return@mapNotNull null
        val name = parts[2].trim()
        val ts = parts[3].toLongOrNull() ?: 0L
        if (ip.isEmpty()) null else RecentHost(ip, port, name, ts)
      }
      .sortedByDescending { it.lastUsedMs }
      .take(MAX_ITEMS)
      .toList()
  }

  fun record(context: Context, hostIp: String, port: Int, hostName: String): List<RecentHost> {
    val cleanIp = hostIp.trim()
    val cleanName = hostName.replace("|", " ").replace("\n", " ").trim()
    val existing = load(context).filterNot { it.hostIp == cleanIp && it.port == port }
    val updated = (listOf(RecentHost(cleanIp, port, cleanName, System.currentTimeMillis())) + existing)
      .take(MAX_ITEMS)
    save(context, updated)
    return updated
  }

  fun remove(context: Context, hostIp: String, port: Int): List<RecentHost> {
    val updated = load(context).filterNot { it.hostIp == hostIp && it.port == port }
    save(context, updated)
    return updated
  }

  private fun save(context: Context, items: List<RecentHost>) {
    val serialized = items.joinToString("\n") {
      "${it.hostIp}|${it.port}|${it.hostName}|${it.lastUsedMs}"
    }
    context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
      .edit()
      .putString(KEY_RECENT, serialized)
      .apply()
  }
}

object DeepLinkParser {
  fun parse(uri: Uri?): JoinTarget? {
    if (uri == null || !uri.scheme.equals("synctheater", ignoreCase = true)) {
      return null
    }
    val queryHost = uri.getQueryParameter("host")?.trim().orEmpty()
    val host = if (queryHost.isNotEmpty()) {
      queryHost
    } else {
      uri.host?.trim().orEmpty()
    }
    if (host.isEmpty() || host.equals("join", ignoreCase = true)) {
      return null
    }
    val queryPort = uri.getQueryParameter("port")?.toIntOrNull()
    val port = when {
      queryPort != null && queryPort in 1..65535 -> queryPort
      uri.port in 1..65535 -> uri.port
      else -> 9000
    }
    val hostName = uri.getQueryParameter("name")?.trim().orEmpty()
    return JoinTarget(hostIp = host, port = port, hostName = hostName)
  }

  fun parseInput(rawText: String?): JoinTarget? {
    val text = rawText?.trim().orEmpty()
    if (text.isEmpty()) return null
    if (text.startsWith("synctheater://", ignoreCase = true)) {
      return parse(Uri.parse(text))
    }
    val parts = text.split(':')
    if (parts.size == 2) {
      val ip = parts[0].trim()
      val port = parts[1].trim().toIntOrNull()
      if (isPlausibleHost(ip) && port != null && port in 1..65535) {
        return JoinTarget(hostIp = ip, port = port)
      }
    } else if (isPlausibleHost(text)) {
      return JoinTarget(hostIp = text, port = 9000)
    }
    return null
  }

  private fun isPlausibleHost(value: String): Boolean =
    value.isNotEmpty() &&
      !value.contains(' ') &&
      value.contains('.') &&
      value.all { it.isDigit() || it == '.' || it.isLetter() || it == '-' }
}

class SyncPlaybackService : Service() {
  companion object {
    const val ACTION_START = "com.synctheater.client.action.START"
    const val ACTION_STOP = "com.synctheater.client.action.STOP"
    const val ACTION_TOGGLE_MUTE = "com.synctheater.client.action.TOGGLE_MUTE"

    // Phase X2 Host Actions
    const val ACTION_HOST_START = "com.synctheater.client.action.HOST_START"
    const val ACTION_HOST_STOP = "com.synctheater.client.action.HOST_STOP"
    const val ACTION_HOST_START_FILE = "com.synctheater.client.action.HOST_START_FILE"
    const val ACTION_HOST_TOGGLE_FILE_PAUSE = "com.synctheater.client.action.HOST_TOGGLE_FILE_PAUSE"
    const val ACTION_HOST_SEEK_FILE = "com.synctheater.client.action.HOST_SEEK_FILE"
    const val ACTION_HOST_START_CAPTURE = "com.synctheater.client.action.HOST_START_CAPTURE"
    const val ACTION_HOST_STOP_SOURCE = "com.synctheater.client.action.HOST_STOP_SOURCE"
    const val ACTION_HOST_TOGGLE_MUTE = "com.synctheater.client.action.HOST_TOGGLE_MUTE"

    const val EXTRA_HOST_IP = "extra_host_ip"
    const val EXTRA_PORT = "extra_port"
    const val EXTRA_HOST_NAME = "extra_host_name"
    const val EXTRA_LABEL = "extra_label"
    const val EXTRA_MANUAL_OFFSET_MS = "extra_manual_offset_ms"
    const val EXTRA_FILE_URI = "extra_file_uri"
    const val EXTRA_SEEK_SEC = "extra_seek_sec"
    const val EXTRA_PROJECTION_CODE = "extra_projection_code"
    const val EXTRA_PROJECTION_DATA = "extra_projection_data"

    private const val CHANNEL_ID = "synctheater_playback"
    private const val NOTIFICATION_ID = 1001

    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var snapshot = SyncSnapshot()

    @Volatile
    private var hostSnapshot = HostSnapshot()

    private val clientListeners = mutableSetOf<(SyncSnapshot) -> Unit>()
    private val hostListeners = mutableSetOf<(HostSnapshot) -> Unit>()

    fun currentSnapshot(): SyncSnapshot = snapshot
    fun currentHostSnapshot(): HostSnapshot = hostSnapshot

    fun addListener(listener: (SyncSnapshot) -> Unit) {
      mainHandler.post {
        clientListeners.add(listener)
        listener(snapshot)
      }
    }

    fun removeListener(listener: (SyncSnapshot) -> Unit) {
      mainHandler.post {
        clientListeners.remove(listener)
      }
    }

    fun addHostListener(listener: (HostSnapshot) -> Unit) {
      mainHandler.post {
        hostListeners.add(listener)
        listener(hostSnapshot)
      }
    }

    fun removeHostListener(listener: (HostSnapshot) -> Unit) {
      mainHandler.post {
        hostListeners.remove(listener)
      }
    }

    fun startConnection(
      context: Context,
      hostIp: String,
      port: Int,
      label: String,
      manualOffsetMs: Int,
      hostName: String = "",
    ) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_START
        putExtra(EXTRA_HOST_IP, hostIp)
        putExtra(EXTRA_PORT, port)
        putExtra(EXTRA_HOST_NAME, hostName)
        putExtra(EXTRA_LABEL, label)
        putExtra(EXTRA_MANUAL_OFFSET_MS, manualOffsetMs)
      }
      startServiceCompat(context, intent)
    }

    fun stopConnection(context: Context) {
      context.startService(Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_STOP })
    }

    fun toggleMute(context: Context) {
      context.startService(Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_TOGGLE_MUTE })
    }

    fun setManualOffsetMs(offsetMs: Int) {
      activeClient?.setManualOffsetMs(offsetMs)
    }

    // Host control helpers
    fun startHostRoom(context: Context, port: Int, hostName: String) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_HOST_START
        putExtra(EXTRA_PORT, port)
        putExtra(EXTRA_HOST_NAME, hostName)
      }
      startServiceCompat(context, intent)
    }

    fun stopHostRoom(context: Context) {
      context.startService(Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_HOST_STOP })
    }

    fun startHostFileStream(context: Context, uri: Uri) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_HOST_START_FILE
        putExtra(EXTRA_FILE_URI, uri)
      }
      startServiceCompat(context, intent)
    }

    fun toggleHostFilePause(context: Context) {
      context.startService(
        Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_HOST_TOGGLE_FILE_PAUSE }
      )
    }

    fun seekHostFile(context: Context, sec: Double) {
      context.startService(
        Intent(context, SyncPlaybackService::class.java).apply {
          action = ACTION_HOST_SEEK_FILE
          putExtra(EXTRA_SEEK_SEC, sec)
        }
      )
    }

    fun startHostSystemCapture(context: Context, resultCode: Int, data: Intent) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_HOST_START_CAPTURE
        putExtra(EXTRA_PROJECTION_CODE, resultCode)
        putExtra(EXTRA_PROJECTION_DATA, data)
      }
      startServiceCompat(context, intent)
    }

    fun stopHostAudioSource(context: Context) {
      context.startService(
        Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_HOST_STOP_SOURCE }
      )
    }

    fun toggleHostMute(context: Context) {
      context.startService(
        Intent(context, SyncPlaybackService::class.java).apply { action = ACTION_HOST_TOGGLE_MUTE }
      )
    }

    fun setHostLeadTimeMs(ms: Int) {
      activeHost?.setHostLeadTimeMs(ms)
    }

    fun fireHostTestPulse() {
      val count = activeHost?.fireHostTestPulse() ?: 0
      updateHostSnapshot { it.copy(pulseMessage = "Fired 880 Hz pulse -> $count speaker(s)") }
    }

    fun setHostConfig(role: SpeakerRoleUi, hpfEnabled: Boolean, volPct: Int) {
      activeHost?.setHostConfig(role, hpfEnabled, volPct)
    }

    fun setHostNodeConfig(nodeId: Int, role: SpeakerRoleUi, hpfEnabled: Boolean, volPct: Int, offsetMs: Int) {
      activeHost?.setHostNodeConfig(nodeId, role, hpfEnabled, volPct, offsetMs)
    }

    fun applyHostPresetAllFull() {
      val host = activeHost ?: return
      host.setHostConfig(SpeakerRoleUi.FULL, false, 100)
      hostSnapshot.nodes.forEach { n ->
        host.setHostNodeConfig(n.nodeId, SpeakerRoleUi.FULL, false, 100, n.offsetMs)
      }
    }

    fun applyHostPresetStereoPair() {
      val host = activeHost ?: return
      host.setHostConfig(SpeakerRoleUi.LEFT, false, 90)
      hostSnapshot.nodes.forEachIndexed { idx, n ->
        val role = if (idx % 2 == 0) SpeakerRoleUi.RIGHT else SpeakerRoleUi.LEFT
        host.setHostNodeConfig(n.nodeId, role, true, 90, n.offsetMs)
      }
    }

    fun applyHostPresetMovieHpf() {
      val host = activeHost ?: return
      host.setHostConfig(SpeakerRoleUi.FULL, false, 90)
      val order = listOf(SpeakerRoleUi.RIGHT, SpeakerRoleUi.LEFT, SpeakerRoleUi.REAR_RIGHT, SpeakerRoleUi.REAR_LEFT)
      hostSnapshot.nodes.forEachIndexed { idx, n ->
        host.setHostNodeConfig(n.nodeId, order[idx % order.size], true, 85, n.offsetMs)
      }
    }

    private fun startServiceCompat(context: Context, intent: Intent) {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        context.startForegroundService(intent)
      } else {
        context.startService(intent)
      }
    }

    @Volatile
    private var activeClient: NativeSyncClient? = null

    @Volatile
    private var activeHost: NativeSyncClient? = null

    private val hostStateLock = Any()

    private fun publish(next: SyncSnapshot) {
      snapshot = next
      mainHandler.post { clientListeners.toList().forEach { it(next) } }
    }

    private fun publishHost(next: HostSnapshot) {
      synchronized(hostStateLock) {
        hostSnapshot = next
      }
      mainHandler.post { hostListeners.toList().forEach { it(next) } }
    }

    private fun updateHostSnapshot(transform: (HostSnapshot) -> HostSnapshot) {
      val updated = synchronized(hostStateLock) {
        val next = transform(hostSnapshot)
        hostSnapshot = next
        next
      }
      mainHandler.post { hostListeners.toList().forEach { it(updated) } }
    }
  }

  private var wakeLock: PowerManager.WakeLock? = null
  private var wifiLock: WifiManager.WifiLock? = null
  private var audioFocusRequest: AudioFocusRequest? = null
  private var userMuted = false
  private var transientFocusMuted = false
  private var lastNotifUpdateMs = 0L

  private var apkServer: AndroidApkHttpServer? = null
  private var playbackCapturer: PlaybackAudioCapturer? = null
  private var localFileStreamer: LocalFileAudioStreamer? = null
  private var hostFilePaused = false

  private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
    when (focusChange) {
      AudioManager.AUDIOFOCUS_LOSS -> {
        if (activeClient != null) stopClientSession()
      }
      AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
        transientFocusMuted = true
        applyMuteState()
      }
      AudioManager.AUDIOFOCUS_GAIN -> {
        transientFocusMuted = false
        applyMuteState()
      }
    }
  }

  override fun onCreate() {
    super.onCreate()
    createNotificationChannel()
  }

  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    if (intent == null) {
      stopSelf()
      return START_NOT_STICKY
    }
    when (intent.action) {
      ACTION_START -> {
        val hostIp = intent.getStringExtra(EXTRA_HOST_IP).orEmpty().trim()
        val port = intent.getIntExtra(EXTRA_PORT, 9000)
        val hostName = intent.getStringExtra(EXTRA_HOST_NAME).orEmpty().trim()
        val label = intent.getStringExtra(EXTRA_LABEL).orEmpty().ifEmpty { Build.MODEL ?: "Android" }
        val offsetMs = intent.getIntExtra(EXTRA_MANUAL_OFFSET_MS, 0)
        if (hostIp.isEmpty()) {
          stopSelf()
          return START_NOT_STICKY
        }
        startClientSession(hostIp, port, hostName, label, offsetMs)
      }
      ACTION_TOGGLE_MUTE -> {
        userMuted = !userMuted
        applyMuteState()
        updateNotification(force = true)
      }
      ACTION_STOP -> stopClientSession()

      ACTION_HOST_START -> {
        val port = intent.getIntExtra(EXTRA_PORT, 9000)
        val hostName = intent.getStringExtra(EXTRA_HOST_NAME).orEmpty().ifEmpty { Build.MODEL ?: "Android Host" }
        startHostSession(port, hostName)
      }
      ACTION_HOST_STOP -> stopHostSession()
      ACTION_HOST_START_FILE -> {
        val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
          intent.getParcelableExtra(EXTRA_FILE_URI, Uri::class.java)
        } else {
          @Suppress("DEPRECATION")
          intent.getParcelableExtra(EXTRA_FILE_URI)
        }
        if (uri != null) startHostFile(uri)
      }
      ACTION_HOST_TOGGLE_FILE_PAUSE -> {
        hostFilePaused = !hostFilePaused
        localFileStreamer?.setPaused(hostFilePaused)
      }
      ACTION_HOST_SEEK_FILE -> {
        val sec = intent.getDoubleExtra(EXTRA_SEEK_SEC, 0.0)
        localFileStreamer?.seekToSec(sec)
      }
      ACTION_HOST_START_CAPTURE -> {
        val code = intent.getIntExtra(EXTRA_PROJECTION_CODE, Activity.RESULT_CANCELED)
        val data = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
          intent.getParcelableExtra(EXTRA_PROJECTION_DATA, Intent::class.java)
        } else {
          @Suppress("DEPRECATION")
          intent.getParcelableExtra(EXTRA_PROJECTION_DATA)
        }
        if (code == Activity.RESULT_OK && data != null) {
          startHostCapture(code, data)
        }
      }
      ACTION_HOST_STOP_SOURCE -> stopHostSources()
      ACTION_HOST_TOGGLE_MUTE -> {
        if (hostSnapshot.captureSource == "system") {
          // Android cannot mute third-party apps during AudioPlaybackCapture; keep SyncTheater
          // host output muted so the phone never outputs a second delayed stream.
          activeHost?.setHostMuted(true)
        } else {
          val next = !hostSnapshot.hostMuted
          activeHost?.setHostMuted(next)
        }
      }
    }
    return START_NOT_STICKY
  }

  // MARK: - Client Mode Session

  private fun startClientSession(
    hostIp: String,
    port: Int,
    hostName: String,
    label: String,
    manualOffsetMs: Int,
  ) {
    releaseHostInternal()
    releaseClientInternal()
    userMuted = false
    transientFocusMuted = false
    promoteToForeground("Connecting to $hostIp:$port...", withProjection = false)
    acquireLocks()
    requestAudioFocus()

    val instance = NativeSyncClient(
      onTelemetry = { telemetry ->
        val next = snapshot.copy(
          isRunning = telemetry.state != "disconnected",
          isMuted = userMuted || telemetry.localMuted,
          connectionState = telemetry.state,
          hostIp = hostIp,
          port = port,
          hostName = hostName,
          nodeId = telemetry.nodeId,
          heartbeatAcks = telemetry.heartbeatAcks,
          rttMs = telemetry.rttMs,
          clockOffsetMs = telemetry.clockOffsetMs,
          driftMs = telemetry.driftMs,
          speakerRole = telemetry.speakerRole,
          volumePct = telemetry.volumePct,
          hpfCutoffHz = telemetry.hpfCutoffHz,
          hpfEnabled = telemetry.hpfEnabled,
          hostOffsetMs = telemetry.hostOffsetMs,
          opusFrames = telemetry.opusFrames,
          rmsLevel = telemetry.rmsLevel,
          sampleRateHz = telemetry.sampleRateHz,
          errorMessage = null,
        )
        publish(next)
        updateNotification(force = false)
      },
    )

    instance.setManualOffsetMs(manualOffsetMs)
    instance.setLocalMuted(false)

    if (instance.start(hostIp, port, label)) {
      activeClient = instance
      RecentHostsStore.record(this, hostIp, port, hostName)
      publish(
        SyncSnapshot(
          isRunning = true,
          isMuted = false,
          connectionState = "registering",
          hostIp = hostIp,
          port = port,
          hostName = hostName,
        )
      )
      updateNotification(force = true)
    } else {
      publish(
        snapshot.copy(
          isRunning = false,
          connectionState = "disconnected",
          errorMessage = "Failed to open UDP socket for $hostIp:$port",
        )
      )
      stopClientSession()
    }
  }

  private fun applyMuteState() {
    val effectiveMute = userMuted || transientFocusMuted
    activeClient?.setLocalMuted(effectiveMute)
    publish(snapshot.copy(isMuted = userMuted))
  }

  private fun stopClientSession() {
    releaseClientInternal()
    abandonAudioFocus()
    releaseLocks()
    publish(
      snapshot.copy(
        isRunning = false,
        connectionState = "disconnected",
        nodeId = 0,
        heartbeatAcks = 0L,
        rmsLevel = 0f,
      )
    )
    stopForegroundCompat()
    stopSelf()
  }

  // MARK: - Host Mode Session (Phase X2)

  private fun startHostSession(port: Int, hostName: String) {
    releaseClientInternal()
    releaseHostInternal()
    promoteToForeground("Hosting room on port $port...", withProjection = false)
    acquireLocks()
    abandonAudioFocus()

    val instance = NativeSyncClient(
      onHostTelemetry = { h ->
        updateHostSnapshot { current ->
          current.copy(
            isHosting = h.isHosting,
            isStreaming = h.isStreaming,
            hostMuted = h.hostMuted,
            port = h.port,
            leadTimeMs = h.leadTimeMs,
            hostRole = h.hostRole,
            hostVolPct = h.hostVolPct,
            hostHpfEnabled = h.hostHpfEnabled,
            packetsSent = h.packetsSent,
            rmsLevel = h.rmsLevel,
            nodes = h.nodes,
          )
        }
        updateNotification(force = false)
      }
    )

    if (instance.startHost(port, hostName)) {
      activeHost = instance
      val http = AndroidApkHttpServer(this, port = 9001)
      val apkOk = http.start()
      if (apkOk) {
        apkServer = http
      }
      publishHost(
        HostSnapshot(
          isHosting = true,
          port = port,
          apkPort = if (apkOk) http.boundPort else 9001,
          apkShareAvailable = apkOk,
        )
      )
      updateNotification(force = true)
    } else {
      publishHost(
        HostSnapshot(
          isHosting = false,
          errorMessage = "Could not bind UDP port $port (another host may be active).",
        )
      )
      stopHostSession()
    }
  }

  private fun startHostFile(uri: Uri) {
    val host = activeHost ?: return
    stopHostSources()
    promoteToForeground("Streaming local music...", withProjection = false)
    requestAudioFocus()
    hostFilePaused = false
    host.setHostMuted(false)
    val streamer = LocalFileAudioStreamer(
      context = this,
      onPcm48k = { pcm, frames ->
        activeHost?.pushHostPcm48k(pcm, frames)
      },
      onStateChanged = { track ->
        updateHostSnapshot {
          it.copy(
            captureSource = if (track.error != null) "idle" else it.captureSource,
            isStreaming = if (track.error != null) false else it.isStreaming,
            errorMessage = track.error ?: it.errorMessage,
            trackState = track,
          )
        }
      },
      onEnded = {
        activeHost?.setHostStreaming(false)
        updateHostSnapshot {
          it.copy(
            captureSource = "idle",
            isStreaming = false,
            trackState = it.trackState.copy(isPlaying = false),
          )
        }
      }
    )
    localFileStreamer = streamer
    host.setHostLeadTimeMs(120)
    host.setHostMuted(false)
    host.setHostStreaming(true)
    updateHostSnapshot {
      it.copy(
        captureSource = "file",
        isStreaming = true,
        hostMuted = false,
        leadTimeMs = 120,
        silenceWarning = false,
        errorMessage = null,
      )
    }
    streamer.start(uri)
    updateNotification(force = true)
  }

  private fun startHostCapture(resultCode: Int, data: Intent) {
    val host = activeHost ?: return
    stopHostSources()
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
      updateHostSnapshot {
        it.copy(errorMessage = "System Audio Capture requires Android 10+. Use Local Music File mode.")
      }
      return
    }

    abandonAudioFocus()
    promoteToForeground("Capturing system audio...", withProjection = true)
    val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
    val projection = runCatching { mgr.getMediaProjection(resultCode, data) }.getOrNull()
    if (projection == null) {
      updateHostSnapshot {
        it.copy(errorMessage = "Could not obtain MediaProjection audio capture handle.")
      }
      return
    }

    val capturer = PlaybackAudioCapturer(
      onPcm48k = { pcm, frames ->
        activeHost?.pushHostPcm48k(pcm, frames)
      },
      onSilenceWarning = { silent ->
        updateHostSnapshot { it.copy(silenceWarning = silent) }
      },
      onStoppedUnexpectedly = {
        activeHost?.setHostStreaming(false)
        updateHostSnapshot { it.copy(captureSource = "idle", isStreaming = false, silenceWarning = false) }
      },
    )

    if (capturer.start(projection)) {
      playbackCapturer = capturer
      // Android cannot mute third-party source apps during AudioPlaybackCapture;
      // keep Host output muted AND use 35 ms lead time for tight Wi-Fi sync.
      host.setHostMuted(true)
      host.setHostLeadTimeMs(35)
      host.setHostStreaming(true)
      updateHostSnapshot {
        it.copy(
          captureSource = "system",
          isStreaming = true,
          hostMuted = true,
          leadTimeMs = 35,
          silenceWarning = false,
          errorMessage = null,
        )
      }
      updateNotification(force = true)
    } else {
      runCatching { projection.stop() }
      updateHostSnapshot { it.copy(errorMessage = "AudioRecord capture initialization failed.") }
    }
  }

  private fun stopHostSources() {
    playbackCapturer?.stop()
    playbackCapturer = null
    localFileStreamer?.stop()
    localFileStreamer = null
    hostFilePaused = false
    activeHost?.setHostStreaming(false)
    updateHostSnapshot {
      it.copy(
        captureSource = "idle",
        isStreaming = false,
        silenceWarning = false,
        trackState = LocalTrackState(),
      )
    }
    if (activeHost != null) {
      promoteToForeground("Hosting room on port ${hostSnapshot.port}", withProjection = false)
    }
  }

  private fun stopHostSession() {
    releaseHostInternal()
    abandonAudioFocus()
    releaseLocks()
    publishHost(HostSnapshot())
    stopForegroundCompat()
    stopSelf()
  }

  private fun releaseClientInternal() {
    activeClient?.stop()
    activeClient = null
  }

  private fun releaseHostInternal() {
    playbackCapturer?.stop()
    playbackCapturer = null
    localFileStreamer?.stop()
    localFileStreamer = null
    apkServer?.stop()
    apkServer = null
    activeHost?.stopHost()
    activeHost = null
  }

  private fun acquireLocks() {
    if (wakeLock == null) {
      val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
      wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SyncTheater:AudioWakeLock").apply {
        setReferenceCounted(false)
        acquire()
      }
    }
    if (wifiLock == null) {
      val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
      val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
      } else {
        @Suppress("DEPRECATION")
        WifiManager.WIFI_MODE_FULL_HIGH_PERF
      }
      wifiLock = wm.createWifiLock(mode, "SyncTheater:LowLatencyWifiLock").apply {
        setReferenceCounted(false)
        acquire()
      }
    }
  }

  private fun releaseLocks() {
    wakeLock?.let { if (it.isHeld) it.release() }
    wakeLock = null
    wifiLock?.let { if (it.isHeld) it.release() }
    wifiLock = null
  }

  private fun requestAudioFocus() {
    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
    val attrs = AudioAttributes.Builder()
      .setUsage(AudioAttributes.USAGE_MEDIA)
      .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
      .build()
    val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
      .setAudioAttributes(attrs)
      .setOnAudioFocusChangeListener(focusChangeListener)
      .build()
    audioFocusRequest = req
    am.requestAudioFocus(req)
  }

  private fun abandonAudioFocus() {
    audioFocusRequest?.let { req ->
      val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
      am.abandonAudioFocusRequest(req)
    }
    audioFocusRequest = null
  }

  private fun createNotificationChannel() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      val mgr = getSystemService(NotificationManager::class.java)
      val channel = NotificationChannel(
        CHANNEL_ID,
        "SyncTheater Audio Playback",
        NotificationManager.IMPORTANCE_LOW,
      ).apply {
        description = "Keeps synchronized multi-speaker playback and hosting active in the background."
        setShowBadge(false)
      }
      mgr.createNotificationChannel(channel)
    }
  }

  private fun promoteToForeground(summary: String, withProjection: Boolean) {
    val notif = buildNotification(summary)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val type = if (withProjection) {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
      } else {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
      }
      startForeground(NOTIFICATION_ID, notif, type)
    } else {
      startForeground(NOTIFICATION_ID, notif)
    }
  }

  private fun stopForegroundCompat() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
      stopForeground(STOP_FOREGROUND_REMOVE)
    } else {
      @Suppress("DEPRECATION")
      stopForeground(true)
    }
  }

  private fun updateNotification(force: Boolean) {
    val now = System.currentTimeMillis()
    if (!force && now - lastNotifUpdateMs < 1500L) return
    lastNotifUpdateMs = now

    val summary = if (activeHost != null) {
      val h = hostSnapshot
      val src = when (h.captureSource) {
        "system" -> "Live App Audio"
        "file" -> "Playing ${h.trackState.title}"
        else -> "Waiting to broadcast"
      }
      "$src · ${h.nodes.size} speaker(s)"
    } else {
      val s = snapshot
      val hpfText = if (s.hpfEnabled) " · HPF ${s.hpfCutoffHz}Hz" else ""
      val rttText = if (s.rttMs > 0) " · ${String.format("%.0f", s.rttMs)} ms RTT" else ""
      val muteText = if (userMuted) " · MUTED" else ""
      "${s.connectionState.uppercase()} · Role: ${s.speakerRole.label}$hpfText$rttText$muteText"
    }

    val mgr = getSystemService(NotificationManager::class.java)
    mgr.notify(NOTIFICATION_ID, buildNotification(summary))
  }

  private fun buildNotification(summary: String): Notification {
    val openIntent = Intent(this, MainActivity::class.java).apply {
      flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
    }
    val openPending = PendingIntent.getActivity(
      this, 0, openIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    val builder = NotificationCompat.Builder(this, CHANNEL_ID)
      .setSmallIcon(android.R.drawable.ic_media_play)
      .setContentText(summary)
      .setOngoing(true)
      .setOnlyAlertOnce(true)
      .setContentIntent(openPending)

    if (activeHost != null) {
      builder.setContentTitle("SyncTheater Host · Port ${hostSnapshot.port}")
      val stopPending = PendingIntent.getService(
        this, 3,
        Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_HOST_STOP },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
      )
      val mutePending = PendingIntent.getService(
        this, 4,
        Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_HOST_TOGGLE_MUTE },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
      )
      builder
        .addAction(0, if (hostSnapshot.hostMuted) "Unmute" else "Mute", mutePending)
        .addAction(0, "Stop Host", stopPending)
    } else {
      val hostTitle = snapshot.hostName.ifEmpty { snapshot.hostIp }
      builder.setContentTitle(if (hostTitle.isNotEmpty()) "SyncTheater · $hostTitle" else "SyncTheater")
      val stopPending = PendingIntent.getService(
        this, 1,
        Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_STOP },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
      )
      val mutePending = PendingIntent.getService(
        this, 2,
        Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_TOGGLE_MUTE },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
      )
      builder
        .addAction(0, if (userMuted) "Unmute" else "Mute", mutePending)
        .addAction(0, "Disconnect", stopPending)
    }

    return builder.build()
  }

  override fun onDestroy() {
    releaseClientInternal()
    releaseHostInternal()
    abandonAudioFocus()
    releaseLocks()
    super.onDestroy()
  }
}
