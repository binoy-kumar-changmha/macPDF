package com.binoy.macpdf.ui.components

import android.graphics.Color as AndroidColor
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.GoldenGateTokens
import com.binoy.macpdf.domain.model.MacPDFSwatches
import com.binoy.macpdf.ui.theme.toColorRgba
import com.binoy.macpdf.ui.theme.toComposeColor
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

object SwatchSemantics {
    val HasCenterDot = SemanticsPropertyKey<Boolean>("HasCenterDot")
    val OuterRingGapDp = SemanticsPropertyKey<Float>("OuterRingGapDp")
    val OuterRingActive = SemanticsPropertyKey<Boolean>("OuterRingActive")
}

private fun SemanticsPropertyReceiver.swatchStyleSemantics(
    isSelected: Boolean,
    gapDp: Float
) {
    this[SwatchSemantics.HasCenterDot] = false
    this[SwatchSemantics.OuterRingGapDp] = if (isSelected) gapDp else 0f
    this[SwatchSemantics.OuterRingActive] = isSelected
}

private val RainbowSpectrumColors = listOf(
    Color(0xFFFF1E1E),
    Color(0xFFFFD81A),
    Color(0xFF1CE63B),
    Color(0xFF1AC8FF),
    Color(0xFF2E3BFF),
    Color(0xFFFF1EC8),
    Color(0xFFFF1E1E)
)

/**
 * Outer-ring-only color swatch circle (R1).
 * Selected state displays ONLY the self-harmonized outer ring with a clean `2.0 dp` gap
 * around the solid swatch circle — zero inner center dot.
 */
@Composable
fun ColorSwatchCircle(
    name: String,
    color: ColorRgba,
    isSelected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    frameSize: Dp = 28.dp,
    isDark: Boolean = isSystemInDarkTheme()
) {
    val fill = color.toComposeColor()
    val outerRing = GoldenGateTokens.swatchOuterRingColor(color, isDark).toComposeColor()
    val edgeBorder = GoldenGateTokens.swatchEdgeBorderColor(color, isDark).toComposeColor()
    val gapDp = GoldenGateTokens.SWATCH_SELECTED_GAP_DP
    val ringStrokeDp = GoldenGateTokens.SWATCH_SELECTED_OUTER_STROKE_DP

    Box(
        modifier = modifier
            .size(frameSize)
            .clip(CircleShape)
            .testTag("swatch_$name")
            .semantics(mergeDescendants = true) {
                contentDescription = "Color $name"
                role = Role.RadioButton
                selected = isSelected
                swatchStyleSemantics(isSelected = isSelected, gapDp = gapDp)
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Canvas(modifier = Modifier.size(frameSize)) {
            val minSide = min(size.width, size.height)
            val center = Offset(size.width / 2f, size.height / 2f)
            val ringStrokePx = ringStrokeDp.dp.toPx()
            val gapPx = gapDp.dp.toPx()

            val outerRingRadius = (minSide - ringStrokePx) / 2f - 0.5.dp.toPx()
            val selectedInnerRadius = outerRingRadius - ringStrokePx * 0.5f - gapPx
            val unselectedRadius = (minSide * 0.70f) / 2f

            if (isSelected) {
                drawCircle(
                    color = outerRing,
                    radius = outerRingRadius,
                    center = center,
                    style = Stroke(width = ringStrokePx)
                )
            }

            val swatchRadius = if (isSelected) selectedInnerRadius else unselectedRadius
            drawCircle(
                color = fill,
                radius = swatchRadius,
                center = center
            )

            // Subtle upper glossy highlight (not a center dot)
            drawArc(
                brush = Brush.verticalGradient(
                    colors = listOf(
                        Color.White.copy(alpha = 0.24f),
                        Color.Transparent
                    ),
                    startY = center.y - swatchRadius,
                    endY = center.y
                ),
                startAngle = 195f,
                sweepAngle = 150f,
                useCenter = false,
                topLeft = Offset(center.x - swatchRadius, center.y - swatchRadius),
                size = Size(swatchRadius * 2f, swatchRadius * 2f)
            )

            drawCircle(
                color = edgeBorder,
                radius = swatchRadius,
                center = center,
                style = Stroke(width = 0.8.dp.toPx())
            )
            // Intentionally NO inner center dot (R1).
        }
    }
}

/**
 * Custom rainbow color wheel button (R1).
 * - Unselected: circular rainbow sweep gradient wheel with NO white center dot.
 * - Selected (`activeCustomColor != null`): rainbow outer ring + `2.0 dp` clean gap +
 *   solid custom color circle with NO inner center dot.
 */
@Composable
fun RainbowWheelButton(
    activeCustomColor: ColorRgba?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    frameSize: Dp = 28.dp,
    isDark: Boolean = isSystemInDarkTheme()
) {
    val isSelected = activeCustomColor != null
    val gapDp = GoldenGateTokens.SWATCH_SELECTED_GAP_DP
    val ringStrokeDp = 2.0f

    Box(
        modifier = modifier
            .size(frameSize)
            .clip(CircleShape)
            .testTag("swatch_rainbow_wheel")
            .semantics(mergeDescendants = true) {
                contentDescription = if (isSelected) "Custom Color Selected" else "Custom Color Wheel"
                role = Role.Button
                selected = isSelected
                swatchStyleSemantics(isSelected = isSelected, gapDp = gapDp)
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Canvas(modifier = Modifier.size(frameSize)) {
            val minSide = min(size.width, size.height)
            val center = Offset(size.width / 2f, size.height / 2f)
            val spectrumBrush = Brush.sweepGradient(colors = RainbowSpectrumColors, center = center)

            if (activeCustomColor != null) {
                val ringStrokePx = ringStrokeDp.dp.toPx()
                val gapPx = gapDp.dp.toPx()
                val outerRingRadius = (minSide - ringStrokePx) / 2f - 0.5.dp.toPx()
                val innerRadius = outerRingRadius - ringStrokePx * 0.5f - gapPx

                drawCircle(
                    brush = spectrumBrush,
                    radius = outerRingRadius,
                    center = center,
                    style = Stroke(width = ringStrokePx)
                )
                drawCircle(
                    color = activeCustomColor.toComposeColor(),
                    radius = innerRadius,
                    center = center
                )
                val edgeBorder = GoldenGateTokens.swatchEdgeBorderColor(activeCustomColor, isDark).toComposeColor()
                drawCircle(
                    color = edgeBorder,
                    radius = innerRadius,
                    center = center,
                    style = Stroke(width = 0.8.dp.toPx())
                )
                // Intentionally NO inner center dot (R1).
            } else {
                val wheelRadius = (minSide * 0.72f) / 2f
                drawCircle(
                    brush = spectrumBrush,
                    radius = wheelRadius,
                    center = center
                )
                // Radial white-to-transparent soft center blend (not a solid dot)
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(Color.White.copy(alpha = 0.35f), Color.Transparent),
                        center = center,
                        radius = wheelRadius * 0.75f
                    ),
                    radius = wheelRadius,
                    center = center
                )
                drawCircle(
                    color = if (isDark) Color.White.copy(alpha = 0.25f) else Color.Black.copy(alpha = 0.16f),
                    radius = wheelRadius,
                    center = center,
                    style = Stroke(width = 0.8.dp.toPx())
                )
                // Intentionally NO inner center dot (R1).
            }
        }
    }
}

@Composable
fun ColorPaletteRow(
    selectedColor: ColorRgba,
    onSelectColor: (ColorRgba) -> Unit,
    onOpenCustomPicker: () -> Unit,
    modifier: Modifier = Modifier,
    isDark: Boolean = isSystemInDarkTheme(),
    swatchSize: Dp = 30.dp
) {
    val matchedIdx = MacPDFSwatches.indexOfColor(selectedColor)
    val activeCustom = if (matchedIdx == null && selectedColor.a > 0.01) selectedColor else null

    Row(
        modifier = modifier
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 8.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        MacPDFSwatches.all.forEachIndexed { idx, entry ->
            ColorSwatchCircle(
                name = entry.name,
                color = entry.color,
                isSelected = idx == matchedIdx,
                onClick = { onSelectColor(entry.color) },
                frameSize = swatchSize,
                isDark = isDark
            )
        }
        VerticalDivider(
            modifier = Modifier
                .height(18.dp)
                .padding(horizontal = 4.dp),
            color = MaterialTheme.colorScheme.outlineVariant
        )
        RainbowWheelButton(
            activeCustomColor = activeCustom,
            onClick = onOpenCustomPicker,
            frameSize = swatchSize,
            isDark = isDark
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ColorPaletteSheet(
    selectedColor: ColorRgba,
    onSelectColor: (ColorRgba) -> Unit,
    onDismiss: () -> Unit
) {
    var showCustomDialog by remember { mutableStateOf(false) }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 8.dp)
        ) {
            Text(
                text = "Annotation Color",
                style = MaterialTheme.typography.titleMedium
            )
            Spacer(modifier = Modifier.height(12.dp))
            ColorPaletteRow(
                selectedColor = selectedColor,
                onSelectColor = {
                    onSelectColor(it)
                    onDismiss()
                },
                onOpenCustomPicker = { showCustomDialog = true },
                swatchSize = 36.dp
            )
            Spacer(modifier = Modifier.height(16.dp))
        }
    }

    if (showCustomDialog) {
        CustomColorPickerDialog(
            initialColor = selectedColor,
            onConfirm = { picked ->
                onSelectColor(picked)
                showCustomDialog = false
                onDismiss()
            },
            onDismiss = { showCustomDialog = false }
        )
    }
}

@Composable
fun CustomColorPickerDialog(
    initialColor: ColorRgba,
    onConfirm: (ColorRgba) -> Unit,
    onDismiss: () -> Unit
) {
    val initialHsv = remember(initialColor) {
        val hsv = FloatArray(3)
        AndroidColor.colorToHSV(initialColor.toArgbInt(), hsv)
        hsv
    }
    var hue by remember { mutableFloatStateOf(initialHsv[0]) }
    var sat by remember { mutableFloatStateOf(initialHsv[1].coerceIn(0.15f, 1f)) }
    var value by remember { mutableFloatStateOf(initialHsv[2].coerceIn(0.25f, 1f)) }

    val currentColor = remember(hue, sat, value) {
        val argb = AndroidColor.HSVToColor(floatArrayOf(hue, sat, value))
        ColorRgba.fromArgbInt(argb).withAlpha(1.0)
    }
    val hexText = remember(currentColor) {
        val r = (currentColor.r * 255).roundToInt().coerceIn(0, 255)
        val g = (currentColor.g * 255).roundToInt().coerceIn(0, 255)
        val b = (currentColor.b * 255).roundToInt().coerceIn(0, 255)
        String.format("#%02X%02X%02X", r, g, b)
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Custom Color") },
        text = {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                HsvColorWheel(
                    hue = hue,
                    saturation = sat,
                    brightness = value,
                    onHueSatChange = { h, s ->
                        hue = h
                        sat = s
                    },
                    modifier = Modifier.size(210.dp)
                )

                Column(modifier = Modifier.fillMaxWidth()) {
                    Text(
                        text = "Brightness (${(value * 100).roundToInt()}%)",
                        style = MaterialTheme.typography.labelMedium
                    )
                    Slider(
                        value = value,
                        onValueChange = { value = it },
                        valueRange = 0.08f..1f
                    )
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(currentColor.toComposeColor())
                            .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)
                    )
                    Surface(
                        shape = RoundedCornerShape(8.dp),
                        color = MaterialTheme.colorScheme.surfaceContainerHigh
                    ) {
                        Text(
                            text = hexText,
                            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)
                        )
                    }
                }
            }
        },
        confirmButton = {
            Button(onClick = { onConfirm(currentColor) }) {
                Text("Use Color")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancel")
            }
        }
    )
}

@Composable
private fun HsvColorWheel(
    hue: Float,
    saturation: Float,
    brightness: Float,
    onHueSatChange: (Float, Float) -> Unit,
    modifier: Modifier = Modifier
) {
    val wheelColors = remember(brightness) {
        listOf(0f, 60f, 120f, 180f, 240f, 300f, 360f).map { h ->
            Color(AndroidColor.HSVToColor(floatArrayOf(h, 1f, brightness)))
        }
    }

    fun updateFromOffset(offset: Offset, size: Size) {
        val cx = size.width / 2f
        val cy = size.height / 2f
        val radius = min(cx, cy)
        if (radius <= 1f) return
        val dx = offset.x - cx
        val dy = offset.y - cy
        val dist = hypot(dx, dy)
        val clampedSat = (dist / radius).coerceIn(0f, 1f)
        var angleDeg = (atan2(dy.toDouble(), dx.toDouble()) * 180.0 / PI).toFloat()
        if (angleDeg < 0f) angleDeg += 360f
        onHueSatChange(angleDeg, clampedSat)
    }

    Canvas(
        modifier = modifier
            .pointerInput(Unit) {
                detectTapGestures { offset ->
                    updateFromOffset(offset, Size(size.width.toFloat(), size.height.toFloat()))
                }
            }
            .pointerInput(Unit) {
                detectDragGestures { change, _ ->
                    change.consume()
                    updateFromOffset(change.position, Size(size.width.toFloat(), size.height.toFloat()))
                }
            }
    ) {
        val radius = min(size.width, size.height) / 2f - 4.dp.toPx()
        val center = Offset(size.width / 2f, size.height / 2f)

        drawCircle(
            brush = Brush.sweepGradient(colors = wheelColors, center = center),
            radius = radius,
            center = center
        )
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(Color(brightness, brightness, brightness, 1f), Color.Transparent),
                center = center,
                radius = radius
            ),
            radius = radius,
            center = center
        )
        drawCircle(
            color = Color.Black.copy(alpha = 0.16f),
            radius = radius,
            center = center,
            style = Stroke(width = 1.dp.toPx())
        )

        val rad = Math.toRadians(hue.toDouble())
        val thumbX = center.x + (cos(rad) * saturation * radius).toFloat()
        val thumbY = center.y + (sin(rad) * saturation * radius).toFloat()
        drawCircle(
            color = Color.White,
            radius = 9.dp.toPx(),
            center = Offset(thumbX, thumbY),
            style = Stroke(width = 2.5.dp.toPx())
        )
        drawCircle(
            color = Color.Black.copy(alpha = 0.5f),
            radius = 10.5.dp.toPx(),
            center = Offset(thumbX, thumbY),
            style = Stroke(width = 1.dp.toPx())
        )
    }
}
