package com.synctheater.client.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

object SyncColors {
  val SkyTop = Color(0xFFCDE6F0)
  val SkyMist = Color(0xFFEAF4F2)
  val DeepPine = Color(0xFF283C3E)
  val DeepPineCard = Color(0xFF324A4C)
  val SheetWhite = Color(0xFFF6F8F7)
  val PureWhite = Color(0xFFFFFFFF)

  val MintPrimary = Color(0xFF84C38B)
  val MintDark = Color(0xFF4F8E57)
  val PastelSky = Color(0xFFA2CFDC)
  val PastelSage = Color(0xFF9BC99D)
  val PastelCoral = Color(0xFFEE9B8C)
  val AmberSoft = Color(0xFFF59E0B)
  val AmberBg = Color(0xFFFFF4E5)
  val RoseSoft = Color(0xFFE11D48)

  val InkDark = Color(0xFF1D2E30)
  val InkSecondary = Color(0xFF607476)
  val LinkTeal = Color(0xFF216778)
  val BorderLight = Color(0xFFE2E8E7)
}

private val SyncCalmScheme = lightColorScheme(
  primary = SyncColors.MintPrimary,
  onPrimary = SyncColors.PureWhite,
  secondary = SyncColors.PastelSky,
  onSecondary = SyncColors.InkDark,
  background = SyncColors.DeepPine,
  onBackground = SyncColors.PureWhite,
  surface = SyncColors.PureWhite,
  onSurface = SyncColors.InkDark,
  surfaceVariant = SyncColors.SheetWhite,
  onSurfaceVariant = SyncColors.InkSecondary,
  outline = SyncColors.BorderLight,
  error = SyncColors.RoseSoft,
)

@Composable
fun SyncTheaterTheme(content: @Composable () -> Unit) {
  MaterialTheme(
    colorScheme = SyncCalmScheme,
    content = content,
  )
}
