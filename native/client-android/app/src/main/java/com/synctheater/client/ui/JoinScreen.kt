package com.synctheater.client.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BluetoothAudio
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Speaker
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.WifiFind
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.synctheater.client.DiscoveredHost
import com.synctheater.client.RecentHost
import kotlin.math.roundToInt

@Composable
fun JoinScreen(
  selectedTab: SyncTab,
  hostIp: String,
  port: String,
  speakerName: String,
  manualOffsetMs: Int,
  keepScreenOn: Boolean,
  isDiscovering: Boolean,
  discoveredHosts: List<DiscoveredHost>,
  recentHosts: List<RecentHost>,
  bluetoothWarning: Boolean,
  errorBanner: String?,
  onHostIpChange: (String) -> Unit,
  onPortChange: (String) -> Unit,
  onSpeakerNameChange: (String) -> Unit,
  onManualOffsetChange: (Int) -> Unit,
  onKeepScreenOnChange: (Boolean) -> Unit,
  onScanQrClick: () -> Unit,
  onPasteLinkClick: () -> Unit,
  onRefreshDiscovery: () -> Unit,
  onConnectDiscovered: (DiscoveredHost) -> Unit,
  onConnectRecent: (RecentHost) -> Unit,
  onRemoveRecent: (RecentHost) -> Unit,
  onConnectManual: () -> Unit,
  onAlertIconClick: () -> Unit,
  onSwitchToHostMode: () -> Unit = {},
) {
  val topHost = discoveredHosts.firstOrNull()

  Column(
    modifier = Modifier
      .fillMaxSize()
      .background(SyncColors.DeepPine)
      .verticalScroll(rememberScrollState()),
  ) {
    ScenicHeaderHero(
      eyebrow = timeOfDayGreeting(),
      headline = speakerName.ifBlank { "SyncTheater" },
      hasAlertDot = bluetoothWarning || !errorBanner.isNullOrBlank(),
      onRightActionClick = onAlertIconClick,
    )

    Row(
      modifier = Modifier
        .fillMaxWidth()
        .padding(horizontal = 20.dp),
      horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
      Surface(
        modifier = Modifier
          .weight(1f)
          .height(38.dp)
          .clip(RoundedCornerShape(14.dp)),
        shape = RoundedCornerShape(14.dp),
        color = SyncColors.MintPrimary,
      ) {
        Box(contentAlignment = Alignment.Center) {
          Text(
            text = "Join Room",
            fontSize = 13.sp,
            fontWeight = FontWeight.Bold,
            color = SyncColors.PureWhite,
          )
        }
      }
      Surface(
        modifier = Modifier
          .weight(1f)
          .height(38.dp)
          .clip(RoundedCornerShape(14.dp))
          .clickable(onClick = onSwitchToHostMode),
        shape = RoundedCornerShape(14.dp),
        color = SyncColors.DeepPineCard,
      ) {
        Box(contentAlignment = Alignment.Center) {
          Text(
            text = "Host Room",
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = SyncColors.PastelSage,
          )
        }
      }
    }

    Spacer(Modifier.height(12.dp))

    if (selectedTab == SyncTab.HOME || selectedTab == SyncTab.DISCOVER) {
      Column(
        modifier = Modifier
          .fillMaxWidth()
          .padding(horizontal = 20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
      ) {
        Text(
          text = if (topHost != null) "HOST ONLINE NEARBY" else "READY TO JOIN",
          fontSize = 11.sp,
          letterSpacing = 1.sp,
          fontWeight = FontWeight.SemiBold,
          color = SyncColors.PureWhite.copy(alpha = 0.72f),
        )
        Text(
          text = "Today's Room",
          fontSize = 22.sp,
          fontFamily = FontFamily.Serif,
          fontWeight = FontWeight.Bold,
          color = SyncColors.PureWhite,
        )

        if (topHost != null) {
          FeaturedMedallionCard(
            badgeIcon = Icons.Default.Computer,
            badgeTint = SyncColors.PastelCoral,
            medallionColor = SyncColors.PastelCoral,
            title = topHost.hostName,
            body = "${topHost.platform.label} · ${topHost.hostIp}:${topHost.port} · ${topHost.nodeCount} speaker(s)" +
              if (topHost.isStreaming) " · Streaming live" else " · Waiting to stream",
            actionLabel = "Join this room",
            onClick = { onConnectDiscovered(topHost) },
          )
        } else {
          FeaturedMedallionCard(
            badgeIcon = Icons.Default.Speaker,
            badgeTint = SyncColors.PastelCoral,
            medallionColor = SyncColors.PastelCoral,
            title = if (isDiscovering) "Scanning Wi-Fi..." else "No Auto-Host Yet",
            body = "Start SyncHost on your Mac on the same Wi-Fi, scan QR, or enter IP below.",
            actionLabel = if (isDiscovering) "Searching..." else "Scan Wi-Fi again",
            onClick = onRefreshDiscovery,
          )
        }

        Row(
          modifier = Modifier.fillMaxWidth(),
          horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
          PastelActionTile(
            label = "Scan QR",
            subtitle = "Instant room join",
            icon = Icons.Default.QrCodeScanner,
            containerColor = SyncColors.PastelSky,
            iconTint = SyncColors.LinkTeal,
            modifier = Modifier.weight(1f),
            onClick = onScanQrClick,
          )
          PastelActionTile(
            label = "Paste Link",
            subtitle = "From clipboard",
            icon = Icons.Default.ContentPaste,
            containerColor = SyncColors.PastelSage,
            iconTint = SyncColors.MintDark,
            modifier = Modifier.weight(1f),
            onClick = onPasteLinkClick,
          )
        }

        Spacer(Modifier.height(6.dp))
      }
    }

    // Bright White Rounded Lower Sheet
    Surface(
      color = SyncColors.SheetWhite,
      shape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp),
      modifier = Modifier.fillMaxWidth(),
    ) {
      Column(
        modifier = Modifier
          .fillMaxWidth()
          .padding(horizontal = 20.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
      ) {
        if (bluetoothWarning) {
          BluetoothLatencyBanner()
        }

        if (!errorBanner.isNullOrBlank()) {
          Surface(
            color = SyncColors.RoseSoft.copy(alpha = 0.10f),
            shape = RoundedCornerShape(16.dp),
            border = BorderStroke(1.dp, SyncColors.RoseSoft.copy(alpha = 0.35f)),
            modifier = Modifier.fillMaxWidth(),
          ) {
            Text(
              text = errorBanner,
              color = SyncColors.RoseSoft,
              fontSize = 13.sp,
              modifier = Modifier.padding(14.dp),
            )
          }
        }

        if (selectedTab == SyncTab.TUNE || selectedTab == SyncTab.METER || selectedTab == SyncTab.AUDIO) {
          PreJoinCalibrationCard(
            speakerName = speakerName,
            manualOffsetMs = manualOffsetMs,
            keepScreenOn = keepScreenOn,
            onSpeakerNameChange = onSpeakerNameChange,
            onManualOffsetChange = onManualOffsetChange,
            onKeepScreenOnChange = onKeepScreenOnChange,
          )
        } else {
          // Nearby Hosts List Header
          Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
          ) {
            Text(
              text = "Nearby Hosts",
              fontSize = 20.sp,
              fontFamily = FontFamily.Serif,
              fontWeight = FontWeight.Bold,
              color = SyncColors.InkDark,
            )
            Row(
              verticalAlignment = Alignment.CenterVertically,
              modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .clickable { onRefreshDiscovery() }
                .padding(horizontal = 6.dp, vertical = 4.dp),
            ) {
              if (isDiscovering) {
                CircularProgressIndicator(
                  modifier = Modifier.size(16.dp),
                  strokeWidth = 2.dp,
                  color = SyncColors.LinkTeal,
                )
                Spacer(Modifier.width(6.dp))
              }
              Text(
                text = if (isDiscovering) "Scanning" else "Refresh",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = SyncColors.InkSecondary,
              )
              Icon(
                imageVector = Icons.Default.ChevronRight,
                contentDescription = null,
                tint = SyncColors.InkSecondary,
                modifier = Modifier.size(18.dp),
              )
            }
          }

          if (discoveredHosts.isEmpty()) {
            WhiteSheetCard(onClick = onRefreshDiscovery) {
              Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
              ) {
                Box(
                  modifier = Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(SyncColors.SkyMist),
                  contentAlignment = Alignment.Center,
                ) {
                  Icon(Icons.Default.WifiFind, contentDescription = null, tint = SyncColors.LinkTeal)
                }
                Column(modifier = Modifier.weight(1f)) {
                  Text(
                    text = "Listening for Mac Hosts",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = SyncColors.InkDark,
                  )
                  Text(
                    text = "Tap to re-scan LAN broadcast on port ${port.ifBlank { "9000" }}",
                    fontSize = 12.sp,
                    color = SyncColors.InkSecondary,
                  )
                }
                Icon(Icons.Default.Refresh, contentDescription = "Refresh", tint = SyncColors.LinkTeal)
              }
            }
          } else {
            discoveredHosts.forEach { host ->
              WhiteSheetCard(onClick = { onConnectDiscovered(host) }) {
                Row(
                  verticalAlignment = Alignment.CenterVertically,
                  horizontalArrangement = Arrangement.SpaceBetween,
                  modifier = Modifier.fillMaxWidth(),
                ) {
                  Column(modifier = Modifier.weight(1f)) {
                    Row(
                      verticalAlignment = Alignment.CenterVertically,
                      horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                      Text(
                        text = if (host.isStreaming) "LIVE ON WI-FI" else "READY TO JOIN",
                        fontSize = 10.sp,
                        letterSpacing = 0.8.sp,
                        fontWeight = FontWeight.Bold,
                        color = if (host.isStreaming) SyncColors.MintDark else SyncColors.LinkTeal,
                      )
                      Surface(
                        shape = RoundedCornerShape(6.dp),
                        color = SyncColors.PastelSky,
                      ) {
                        Text(
                          text = host.platform.label,
                          fontSize = 10.sp,
                          fontWeight = FontWeight.Bold,
                          color = SyncColors.InkDark,
                          modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                      }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                      text = host.hostName,
                      fontSize = 17.sp,
                      fontFamily = FontFamily.Serif,
                      fontWeight = FontWeight.Bold,
                      color = SyncColors.InkDark,
                    )
                    Text(
                      text = "${host.hostIp}:${host.port} · ${host.nodeCount} speaker(s)",
                      fontSize = 12.sp,
                      color = SyncColors.InkSecondary,
                    )
                  }
                  Text(
                    text = "Connect",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    color = SyncColors.LinkTeal,
                  )
                }
              }
            }
          }

          if (recentHosts.isNotEmpty()) {
            Row(
              verticalAlignment = Alignment.CenterVertically,
              horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
              Icon(
                Icons.Default.History,
                contentDescription = null,
                tint = SyncColors.InkSecondary,
                modifier = Modifier.size(18.dp),
              )
              Text(
                text = "Recent Hosts",
                fontSize = 18.sp,
                fontFamily = FontFamily.Serif,
                fontWeight = FontWeight.Bold,
                color = SyncColors.InkDark,
              )
            }

            recentHosts.forEach { recent ->
              WhiteSheetCard(onClick = { onConnectRecent(recent) }) {
                Row(
                  verticalAlignment = Alignment.CenterVertically,
                  horizontalArrangement = Arrangement.SpaceBetween,
                  modifier = Modifier.fillMaxWidth(),
                ) {
                  Column(modifier = Modifier.weight(1f)) {
                    Text(
                      text = recent.hostName.ifEmpty { recent.hostIp },
                      fontSize = 15.sp,
                      fontWeight = FontWeight.SemiBold,
                      color = SyncColors.InkDark,
                    )
                    Text(
                      text = "${recent.hostIp}:${recent.port}",
                      fontSize = 12.sp,
                      color = SyncColors.InkSecondary,
                    )
                  }
                  IconButton(onClick = { onRemoveRecent(recent) }, modifier = Modifier.size(30.dp)) {
                    Icon(
                      Icons.Default.Close,
                      contentDescription = "Remove",
                      tint = SyncColors.InkSecondary,
                      modifier = Modifier.size(16.dp),
                    )
                  }
                }
              }
            }
          }

          // Manual Connection & Speaker Name Card
          Text(
            text = "Manual Connection",
            fontSize = 18.sp,
            fontFamily = FontFamily.Serif,
            fontWeight = FontWeight.Bold,
            color = SyncColors.InkDark,
          )
          WhiteSheetCard {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
              OutlinedTextField(
                value = speakerName,
                onValueChange = onSpeakerNameChange,
                label = { Text("Your Speaker Name") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
              )

              Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                  value = hostIp,
                  onValueChange = onHostIpChange,
                  label = { Text("Host LAN IP") },
                  placeholder = { Text("192.168.14.186") },
                  singleLine = true,
                  modifier = Modifier.weight(2f),
                  shape = RoundedCornerShape(14.dp),
                )
                OutlinedTextField(
                  value = port,
                  onValueChange = onPortChange,
                  label = { Text("Port") },
                  singleLine = true,
                  keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                  modifier = Modifier.weight(1f),
                  shape = RoundedCornerShape(14.dp),
                )
              }

              Button(
                onClick = onConnectManual,
                modifier = Modifier.fillMaxWidth().height(50.dp),
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.buttonColors(
                  containerColor = SyncColors.MintDark,
                  contentColor = SyncColors.PureWhite,
                ),
                contentPadding = PaddingValues(horizontal = 16.dp),
              ) {
                Text("Connect Manually", fontWeight = FontWeight.SemiBold)
              }
            }
          }
        }

        // Bottom dock clearance
        Spacer(Modifier.height(92.dp))
      }
    }
  }
}

@Composable
private fun PreJoinCalibrationCard(
  speakerName: String,
  manualOffsetMs: Int,
  keepScreenOn: Boolean,
  onSpeakerNameChange: (String) -> Unit,
  onManualOffsetChange: (Int) -> Unit,
  onKeepScreenOnChange: (Boolean) -> Unit,
) {
  Text(
    text = "Speaker Preferences",
    fontSize = 20.sp,
    fontFamily = FontFamily.Serif,
    fontWeight = FontWeight.Bold,
    color = SyncColors.InkDark,
  )

  WhiteSheetCard {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
      OutlinedTextField(
        value = speakerName,
        onValueChange = onSpeakerNameChange,
        label = { Text("Speaker Name") },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
      )

      Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
      ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
          Icon(Icons.Default.Tune, contentDescription = null, tint = SyncColors.LinkTeal, modifier = Modifier.size(18.dp))
          val sign = if (manualOffsetMs >= 0) "+" else ""
          Text(
            text = "Saved Delay Offset: ${sign}${manualOffsetMs} ms",
            fontWeight = FontWeight.SemiBold,
            color = SyncColors.InkDark,
          )
        }
        if (manualOffsetMs != 0) {
          TextButton(onClick = { onManualOffsetChange(0) }) {
            Text("Reset", color = SyncColors.LinkTeal)
          }
        }
      }

      Slider(
        value = manualOffsetMs.toFloat(),
        onValueChange = { onManualOffsetChange(it.roundToInt().coerceIn(-150, 150)) },
        valueRange = -150f..150f,
        colors = SliderDefaults.colors(
          thumbColor = SyncColors.MintDark,
          activeTrackColor = SyncColors.MintPrimary,
          inactiveTrackColor = SyncColors.BorderLight,
        ),
      )

      Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
      ) {
        Text("Keep Screen On in Theater Mode", fontSize = 14.sp, color = SyncColors.InkDark)
        Switch(checked = keepScreenOn, onCheckedChange = onKeepScreenOnChange)
      }
    }
  }
}

@Composable
fun BluetoothLatencyBanner() {
  Surface(
    color = SyncColors.AmberBg,
    shape = RoundedCornerShape(16.dp),
    border = BorderStroke(1.dp, SyncColors.AmberSoft.copy(alpha = 0.45f)),
    modifier = Modifier.fillMaxWidth(),
  ) {
    Row(
      modifier = Modifier.padding(14.dp),
      verticalAlignment = Alignment.CenterVertically,
      horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
      Icon(Icons.Default.BluetoothAudio, contentDescription = null, tint = SyncColors.AmberSoft)
      Text(
        text = "Bluetooth audio active (~150-250 ms variable codec delay). Use phone speakers or wired AUX for tight sync.",
        fontSize = 12.sp,
        lineHeight = 17.sp,
        color = SyncColors.InkDark,
      )
    }
  }
}
