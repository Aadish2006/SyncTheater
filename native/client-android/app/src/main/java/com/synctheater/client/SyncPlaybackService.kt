package com.synctheater.client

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
    const val EXTRA_HOST_IP = "extra_host_ip"
    const val EXTRA_PORT = "extra_port"
    const val EXTRA_HOST_NAME = "extra_host_name"
    const val EXTRA_LABEL = "extra_label"
    const val EXTRA_MANUAL_OFFSET_MS = "extra_manual_offset_ms"

    private const val CHANNEL_ID = "synctheater_playback"
    private const val NOTIFICATION_ID = 1001

    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var snapshot = SyncSnapshot()
    private val listeners = mutableSetOf<(SyncSnapshot) -> Unit>()

    fun currentSnapshot(): SyncSnapshot = snapshot

    fun addListener(listener: (SyncSnapshot) -> Unit) {
      mainHandler.post {
        listeners.add(listener)
        listener(snapshot)
      }
    }

    fun removeListener(listener: (SyncSnapshot) -> Unit) {
      mainHandler.post {
        listeners.remove(listener)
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
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        context.startForegroundService(intent)
      } else {
        context.startService(intent)
      }
    }

    fun stopConnection(context: Context) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_STOP
      }
      context.startService(intent)
    }

    fun toggleMute(context: Context) {
      val intent = Intent(context, SyncPlaybackService::class.java).apply {
        action = ACTION_TOGGLE_MUTE
      }
      context.startService(intent)
    }

    fun setManualOffsetMs(offsetMs: Int) {
      activeClient?.setManualOffsetMs(offsetMs)
    }

    @Volatile
    private var activeClient: NativeSyncClient? = null

    private fun publish(next: SyncSnapshot) {
      snapshot = next
      mainHandler.post {
        listeners.toList().forEach { it(next) }
      }
    }
  }

  private var wakeLock: PowerManager.WakeLock? = null
  private var wifiLock: WifiManager.WifiLock? = null
  private var audioFocusRequest: AudioFocusRequest? = null
  private var userMuted = false
  private var transientFocusMuted = false
  private var lastNotifUpdateMs = 0L

  private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
    when (focusChange) {
      AudioManager.AUDIOFOCUS_LOSS -> stopSession()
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
        startSession(hostIp, port, hostName, label, offsetMs)
      }
      ACTION_TOGGLE_MUTE -> {
        userMuted = !userMuted
        applyMuteState()
        updateNotification(force = true)
      }
      ACTION_STOP -> {
        stopSession()
      }
    }
    return START_NOT_STICKY
  }

  private fun startSession(
    hostIp: String,
    port: Int,
    hostName: String,
    label: String,
    manualOffsetMs: Int,
  ) {
    releaseAudioAndClient()
    userMuted = false
    transientFocusMuted = false
    promoteToForeground("Connecting to $hostIp:$port...")
    acquireLocks()
    requestAudioFocus()

    val instance = NativeSyncClient { telemetry ->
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
    }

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
          errorMessage = null,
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
      stopSession()
    }
  }

  private fun applyMuteState() {
    val effectiveMute = userMuted || transientFocusMuted
    activeClient?.setLocalMuted(effectiveMute)
    publish(snapshot.copy(isMuted = userMuted))
  }

  private fun stopSession() {
    releaseAudioAndClient()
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
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
      stopForeground(STOP_FOREGROUND_REMOVE)
    } else {
      @Suppress("DEPRECATION")
      stopForeground(true)
    }
    stopSelf()
  }

  private fun releaseAudioAndClient() {
    activeClient?.stop()
    activeClient = null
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
        description = "Keeps synchronized multi-speaker playback active in the background."
        setShowBadge(false)
      }
      mgr.createNotificationChannel(channel)
    }
  }

  private fun promoteToForeground(summary: String) {
    val notif = buildNotification(summary)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
    } else {
      startForeground(NOTIFICATION_ID, notif)
    }
  }

  private fun updateNotification(force: Boolean) {
    val now = System.currentTimeMillis()
    if (!force && now - lastNotifUpdateMs < 1500L) return
    lastNotifUpdateMs = now

    val s = snapshot
    val hpfText = if (s.hpfEnabled) " · HPF ${s.hpfCutoffHz}Hz" else ""
    val rttText = if (s.rttMs > 0) " · ${String.format("%.0f", s.rttMs)} ms RTT" else ""
    val muteText = if (userMuted) " · MUTED" else ""
    val summary = "${s.connectionState.uppercase()} · Role: ${s.speakerRole.label}$hpfText$rttText$muteText"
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

    val stopIntent = Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_STOP }
    val stopPending = PendingIntent.getService(
      this, 1, stopIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    val muteIntent = Intent(this, SyncPlaybackService::class.java).apply { action = ACTION_TOGGLE_MUTE }
    val mutePending = PendingIntent.getService(
      this, 2, muteIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    val hostTitle = snapshot.hostName.ifEmpty { snapshot.hostIp }
    val title = if (hostTitle.isNotEmpty()) "SyncTheater · $hostTitle" else "SyncTheater"

    return NotificationCompat.Builder(this, CHANNEL_ID)
      .setSmallIcon(android.R.drawable.ic_media_play)
      .setContentTitle(title)
      .setContentText(summary)
      .setOngoing(true)
      .setOnlyAlertOnce(true)
      .setContentIntent(openPending)
      .addAction(0, if (userMuted) "Unmute" else "Mute", mutePending)
      .addAction(0, "Disconnect", stopPending)
      .build()
  }

  override fun onDestroy() {
    releaseAudioAndClient()
    abandonAudioFocus()
    releaseLocks()
    super.onDestroy()
  }
}
