package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val AulaColors = darkColorScheme(
    primary = Color(0xFF70B7FF),
    onPrimary = Color(0xFF092544),
    primaryContainer = Color(0xFF264769),
    onPrimaryContainer = Color(0xFFD6EAFF),
    inversePrimary = Color(0xFF005DBA),
    secondary = Color(0xFFCCCBCD),
    onSecondary = Color(0xFF262628),
    secondaryContainer = Color(0xFF434345),
    onSecondaryContainer = Color(0xFFF2F2F4),
    tertiary = Color(0xFF68D787),
    onTertiary = Color(0xFF0D3220),
    tertiaryContainer = Color(0xFF244333),
    onTertiaryContainer = Color(0xFFA7ECC0),
    background = Color(0xFF303030),
    onBackground = Color(0xFFF1F1F3),
    surface = Color(0xFF303030),
    onSurface = Color(0xFFF1F1F3),
    surfaceContainerLowest = Color(0xFF252525),
    surfaceContainerLow = Color(0xFF353535),
    surfaceContainer = Color(0xFF393939),
    surfaceContainerHigh = Color(0xFF424242),
    surfaceContainerHighest = Color(0xFF494949),
    surfaceVariant = Color(0xFF404040),
    onSurfaceVariant = Color(0xFFC4C3C5),
    outline = Color(0xFF9B9A9D),
    outlineVariant = Color(0xFF535355),
    surfaceTint = Color(0xFF70B7FF),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF611911),
    errorContainer = Color(0xFF5E2520),
    onErrorContainer = Color(0xFFFFDAD6)
)

internal val StageForeground = Color(0xFFF1F1F3)
internal val StageSecondary = Color(0xFFBDBDC0)
internal val ConnectionWarning = Color(0xFFFFA554)

internal object AulaSpacing {
    val compact = 4.dp
    val inline = 8.dp
    val control = 12.dp
    val section = 16.dp
    val pageInset = 16.dp
    val columnGap = 24.dp
    val pageWidth = 920.dp
}

private val defaults = Typography()
private val AulaTypography = Typography(
    headlineSmall = defaults.headlineSmall.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp),
    titleLarge = defaults.titleLarge.copy(fontWeight = FontWeight.SemiBold, fontSize = 18.sp, lineHeight = 24.sp),
    titleMedium = defaults.titleMedium.copy(fontWeight = FontWeight.Medium),
    labelLarge = defaults.labelLarge.copy(fontWeight = FontWeight.Medium),
    labelMedium = defaults.labelMedium.copy(letterSpacing = 0.sp)
)

@Composable
fun AulaTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = AulaColors,
        typography = AulaTypography,
        shapes = Shapes(
            small = RoundedCornerShape(6.dp),
            medium = RoundedCornerShape(8.dp),
            large = RoundedCornerShape(12.dp),
            extraLarge = RoundedCornerShape(18.dp)
        ),
        content = content
    )
}
