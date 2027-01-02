package com.binoy.macpdf.ui.components

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.TrendingFlat
import androidx.compose.material.icons.filled.AutoFixNormal
import androidx.compose.material.icons.filled.BorderColor
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material.icons.filled.Create
import androidx.compose.material.icons.filled.FormatUnderlined
import androidx.compose.material.icons.filled.Gesture
import androidx.compose.material.icons.filled.Highlight
import androidx.compose.material.icons.filled.NearMe
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.SelectAll
import androidx.compose.material.icons.filled.StrikethroughS
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.EraserMode
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolConfigSnapshot
import com.binoy.macpdf.domain.model.ToolType
import kotlin.math.roundToInt

@Composable
fun AnnotationToolbar(
    toolConfig: ToolConfigSnapshot,
    isReadOnly: Boolean,
    onSelectTool: (ToolType) -> Unit,
    onSelectShapeKind: (ShapeKind) -> Unit,
    onToggleShapeFill: () -> Unit,
    onSelectEraserMode: (EraserMode) -> Unit,
    onChangeColor: (ColorRgba) -> Unit,
    onChangeSize: (Double) -> Unit,
    modifier: Modifier = Modifier,
    isDark: Boolean = isSystemInDarkTheme()
) {
    var showCustomColorDialog by remember { mutableStateOf(false) }

    val activeTool = toolConfig.tool
    val activeColor = toolConfig.activeColor()
    val activeSize = toolConfig.sizeFor(activeTool)
    val sizeRange = activeTool.sizeRange

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .testTag("annotation_toolbar"),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.97f),
        tonalElevation = 4.dp,
        shadowElevation = 8.dp,
        shape = RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(top = 6.dp, bottom = 6.dp)
        ) {
            if (!isReadOnly && activeTool.usesColor) {
                ColorPaletteRow(
                    selectedColor = activeColor,
                    onSelectColor = onChangeColor,
                    onOpenCustomPicker = { showCustomColorDialog = true },
                    isDark = isDark,
                    swatchSize = 30.dp,
                    modifier = Modifier.fillMaxWidth()
                )
            }

            if (!isReadOnly && (activeTool == ToolType.SHAPE || activeTool == ToolType.ERASER || sizeRange != null)) {
                ContextualToolControls(
                    toolConfig = toolConfig,
                    activeSize = activeSize,
                    sizeRange = sizeRange,
                    onSelectShapeKind = onSelectShapeKind,
                    onToggleShapeFill = onToggleShapeFill,
                    onSelectEraserMode = onSelectEraserMode,
                    onChangeSize = onChangeSize
                )
            }

            if (!isReadOnly && (activeTool.usesColor || activeTool == ToolType.ERASER)) {
                HorizontalDivider(
                    modifier = Modifier.padding(vertical = 4.dp),
                    color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f)
                )
            }

            // Main scrollable tool strip
            val availableTools = remember(isReadOnly) {
                if (isReadOnly) listOf(ToolType.SELECT) else listOf(ToolType.SELECT) + ToolType.toolbarTools
            }

            LazyRow(
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("tool_strip")
            ) {
                items(availableTools, key = { it.storageKey }) { tool ->
                    val selected = activeTool == tool
                    FilterChip(
                        selected = selected,
                        onClick = { onSelectTool(tool) },
                        label = {
                            Text(
                                text = toolShortLabel(tool),
                                style = MaterialTheme.typography.labelMedium
                            )
                        },
                        leadingIcon = {
                            Icon(
                                imageVector = toolIcon(tool),
                                contentDescription = null,
                                modifier = Modifier.size(16.dp)
                            )
                        },
                        colors = FilterChipDefaults.filterChipColors(
                            selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                            selectedLabelColor = MaterialTheme.colorScheme.onPrimaryContainer,
                            selectedLeadingIconColor = MaterialTheme.colorScheme.primary
                        ),
                        modifier = Modifier.testTag("tool_${tool.storageKey}")
                    )
                }
            }
        }
    }

    if (showCustomColorDialog) {
        CustomColorPickerDialog(
            initialColor = activeColor,
            onConfirm = { picked ->
                onChangeColor(picked)
                showCustomColorDialog = false
            },
            onDismiss = { showCustomColorDialog = false }
        )
    }
}

@Composable
private fun ContextualToolControls(
    toolConfig: ToolConfigSnapshot,
    activeSize: Double,
    sizeRange: ClosedFloatingPointRange<Double>?,
    onSelectShapeKind: (ShapeKind) -> Unit,
    onToggleShapeFill: () -> Unit,
    onSelectEraserMode: (EraserMode) -> Unit,
    onChangeSize: (Double) -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 2.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        if (toolConfig.tool == ToolType.SHAPE) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                ShapeKind.entries.forEach { kind ->
                    FilterChip(
                        selected = toolConfig.shapeKind == kind,
                        onClick = { onSelectShapeKind(kind) },
                        label = { Text(kind.title, style = MaterialTheme.typography.labelMedium) },
                        leadingIcon = {
                            val icon = when (kind) {
                                ShapeKind.BOX -> Icons.Default.CheckBoxOutlineBlank
                                ShapeKind.CIRCLE -> Icons.Default.RadioButtonUnchecked
                                ShapeKind.ARROW -> Icons.AutoMirrored.Filled.TrendingFlat
                            }
                            Icon(icon, contentDescription = null, modifier = Modifier.size(15.dp))
                        },
                        modifier = Modifier.testTag("shape_${kind.storageKey}")
                    )
                }
                if (toolConfig.shapeKind != ShapeKind.ARROW) {
                    val fillActive = toolConfig.highlightFillFor()
                    FilterChip(
                        selected = fillActive,
                        onClick = onToggleShapeFill,
                        label = { Text("Fill", style = MaterialTheme.typography.labelMedium) },
                        leadingIcon = {
                            Icon(
                                Icons.Default.Circle,
                                contentDescription = null,
                                modifier = Modifier.size(12.dp)
                            )
                        },
                        modifier = Modifier.testTag("chip_shape_fill")
                    )
                }
            }
        } else if (toolConfig.tool == ToolType.ERASER) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                EraserMode.entries.forEach { mode ->
                    FilterChip(
                        selected = toolConfig.eraserMode == mode,
                        onClick = { onSelectEraserMode(mode) },
                        label = { Text(mode.title, style = MaterialTheme.typography.labelMedium) },
                        modifier = Modifier.testTag("eraser_${mode.name.lowercase()}")
                    )
                }
            }
        }

        if (sizeRange != null) {
            val labelPrefix = when (toolConfig.tool) {
                ToolType.TEXT -> "Font"
                ToolType.ERASER -> "Radius"
                ToolType.SHAPE -> "Border"
                else -> "Size"
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "$labelPrefix: ${activeSize.roundToInt()}pt",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.width(84.dp)
                )
                Slider(
                    value = activeSize.toFloat().coerceIn(
                        sizeRange.start.toFloat(),
                        sizeRange.endInclusive.toFloat()
                    ),
                    onValueChange = { onChangeSize(it.toDouble()) },
                    valueRange = sizeRange.start.toFloat()..sizeRange.endInclusive.toFloat(),
                    modifier = Modifier
                        .weight(1f)
                        .height(28.dp)
                        .testTag("slider_tool_size")
                )
            }
        }
    }
}

private fun toolShortLabel(tool: ToolType): String = when (tool) {
    ToolType.SELECT -> "Select"
    ToolType.HIGHLIGHT -> "Highlight"
    ToolType.UNDERLINE -> "Underline"
    ToolType.STRIKEOUT -> "Strike"
    ToolType.PEN -> "Pen"
    ToolType.MARKER -> "Marker"
    ToolType.TEXT -> "Text"
    ToolType.SHAPE -> "Shape"
    ToolType.ERASER -> "Eraser"
    ToolType.LASSO -> "Lasso"
}

private fun toolIcon(tool: ToolType): ImageVector = when (tool) {
    ToolType.SELECT -> Icons.Default.NearMe
    ToolType.HIGHLIGHT -> Icons.Default.Highlight
    ToolType.UNDERLINE -> Icons.Default.FormatUnderlined
    ToolType.STRIKEOUT -> Icons.Default.StrikethroughS
    ToolType.PEN -> Icons.Default.Create
    ToolType.MARKER -> Icons.Default.BorderColor
    ToolType.TEXT -> Icons.Default.TextFields
    ToolType.SHAPE -> Icons.Default.Gesture
    ToolType.ERASER -> Icons.Default.AutoFixNormal
    ToolType.LASSO -> Icons.Default.SelectAll
}
