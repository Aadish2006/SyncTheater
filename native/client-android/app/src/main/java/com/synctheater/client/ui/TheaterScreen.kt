package com.synctheater.client.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.BrightnessHigh
import androidx.compose.material.icons.filled.BrightnessLow
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.Speaker
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.synctheater.client.SyncSnapshot
import kotlin.math.roundToInt

@Composable
fun TheaterScreen(
  selectedTab: SyncTab,
  snapshot: SyncSnapshot,
  manualOffsetMs: Int,
  keepScreenOn: Boolean,
  bluetoothWarning: Boolean,
  onManualOffsetChange: (Int) -> Unit,
  onKeepScreenOnChange: (Boolean) -> Unit,
  onToggleMute: () -> Unit,
  onDisconnect: () -> Unit,
  onSelectTab: (SyncTab) -> Unit,
) {
  val animatedRms by animateFloatAsState(
    targetValue = (snapshot.rmsLevel * 2.4f).coerceIn(0f, 1f),
    animationSpec = tween(durationMillis = 120),
    label = "rms_meter",
  )

  val eyebrowStatus = when (snapshot.connectionState) {
    "streaming" -> "LIVE · ${String.format("%.0f", snapshot.rttMs)} MS RTT"
    "synced", "configured", "connected" ->
      "LOCKED · ${String.format("%.0f", snapshot.rttMs)} MS RTT"
    "reconnecting" -> "RECONNECTING..."
    else -> "SYNCING CLOCK..."
  }

  Column(
    modifier = Modifier
      .fillMaxSize()
      .background(SyncColors.DeepPine)
      .verticalScroll(rememberScrollState()),
  ) {
    ScenicHeaderHero(
      eyebrow = eyebrowStatus,
      headline = snapshot.hostName.ifEmpty { snapshot.hostIp },
      hasAlertDot = bluetoothWarning || snapshot.isMuted,
      rightIcon = if (snapshot.isMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
      onRightActionClick = onToggleMute,
    )

    if (selectedTab == SyncTab.HOME || selectedTab == SyncTab.METER || selectedTab == SyncTab.DISCOVER) {
      Column(
        modifier = Modifier
          .fillMaxWidth()
          .padding(horizontal = 20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
      ) {
        Text(
          text = "SPEAKER #${if (snapshot.nodeId > 0) snapshot.nodeId else 1} · ${snapshot.hostIp}:${snapshot.port}",
          fontSize = 11.sp,
          letterSpacing = 1.sp,
          fontWeight = FontWeight.SemiBold,
          color = SyncColors.PureWhite.copy(alpha = 0.72f),
        )
        Text(
          text = "Now Playing",
          fontSize = 22.sp,
          fontFamily = FontFamily.Serif,
          fontWeight = FontWeight.Bold,
          color = SyncColors.PureWhite,
        )

        val hpfDesc = if (snapshot.hpfEnabled) "${snapshot.hpfCutoffHz} Hz Bass Cut" else "Full Range"
        val hostSign = if (snapshot.hostOffsetMs >= 0) "+" else ""
        FeaturedMedallionCard(
          badgeIcon = Icons.Default.Speaker,
          badgeTint = SyncColors.PastelCoral,
          medallionColor = SyncColors.PastelCoral,
          title = "Role: ${snapshot.speakerRole.label}",
          body = "${snapshot.speakerRole.subtitle} · Vol ${snapshot.volumePct}% · $hpfDesc · Host ${hostSign}${snapshot.hostOffsetMs} ms",
          actionLabel = "Tune calibration",
          onClick = { onSelectTab(SyncTab.TUNE) },
          extraContent = {
            Box(
              modifier = Modifier
                .fillMaxWidth()
                .height(8.dp)
                .clip(RoundedCornerShape(999.dp))
                .background(SyncColors.BorderLight),
            ) {
              Box(
                modifier = Modifier
                  .fillMaxWidth(fraction = if (snapshot.isMuted) 0f else animatedRms)
                  .fillMaxHeight()
                  .clip(RoundedCornerShape(999.dp))
                  .background(
                    Brush.horizontalGradient(
                      colors = listOf(SyncColors.MintPrimary, SyncColors.LinkTeal),
                    )
                  ),
              )
            }
          },
        )

        Row(
          modifier = Modifier.fillMaxWidth(),
          horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
          PastelActionTile(
            label = if (snapshot.isMuted) "Unmute" else "Mute",
            subtitle = if (snapshot.isMuted) "Tap to resume" else "Keep sync running",
            icon = if (snapshot.isMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
            containerColor = SyncColors.PastelSky,
            iconTint = if (snapshot.isMuted) SyncColors.RoseSoft else SyncColors.LinkTeal,
            modifier = Modifier.weight(1f),
            onClick = onToggleMute,
          )
          PastelActionTile(
            label = if (keepScreenOn) "Screen On" else "Auto Sleep",
            subtitle = if (keepScreenOn) "Display awake" else "Plays screen-off",
            icon = if (keepScreenOn) Icons.Default.BrightnessHigh else Icons.Default.BrightnessLow,
            containerColor = SyncColors.PastelSage,
            iconTint = SyncColors.MintDark,
            modifier = Modifier.weight(1f),
            onClick = { onKeepScreenOnChange(!keepScreenOn) },
          )
        }

        Spacer(Modifier.height(6.dp))
      }
    }

    // Crisp White Rounded Lower Sheet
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

        // Fine-Tune Calibration Section
        Row(
          modifier = Modifier.fillMaxWidth(),
          horizontalArrangement = Arrangement.SpaceBetween,
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Text(
            text = "Sync Calibration",
            fontSize = 20.sp,
            fontFamily = FontFamily.Serif,
            fontWeight = FontWeight.Bold,
            color = SyncColors.InkDark,
          )
          if (manualOffsetMs != 0) {
            Text(
              text = "Reset 0 ms",
              fontSize = 13.sp,
              fontWeight = FontWeight.Bold,
              color = SyncColors.LinkTeal,
              modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .clickable { onManualOffsetChange(0) }
                .padding(horizontal = 8.dp, vertical = 4.dp),
            )
          }
        }

        WhiteSheetCard {
          Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
              modifier = Modifier.fillMaxWidth(),
              horizontalArrangement = Arrangement.SpaceBetween,
              verticalAlignment = Alignment.CenterVertically,
            ) {
              Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Tune, contentDescription = null, tint = SyncColors.LinkTeal, modifier = Modifier.size(18.dp))
                val sign = if (manualOffsetMs >= 0) "+" else ""
                Text(
                  text = "Delay Fine-Tune: ${sign}${manualOffsetMs} ms",
                  fontSize = 15.sp,
                  fontWeight = FontWeight.SemiBold,
                  color = SyncColors.InkDark,
                )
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
            ) {
              Text("-150 ms (Earlier)", fontSize = 11.sp, color = SyncColors.InkSecondary)
              Text("+150 ms (Later)", fontSize = 11.sp, color = SyncColors.InkSecondary)
            }
          }
        }

        // Audio Telemetry Card
        Text(
          text = "Audio Pipeline",
          fontSize = 18.sp,
          fontFamily = FontFamily.Serif,
          fontWeight = FontWeight.Bold,
          color = SyncColors.InkDark,
        )

        WhiteSheetCard {
          Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
              modifier = Modifier.fillMaxWidth(),
              horizontalArrangement = Arrangement.SpaceBetween,
              verticalAlignment = Alignment.CenterVertically,
            ) {
              Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.GraphicEq, contentDescription = null, tint = SyncColors.MintDark, modifier = Modifier.size(18.dp))
                Text(
                  text = when {
                    snapshot.isMuted -> "Speaker Locally Muted"
                    snapshot.connectionState == "streaming" -> "Streaming Live Opus Audio"
                    else -> "Locked & Waiting for Audio"
                  },
                  fontSize = 14.sp,
                  fontWeight = FontWeight.SemiBold,
                  color = SyncColors.InkDark,
                )
              }
              Box(
                modifier = Modifier
                  .size(10.dp)
                  .clip(CircleShape)
                  .background(
                    if (snapshot.connectionState == "streaming") SyncColors.MintPrimary
                    else SyncColors.PastelSky
                  ),
              )
            }

            val driftStr = String.format("%+.1f ms", snapshot.driftMs)
            val clockStr = String.format("%+.1f ms", snapshot.clockOffsetMs)
            Text(
              text = "${snapshot.sampleRateHz / 1000} kHz AAudio · Drift $driftStr · Clock $clockStr · Opus Frames ${snapshot.opusFrames}",
              fontSize = 12.sp,
              color = SyncColors.InkSecondary,
            )

            Row(
              modifier = Modifier.fillMaxWidth(),
              horizontalArrangement = Arrangement.SpaceBetween,
              verticalAlignment = Alignment.CenterVertically,
            ) {
              Text("Keep Screen On", fontSize = 14.sp, color = SyncColors.InkDark)
              Switch(checked = keepScreenOn, onCheckedChange = onKeepScreenOnChange)
            }
          }
        }

        Button(
          onClick = onDisconnect,
          modifier = Modifier.fillMaxWidth().height(52.dp),
          shape = RoundedCornerShape(16.dp),
          colors = ButtonDefaults.buttonColors(
            containerColor = SyncColors.RoseSoft.copy(alpha = 0.12f),
            contentColor = SyncColors.RoseSoft,
          ),
          contentPadding = PaddingValues(horizontal = 16.dp),
        ) {
          Icon(Icons.Default.LinkOff, contentDescription = null, modifier = Modifier.size(18.dp))
          Spacer(Modifier.width(8.dp))
          Text("Disconnect from Room", fontWeight = FontWeight.Bold)
        }

        Spacer(Modifier.height(92.dp))
      }
    }
  }
}
