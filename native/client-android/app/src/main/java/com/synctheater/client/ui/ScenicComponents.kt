package com.synctheater.client.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.SettingsInputComponent
import androidx.compose.material.icons.filled.WifiFind
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Calendar

enum class SyncTab {
  DISCOVER,
  METER,
  HOME,
  TUNE,
  AUDIO,
}

fun timeOfDayGreeting(): String {
  val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
  return when {
    hour < 12 -> "GOOD MORNING"
    hour < 17 -> "GOOD AFTERNOON"
    else -> "GOOD EVENING"
  }
}

@Composable
fun ScenicHeaderHero(
  eyebrow: String,
  headline: String,
  hasAlertDot: Boolean,
  onRightActionClick: () -> Unit,
  rightIcon: ImageVector = Icons.Default.Notifications,
) {
  Box(
    modifier = Modifier
      .fillMaxWidth()
      .height(265.dp),
  ) {
    Canvas(modifier = Modifier.fillMaxSize()) {
      val w = size.width
      val h = size.height

      // Sky gradient
      drawRect(
        brush = Brush.verticalGradient(
          colors = listOf(SyncColors.SkyTop, SyncColors.SkyMist, Color(0xFFD5E1D9)),
          startY = 0f,
          endY = h * 0.7f,
        ),
      )

      // Soft warm sun
      drawCircle(
        color = Color(0xFFFDFBF4).copy(alpha = 0.85f),
        radius = w * 0.085f,
        center = Offset(w * 0.56f, h * 0.43f),
      )

      // Distant warm ochre mountain ridge
      val backMountain = Path().apply {
        moveTo(0f, h * 0.68f)
        lineTo(w * 0.18f, h * 0.52f)
        lineTo(w * 0.36f, h * 0.61f)
        lineTo(w * 0.52f, h * 0.48f)
        lineTo(w * 0.72f, h * 0.39f)
        lineTo(w * 0.90f, h * 0.54f)
        lineTo(w, h * 0.50f)
        lineTo(w, h)
        lineTo(0f, h)
        close()
      }
      drawPath(backMountain, color = Color(0xFFB5A98C))

      // Mid sage forested ridge
      val midRidge = Path().apply {
        moveTo(0f, h * 0.64f)
        lineTo(w * 0.15f, h * 0.57f)
        lineTo(w * 0.35f, h * 0.69f)
        lineTo(w * 0.64f, h * 0.63f)
        lineTo(w * 0.86f, h * 0.56f)
        lineTo(w, h * 0.61f)
        lineTo(w, h)
        lineTo(0f, h)
        close()
      }
      drawPath(midRidge, color = Color(0xFF7D9384))

      // Calm lake band
      drawRect(
        color = Color(0xFFAFC4BC),
        topLeft = Offset(0f, h * 0.72f),
        size = androidx.compose.ui.geometry.Size(w, h * 0.12f),
      )
      drawOval(
        color = Color(0xFFDAE6E0),
        topLeft = Offset(w * 0.34f, h * 0.74f),
        size = androidx.compose.ui.geometry.Size(w * 0.42f, h * 0.045f),
      )

      // Foreground deep pine bank seamlessly feeding DeepPine background
      val foreground = Path().apply {
        moveTo(0f, h * 0.78f)
        quadraticTo(w * 0.25f, h * 0.84f, w * 0.55f, h * 0.81f)
        quadraticTo(w * 0.82f, h * 0.78f, w, h * 0.83f)
        lineTo(w, h)
        lineTo(0f, h)
        close()
      }
      drawPath(foreground, color = SyncColors.DeepPine)

      // Stylized pine silhouettes on left & right
      val treeXs = listOf(0.05f, 0.11f, 0.16f, 0.22f, 0.84f, 0.91f, 0.97f)
      val treeHeights = listOf(0.30f, 0.38f, 0.26f, 0.22f, 0.20f, 0.28f, 0.24f)
      treeXs.indices.forEach { idx ->
        val cx = w * treeXs[idx]
        val treeH = h * treeHeights[idx]
        val baseY = h * 0.86f
        val halfW = w * 0.042f
        val tree = Path().apply {
          moveTo(cx, baseY - treeH)
          lineTo(cx + halfW, baseY)
          lineTo(cx - halfW, baseY)
          close()
        }
        drawPath(tree, color = Color(0xFF213335))
      }
    }

    // Header overlay text + top-right icon pill
    Row(
      modifier = Modifier
        .fillMaxWidth()
        .statusBarsPadding()
        .padding(horizontal = 24.dp, vertical = 14.dp),
      horizontalArrangement = Arrangement.SpaceBetween,
      verticalAlignment = Alignment.Top,
    ) {
      Column(modifier = Modifier.weight(1f)) {
        Text(
          text = eyebrow.uppercase(),
          fontSize = 11.sp,
          letterSpacing = 1.1.sp,
          fontWeight = FontWeight.SemiBold,
          color = SyncColors.InkSecondary,
        )
        Spacer(Modifier.height(2.dp))
        Text(
          text = headline,
          fontSize = 30.sp,
          fontFamily = FontFamily.Serif,
          fontWeight = FontWeight.Bold,
          color = SyncColors.InkDark,
          maxLines = 1,
          overflow = TextOverflow.Ellipsis,
        )
      }

      Box(
        modifier = Modifier
          .size(44.dp)
          .clip(CircleShape)
          .background(SyncColors.DeepPine.copy(alpha = 0.58f))
          .clickable { onRightActionClick() },
        contentAlignment = Alignment.Center,
      ) {
        Icon(
          imageVector = rightIcon,
          contentDescription = "Alerts",
          tint = SyncColors.PureWhite,
          modifier = Modifier.size(21.dp),
        )
        if (hasAlertDot) {
          Box(
            modifier = Modifier
              .align(Alignment.TopEnd)
              .padding(top = 9.dp, end = 9.dp)
              .size(9.dp)
              .clip(CircleShape)
              .background(SyncColors.PastelCoral),
          )
        }
      }
    }
  }
}

@Composable
fun FeaturedMedallionCard(
  badgeIcon: ImageVector,
  badgeTint: Color,
  medallionColor: Color,
  title: String,
  body: String,
  actionLabel: String,
  onClick: () -> Unit,
  extraContent: (@Composable ColumnScope.() -> Unit)? = null,
) {
  Surface(
    color = SyncColors.PureWhite,
    shape = RoundedCornerShape(24.dp),
    shadowElevation = 4.dp,
    modifier = Modifier
      .fillMaxWidth()
      .clickable { onClick() },
  ) {
    Box(modifier = Modifier.fillMaxWidth()) {
      // Right-edge decorative curved medallion inspired by reference UI
      Canvas(
        modifier = Modifier
          .align(Alignment.CenterEnd)
          .size(width = 88.dp, height = 148.dp),
      ) {
        val center = Offset(size.width * 0.92f, size.height * 0.5f)
        drawCircle(
          color = medallionColor,
          radius = size.height * 0.56f,
          center = center,
        )
        drawCircle(
          color = SyncColors.PureWhite.copy(alpha = 0.35f),
          radius = size.height * 0.37f,
          center = center,
        )
        drawCircle(
          color = medallionColor,
          radius = size.height * 0.28f,
          center = center,
        )
      }

      Column(
        modifier = Modifier
          .fillMaxWidth()
          .padding(start = 18.dp, top = 16.dp, bottom = 16.dp, end = 78.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
      ) {
        Row(
          verticalAlignment = Alignment.CenterVertically,
          horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
          Box(
            modifier = Modifier
              .size(28.dp)
              .clip(CircleShape)
              .background(badgeTint.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center,
          ) {
            Icon(
              imageVector = badgeIcon,
              contentDescription = null,
              tint = badgeTint,
              modifier = Modifier.size(16.dp),
            )
          }
          Text(
            text = title,
            fontSize = 18.sp,
            fontFamily = FontFamily.Serif,
            fontWeight = FontWeight.SemiBold,
            color = SyncColors.InkDark,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
          )
        }

        Text(
          text = body,
          fontSize = 13.sp,
          lineHeight = 18.sp,
          color = SyncColors.InkSecondary,
        )

        extraContent?.invoke(this)

        Text(
          text = actionLabel,
          fontSize = 13.sp,
          fontWeight = FontWeight.Bold,
          color = SyncColors.LinkTeal,
        )
      }
    }
  }
}

@Composable
fun PastelActionTile(
  label: String,
  icon: ImageVector,
  containerColor: Color,
  iconTint: Color,
  modifier: Modifier = Modifier,
  subtitle: String? = null,
  onClick: () -> Unit,
) {
  Surface(
    color = containerColor,
    shape = RoundedCornerShape(24.dp),
    shadowElevation = 2.dp,
    modifier = modifier
      .height(148.dp)
      .clickable { onClick() },
  ) {
    Column(
      modifier = Modifier
        .fillMaxSize()
        .padding(14.dp),
      horizontalAlignment = Alignment.CenterHorizontally,
      verticalArrangement = Arrangement.SpaceBetween,
    ) {
      Spacer(Modifier.height(2.dp))
      Surface(
        color = SyncColors.PureWhite.copy(alpha = 0.92f),
        shape = RoundedCornerShape(20.dp),
        modifier = Modifier.size(64.dp),
      ) {
        Box(contentAlignment = Alignment.Center) {
          Icon(
            imageVector = icon,
            contentDescription = label,
            tint = iconTint,
            modifier = Modifier.size(30.dp),
          )
        }
      }
      Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(
          text = label,
          fontSize = 15.sp,
          fontFamily = FontFamily.Serif,
          fontWeight = FontWeight.SemiBold,
          color = SyncColors.PureWhite,
          maxLines = 1,
        )
        if (!subtitle.isNullOrBlank()) {
          Text(
            text = subtitle,
            fontSize = 11.sp,
            color = SyncColors.PureWhite.copy(alpha = 0.88f),
            maxLines = 1,
          )
        }
      }
    }
  }
}

@Composable
fun WhiteSheetCard(
  modifier: Modifier = Modifier,
  onClick: (() -> Unit)? = null,
  content: @Composable ColumnScope.() -> Unit,
) {
  Surface(
    color = SyncColors.PureWhite,
    shape = RoundedCornerShape(22.dp),
    shadowElevation = 2.dp,
    border = BorderStroke(1.dp, SyncColors.BorderLight),
    modifier = modifier
      .fillMaxWidth()
      .then(if (onClick != null) Modifier.clickable { onClick() } else Modifier),
  ) {
    Column(
      modifier = Modifier.padding(18.dp),
      content = content,
    )
  }
}

@Composable
fun BottomDockBar(
  selectedTab: SyncTab,
  onSelectTab: (SyncTab) -> Unit,
) {
  Box(
    modifier = Modifier
      .fillMaxWidth()
      .background(Color.Transparent),
  ) {
    Surface(
      color = SyncColors.PureWhite,
      shadowElevation = 12.dp,
      shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
      modifier = Modifier
        .fillMaxWidth()
        .align(Alignment.BottomCenter),
    ) {
      Row(
        modifier = Modifier
          .fillMaxWidth()
          .navigationBarsPadding()
          .padding(horizontal = 12.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.SpaceAround,
        verticalAlignment = Alignment.CenterVertically,
      ) {
        DockTabItem(
          icon = Icons.Default.WifiFind,
          label = "Hosts",
          selected = selectedTab == SyncTab.DISCOVER,
          onClick = { onSelectTab(SyncTab.DISCOVER) },
        )
        DockTabItem(
          icon = Icons.Default.GraphicEq,
          label = "Meter",
          selected = selectedTab == SyncTab.METER,
          onClick = { onSelectTab(SyncTab.METER) },
        )
        Spacer(modifier = Modifier.width(64.dp))
        DockTabItem(
          icon = Icons.Default.SettingsInputComponent,
          label = "Tune",
          selected = selectedTab == SyncTab.TUNE,
          onClick = { onSelectTab(SyncTab.TUNE) },
        )
        DockTabItem(
          icon = Icons.Default.MoreHoriz,
          label = "Audio",
          selected = selectedTab == SyncTab.AUDIO,
          onClick = { onSelectTab(SyncTab.AUDIO) },
        )
      }
    }

    // Center raised circular Mint Home button
    Box(
      modifier = Modifier
        .align(Alignment.TopCenter)
        .offset(y = (-18).dp)
        .size(64.dp)
        .shadow(8.dp, CircleShape)
        .clip(CircleShape)
        .background(SyncColors.PureWhite)
        .padding(5.dp)
        .clip(CircleShape)
        .background(if (selectedTab == SyncTab.HOME) SyncColors.MintPrimary else SyncColors.MintDark)
        .clickable { onSelectTab(SyncTab.HOME) },
      contentAlignment = Alignment.Center,
    ) {
      Icon(
        imageVector = Icons.Default.Home,
        contentDescription = "Home",
        tint = SyncColors.PureWhite,
        modifier = Modifier.size(28.dp),
      )
    }
  }
}

@Composable
private fun DockTabItem(
  icon: ImageVector,
  label: String,
  selected: Boolean,
  onClick: () -> Unit,
) {
  val tint = if (selected) SyncColors.LinkTeal else Color(0xFF94A3B8)
  Column(
    modifier = Modifier
      .clip(RoundedCornerShape(12.dp))
      .clickable { onClick() }
      .padding(horizontal = 10.dp, vertical = 4.dp),
    horizontalAlignment = Alignment.CenterHorizontally,
  ) {
    Icon(imageVector = icon, contentDescription = label, tint = tint, modifier = Modifier.size(22.dp))
    Spacer(Modifier.height(2.dp))
    Text(
      text = label,
      fontSize = 10.sp,
      fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
      color = tint,
    )
  }
}
