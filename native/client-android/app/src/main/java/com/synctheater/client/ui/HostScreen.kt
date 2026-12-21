package com.synctheater.client.ui

import android.graphics.Bitmap
import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AudioFile
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.SurroundSound
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.MultiFormatWriter
import com.synctheater.client.HostNodeInfo
import com.synctheater.client.HostSnapshot
import com.synctheater.client.LocalIpCandidate
import com.synctheater.client.PhoneIpDiscovery
import com.synctheater.client.SpeakerRoleUi
import java.util.Locale
import kotlin.math.roundToInt

private enum class QrShareMode {
    JOIN_ROOM,
    SHARE_APK,
}

@Composable
fun HostDashboardScreen(
    selectedTab: SyncTab,
    hostState: HostSnapshot,
    hostDisplayName: String,
    onSwitchToJoinMode: () -> Unit,
    onStartHostRoom: () -> Unit,
    onStopHostRoom: () -> Unit,
    onPickMusicFile: () -> Unit,
    onToggleFilePause: () -> Unit,
    onSeekFileSec: (Double) -> Unit,
    onRequestSystemCapture: () -> Unit,
    onStopSource: () -> Unit,
    onToggleHostMute: () -> Unit,
    onFireTestPulse: () -> Unit,
    onLeadTimeChange: (Int) -> Unit,
    onHostConfigChange: (SpeakerRoleUi, Boolean, Int) -> Unit,
    onNodeConfigChange: (Int, SpeakerRoleUi, Boolean, Int, Int) -> Unit,
    onApplyPresetAllFull: () -> Unit,
    onApplyPresetStereo: () -> Unit,
    onApplyPresetMovieHpf: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val scroll = rememberScrollState()
    var ipPair by remember { mutableStateOf(PhoneIpDiscovery.detectLanIps()) }
    androidx.compose.runtime.LaunchedEffect(hostState.isHosting) {
        ipPair = PhoneIpDiscovery.detectLanIps()
    }
    var selectedIpIndex by remember { mutableIntStateOf(0) }
    var ipDropdownOpen by remember { mutableStateOf(false) }
    var qrMode by remember { mutableStateOf(QrShareMode.JOIN_ROOM) }

    val candidates: List<LocalIpCandidate> = ipPair.second
    val activeIp: String = candidates.getOrNull(selectedIpIndex)?.address ?: ipPair.first
    val qrUri = when (qrMode) {
        QrShareMode.JOIN_ROOM -> "synctheater://$activeIp:${hostState.port}"
        QrShareMode.SHARE_APK -> "http://$activeIp:${hostState.apkPort}/"
    }
    val qrBitmap = remember(qrUri) { renderQrBitmap(qrUri, 440) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(SyncColors.DeepPine)
            .verticalScroll(scroll),
    ) {
        ScenicHeaderHero(
            eyebrow = "${timeOfDayGreeting()} · HOST v1.0.1",
            headline = if (hostState.isHosting) "Broadcasting Room" else "Host Studio",
            hasAlertDot = hostState.nodes.isNotEmpty(),
            rightIcon = Icons.Rounded.Speaker,
            onRightActionClick = {
                if (!hostState.isHosting) onSwitchToJoinMode()
            },
        )

        // Mode Switcher Bar inside DeepPine
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            ModePillButton(
                label = "Join Room",
                selected = false,
                onClick = onSwitchToJoinMode,
                modifier = Modifier.weight(1f),
            )
            ModePillButton(
                label = "Host Room",
                selected = true,
                onClick = {},
                modifier = Modifier.weight(1f),
            )
        }

        Spacer(Modifier.height(12.dp))

        // Featured Coral Card: Live Broadcast Source + RMS + Track Controls
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
        ) {
            Text(
                text = if (hostState.isHosting) {
                    "UDP :${hostState.port} · ${hostState.nodes.size} speaker(s) · ${hostState.packetsSent} pkts"
                } else {
                    "Start local UDP server on :${hostState.port}"
                },
                style = MaterialTheme.typography.labelLarge,
                color = SyncColors.PastelSage.copy(alpha = 0.85f),
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = hostDisplayName,
                style = MaterialTheme.typography.titleLarge,
                color = SyncColors.PureWhite,
            )
            Spacer(Modifier.height(12.dp))

            val isSystem = hostState.captureSource == "system"
            val isFile = hostState.captureSource == "file"
            val statusTitle = when {
                !hostState.isHosting -> "Room Offline"
                isSystem -> "System Audio Capture"
                isFile -> hostState.trackState?.title ?: "Local Music File"
                else -> "Room Ready · Pick Source"
            }
            val statusBody = when {
                !hostState.isHosting -> "Tap Start Room below to advertise on Wi-Fi / Hotspot and show your QR code."
                isSystem -> "Streaming Android 10+ app audio in 10 ms Opus stereo frames."
                isFile -> if (hostState.trackState?.isPlaying == true) "Playing local audio file in sync." else "Track paused."
                else -> "Capture compatible app audio (Spotify/YT Music/Podcasts) or pick an MP3/WAV/M4A file."
            }

            FeaturedMedallionCard(
                badgeIcon = Icons.Rounded.GraphicEq,
                badgeTint = SyncColors.MintDark,
                medallionColor = SyncColors.PastelCoral,
                title = statusTitle,
                body = statusBody,
                actionLabel = when {
                    !hostState.isHosting -> "Start Host Room"
                    isSystem || isFile -> "Stop Active Stream"
                    else -> "Pick Local Music File"
                },
                onClick = {
                    when {
                        !hostState.isHosting -> onStartHostRoom()
                        isSystem || isFile -> onStopSource()
                        else -> onPickMusicFile()
                    }
                },
                extraContent = {
                    if (hostState.isHosting) {
                        Spacer(Modifier.height(8.dp))
                        // RMS Live Level Bar
                        LinearProgressIndicator(
                            progress = { (hostState.rmsLevel * 3.5f).coerceIn(0.03f, 1f) },
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(6.dp)
                                .clip(RoundedCornerShape(4.dp)),
                            color = if (hostState.silenceWarning) SyncColors.AmberSoft else SyncColors.MintPrimary,
                            trackColor = SyncColors.BorderLight,
                        )

                        if (isFile && hostState.trackState != null) {
                            val track = hostState.trackState
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = "${formatDuration(track.positionSec)} / ${formatDuration(track.durationSec)}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = SyncColors.InkSecondary,
                                    fontFamily = FontFamily.Monospace,
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Surface(
                                        shape = CircleShape,
                                        color = SyncColors.MintPrimary,
                                        modifier = Modifier
                                            .size(34.dp)
                                            .clickable(onClick = onToggleFilePause),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                imageVector = if (track.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                                contentDescription = "Play/Pause",
                                                tint = SyncColors.PureWhite,
                                                modifier = Modifier.size(18.dp),
                                            )
                                        }
                                    }
                                    Surface(
                                        shape = CircleShape,
                                        color = SyncColors.PastelCoral.copy(alpha = 0.2f),
                                        modifier = Modifier
                                            .size(34.dp)
                                            .clickable(onClick = onStopSource),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                imageVector = Icons.Rounded.Stop,
                                                contentDescription = "Stop",
                                                tint = SyncColors.RoseSoft,
                                                modifier = Modifier.size(18.dp),
                                            )
                                        }
                                    }
                                }
                            }
                            if (track.durationSec > 0.5) {
                                Slider(
                                    value = track.positionSec.toFloat().coerceIn(0f, track.durationSec.toFloat()),
                                    onValueChange = { onSeekFileSec(it.toDouble()) },
                                    valueRange = 0f..track.durationSec.toFloat(),
                                    colors = SliderDefaults.colors(
                                        thumbColor = SyncColors.MintPrimary,
                                        activeTrackColor = SyncColors.MintPrimary,
                                    ),
                                )
                            }
                        }

                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            val canSystemCapture = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                            Button(
                                onClick = {
                                    if (isSystem) onStopSource() else onRequestSystemCapture()
                                },
                                enabled = canSystemCapture,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = if (isSystem) SyncColors.RoseSoft else SyncColors.MintPrimary,
                                ),
                                shape = RoundedCornerShape(12.dp),
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(
                                    imageVector = if (isSystem) Icons.Rounded.Stop else Icons.Rounded.PhoneAndroid,
                                    contentDescription = null,
                                    modifier = Modifier.size(16.dp),
                                )
                                Spacer(Modifier.width(4.dp))
                                Text(
                                    text = if (isSystem) "Stop Cap" else "System Audio",
                                    maxLines = 1,
                                )
                            }

                            OutlinedButton(
                                onClick = onPickMusicFile,
                                shape = RoundedCornerShape(12.dp),
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.AudioFile,
                                    contentDescription = null,
                                    tint = SyncColors.InkDark,
                                    modifier = Modifier.size(16.dp),
                                )
                                Spacer(Modifier.width(4.dp))
                                Text(
                                    text = "Music File",
                                    color = SyncColors.InkDark,
                                    maxLines = 1,
                                )
                            }
                        }
                    }
                },
            )

            Spacer(Modifier.height(12.dp))

            // Two Pastel Action Tiles: Host Mute & Test Pulse
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val isSystemCap = hostState.captureSource == "system"
                PastelActionTile(
                    label = when {
                        isSystemCap -> "Echo\nGuard ON"
                        hostState.hostMuted -> "Host\nMuted"
                        else -> "Host\nActive"
                    },
                    subtitle = when {
                        isSystemCap -> "App plays direct"
                        hostState.hostMuted -> "Tap to unmute"
                        else -> "Host-as-a-Node"
                    },
                    icon = if (hostState.hostMuted) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp,
                    containerColor = if (hostState.hostMuted) SyncColors.PastelCoral else SyncColors.PastelSky,
                    iconTint = if (hostState.hostMuted) SyncColors.RoseSoft else SyncColors.LinkTeal,
                    onClick = onToggleHostMute,
                    modifier = Modifier.weight(1f),
                )
                PastelActionTile(
                    label = "880 Hz\nTest Pulse",
                    subtitle = "Verify sync lock",
                    icon = Icons.Rounded.SurroundSound,
                    containerColor = SyncColors.PastelSage,
                    iconTint = SyncColors.MintDark,
                    onClick = onFireTestPulse,
                    modifier = Modifier.weight(1f),
                )
            }

            if (hostState.isHosting) {
                Spacer(Modifier.height(10.dp))
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = SyncColors.DeepPineCard,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                        Text(
                            text = if (hostState.nodes.isEmpty()) {
                                "Speakers Connected: 0 (waiting on UDP :${hostState.port})"
                            } else {
                                "Speakers Connected (${hostState.nodes.size}): " +
                                    hostState.nodes.joinToString(", ") { "#${it.nodeId} ${it.label}" }
                            },
                            color = if (hostState.nodes.isEmpty()) SyncColors.PastelSage else SyncColors.MintPrimary,
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.Medium,
                        )
                        if (hostState.captureSource == "system" && hostState.hostMuted) {
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = "System Audio: phone plays YouTube/Spotify directly at ~60 ms while SyncTheater is locked muted (0 phone echo). Remote speakers run at 25 ms lead to match. For multi-room where Mute silences phone completely, use Music File.",
                                color = SyncColors.PastelSky,
                                style = MaterialTheme.typography.bodySmall,
                            )
                        }
                    }
                }
            }

            if (hostState.pulseMessage != null) {
                Spacer(Modifier.height(10.dp))
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = SyncColors.DeepPineCard,
                ) {
                    Text(
                        text = hostState.pulseMessage,
                        color = SyncColors.MintPrimary,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    )
                }
            }

            if (hostState.errorMessage != null) {
                Spacer(Modifier.height(10.dp))
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = SyncColors.AmberBg,
                ) {
                    Text(
                        text = hostState.errorMessage,
                        color = SyncColors.InkDark,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    )
                }
            }
        }

        Spacer(Modifier.height(18.dp))

        // White Sheet Bottom Half
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
            color = SyncColors.SheetWhite,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 22.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                if (hostState.silenceWarning) {
                    Surface(
                        shape = RoundedCornerShape(16.dp),
                        color = SyncColors.AmberBg,
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.WarningAmber,
                                contentDescription = null,
                                tint = SyncColors.AmberSoft,
                            )
                            Text(
                                text = "This app may block OS audio capture (DRM / opt-out). Use Music File mode or a DRM-free app like Chrome, YouTube, or VLC.",
                                style = MaterialTheme.typography.bodySmall,
                                color = SyncColors.InkDark,
                            )
                        }
                    }
                }

                // QR Code & Share Card
                WhiteSheetCard {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(
                                imageVector = if (qrMode == QrShareMode.JOIN_ROOM) Icons.Rounded.QrCode2 else Icons.Rounded.Share,
                                contentDescription = null,
                                tint = SyncColors.MintDark,
                            )
                            Text(
                                text = if (qrMode == QrShareMode.JOIN_ROOM) "Join Room QR" else "Share Android APK",
                                style = MaterialTheme.typography.titleMedium,
                                color = SyncColors.InkDark,
                            )
                        }
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            color = SyncColors.SkyMist,
                            modifier = Modifier.clickable {
                                ipPair = PhoneIpDiscovery.detectLanIps()
                                selectedIpIndex = 0
                            },
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.Refresh,
                                    contentDescription = "Refresh IP",
                                    tint = SyncColors.LinkTeal,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text("Refresh IP", style = MaterialTheme.typography.labelLarge, color = SyncColors.LinkTeal)
                            }
                        }
                    }

                    Spacer(Modifier.height(10.dp))

                    // Toggle QR Mode pills
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            selected = qrMode == QrShareMode.JOIN_ROOM,
                            onClick = { qrMode = QrShareMode.JOIN_ROOM },
                            label = { Text("Room QR") },
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = SyncColors.PastelSage,
                            ),
                        )
                        FilterChip(
                            selected = qrMode == QrShareMode.SHARE_APK,
                            onClick = { qrMode = QrShareMode.SHARE_APK },
                            label = { Text("Share APK (:${hostState.apkPort})") },
                            enabled = hostState.apkShareAvailable,
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = SyncColors.PastelSky,
                            ),
                        )
                    }

                    // Interface selector if multiple LAN/Hotspot IPs exist
                    if (candidates.size > 1) {
                        Box {
                            OutlinedButton(
                                onClick = { ipDropdownOpen = true },
                                shape = RoundedCornerShape(12.dp),
                            ) {
                                val current = candidates.getOrNull(selectedIpIndex)
                                Text(
                                    text = "Interface: ${current?.interfaceName ?: "lan"} ($activeIp)",
                                    color = SyncColors.InkDark,
                                )
                            }
                            DropdownMenu(
                                expanded = ipDropdownOpen,
                                onDismissRequest = { ipDropdownOpen = false },
                            ) {
                                candidates.forEachIndexed { idx, cand ->
                                    DropdownMenuItem(
                                        text = { Text("${cand.interfaceName} — ${cand.address}") },
                                        onClick = {
                                            selectedIpIndex = idx
                                            ipDropdownOpen = false
                                        },
                                    )
                                }
                            }
                        }
                    }

                    Spacer(Modifier.height(10.dp))
                    Box(
                        modifier = Modifier.fillMaxWidth(),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (qrBitmap != null) {
                            Image(
                                bitmap = qrBitmap,
                                contentDescription = "Host QR Code",
                                modifier = Modifier
                                    .size(196.dp)
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(Color.White)
                                    .padding(8.dp),
                            )
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = qrUri,
                        style = MaterialTheme.typography.bodySmall,
                        fontFamily = FontFamily.Monospace,
                        color = SyncColors.LinkTeal,
                    )
                    Text(
                        text = if (qrMode == QrShareMode.JOIN_ROOM) {
                            "Other phones scan this inside SyncTheater (or type $activeIp in SyncTheaterHost on Mac)."
                        } else {
                            "Any phone on your Wi-Fi / Hotspot can scan this in their camera browser to download SyncTheater.apk directly."
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = SyncColors.InkSecondary,
                    )
                }

                // Focus section based on bottom dock tab
                if (selectedTab == SyncTab.AUDIO || selectedTab == SyncTab.TUNE || selectedTab == SyncTab.HOME) {
                    // Lead Time & Presets Card
                    WhiteSheetCard {
                        Text(
                            text = "Sync Buffer & Room Presets",
                            style = MaterialTheme.typography.titleMedium,
                            color = SyncColors.InkDark,
                        )
                        Spacer(Modifier.height(6.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text("Sync Lead Time", color = SyncColors.InkSecondary, style = MaterialTheme.typography.bodyMedium)
                            Text(
                                text = "${hostState.leadTimeMs} ms",
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.Bold,
                                color = SyncColors.MintDark,
                            )
                        }
                        Slider(
                            value = hostState.leadTimeMs.toFloat(),
                            onValueChange = { onLeadTimeChange(it.roundToInt()) },
                            valueRange = 15f..400f,
                            colors = SliderDefaults.colors(
                                thumbColor = SyncColors.MintPrimary,
                                activeTrackColor = SyncColors.MintPrimary,
                            ),
                        )

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OutlinedButton(onClick = { onLeadTimeChange(25) }, shape = RoundedCornerShape(12.dp)) {
                                Text("Low-Lag 25ms", color = SyncColors.InkDark)
                            }
                            OutlinedButton(onClick = { onLeadTimeChange(120) }, shape = RoundedCornerShape(12.dp)) {
                                Text("Balanced 120ms", color = SyncColors.InkDark)
                            }
                            OutlinedButton(onClick = { onLeadTimeChange(220) }, shape = RoundedCornerShape(12.dp)) {
                                Text("Safe Wi-Fi 220ms", color = SyncColors.InkDark)
                            }
                        }

                        Spacer(Modifier.height(8.dp))

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OutlinedButton(onClick = onApplyPresetAllFull, shape = RoundedCornerShape(12.dp)) {
                                Text("All Full", color = SyncColors.InkDark)
                            }
                            OutlinedButton(onClick = onApplyPresetStereo, shape = RoundedCornerShape(12.dp)) {
                                Text("Stereo Pair", color = SyncColors.InkDark)
                            }
                            OutlinedButton(onClick = onApplyPresetMovieHpf, shape = RoundedCornerShape(12.dp)) {
                                Text("Movie + HPF", color = SyncColors.InkDark)
                            }
                        }
                    }

                    // Host Phone Self Spatial Card
                    WhiteSheetCard {
                        Text(
                            text = "This Phone (Host Speaker)",
                            style = MaterialTheme.typography.titleMedium,
                            color = SyncColors.InkDark,
                        )
                        Spacer(Modifier.height(8.dp))
                        RoleChipRow(
                            selectedRole = hostState.hostRole,
                            onSelect = { role ->
                                onHostConfigChange(role, hostState.hostHpfEnabled, hostState.hostVolPct)
                            },
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("Volume (${hostState.hostVolPct}%)", style = MaterialTheme.typography.bodyMedium, color = SyncColors.InkSecondary)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("220 Hz HPF", style = MaterialTheme.typography.bodySmall, color = SyncColors.InkSecondary)
                                Spacer(Modifier.width(6.dp))
                                Switch(
                                    checked = hostState.hostHpfEnabled,
                                    onCheckedChange = { enabled ->
                                        onHostConfigChange(hostState.hostRole, enabled, hostState.hostVolPct)
                                    },
                                    colors = SwitchDefaults.colors(checkedThumbColor = SyncColors.PureWhite, checkedTrackColor = SyncColors.MintPrimary),
                                )
                            }
                        }
                        Slider(
                            value = hostState.hostVolPct.toFloat(),
                            onValueChange = { pct ->
                                onHostConfigChange(hostState.hostRole, hostState.hostHpfEnabled, pct.roundToInt())
                            },
                            valueRange = 0f..150f,
                            colors = SliderDefaults.colors(
                                thumbColor = SyncColors.MintPrimary,
                                activeTrackColor = SyncColors.MintPrimary,
                            ),
                        )
                    }
                }

                // Connected Speakers List
                Text(
                    text = "Connected Speakers (${hostState.nodes.size})",
                    style = MaterialTheme.typography.titleMedium,
                    color = SyncColors.InkDark,
                )

                if (hostState.nodes.isEmpty()) {
                    WhiteSheetCard {
                        Text(
                            text = "No remote speakers connected yet. Open SyncTheater on another phone or click Join as Speaker on your Mac.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = SyncColors.InkSecondary,
                        )
                    }
                } else {
                    hostState.nodes.forEach { node ->
                        ConnectedNodeCard(
                            node = node,
                            onConfigChange = onNodeConfigChange,
                        )
                    }
                }

                if (hostState.isHosting) {
                    Spacer(Modifier.height(4.dp))
                    Button(
                        onClick = onStopHostRoom,
                        colors = ButtonDefaults.buttonColors(containerColor = SyncColors.RoseSoft),
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(50.dp),
                    ) {
                        Text("Stop Host Room", color = SyncColors.PureWhite, fontWeight = FontWeight.SemiBold)
                    }
                }

                Spacer(Modifier.height(24.dp))
            }
        }
    }
}

@Composable
private fun ModePillButton(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier
            .height(38.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick),
        shape = RoundedCornerShape(14.dp),
        color = if (selected) SyncColors.MintPrimary else SyncColors.DeepPineCard,
    ) {
        Box(contentAlignment = Alignment.Center) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                color = if (selected) SyncColors.PureWhite else SyncColors.PastelSage,
                fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            )
        }
    }
}

@Composable
private fun RoleChipRow(
    selectedRole: SpeakerRoleUi,
    onSelect: (SpeakerRoleUi) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        SpeakerRoleUi.entries.forEach { role ->
            FilterChip(
                selected = role == selectedRole,
                onClick = { onSelect(role) },
                label = { Text(role.label) },
                colors = FilterChipDefaults.filterChipColors(
                    selectedContainerColor = SyncColors.PastelSage,
                    selectedLabelColor = SyncColors.InkDark,
                ),
            )
        }
    }
}

@Composable
private fun ConnectedNodeCard(
    node: HostNodeInfo,
    onConfigChange: (Int, SpeakerRoleUi, Boolean, Int, Int) -> Unit,
) {
    WhiteSheetCard {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = "#${node.nodeId} · ${node.label}",
                    style = MaterialTheme.typography.titleMedium,
                    color = SyncColors.InkDark,
                )
                Text(
                    text = "${node.ip}:${node.port} · ${node.heartbeatCount} beats",
                    style = MaterialTheme.typography.bodySmall,
                    color = SyncColors.InkSecondary,
                    fontFamily = FontFamily.Monospace,
                )
            }
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = SyncColors.PastelSage,
            ) {
                Text(
                    text = node.speakerRole.label,
                    style = MaterialTheme.typography.labelLarge,
                    color = SyncColors.MintDark,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
        }

        Spacer(Modifier.height(8.dp))
        RoleChipRow(
            selectedRole = node.speakerRole,
            onSelect = { newRole ->
                onConfigChange(node.nodeId, newRole, node.hpfEnabled, node.volumePct, node.offsetMs)
            },
        )

        Spacer(Modifier.height(6.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Volume (${node.volumePct}%)", style = MaterialTheme.typography.bodySmall, color = SyncColors.InkSecondary)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("220 Hz HPF", style = MaterialTheme.typography.bodySmall, color = SyncColors.InkSecondary)
                Spacer(Modifier.width(6.dp))
                Switch(
                    checked = node.hpfEnabled,
                    onCheckedChange = { enabled ->
                        onConfigChange(node.nodeId, node.speakerRole, enabled, node.volumePct, node.offsetMs)
                    },
                    colors = SwitchDefaults.colors(checkedThumbColor = SyncColors.PureWhite, checkedTrackColor = SyncColors.MintPrimary),
                )
            }
        }
        Slider(
            value = node.volumePct.toFloat(),
            onValueChange = { vol ->
                onConfigChange(node.nodeId, node.speakerRole, node.hpfEnabled, vol.roundToInt(), node.offsetMs)
            },
            valueRange = 0f..150f,
            colors = SliderDefaults.colors(
                thumbColor = SyncColors.MintPrimary,
                activeTrackColor = SyncColors.MintPrimary,
            ),
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text("Fine Delay Offset", style = MaterialTheme.typography.bodySmall, color = SyncColors.InkSecondary)
            Text(
                text = "${if (node.offsetMs >= 0) "+" else ""}${node.offsetMs} ms",
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace,
                color = SyncColors.LinkTeal,
            )
        }
        Slider(
            value = node.offsetMs.toFloat(),
            onValueChange = { off ->
                onConfigChange(node.nodeId, node.speakerRole, node.hpfEnabled, node.volumePct, off.roundToInt())
            },
            valueRange = -150f..150f,
            colors = SliderDefaults.colors(
                thumbColor = SyncColors.LinkTeal,
                activeTrackColor = SyncColors.LinkTeal,
            ),
        )
    }
}

private fun renderQrBitmap(content: String, sizePx: Int): ImageBitmap? = runCatching {
    val matrix = MultiFormatWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx)
    val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
    for (x in 0 until sizePx) {
        for (y in 0 until sizePx) {
            bmp.setPixel(x, y, if (matrix.get(x, y)) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
        }
    }
    bmp.asImageBitmap()
}.getOrNull()

private fun formatDuration(sec: Double): String {
    val total = sec.coerceAtLeast(0.0).toInt()
    val m = total / 60
    val s = total % 60
    return String.format(Locale.US, "%d:%02d", m, s)
}
