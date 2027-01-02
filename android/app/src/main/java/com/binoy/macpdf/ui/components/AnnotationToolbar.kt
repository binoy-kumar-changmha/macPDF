package com.binoy.macpdf.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.TrendingFlat
import androidx.compose.material.icons.filled.AutoFixNormal
import androidx.compose.material.icons.filled.BorderColor
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Create
import androidx.compose.material.icons.filled.FormatUnderlined
import androidx.compose.material.icons.filled.Gesture
import androidx.compose.material.icons.filled.Highlight
import androidx.compose.material.icons.filled.NearMe
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.SelectAll
import androidx.compose.material.icons.filled.StrikethroughS
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.EraserMode
import com.binoy.macpdf.domain.model.MacPDFSwatches
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolConfigSnapshot
import com.binoy.macpdf.domain.model.ToolType
import com.binoy.macpdf.ui.theme.toComposeColor
import kotlin.math.roundToInt

private val PortraitRow1Tools = listOf(
    ToolType.SELECT,
    ToolType.HIGHLIGHT,
    ToolType.UNDERLINE,
    ToolType.STRIKEOUT,
    ToolType.PEN
)

private val PortraitRow2Tools = listOf(
    ToolType.MARKER,
    ToolType.TEXT,
    ToolType.SHAPE,
    ToolType.ERASER,
    ToolType.LASSO
)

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
    isDark: Boolean = true,
    isLandscape: Boolean = false
) {
    var showCustomColorDialog by remember { mutableStateOf(false) }

    val activeTool = toolConfig.tool
    val activeColor = toolConfig.activeColor()
    val activeSize = toolConfig.sizeFor(activeTool)
    val sizeRange = activeTool.sizeRange
    val hasOptions = !isReadOnly && (
        activeTool.usesColor ||
            activeTool == ToolType.SHAPE ||
            activeTool == ToolType.ERASER ||
            sizeRange != null
        )

    if (isLandscape) {
        LandscapeSideRailToolbar(
            toolConfig = toolConfig,
            activeTool = activeTool,
            activeColor = activeColor,
            activeSize = activeSize,
            sizeRange = sizeRange,
            hasOptions = hasOptions,
            isReadOnly = isReadOnly,
            isDark = isDark,
            onSelectTool = onSelectTool,
            onSelectShapeKind = onSelectShapeKind,
            onToggleShapeFill = onToggleShapeFill,
            onSelectEraserMode = onSelectEraserMode,
            onChangeColor = onChangeColor,
            onChangeSize = onChangeSize,
            onOpenCustomPicker = { showCustomColorDialog = true },
            modifier = modifier
        )
    } else {
        PortraitTwoRowToolbar(
            toolConfig = toolConfig,
            activeTool = activeTool,
            activeColor = activeColor,
            activeSize = activeSize,
            sizeRange = sizeRange,
            hasOptions = hasOptions,
            isReadOnly = isReadOnly,
            isDark = isDark,
            onSelectTool = onSelectTool,
            onSelectShapeKind = onSelectShapeKind,
            onToggleShapeFill = onToggleShapeFill,
            onSelectEraserMode = onSelectEraserMode,
            onChangeColor = onChangeColor,
            onChangeSize = onChangeSize,
            onOpenCustomPicker = { showCustomColorDialog = true },
            modifier = modifier
        )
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
private fun PortraitTwoRowToolbar(
    toolConfig: ToolConfigSnapshot,
    activeTool: ToolType,
    activeColor: ColorRgba,
    activeSize: Double,
    sizeRange: ClosedFloatingPointRange<Double>?,
    hasOptions: Boolean,
    isReadOnly: Boolean,
    isDark: Boolean,
    onSelectTool: (ToolType) -> Unit,
    onSelectShapeKind: (ShapeKind) -> Unit,
    onToggleShapeFill: () -> Unit,
    onSelectEraserMode: (EraserMode) -> Unit,
    onChangeColor: (ColorRgba) -> Unit,
    onChangeSize: (Double) -> Unit,
    onOpenCustomPicker: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .testTag("annotation_toolbar"),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 2.dp,
        shadowElevation = 8.dp,
        shape = RoundedCornerShape(topStart = 16.dp, topEnd = 16.dp)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(top = 5.dp, bottom = 5.dp)
                .testTag("toolbar_portrait_2row")
        ) {
            if (!isReadOnly && activeTool.usesColor) {
                ColorPaletteRow(
                    selectedColor = activeColor,
                    onSelectColor = onChangeColor,
                    onOpenCustomPicker = onOpenCustomPicker,
                    isDark = isDark,
                    swatchSize = 26.dp,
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

            if (hasOptions) {
                HorizontalDivider(
                    modifier = Modifier.padding(vertical = 3.dp),
                    color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.7f)
                )
            }

            // Compact 2-row stacked tool grid: all 10 tools visible at once with zero scrolling
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp)
                    .testTag("tool_strip"),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                if (isReadOnly) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        CompactToolTile(
                            tool = ToolType.SELECT,
                            selected = activeTool == ToolType.SELECT,
                            onClick = { onSelectTool(ToolType.SELECT) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                } else {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        PortraitRow1Tools.forEach { tool ->
                            CompactToolTile(
                                tool = tool,
                                selected = activeTool == tool,
                                onClick = { onSelectTool(tool) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        PortraitRow2Tools.forEach { tool ->
                            CompactToolTile(
                                tool = tool,
                                selected = activeTool == tool,
                                onClick = { onSelectTool(tool) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LandscapeSideRailToolbar(
    toolConfig: ToolConfigSnapshot,
    activeTool: ToolType,
    activeColor: ColorRgba,
    activeSize: Double,
    sizeRange: ClosedFloatingPointRange<Double>?,
    hasOptions: Boolean,
    isReadOnly: Boolean,
    isDark: Boolean,
    onSelectTool: (ToolType) -> Unit,
    onSelectShapeKind: (ShapeKind) -> Unit,
    onToggleShapeFill: () -> Unit,
    onSelectEraserMode: (EraserMode) -> Unit,
    onChangeColor: (ColorRgba) -> Unit,
    onChangeSize: (Double) -> Unit,
    onOpenCustomPicker: () -> Unit,
    modifier: Modifier = Modifier
) {
    var optionsExpanded by remember { mutableStateOf(hasOptions) }

    LaunchedEffect(activeTool, hasOptions) {
        optionsExpanded = hasOptions
    }

    val toolPairs = remember(isReadOnly) {
        if (isReadOnly) {
            listOf(listOf(ToolType.SELECT))
        } else {
            (listOf(ToolType.SELECT) + ToolType.toolbarTools).chunked(2)
        }
    }

    Row(
        modifier = modifier
            .fillMaxHeight()
            .testTag("annotation_toolbar"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        // Collapsible floating options panel immediately to the left of the rail
        AnimatedVisibility(
            visible = !isReadOnly && hasOptions && optionsExpanded,
            enter = fadeIn() + slideInHorizontally { it / 2 },
            exit = fadeOut() + slideOutHorizontally { it / 2 }
        ) {
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                shadowElevation = 8.dp,
                modifier = Modifier
                    .width(212.dp)
                    .testTag("landscape_options_panel")
            ) {
                Column(
                    modifier = Modifier
                        .padding(horizontal = 10.dp, vertical = 8.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(
                            text = toolShortLabel(activeTool),
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        IconButton(
                            onClick = { optionsExpanded = false },
                            modifier = Modifier
                                .size(24.dp)
                                .testTag("btn_collapse_landscape_options")
                        ) {
                            Icon(
                                imageVector = Icons.Default.Close,
                                contentDescription = "Collapse options",
                                modifier = Modifier.size(16.dp),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }

                    if (activeTool.usesColor) {
                        val matchedIdx = MacPDFSwatches.indexOfColor(activeColor)
                        val activeCustom = if (matchedIdx == null && activeColor.a > 0.01) activeColor else null
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            MacPDFSwatches.all.forEachIndexed { idx, entry ->
                                ColorSwatchCircle(
                                    name = entry.name,
                                    color = entry.color,
                                    isSelected = idx == matchedIdx,
                                    onClick = { onChangeColor(entry.color) },
                                    frameSize = 24.dp,
                                    isDark = isDark
                                )
                            }
                            RainbowWheelButton(
                                activeCustomColor = activeCustom,
                                onClick = onOpenCustomPicker,
                                frameSize = 24.dp,
                                isDark = isDark
                            )
                        }
                    }

                    if (activeTool == ToolType.SHAPE || activeTool == ToolType.ERASER || sizeRange != null) {
                        ContextualToolControls(
                            toolConfig = toolConfig,
                            activeSize = activeSize,
                            sizeRange = sizeRange,
                            onSelectShapeKind = onSelectShapeKind,
                            onToggleShapeFill = onToggleShapeFill,
                            onSelectEraserMode = onSelectEraserMode,
                            onChangeSize = onChangeSize,
                            compact = true
                        )
                    }
                }
            }
        }

        // Right-edge compact vertical 2-column side rail
        Surface(
            modifier = Modifier
                .fillMaxHeight()
                .width(86.dp)
                .testTag("toolbar_landscape_rail"),
            color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            shadowElevation = 8.dp
        ) {
            Column(
                modifier = Modifier
                    .fillMaxHeight()
                    .navigationBarsPadding()
                    .displayCutoutPadding()
                    .padding(horizontal = 4.dp, vertical = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                if (!isReadOnly && hasOptions) {
                    val toggleBg = if (optionsExpanded) {
                        MaterialTheme.colorScheme.primaryContainer
                    } else {
                        MaterialTheme.colorScheme.surfaceContainerHigh
                    }
                    Surface(
                        shape = RoundedCornerShape(10.dp),
                        color = toggleBg,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(28.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .clickable { optionsExpanded = !optionsExpanded }
                            .testTag("btn_landscape_options")
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.Center,
                            modifier = Modifier.padding(horizontal = 4.dp)
                        ) {
                            if (activeTool.usesColor) {
                                Box(
                                    modifier = Modifier
                                        .size(12.dp)
                                        .clip(CircleShape)
                                        .background(activeColor.withAlpha(1.0).toComposeColor())
                                        .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)
                                )
                            } else {
                                Icon(
                                    imageVector = Icons.Default.Tune,
                                    contentDescription = null,
                                    modifier = Modifier.size(13.dp),
                                    tint = MaterialTheme.colorScheme.onSurface
                                )
                            }
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(
                                text = "Options",
                                fontSize = 9.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                color = if (optionsExpanded) {
                                    MaterialTheme.colorScheme.onPrimaryContainer
                                } else {
                                    MaterialTheme.colorScheme.onSurface
                                }
                            )
                        }
                    }
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.7f))
                }

                Column(
                    modifier = Modifier
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .testTag("tool_strip"),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    toolPairs.forEach { pair ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                        ) {
                            pair.forEach { tool ->
                                CompactToolTile(
                                    tool = tool,
                                    selected = activeTool == tool,
                                    onClick = { onSelectTool(tool) },
                                    compact = true,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                            if (pair.size == 1) {
                                Spacer(modifier = Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactToolTile(
    tool: ToolType,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    compact: Boolean = false
) {
    val containerColor = if (selected) {
        MaterialTheme.colorScheme.primaryContainer
    } else {
        Color.Transparent
    }
    val contentColor = if (selected) {
        MaterialTheme.colorScheme.primary
    } else {
        MaterialTheme.colorScheme.onSurfaceVariant
    }
    val borderStroke = if (selected) {
        BorderStroke(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = 0.55f))
    } else {
        null
    }

    Surface(
        shape = RoundedCornerShape(9.dp),
        color = containerColor,
        border = borderStroke,
        modifier = modifier
            .height(36.dp)
            .clip(RoundedCornerShape(9.dp))
            .clickable(onClick = onClick)
            .testTag("tool_${tool.storageKey}")
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 2.dp, vertical = 2.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Icon(
                imageVector = toolIcon(tool),
                contentDescription = toolShortLabel(tool),
                tint = contentColor,
                modifier = Modifier.size(if (compact) 14.dp else 15.dp)
            )
            Text(
                text = if (compact) toolCompactLabel(tool) else toolShortLabel(tool),
                fontSize = if (compact) 8.sp else 9.5.sp,
                lineHeight = if (compact) 9.sp else 11.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                color = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else contentColor,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Clip,
                textAlign = TextAlign.Center
            )
        }
    }
}

@Composable
private fun CompactOptionPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    leadingIcon: ImageVector? = null
) {
    val bg = if (selected) {
        MaterialTheme.colorScheme.primaryContainer
    } else {
        MaterialTheme.colorScheme.surfaceContainerHigh
    }
    val fg = if (selected) {
        MaterialTheme.colorScheme.onPrimaryContainer
    } else {
        MaterialTheme.colorScheme.onSurfaceVariant
    }
    val iconTint = if (selected) MaterialTheme.colorScheme.primary else fg

    Surface(
        shape = RoundedCornerShape(14.dp),
        color = bg,
        border = if (selected) {
            BorderStroke(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = 0.55f))
        } else {
            null
        },
        modifier = modifier
            .height(26.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            if (leadingIcon != null) {
                Icon(
                    imageVector = leadingIcon,
                    contentDescription = null,
                    tint = iconTint,
                    modifier = Modifier.size(13.dp)
                )
            }
            Text(
                text = label,
                fontSize = 11.sp,
                lineHeight = 12.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                color = fg,
                maxLines = 1
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ContextualToolControls(
    toolConfig: ToolConfigSnapshot,
    activeSize: Double,
    sizeRange: ClosedFloatingPointRange<Double>?,
    onSelectShapeKind: (ShapeKind) -> Unit,
    onToggleShapeFill: () -> Unit,
    onSelectEraserMode: (EraserMode) -> Unit,
    onChangeSize: (Double) -> Unit,
    compact: Boolean = false
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = if (compact) 0.dp else 10.dp, vertical = 1.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp)
    ) {
        if (toolConfig.tool == ToolType.SHAPE) {
            if (compact) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    ShapeKind.entries.forEach { kind ->
                        val icon = when (kind) {
                            ShapeKind.BOX -> Icons.Default.CheckBoxOutlineBlank
                            ShapeKind.CIRCLE -> Icons.Default.RadioButtonUnchecked
                            ShapeKind.ARROW -> Icons.AutoMirrored.Filled.TrendingFlat
                        }
                        CompactOptionPill(
                            label = if (kind == ShapeKind.ARROW) "Arrow" else kind.title,
                            selected = toolConfig.shapeKind == kind,
                            leadingIcon = icon,
                            onClick = { onSelectShapeKind(kind) },
                            modifier = Modifier.testTag("shape_${kind.storageKey}")
                        )
                    }
                    if (toolConfig.shapeKind != ShapeKind.ARROW) {
                        CompactOptionPill(
                            label = "Fill",
                            selected = toolConfig.highlightFillFor(),
                            leadingIcon = Icons.Default.Circle,
                            onClick = onToggleShapeFill,
                            modifier = Modifier.testTag("chip_shape_fill")
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    ShapeKind.entries.forEach { kind ->
                        val icon = when (kind) {
                            ShapeKind.BOX -> Icons.Default.CheckBoxOutlineBlank
                            ShapeKind.CIRCLE -> Icons.Default.RadioButtonUnchecked
                            ShapeKind.ARROW -> Icons.AutoMirrored.Filled.TrendingFlat
                        }
                        CompactOptionPill(
                            label = kind.title,
                            selected = toolConfig.shapeKind == kind,
                            leadingIcon = icon,
                            onClick = { onSelectShapeKind(kind) },
                            modifier = Modifier.testTag("shape_${kind.storageKey}")
                        )
                    }
                    if (toolConfig.shapeKind != ShapeKind.ARROW) {
                        CompactOptionPill(
                            label = "Fill",
                            selected = toolConfig.highlightFillFor(),
                            leadingIcon = Icons.Default.Circle,
                            onClick = onToggleShapeFill,
                            modifier = Modifier.testTag("chip_shape_fill")
                        )
                    }
                }
            }
        } else if (toolConfig.tool == ToolType.ERASER) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                EraserMode.entries.forEach { mode ->
                    CompactOptionPill(
                        label = mode.title,
                        selected = toolConfig.eraserMode == mode,
                        onClick = { onSelectEraserMode(mode) },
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
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.width(if (compact) 68.dp else 74.dp)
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
                        .height(24.dp)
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

private fun toolCompactLabel(tool: ToolType): String = when (tool) {
    ToolType.SELECT -> "Select"
    ToolType.HIGHLIGHT -> "Hilite"
    ToolType.UNDERLINE -> "Line"
    ToolType.STRIKEOUT -> "Strike"
    ToolType.PEN -> "Pen"
    ToolType.MARKER -> "Mark"
    ToolType.TEXT -> "Text"
    ToolType.SHAPE -> "Shape"
    ToolType.ERASER -> "Erase"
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
