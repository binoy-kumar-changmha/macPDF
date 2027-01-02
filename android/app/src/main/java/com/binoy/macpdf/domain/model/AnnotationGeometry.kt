package com.binoy.macpdf.domain.model

import java.util.UUID
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

object AnnotationGeometry {
    const val FREE_TEXT_INSET_X = 4.0
    const val FREE_TEXT_INSET_Y = 2.0
    const val FREE_TEXT_MAX_WIDTH = 400.0
    const val SHAPE_HIGHLIGHT_STROKE_ALPHA = 0.78

    val erasableTypes: Set<String> = setOf(
        "Ink", "Highlight", "Underline", "StrikeOut", "FreeText", "Square", "Circle"
    )

    val areaSelectableTypes: Set<String> = setOf(
        "Ink", "FreeText", "Square", "Circle"
    )

    fun relativeLuminance(color: ColorRgba): Double =
        0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b

    fun highlightOpacity(color: ColorRgba): Double {
        val l = relativeLuminance(color)
        if (l >= 0.65) return 0.58
        if (l >= 0.42) return 0.46
        if (l >= 0.22) return 0.38
        return 0.30
    }

    fun markerOpacity(color: ColorRgba): Double {
        val l = relativeLuminance(color)
        if (l >= 0.65) return 0.50
        if (l >= 0.42) return 0.42
        if (l >= 0.22) return 0.34
        return 0.26
    }

    fun shapeHighlightOpacity(color: ColorRgba): Double {
        val l = relativeLuminance(color)
        if (l >= 0.65) return 0.54
        if (l >= 0.42) return 0.42
        if (l >= 0.22) return 0.34
        return 0.26
    }

    fun isAreaSelectable(annotation: MacPDFAnnotation): Boolean =
        annotation.typeName in areaSelectableTypes

    fun isErasable(annotation: MacPDFAnnotation): Boolean =
        annotation.typeName in erasableTypes

    fun moveAnnotation(annotation: MacPDFAnnotation, dx: Double, dy: Double): MacPDFAnnotation {
        return when (annotation) {
            is MacPDFAnnotation.Markup -> annotation.copy(
                bounds = annotation.bounds.offsetBy(dx, dy),
                quads = annotation.quads.map { it.offsetBy(dx, dy) }
            )
            is MacPDFAnnotation.Ink -> annotation.copy(
                bounds = annotation.bounds.offsetBy(dx, dy),
                paths = annotation.paths.map { poly -> poly.map { it.offsetBy(dx, dy) } }
            )
            is MacPDFAnnotation.Shape -> annotation.copy(
                bounds = annotation.bounds.offsetBy(dx, dy)
            )
            is MacPDFAnnotation.FreeText -> annotation.copy(
                bounds = annotation.bounds.offsetBy(dx, dy)
            )
        }
    }

    fun intersects(annotation: MacPDFAnnotation, rect: PdfRect): Boolean {
        val r = rect.normalized()
        if (!annotation.bounds.intersects(r)) return false
        if (annotation is MacPDFAnnotation.Ink && annotation.paths.isNotEmpty()) {
            val pad = max(2.0, annotation.lineWidth * 0.5)
            val expanded = r.insetBy(-pad, -pad)
            for (poly in annotation.paths) {
                for (pt in poly) {
                    if (expanded.contains(pt)) return true
                }
                for (i in 0 until poly.size - 1) {
                    if (segmentIntersectsRect(poly[i], poly[i + 1], expanded)) {
                        return true
                    }
                }
            }
            return false
        }
        return true
    }

    /**
     * Exact Liang-Barsky parametric clipping against an axis-aligned rectangle.
     */
    fun segmentIntersectsRect(a: PdfPoint, b: PdfPoint, rect: PdfRect): Boolean {
        val r = rect.normalized()
        val dx = b.x - a.x
        val dy = b.y - a.y
        var t0 = 0.0
        var t1 = 1.0

        val checks = arrayOf(
            -dx to (a.x - r.minX),
            dx to (r.maxX - a.x),
            -dy to (a.y - r.minY),
            dy to (r.maxY - a.y)
        )
        for ((p, q) in checks) {
            if (p == 0.0) {
                if (q < 0.0) return false
            } else {
                val ratio = q / p
                if (p < 0.0) {
                    if (ratio > t1) return false
                    if (ratio > t0) t0 = ratio
                } else {
                    if (ratio < t0) return false
                    if (ratio < t1) t1 = ratio
                }
            }
        }
        return t0 <= t1
    }

    fun smoothInkPoints(raw: List<PdfPoint>): List<PdfPoint> {
        if (raw.isEmpty()) return emptyList()
        if (raw.size == 1) {
            return listOf(raw[0], PdfPoint(raw[0].x + 0.1, raw[0].y + 0.1))
        }

        val pts = raw.toMutableList()
        if (pts.size >= 3) {
            val a = pts[pts.size - 3]
            val b = pts[pts.size - 2]
            val c = pts[pts.size - 1]
            val v1x = b.x - a.x
            val v1y = b.y - a.y
            val v2x = c.x - b.x
            val v2y = c.y - b.y
            val segLen = hypot(v2x, v2y)
            if (segLen < 2.0 && (v1x * v2x + v1y * v2y) < 0.0) {
                pts.removeAt(pts.lastIndex)
            }
        }

        val filtered = mutableListOf(pts[0])
        for (i in 1 until pts.size) {
            val pt = pts[i]
            val last = filtered.last()
            val dist = hypot(pt.x - last.x, pt.y - last.y)
            if (dist >= 1.2 || i == pts.lastIndex) {
                if (i == pts.lastIndex && dist < 0.25 && filtered.size >= 2) {
                    filtered[filtered.lastIndex] = pt
                } else {
                    filtered.add(pt)
                }
            }
        }

        if (filtered.size < 3) {
            return if (filtered.size == 1) {
                listOf(filtered[0], PdfPoint(filtered[0].x + 0.1, filtered[0].y + 0.1))
            } else {
                filtered
            }
        }

        val smooth = mutableListOf(filtered[0])
        for (i in 1 until filtered.size - 1) {
            val p0 = if (i == 1) {
                filtered[0]
            } else {
                PdfPoint((filtered[i - 1].x + filtered[i].x) * 0.5, (filtered[i - 1].y + filtered[i].y) * 0.5)
            }
            val ctrl = filtered[i]
            val p2 = if (i == filtered.size - 2) {
                filtered.last()
            } else {
                PdfPoint((filtered[i].x + filtered[i + 1].x) * 0.5, (filtered[i].y + filtered[i + 1].y) * 0.5)
            }
            val approxLen = hypot(ctrl.x - p0.x, ctrl.y - p0.y) + hypot(p2.x - ctrl.x, p2.y - ctrl.y)
            val steps = max(2, min(16, ceil(approxLen / 1.2).toInt()))
            for (s in 1..steps) {
                val t = s.toDouble() / steps.toDouble()
                val mt = 1.0 - t
                val x = mt * mt * p0.x + 2.0 * mt * t * ctrl.x + t * t * p2.x
                val y = mt * mt * p0.y + 2.0 * mt * t * ctrl.y + t * t * p2.y
                smooth.add(PdfPoint(x, y))
            }
        }
        return smooth
    }

    fun createInk(
        points: List<PdfPoint>,
        width: Double,
        color: ColorRgba,
        isMarker: Boolean = false
    ): MacPDFAnnotation.Ink? {
        val smoothed = smoothInkPoints(points)
        val tag = if (isMarker) "${MacPDFAnnotationTag.HIGHLIGHT_MARKER_PREFIX}${UUID.randomUUID()}" else null
        return createInkRaw(smoothed, width, color, tag)
    }

    fun createInkRaw(
        points: List<PdfPoint>,
        width: Double,
        color: ColorRgba,
        tag: String? = null
    ): MacPDFAnnotation.Ink? {
        if (points.isEmpty()) return null
        val normalized = if (points.size == 1) {
            listOf(points[0], PdfPoint(points[0].x + 0.1, points[0].y + 0.1))
        } else {
            points
        }

        var minX = Double.POSITIVE_INFINITY
        var minY = Double.POSITIVE_INFINITY
        var maxX = Double.NEGATIVE_INFINITY
        var maxY = Double.NEGATIVE_INFINITY
        for (pt in normalized) {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }
        val pad = width / 2.0 + 3.0
        val bounds = PdfRect(
            x = minX - pad,
            y = minY - pad,
            width = (maxX - minX) + pad * 2.0,
            height = (maxY - minY) + pad * 2.0
        )

        val effectiveColor = if (tag != null && MacPDFAnnotationTag.isMarker(tag)) {
            val op = if (color.a < 0.99) color.a else markerOpacity(color)
            color.withAlpha(op)
        } else {
            color
        }

        return MacPDFAnnotation.Ink(
            bounds = bounds,
            color = effectiveColor,
            lineWidth = width,
            tag = tag,
            paths = listOf(normalized)
        )
    }

    fun createMarkup(
        quads: List<PdfQuad>,
        subtype: MarkupSubtype,
        color: ColorRgba
    ): List<MacPDFAnnotation.Markup> {
        val effectiveColor = if (subtype == MarkupSubtype.HIGHLIGHT) {
            val op = if (color.a < 0.99) color.a else highlightOpacity(color)
            color.withAlpha(op)
        } else {
            color.withAlpha(1.0)
        }
        return quads.mapNotNull { quad ->
            val r = quad.boundingRect()
            if (r.isEmpty || r.width < 1.0 || r.height < 1.0) {
                null
            } else {
                MacPDFAnnotation.Markup(
                    subtype = subtype,
                    bounds = r,
                    color = effectiveColor,
                    quads = listOf(quad)
                )
            }
        }
    }

    fun createShape(
        kind: ShapeKind,
        bounds: PdfRect,
        borderWidth: Double,
        color: ColorRgba,
        highlightFill: Boolean
    ): MacPDFAnnotation.Shape {
        require(kind == ShapeKind.BOX || kind == ShapeKind.CIRCLE) {
            "Use createCurvedArrow for ARROW shape kind"
        }
        val normBounds = bounds.normalized()
        val lw = if (highlightFill) max(0.0, borderWidth) else max(1.0, borderWidth)
        return if (highlightFill) {
            val op = shapeHighlightOpacity(color)
            val prefix = if (kind == ShapeKind.CIRCLE) {
                MacPDFAnnotationTag.HIGHLIGHT_CIRCLE_PREFIX
            } else {
                MacPDFAnnotationTag.HIGHLIGHT_BOX_PREFIX
            }
            MacPDFAnnotation.Shape(
                shapeKind = kind,
                bounds = normBounds,
                color = color.withAlpha(SHAPE_HIGHLIGHT_STROKE_ALPHA),
                interiorColor = color.withAlpha(op),
                lineWidth = lw,
                tag = "$prefix${UUID.randomUUID()}"
            )
        } else {
            val prefix = if (kind == ShapeKind.CIRCLE) {
                MacPDFAnnotationTag.OUTLINE_CIRCLE_PREFIX
            } else {
                MacPDFAnnotationTag.OUTLINE_BOX_PREFIX
            }
            MacPDFAnnotation.Shape(
                shapeKind = kind,
                bounds = normBounds,
                color = color.withAlpha(1.0),
                interiorColor = null,
                lineWidth = lw,
                tag = "$prefix${UUID.randomUUID()}"
            )
        }
    }

    data class ArrowGeometryResult(
        val shaft: List<PdfPoint>,
        val tip: PdfPoint,
        val wingL: PdfPoint,
        val wingR: PdfPoint
    )

    fun smoothArrowPath(raw: List<PdfPoint>): List<PdfPoint> {
        if (raw.size < 2) return raw
        val pts = raw.toMutableList()
        if (pts.size >= 3) {
            val a = pts[pts.size - 3]
            val b = pts[pts.size - 2]
            val c = pts[pts.size - 1]
            val v1x = b.x - a.x
            val v1y = b.y - a.y
            val v2x = c.x - b.x
            val v2y = c.y - b.y
            if (hypot(v2x, v2y) < 3.0 && (v1x * v2x + v1y * v2y) < 0.0) {
                pts.removeAt(pts.lastIndex)
            }
        }

        var totalLen = 0.0
        for (i in 0 until pts.size - 1) {
            totalLen += hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)
        }
        if (totalLen < 1.0) return pts

        val epsilon = max(3.5, min(18.0, totalLen * 0.04))
        val simplified = rdpSimplify(pts, epsilon)

        if (simplified.size <= 2) {
            val p0 = simplified.first()
            val p1 = simplified.last()
            val segLen = hypot(p1.x - p0.x, p1.y - p0.y)
            val steps = max(2, min(40, ceil(segLen / 4.0).toInt()))
            return (0..steps).map { i ->
                val t = i.toDouble() / steps.toDouble()
                PdfPoint(p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t)
            }
        }

        var curved = catmullRomSpline(simplified)
        if (simplified.size >= 4) {
            curved = chaikinPass(curved)
        }
        return curved
    }

    fun arrowGeometry(rawPoints: List<PdfPoint>, width: Double): ArrowGeometryResult? {
        val shaft = smoothArrowPath(rawPoints)
        if (shaft.size < 2) return null
        val tip = shaft.last()

        var totalLen = 0.0
        for (i in 0 until shaft.size - 1) {
            totalLen += hypot(shaft[i + 1].x - shaft[i].x, shaft[i + 1].y - shaft[i].y)
        }
        if (totalLen < 4.0) return null

        val lookback = min(totalLen * 0.35, max(10.0, width * 3.5))
        var acc = 0.0
        var anchor = shaft[0]
        for (i in shaft.size - 1 downTo 1) {
            val seg = hypot(shaft[i].x - shaft[i - 1].x, shaft[i].y - shaft[i - 1].y)
            acc += seg
            if (acc >= lookback) {
                anchor = shaft[i - 1]
                break
            }
        }

        val dx = tip.x - anchor.x
        val dy = tip.y - anchor.y
        val dirLen = hypot(dx, dy)
        if (dirLen <= 1e-4) return null
        val angle = atan2(dy, dx)

        val headLen = min(totalLen * 0.45, max(12.0, width * 3.8))
        val halfAngle = 0.471 // ~27 degrees
        val wingL = PdfPoint(
            x = tip.x - headLen * cos(angle - halfAngle),
            y = tip.y - headLen * sin(angle - halfAngle)
        )
        val wingR = PdfPoint(
            x = tip.x - headLen * cos(angle + halfAngle),
            y = tip.y - headLen * sin(angle + halfAngle)
        )

        val trimBack = min(headLen * 0.55, totalLen * 0.25)
        val trimmedShaft = shaft.toMutableList()
        if (trimmedShaft.size >= 2) {
            trimmedShaft[trimmedShaft.lastIndex] = PdfPoint(
                x = tip.x - trimBack * cos(angle),
                y = tip.y - trimBack * sin(angle)
            )
        }

        return ArrowGeometryResult(
            shaft = trimmedShaft,
            tip = tip,
            wingL = wingL,
            wingR = wingR
        )
    }

    fun createCurvedArrow(
        points: List<PdfPoint>,
        width: Double,
        color: ColorRgba
    ): MacPDFAnnotation.Ink? {
        val lw = max(1.5, width)
        val geom = arrowGeometry(points, lw) ?: return null
        val allPts = geom.shaft + listOf(geom.wingL, geom.tip, geom.wingR)
        var minX = Double.POSITIVE_INFINITY
        var minY = Double.POSITIVE_INFINITY
        var maxX = Double.NEGATIVE_INFINITY
        var maxY = Double.NEGATIVE_INFINITY
        for (pt in allPts) {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }
        val pad = lw / 2.0 + 4.0
        val bounds = PdfRect(
            x = minX - pad,
            y = minY - pad,
            width = (maxX - minX) + pad * 2.0,
            height = (maxY - minY) + pad * 2.0
        )
        return MacPDFAnnotation.Ink(
            bounds = bounds,
            color = color.withAlpha(1.0),
            lineWidth = lw,
            tag = "${MacPDFAnnotationTag.ARROW_PREFIX}${UUID.randomUUID()}",
            paths = listOf(geom.shaft, listOf(geom.wingL, geom.tip, geom.wingR))
        )
    }

    private fun rdpSimplify(pts: List<PdfPoint>, epsilon: Double): List<PdfPoint> {
        if (pts.size < 3) return pts
        val start = pts.first()
        val end = pts.last()
        var maxDist = 0.0
        var maxIdx = 0
        for (i in 1 until pts.size - 1) {
            val d = distanceToSegment(pts[i], start, end)
            if (d > maxDist) {
                maxDist = d
                maxIdx = i
            }
        }
        return if (maxDist > epsilon) {
            val left = rdpSimplify(pts.subList(0, maxIdx + 1), epsilon)
            val right = rdpSimplify(pts.subList(maxIdx, pts.size), epsilon)
            left.dropLast(1) + right
        } else {
            listOf(start, end)
        }
    }

    private fun catmullRomSpline(control: List<PdfPoint>): List<PdfPoint> {
        if (control.size < 3) return control
        val firstGhost = PdfPoint(2.0 * control[0].x - control[1].x, 2.0 * control[0].y - control[1].y)
        val last = control.last()
        val prev = control[control.size - 2]
        val lastGhost = PdfPoint(2.0 * last.x - prev.x, 2.0 * last.y - prev.y)
        val padded = listOf(firstGhost) + control + listOf(lastGhost)

        val out = mutableListOf(control[0])
        for (i in 1 until padded.size - 2) {
            val p0 = padded[i - 1]
            val p1 = padded[i]
            val p2 = padded[i + 1]
            val p3 = padded[i + 2]

            val t0 = 0.0
            val t1 = t0 + max(1e-3, hypot(p1.x - p0.x, p1.y - p0.y)).pow(0.5)
            val t2 = t1 + max(1e-3, hypot(p2.x - p1.x, p2.y - p1.y)).pow(0.5)
            val t3 = t2 + max(1e-3, hypot(p3.x - p2.x, p3.y - p2.y)).pow(0.5)

            val segLen = hypot(p2.x - p1.x, p2.y - p1.y)
            val steps = max(4, min(28, ceil(segLen / 2.0).toInt()))
            for (s in 1..steps) {
                val t = t1 + (t2 - t1) * (s.toDouble() / steps.toDouble())
                val a1 = lerpPt(p0, p1, (t - t0) / (t1 - t0))
                val a2 = lerpPt(p1, p2, (t - t1) / (t2 - t1))
                val a3 = lerpPt(p2, p3, (t - t2) / (t3 - t2))
                val b1 = lerpPt(a1, a2, (t - t0) / (t2 - t0))
                val b2 = lerpPt(a2, a3, (t - t1) / (t3 - t1))
                val c = lerpPt(b1, b2, (t - t1) / (t2 - t1))
                out.add(c)
            }
        }
        return out
    }

    private fun chaikinPass(pts: List<PdfPoint>): List<PdfPoint> {
        if (pts.size < 3) return pts
        val res = mutableListOf(pts[0])
        for (i in 0 until pts.size - 1) {
            val p0 = pts[i]
            val p1 = pts[i + 1]
            res.add(PdfPoint(0.75 * p0.x + 0.25 * p1.x, 0.75 * p0.y + 0.25 * p1.y))
            res.add(PdfPoint(0.25 * p0.x + 0.75 * p1.x, 0.25 * p0.y + 0.75 * p1.y))
        }
        res.add(pts.last())
        return res
    }

    private fun lerpPt(a: PdfPoint, b: PdfPoint, t: Double): PdfPoint =
        PdfPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)

    /**
     * Wraps FreeText paragraphs using Helvetica average/approximate widths so FreeText boxes
     * match macOS `AnnotationFactory.measureFreeTextBounds` in PDF user space.
     */
    fun wrapTextLines(text: String, fontSize: Double, maxContentWidth: Double): List<String> {
        val rawLines = if (text.isEmpty()) listOf("") else text.split('\n')
        val out = mutableListOf<String>()
        for (paragraph in rawLines) {
            if (paragraph.isEmpty()) {
                out.add("")
                continue
            }
            val words = paragraph.split(' ')
            var current = StringBuilder()
            for (word in words) {
                val candidate = if (current.isEmpty()) word else "$current $word"
                if (estimateHelveticaWidth(candidate, fontSize) <= maxContentWidth || current.isEmpty()) {
                    if (estimateHelveticaWidth(candidate, fontSize) > maxContentWidth && current.isEmpty()) {
                        // Break overly long single token
                        var chunk = StringBuilder()
                        for (ch in word) {
                            val next = chunk.toString() + ch
                            if (estimateHelveticaWidth(next, fontSize) > maxContentWidth && chunk.isNotEmpty()) {
                                out.add(chunk.toString())
                                chunk = StringBuilder().append(ch)
                            } else {
                                chunk.append(ch)
                            }
                        }
                        current = chunk
                    } else {
                        current = StringBuilder(candidate)
                    }
                } else {
                    out.add(current.toString())
                    current = StringBuilder(word)
                }
            }
            out.add(current.toString())
        }
        return out
    }

    fun estimateHelveticaWidth(text: String, fontSize: Double): Double {
        var units = 0.0
        for (ch in text) {
            units += when (ch) {
                'i', 'l', 'I', '!', '|', '.', ',', ':', ';', '\'' -> 0.28
                'f', 'j', 'r', 't', ' ', '-', '(', ')', '[', ']' -> 0.34
                'm', 'w', 'M', 'W' -> 0.82
                in 'A'..'Z' -> 0.68
                in '0'..'9' -> 0.56
                else -> 0.54
            }
        }
        return units * fontSize
    }

    fun measureFreeTextBounds(text: String, fontSize: Double, topLeft: PdfPoint): PdfRect {
        val contentMaxWidth = max(16.0, FREE_TEXT_MAX_WIDTH - FREE_TEXT_INSET_X * 2.0)
        val lines = wrapTextLines(text, fontSize, contentMaxWidth)
        val lineHeight = ceil(fontSize * 1.2)
        val maxLineW = lines.maxOfOrNull { estimateHelveticaWidth(it, fontSize) } ?: 0.0
        val width = max(44.0, min(FREE_TEXT_MAX_WIDTH, ceil(maxLineW) + FREE_TEXT_INSET_X * 2.0 + 4.0))
        val height = max(lineHeight + FREE_TEXT_INSET_Y * 2.0, lines.size * lineHeight + FREE_TEXT_INSET_Y * 2.0)
        return PdfRect(
            x = topLeft.x,
            y = topLeft.y - height,
            width = width,
            height = height
        )
    }

    fun createFreeText(
        text: String,
        topLeft: PdfPoint,
        fontSize: Double,
        color: ColorRgba,
        alignment: Int = 0
    ): MacPDFAnnotation.FreeText {
        val bounds = measureFreeTextBounds(text, fontSize, topLeft)
        return MacPDFAnnotation.FreeText(
            bounds = bounds,
            contents = text,
            fontSize = fontSize,
            fontColor = color.withAlpha(1.0),
            alignment = alignment
        )
    }

    fun resizeFreeText(annotation: MacPDFAnnotation.FreeText, newText: String): MacPDFAnnotation.FreeText {
        val topLeft = PdfPoint(annotation.bounds.minX, annotation.bounds.maxY)
        val newBounds = measureFreeTextBounds(newText, annotation.fontSize, topLeft)
        return annotation.copy(bounds = newBounds, contents = newText)
    }

    fun hitTest(annotation: MacPDFAnnotation, point: PdfPoint, radius: Double): Boolean {
        if (!isErasable(annotation)) return false
        if (annotation is MacPDFAnnotation.Ink && annotation.paths.isNotEmpty()) {
            val strokeRadius = radius + annotation.lineWidth / 2.0
            for (pts in annotation.paths) {
                if (pts.size == 1) {
                    if (hypot(point.x - pts[0].x, point.y - pts[0].y) <= strokeRadius) {
                        return true
                    }
                } else if (pts.size >= 2) {
                    for (i in 0 until pts.size - 1) {
                        if (distanceToSegment(point, pts[i], pts[i + 1]) <= strokeRadius) {
                            return true
                        }
                    }
                }
            }
            return false
        }
        return annotation.bounds.insetBy(-radius, -radius).contains(point)
    }

    data class PartialEraseResult(
        val changed: Boolean,
        val replacements: List<MacPDFAnnotation.Ink>
    )

    fun partialEraseInk(
        annotation: MacPDFAnnotation.Ink,
        center: PdfPoint,
        radius: Double
    ): PartialEraseResult {
        if (annotation.paths.isEmpty()) return PartialEraseResult(false, emptyList())
        val lineWidth = annotation.lineWidth
        val effectiveR = max(1.0, radius + min(2.0, lineWidth * 0.15))
        if (!annotation.bounds.insetBy(-effectiveR, -effectiveR).contains(center)) {
            return PartialEraseResult(false, emptyList())
        }

        val rSq = effectiveR * effectiveR
        var didCut = false
        val survivingPolylines = mutableListOf<List<PdfPoint>>()

        fun polylineLength(poly: List<PdfPoint>): Double {
            if (poly.size < 2) return 0.0
            var total = 0.0
            for (i in 0 until poly.size - 1) {
                total += hypot(poly[i + 1].x - poly[i].x, poly[i + 1].y - poly[i].y)
            }
            return total
        }

        for (pts in annotation.paths) {
            if (pts.isEmpty()) continue
            if (pts.size == 1) {
                val d = hypot(pts[0].x - center.x, pts[0].y - center.y)
                if (d <= effectiveR) {
                    didCut = true
                } else {
                    survivingPolylines.add(pts)
                }
                continue
            }

            var current = mutableListOf<PdfPoint>()
            fun flushCurrent() {
                if (current.size >= 2 && polylineLength(current) >= 1.0) {
                    survivingPolylines.add(current)
                }
                current = mutableListOf()
            }

            for (i in 0 until pts.size - 1) {
                val a = pts[i]
                val b = pts[i + 1]
                val fx = a.x - center.x
                val fy = a.y - center.y
                val bx = b.x - center.x
                val by = b.y - center.y
                val aInside = (fx * fx + fy * fy) <= rSq
                val bInside = (bx * bx + by * by) <= rSq

                val dx = b.x - a.x
                val dy = b.y - a.y
                val qa = dx * dx + dy * dy
                val qb = 2.0 * (fx * dx + fy * dy)
                val qc = fx * fx + fy * fy - rSq

                if (aInside && bInside) {
                    didCut = true
                    flushCurrent()
                } else if (aInside && !bInside) {
                    didCut = true
                    flushCurrent()
                    if (qa > 1e-8) {
                        val disc = max(0.0, qb * qb - 4.0 * qa * qc)
                        val tExit = max(0.0, min(1.0, (-qb + sqrt(disc)) / (2.0 * qa)))
                        current = mutableListOf(lerpPt(a, b, tExit), b)
                    } else {
                        current = mutableListOf(b)
                    }
                } else if (!aInside && bInside) {
                    didCut = true
                    if (qa > 1e-8) {
                        val disc = max(0.0, qb * qb - 4.0 * qa * qc)
                        val tEntry = max(0.0, min(1.0, (-qb - sqrt(disc)) / (2.0 * qa)))
                        if (current.isEmpty()) current.add(a)
                        current.add(lerpPt(a, b, tEntry))
                    }
                    flushCurrent()
                } else {
                    var split = false
                    if (qa > 1e-8) {
                        val disc = qb * qb - 4.0 * qa * qc
                        if (disc > 0.0) {
                            val sq = sqrt(disc)
                            val t1 = (-qb - sq) / (2.0 * qa)
                            val t2 = (-qb + sq) / (2.0 * qa)
                            if (t1 > 0.0 && t2 < 1.0 && (t2 - t1) > 1e-4) {
                                didCut = true
                                split = true
                                if (current.isEmpty()) current.add(a)
                                current.add(lerpPt(a, b, t1))
                                flushCurrent()
                                current = mutableListOf(lerpPt(a, b, t2), b)
                            }
                        }
                    }
                    if (!split) {
                        if (current.isEmpty()) current.add(a)
                        current.add(b)
                    }
                }
            }
            flushCurrent()
        }

        if (!didCut) return PartialEraseResult(false, emptyList())
        val markerTag = if (annotation.isMarker) {
            "${MacPDFAnnotationTag.HIGHLIGHT_MARKER_PREFIX}${UUID.randomUUID()}"
        } else {
            null
        }
        val replacements = survivingPolylines.mapNotNull { poly ->
            createInkRaw(poly, lineWidth, annotation.color, markerTag)
        }
        return PartialEraseResult(true, replacements)
    }

    fun distanceToSegment(p: PdfPoint, a: PdfPoint, b: PdfPoint): Double {
        val dx = b.x - a.x
        val dy = b.y - a.y
        val lenSq = dx * dx + dy * dy
        if (lenSq == 0.0) return hypot(p.x - a.x, p.y - a.y)
        val t = max(0.0, min(1.0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        val projX = a.x + t * dx
        val projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }
}
