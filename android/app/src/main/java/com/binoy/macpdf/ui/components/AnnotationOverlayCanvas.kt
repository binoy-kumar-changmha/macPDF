package com.binoy.macpdf.ui.components

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatAlignLeft
import androidx.compose.material.icons.automirrored.filled.FormatAlignRight
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FormatAlignCenter
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.data.pdf.PdfPageCoordinateMapper
import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolType
import com.binoy.macpdf.ui.theme.GoldenGateColors
import com.binoy.macpdf.ui.theme.toComposeColor
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class ResizeHandle {
    TOP_LEFT,
    TOP,
    TOP_RIGHT,
    RIGHT,
    BOTTOM_RIGHT,
    BOTTOM,
    BOTTOM_LEFT,
    LEFT
}

data class LiveGestureOverlay(
    val activeTool: ToolType,
    val shapeKind: ShapeKind,
    val shapeHighlightFill: Boolean,
    val color: ColorRgba,
    val strokeWidthPt: Double,
    val inkPoints: List<PdfPoint> = emptyList(),
    val shapeRect: PdfRect? = null,
    val textQuads: List<PdfQuad> = emptyList(),
    val lassoRect: PdfRect? = null,
    val eraserPoint: PdfPoint? = null,
    val eraserRadiusPt: Double = 16.0
)

/**
 * Renders live annotations & active tool gestures in PDF user space mapped cleanly to screen
 * coordinates. Must sit directly inside a compositing `Offscreen` layer containing the PDF page
 * bitmap so `BlendMode.Multiply` blends accurately against page text & backgrounds.
 */
@Composable
fun AnnotationOverlayCanvas(
    mapper: PdfPageCoordinateMapper,
    annotations: List<MacPDFAnnotation>,
    selectedIds: Set<String>,
    liveOverlay: LiveGestureOverlay?,
    modifier: Modifier = Modifier
) {
    val textPaint = remember {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        }
    }
    val scratchPath = remember { Path() }

    Canvas(modifier = modifier.fillMaxSize()) {
        val rw = size.width.toDouble()
        val rh = size.height.toDouble()
        if (rw <= 1.0 || rh <= 1.0) return@Canvas
        val scale = mapper.displayScale(rw).toFloat()

        // 1. Highlight markups (Multiply)
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Markup && ann.subtype == MarkupSubtype.HIGHLIGHT) {
                drawHighlightMarkup(mapper, rw, rh, ann, scratchPath)
            }
        }

        // 2. Highlight-fill shapes (Multiply fill + normal stroke)
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Shape && ann.isHighlightFill) {
                drawShapeAnnotation(mapper, rw, rh, scale, ann)
            }
        }

        // 3. Multiply ink markers
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Ink && ann.isMarker) {
                drawInkAnnotation(mapper, rw, rh, scale, ann, multiply = true, scratchPath = scratchPath)
            }
        }

        // 4. Underline & StrikeOut
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Markup && ann.subtype != MarkupSubtype.HIGHLIGHT) {
                drawLineMarkup(mapper, rw, rh, scale, ann)
            }
        }

        // 5. Outline shapes
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Shape && !ann.isHighlightFill) {
                drawShapeAnnotation(mapper, rw, rh, scale, ann)
            }
        }

        // 6. Pen Ink & Curved Arrows
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.Ink && !ann.isMarker) {
                drawInkAnnotation(mapper, rw, rh, scale, ann, multiply = false, scratchPath = scratchPath)
            }
        }

        // 7. FreeText
        for (ann in annotations) {
            if (ann is MacPDFAnnotation.FreeText) {
                drawFreeTextAnnotation(mapper, rw, rh, scale, ann, textPaint)
            }
        }

        // Live in-progress gesture feedback
        if (liveOverlay != null) {
            drawLiveGesture(mapper, rw, rh, scale, liveOverlay, scratchPath)
        }

        // Selection outlines & resize handles
        for (ann in annotations) {
            if (ann.id in selectedIds) {
                drawSelectionChrome(mapper, rw, rh, ann, showResizeHandles = selectedIds.size == 1 && ann is MacPDFAnnotation.Shape)
            }
        }
    }
}

private fun DrawScope.drawHighlightMarkup(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    ann: MacPDFAnnotation.Markup,
    scratchPath: Path
) {
    val op = if (ann.color.a < 0.99) ann.color.a else AnnotationGeometry.highlightOpacity(ann.color)
    val fill = ann.color.withAlpha(op).toComposeColor()

    for (q in ann.quads) {
        val pts = mapper.pdfQuadToDisplay(q, rw, rh)
        val axisAligned = abs(pts[0].y - pts[1].y) < 1.5 && abs(pts[0].x - pts[3].x) < 1.5
        if (axisAligned) {
            val minX = pts.minOf { it.x }.toFloat()
            val maxX = pts.maxOf { it.x }.toFloat()
            val minY = pts.minOf { it.y }.toFloat()
            val maxY = pts.maxOf { it.y }.toFloat()
            val w = max(1f, maxX - minX)
            val h = max(1f, maxY - minY)
            val rad = min(2.5f * (h / 12f).coerceIn(0.6f, 2f), h * 0.16f)
            drawRoundRect(
                color = fill,
                topLeft = Offset(minX, minY),
                size = Size(w, h),
                cornerRadius = CornerRadius(rad, rad),
                blendMode = BlendMode.Multiply
            )
        } else {
            scratchPath.reset()
            scratchPath.moveTo(pts[0].x.toFloat(), pts[0].y.toFloat())
            scratchPath.lineTo(pts[1].x.toFloat(), pts[1].y.toFloat())
            scratchPath.lineTo(pts[2].x.toFloat(), pts[2].y.toFloat())
            scratchPath.lineTo(pts[3].x.toFloat(), pts[3].y.toFloat())
            scratchPath.close()
            drawPath(path = scratchPath, color = fill, style = Fill, blendMode = BlendMode.Multiply)
        }
    }
}

private fun DrawScope.drawLineMarkup(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    scale: Float,
    ann: MacPDFAnnotation.Markup
) {
    val strokeColor = ann.color.withAlpha(1.0).toComposeColor()
    val isStrike = ann.subtype == MarkupSubtype.STRIKEOUT

    for (q in ann.quads) {
        val b = q.boundingRect()
        val lwPdf = max(1.0, min(3.0, b.normalizedHeight * 0.08))
        val yPdf = if (isStrike) {
            b.minY + b.normalizedHeight * 0.48
        } else {
            b.minY + max(0.8, lwPdf * 0.6)
        }
        val p0 = mapper.pdfToDisplay(b.minX, yPdf, rw, rh)
        val p1 = mapper.pdfToDisplay(b.maxX, yPdf, rw, rh)
        drawLine(
            color = strokeColor,
            start = Offset(p0.x.toFloat(), p0.y.toFloat()),
            end = Offset(p1.x.toFloat(), p1.y.toFloat()),
            strokeWidth = max(1f, (lwPdf * scale).toFloat()),
            cap = StrokeCap.Round
        )
    }
}

private fun DrawScope.drawShapeAnnotation(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    scale: Float,
    ann: MacPDFAnnotation.Shape
) {
    val lwPdf = if (ann.isHighlightFill) max(0.0, ann.lineWidth) else max(1.0, ann.lineWidth)
    val insetPdf = max(1.0, lwPdf / 2.0 + 1.0)
    val insetRectPdf = ann.bounds.insetBy(insetPdf, insetPdf)
    if (insetRectPdf.isEmpty) return

    val dispRect = mapper.pdfRectToDisplay(insetRectPdf, rw, rh)
    val topLeft = Offset(dispRect.minX.toFloat(), dispRect.minY.toFloat())
    val rectSize = Size(
        max(1f, dispRect.normalizedWidth.toFloat()),
        max(1f, dispRect.normalizedHeight.toFloat())
    )

    if (ann.isHighlightFill) {
        val baseFill = ann.interiorColor ?: ann.color
        val op = if (baseFill.a < 0.99) baseFill.a else AnnotationGeometry.shapeHighlightOpacity(baseFill)
        val fillColor = baseFill.withAlpha(op).toComposeColor()
        if (ann.shapeKind == ShapeKind.CIRCLE) {
            drawOval(
                color = fillColor,
                topLeft = topLeft,
                size = rectSize,
                style = Fill,
                blendMode = BlendMode.Multiply
            )
        } else {
            drawRect(
                color = fillColor,
                topLeft = topLeft,
                size = rectSize,
                style = Fill,
                blendMode = BlendMode.Multiply
            )
        }
    }

    if (lwPdf > 0.05) {
        val strokeAlpha = if (ann.isHighlightFill) AnnotationGeometry.SHAPE_HIGHLIGHT_STROKE_ALPHA else 1.0
        val strokeColor = ann.color.withAlpha(strokeAlpha).toComposeColor()
        val strokePx = max(1f, (lwPdf * scale).toFloat())
        if (ann.shapeKind == ShapeKind.CIRCLE) {
            drawOval(
                color = strokeColor,
                topLeft = topLeft,
                size = rectSize,
                style = Stroke(width = strokePx)
            )
        } else {
            drawRect(
                color = strokeColor,
                topLeft = topLeft,
                size = rectSize,
                style = Stroke(width = strokePx)
            )
        }
    }
}

private fun DrawScope.drawInkAnnotation(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    scale: Float,
    ann: MacPDFAnnotation.Ink,
    multiply: Boolean,
    scratchPath: Path
) {
    val drawColor = if (multiply) {
        val op = if (ann.color.a < 0.99) ann.color.a else AnnotationGeometry.markerOpacity(ann.color)
        ann.color.withAlpha(op).toComposeColor()
    } else {
        ann.color.withAlpha(1.0).toComposeColor()
    }
    val strokePx = max(1.2f, (ann.lineWidth * scale).toFloat())
    val blend = if (multiply) BlendMode.Multiply else BlendMode.SrcOver

    if (ann.isArrow && ann.paths.size >= 2) {
        // Shaft
        drawPolyline(mapper, rw, rh, ann.paths[0], drawColor, strokePx, blend, scratchPath)
        // Filled triangle arrowhead
        val head = ann.paths[1]
        if (head.size >= 3) {
            val p0 = mapper.pdfToDisplay(head[0].x, head[0].y, rw, rh)
            val p1 = mapper.pdfToDisplay(head[1].x, head[1].y, rw, rh)
            val p2 = mapper.pdfToDisplay(head[2].x, head[2].y, rw, rh)
            scratchPath.reset()
            scratchPath.moveTo(p0.x.toFloat(), p0.y.toFloat())
            scratchPath.lineTo(p1.x.toFloat(), p1.y.toFloat())
            scratchPath.lineTo(p2.x.toFloat(), p2.y.toFloat())
            scratchPath.close()
            drawPath(path = scratchPath, color = drawColor, style = Fill, blendMode = blend)
        }
        return
    }

    for (poly in ann.paths) {
        drawPolyline(mapper, rw, rh, poly, drawColor, strokePx, blend, scratchPath)
    }
}

private fun DrawScope.drawPolyline(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    poly: List<PdfPoint>,
    color: Color,
    strokePx: Float,
    blendMode: BlendMode,
    scratchPath: Path
) {
    if (poly.isEmpty()) return
    if (poly.size == 1) {
        val p = mapper.pdfToDisplay(poly[0].x, poly[0].y, rw, rh)
        drawCircle(
            color = color,
            radius = strokePx / 2f,
            center = Offset(p.x.toFloat(), p.y.toFloat()),
            blendMode = blendMode
        )
        return
    }
    scratchPath.reset()
    val first = mapper.pdfToDisplay(poly[0].x, poly[0].y, rw, rh)
    scratchPath.moveTo(first.x.toFloat(), first.y.toFloat())
    for (i in 1 until poly.size) {
        val pt = mapper.pdfToDisplay(poly[i].x, poly[i].y, rw, rh)
        scratchPath.lineTo(pt.x.toFloat(), pt.y.toFloat())
    }
    drawPath(
        path = scratchPath,
        color = color,
        style = Stroke(width = strokePx, cap = StrokeCap.Round, join = StrokeJoin.Round),
        blendMode = blendMode
    )
}

private fun DrawScope.drawFreeTextAnnotation(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    scale: Float,
    ann: MacPDFAnnotation.FreeText,
    paint: Paint
) {
    val dispRect = mapper.pdfRectToDisplay(ann.bounds, rw, rh)
    val contentWidthPdf = max(1.0, ann.bounds.normalizedWidth - AnnotationGeometry.FREE_TEXT_INSET_X * 2.0)
    val lines = AnnotationGeometry.wrapTextLines(ann.contents, ann.fontSize, contentWidthPdf)

    paint.color = ann.fontColor.withAlpha(1.0).toArgbInt()
    paint.textSize = max(6f, (ann.fontSize * scale).toFloat())

    val insetXPx = (AnnotationGeometry.FREE_TEXT_INSET_X * scale).toFloat()
    val insetYPx = (AnnotationGeometry.FREE_TEXT_INSET_Y * scale).toFloat()
    val lineHeightPx = (ann.fontSize * 1.2 * scale).toFloat()
    var baselineY = dispRect.minY.toFloat() + insetYPx + (ann.fontSize * 0.85 * scale).toFloat()
    val availWidthPx = max(1f, dispRect.normalizedWidth.toFloat() - insetXPx * 2f)

    drawIntoCanvas { canvas ->
        for (line in lines) {
            val measuredW = paint.measureText(line)
            val x = when (ann.alignment) {
                1 -> dispRect.minX.toFloat() + insetXPx + max(0f, (availWidthPx - measuredW) * 0.5f)
                2 -> dispRect.maxX.toFloat() - insetXPx - measuredW
                else -> dispRect.minX.toFloat() + insetXPx
            }
            canvas.nativeCanvas.drawText(line, x, baselineY, paint)
            baselineY += lineHeightPx
        }
    }
}

private fun DrawScope.drawLiveGesture(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    scale: Float,
    live: LiveGestureOverlay,
    scratchPath: Path
) {
    when (live.activeTool) {
        ToolType.PEN, ToolType.MARKER -> {
            val isMarker = live.activeTool == ToolType.MARKER
            val c = if (isMarker) {
                live.color.withAlpha(AnnotationGeometry.markerOpacity(live.color)).toComposeColor()
            } else {
                live.color.withAlpha(1.0).toComposeColor()
            }
            drawPolyline(
                mapper = mapper,
                rw = rw,
                rh = rh,
                poly = live.inkPoints,
                color = c,
                strokePx = max(1.5f, (live.strokeWidthPt * scale).toFloat()),
                blendMode = if (isMarker) BlendMode.Multiply else BlendMode.SrcOver,
                scratchPath = scratchPath
            )
        }
        ToolType.SHAPE -> {
            if (live.shapeKind == ShapeKind.ARROW && live.inkPoints.size >= 2) {
                val geom = AnnotationGeometry.arrowGeometry(live.inkPoints, max(1.5, live.strokeWidthPt))
                val c = live.color.withAlpha(1.0).toComposeColor()
                val strokePx = max(1.5f, (max(1.5, live.strokeWidthPt) * scale).toFloat())
                if (geom != null) {
                    drawPolyline(mapper, rw, rh, geom.shaft, c, strokePx, BlendMode.SrcOver, scratchPath)
                    val p0 = mapper.pdfToDisplay(geom.wingL.x, geom.wingL.y, rw, rh)
                    val p1 = mapper.pdfToDisplay(geom.tip.x, geom.tip.y, rw, rh)
                    val p2 = mapper.pdfToDisplay(geom.wingR.x, geom.wingR.y, rw, rh)
                    scratchPath.reset()
                    scratchPath.moveTo(p0.x.toFloat(), p0.y.toFloat())
                    scratchPath.lineTo(p1.x.toFloat(), p1.y.toFloat())
                    scratchPath.lineTo(p2.x.toFloat(), p2.y.toFloat())
                    scratchPath.close()
                    drawPath(scratchPath, color = c, style = Fill)
                } else {
                    drawPolyline(mapper, rw, rh, live.inkPoints, c, strokePx, BlendMode.SrcOver, scratchPath)
                }
            } else if (live.shapeRect != null && !live.shapeRect.isEmpty) {
                val preview = AnnotationGeometry.createShape(
                    kind = if (live.shapeKind == ShapeKind.CIRCLE) ShapeKind.CIRCLE else ShapeKind.BOX,
                    bounds = live.shapeRect,
                    borderWidth = live.strokeWidthPt,
                    color = live.color,
                    highlightFill = live.shapeHighlightFill
                )
                drawShapeAnnotation(mapper, rw, rh, scale, preview)
            }
        }
        ToolType.HIGHLIGHT, ToolType.UNDERLINE, ToolType.STRIKEOUT -> {
            if (live.textQuads.isNotEmpty()) {
                val subtype = when (live.activeTool) {
                    ToolType.HIGHLIGHT -> MarkupSubtype.HIGHLIGHT
                    ToolType.UNDERLINE -> MarkupSubtype.UNDERLINE
                    else -> MarkupSubtype.STRIKEOUT
                }
                val previews = AnnotationGeometry.createMarkup(live.textQuads, subtype, live.color)
                for (m in previews) {
                    if (subtype == MarkupSubtype.HIGHLIGHT) {
                        drawHighlightMarkup(mapper, rw, rh, m, scratchPath)
                    } else {
                        drawLineMarkup(mapper, rw, rh, scale, m)
                    }
                }
            }
        }
        ToolType.LASSO -> {
            val r = live.lassoRect ?: return
            val disp = mapper.pdfRectToDisplay(r, rw, rh)
            val topLeft = Offset(disp.minX.toFloat(), disp.minY.toFloat())
            val sz = Size(disp.normalizedWidth.toFloat(), disp.normalizedHeight.toFloat())
            drawRect(
                color = GoldenGateColors.VermilionLight.copy(alpha = 0.12f),
                topLeft = topLeft,
                size = sz
            )
            drawRect(
                color = GoldenGateColors.VermilionLight,
                topLeft = topLeft,
                size = sz,
                style = Stroke(
                    width = 1.5.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 8f))
                )
            )
        }
        ToolType.ERASER -> {
            val pt = live.eraserPoint ?: return
            val disp = mapper.pdfToDisplay(pt.x, pt.y, rw, rh)
            val radPx = max(8f, (live.eraserRadiusPt * scale).toFloat())
            drawCircle(
                color = GoldenGateColors.VermilionLight.copy(alpha = 0.16f),
                radius = radPx,
                center = Offset(disp.x.toFloat(), disp.y.toFloat())
            )
            drawCircle(
                color = GoldenGateColors.VermilionLight.copy(alpha = 0.85f),
                radius = radPx,
                center = Offset(disp.x.toFloat(), disp.y.toFloat()),
                style = Stroke(width = 1.5.dp.toPx())
            )
        }
        else -> Unit
    }
}

private fun DrawScope.drawSelectionChrome(
    mapper: PdfPageCoordinateMapper,
    rw: Double,
    rh: Double,
    ann: MacPDFAnnotation,
    showResizeHandles: Boolean
) {
    val disp = mapper.pdfRectToDisplay(ann.bounds, rw, rh)
    val left = disp.minX.toFloat()
    val top = disp.minY.toFloat()
    val right = disp.maxX.toFloat()
    val bottom = disp.maxY.toFloat()
    val rectSize = Size(max(1f, right - left), max(1f, bottom - top))
    val accent = GoldenGateColors.VermilionLight

    drawRect(
        color = accent,
        topLeft = Offset(left, top),
        size = rectSize,
        style = Stroke(
            width = 1.75.dp.toPx(),
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 6f))
        )
    )

    if (showResizeHandles) {
        val midX = (left + right) / 2f
        val midY = (top + bottom) / 2f
        val handleCenters = listOf(
            Offset(left, top),
            Offset(midX, top),
            Offset(right, top),
            Offset(right, midY),
            Offset(right, bottom),
            Offset(midX, bottom),
            Offset(left, bottom),
            Offset(left, midY)
        )
        val r = 5.5.dp.toPx()
        for (c in handleCenters) {
            drawCircle(color = Color.White, radius = r, center = c)
            drawCircle(color = accent, radius = r, center = c, style = Stroke(width = 2.dp.toPx()))
        }
    }
}

fun hitTestResizeHandle(
    mapper: PdfPageCoordinateMapper,
    shape: MacPDFAnnotation.Shape,
    dispX: Float,
    dispY: Float,
    renderedWidth: Double,
    renderedHeight: Double,
    tolerancePx: Float = 36f
): ResizeHandle? {
    val disp = mapper.pdfRectToDisplay(shape.bounds, renderedWidth, renderedHeight)
    val left = disp.minX.toFloat()
    val top = disp.minY.toFloat()
    val right = disp.maxX.toFloat()
    val bottom = disp.maxY.toFloat()
    val midX = (left + right) / 2f
    val midY = (top + bottom) / 2f

    val handles = listOf(
        ResizeHandle.TOP_LEFT to Offset(left, top),
        ResizeHandle.TOP to Offset(midX, top),
        ResizeHandle.TOP_RIGHT to Offset(right, top),
        ResizeHandle.RIGHT to Offset(right, midY),
        ResizeHandle.BOTTOM_RIGHT to Offset(right, bottom),
        ResizeHandle.BOTTOM to Offset(midX, bottom),
        ResizeHandle.BOTTOM_LEFT to Offset(left, bottom),
        ResizeHandle.LEFT to Offset(left, midY)
    )
    var best: ResizeHandle? = null
    var bestDist = tolerancePx
    for ((handle, pos) in handles) {
        val d = kotlin.math.hypot(dispX - pos.x, dispY - pos.y)
        if (d <= bestDist) {
            bestDist = d
            best = handle
        }
    }
    return best
}

@Composable
fun FreeTextEditorDialog(
    initialText: String,
    initialFontSize: Double,
    initialAlignment: Int,
    isNew: Boolean,
    onSave: (text: String, fontSize: Double, alignment: Int) -> Unit,
    onDelete: (() -> Unit)?,
    onDismiss: () -> Unit
) {
    var text by remember(initialText) { mutableStateOf(initialText) }
    var fontSize by remember(initialFontSize) { mutableFloatStateOf(initialFontSize.toFloat().coerceIn(8f, 72f)) }
    var alignment by remember(initialAlignment) { mutableIntStateOf(initialAlignment.coerceIn(0, 2)) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (isNew) "Add Text Note" else "Edit Text Note") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    label = { Text("Note text") },
                    minLines = 2,
                    maxLines = 5,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("freetext_input")
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Align:", style = MaterialTheme.typography.labelMedium)
                    FilterChip(
                        selected = alignment == 0,
                        onClick = { alignment = 0 },
                        label = { Icon(Icons.AutoMirrored.Filled.FormatAlignLeft, "Left") }
                    )
                    FilterChip(
                        selected = alignment == 1,
                        onClick = { alignment = 1 },
                        label = { Icon(Icons.Default.FormatAlignCenter, "Center") }
                    )
                    FilterChip(
                        selected = alignment == 2,
                        onClick = { alignment = 2 },
                        label = { Icon(Icons.AutoMirrored.Filled.FormatAlignRight, "Right") }
                    )
                }

                Column {
                    Text(
                        text = "Font Size: ${fontSize.roundToInt()} pt",
                        style = MaterialTheme.typography.labelMedium
                    )
                    Slider(
                        value = fontSize,
                        onValueChange = { fontSize = it },
                        valueRange = 8f..72f
                    )
                }
            }
        },
        confirmButton = {
            Button(
                onClick = { onSave(text, fontSize.toDouble(), alignment) },
                enabled = text.isNotBlank()
            ) {
                Text("Save")
            }
        },
        dismissButton = {
            Row {
                if (!isNew && onDelete != null) {
                    TextButton(onClick = onDelete) {
                        Icon(
                            Icons.Default.Delete,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.error
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text("Delete", color = MaterialTheme.colorScheme.error)
                    }
                }
                TextButton(onClick = onDismiss) {
                    Text("Cancel")
                }
            }
        }
    )
}
