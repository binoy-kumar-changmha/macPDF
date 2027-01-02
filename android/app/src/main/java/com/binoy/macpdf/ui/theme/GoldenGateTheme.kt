package com.binoy.macpdf.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.binoy.macpdf.domain.model.ColorRgba

fun ColorRgba.toComposeColor(): Color = Color(
    red = r.toFloat().coerceIn(0f, 1f),
    green = g.toFloat().coerceIn(0f, 1f),
    blue = b.toFloat().coerceIn(0f, 1f),
    alpha = a.toFloat().coerceIn(0f, 1f)
)

fun Color.toColorRgba(): ColorRgba = ColorRgba(
    r = red.toDouble(),
    g = green.toDouble(),
    b = blue.toDouble(),
    a = alpha.toDouble()
)

object GoldenGateColors {
    val VermilionLight = Color(0xFFD94E2A)
    val VermilionDark = Color(0xFFF0643C)
    val AmberLight = Color(0xFFE59A35)
    val AmberDark = Color(0xFFF4B452)

    val CanvasLight = Color(0xFFE8E6E2)
    val SurfaceLight = Color(0xFFF9F8F6)
    val SurfaceContainerLight = Color(0xFFF1EEE9)
    val SurfaceContainerHighLight = Color(0xFFE6E2DC)
    val OnSurfaceLight = Color(0xFF1E1B18)
    val OnSurfaceVariantLight = Color(0xFF5D564F)
    val OutlineLight = Color(0xFFC8C1B8)

    val CanvasDark = Color(0xFF181717)
    val SurfaceDark = Color(0xFF211F1E)
    val SurfaceContainerDark = Color(0xFF292624)
    val SurfaceContainerHighDark = Color(0xFF34302D)
    val OnSurfaceDark = Color(0xFFF4EFEA)
    val OnSurfaceVariantDark = Color(0xFFBDB4AA)
    val OutlineDark = Color(0xFF49433E)

    val SepiaCanvas = Color(0xFFD8CEBC)
}

private val LightColors = lightColorScheme(
    primary = GoldenGateColors.VermilionLight,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFFCE2DA),
    onPrimaryContainer = Color(0xFF6B1E0B),
    secondary = GoldenGateColors.AmberLight,
    onSecondary = Color(0xFF241600),
    secondaryContainer = Color(0xFFFAEBCD),
    onSecondaryContainer = Color(0xFF4D3100),
    background = GoldenGateColors.CanvasLight,
    onBackground = GoldenGateColors.OnSurfaceLight,
    surface = GoldenGateColors.SurfaceLight,
    onSurface = GoldenGateColors.OnSurfaceLight,
    surfaceVariant = GoldenGateColors.SurfaceContainerLight,
    onSurfaceVariant = GoldenGateColors.OnSurfaceVariantLight,
    surfaceContainerLow = GoldenGateColors.SurfaceLight,
    surfaceContainer = GoldenGateColors.SurfaceContainerLight,
    surfaceContainerHigh = GoldenGateColors.SurfaceContainerHighLight,
    outline = GoldenGateColors.OutlineLight,
    outlineVariant = Color(0xFFDAD4CC),
    error = Color(0xFFC62828),
    onError = Color.White
)

private val DarkColors = darkColorScheme(
    primary = GoldenGateColors.VermilionDark,
    onPrimary = Color(0xFF2B0800),
    primaryContainer = Color(0xFF682311),
    onPrimaryContainer = Color(0xFFFFDBD1),
    secondary = GoldenGateColors.AmberDark,
    onSecondary = Color(0xFF2B1B00),
    secondaryContainer = Color(0xFF563B0A),
    onSecondaryContainer = Color(0xFFFFE5B5),
    background = GoldenGateColors.CanvasDark,
    onBackground = GoldenGateColors.OnSurfaceDark,
    surface = GoldenGateColors.SurfaceDark,
    onSurface = GoldenGateColors.OnSurfaceDark,
    surfaceVariant = GoldenGateColors.SurfaceContainerDark,
    onSurfaceVariant = GoldenGateColors.OnSurfaceVariantDark,
    surfaceContainerLow = GoldenGateColors.SurfaceDark,
    surfaceContainer = GoldenGateColors.SurfaceContainerDark,
    surfaceContainerHigh = GoldenGateColors.SurfaceContainerHighDark,
    outline = GoldenGateColors.OutlineDark,
    outlineVariant = Color(0xFF3A3531),
    error = Color(0xFFEF5350),
    onError = Color(0xFF280000)
)

private val GoldenGateTypography = Typography(
    headlineSmall = TextStyle(
        fontSize = 22.sp,
        lineHeight = 28.sp,
        fontWeight = FontWeight.Bold
    ),
    titleMedium = TextStyle(
        fontSize = 16.sp,
        lineHeight = 22.sp,
        fontWeight = FontWeight.SemiBold
    ),
    titleSmall = TextStyle(
        fontSize = 14.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.Medium
    ),
    bodyMedium = TextStyle(
        fontSize = 14.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.Normal
    ),
    labelMedium = TextStyle(
        fontSize = 12.sp,
        lineHeight = 16.sp,
        fontWeight = FontWeight.Medium
    ),
    labelSmall = TextStyle(
        fontSize = 11.sp,
        lineHeight = 14.sp,
        fontWeight = FontWeight.Medium
    )
)

private val GoldenGateShapes = Shapes(
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(14.dp),
    large = RoundedCornerShape(20.dp)
)

@Composable
fun GoldenGateTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    val colorScheme = if (darkTheme) DarkColors else LightColors
    MaterialTheme(
        colorScheme = colorScheme,
        typography = GoldenGateTypography,
        shapes = GoldenGateShapes,
        content = content
    )
}
