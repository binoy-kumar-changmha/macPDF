package com.binoy.macpdf.domain.model

import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class ColorRgba(
    val r: Double,
    val g: Double,
    val b: Double,
    val a: Double = 1.0
) {
    fun withAlpha(alpha: Double): ColorRgba = copy(a = alpha.coerceIn(0.0, 1.0))

    fun toList(): List<Double> = listOf(r, g, b, a)

    fun toArgbInt(): Int {
        val ai = (a.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val ri = (r.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val gi = (g.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val bi = (b.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        return (ai shl 24) or (ri shl 16) or (gi shl 8) or bi
    }

    val saturationComponent: Double
        get() {
            val maxC = max(r, max(g, b))
            val minC = min(r, min(g, b))
            return if (maxC <= 1e-6) 0.0 else (maxC - minC) / maxC
        }

    companion object {
        val CLEAR = ColorRgba(0.0, 0.0, 0.0, 0.0)
        val BLACK = ColorRgba(0.0, 0.0, 0.0, 1.0)
        val WHITE = ColorRgba(1.0, 1.0, 1.0, 1.0)
        val YELLOW = ColorRgba(1.0, 0.88, 0.15, 1.0)

        fun fromList(arr: List<Double>): ColorRgba? {
            if (arr.size != 4) return null
            return ColorRgba(arr[0], arr[1], arr[2], arr[3])
        }

        fun fromArgbInt(argb: Int): ColorRgba {
            val a = ((argb ushr 24) and 0xFF) / 255.0
            val r = ((argb ushr 16) and 0xFF) / 255.0
            val g = ((argb ushr 8) and 0xFF) / 255.0
            val b = (argb and 0xFF) / 255.0
            return ColorRgba(r, g, b, a)
        }
    }
}

data class PdfPoint(
    val x: Double,
    val y: Double
) {
    fun offsetBy(dx: Double, dy: Double): PdfPoint = PdfPoint(x + dx, y + dy)
}

data class PdfRect(
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double
) {
    val minX: Double get() = min(x, x + width)
    val maxX: Double get() = max(x, x + width)
    val minY: Double get() = min(y, y + height)
    val maxY: Double get() = max(y, y + height)
    val midX: Double get() = (minX + maxX) * 0.5
    val midY: Double get() = (minY + maxY) * 0.5
    val normalizedWidth: Double get() = maxX - minX
    val normalizedHeight: Double get() = maxY - minY
    val isEmpty: Boolean get() = normalizedWidth <= 0.0 || normalizedHeight <= 0.0

    fun normalized(): PdfRect = PdfRect(minX, minY, normalizedWidth, normalizedHeight)

    fun contains(p: PdfPoint): Boolean =
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY

    fun intersects(other: PdfRect): Boolean =
        minX < other.maxX && maxX > other.minX && minY < other.maxY && maxY > other.minY

    fun insetBy(dx: Double, dy: Double): PdfRect {
        val nx = minX + dx
        val ny = minY + dy
        val nw = normalizedWidth - 2.0 * dx
        val nh = normalizedHeight - 2.0 * dy
        return PdfRect(nx, ny, max(0.0, nw), max(0.0, nh))
    }

    fun offsetBy(dx: Double, dy: Double): PdfRect =
        PdfRect(x + dx, y + dy, width, height)

    fun union(other: PdfRect): PdfRect {
        val x0 = min(minX, other.minX)
        val y0 = min(minY, other.minY)
        val x1 = max(maxX, other.maxX)
        val y1 = max(maxY, other.maxY)
        return PdfRect(x0, y0, x1 - x0, y1 - y0)
    }

    companion object {
        fun fromMinMax(minX: Double, minY: Double, maxX: Double, maxY: Double): PdfRect =
            PdfRect(minX, minY, max(0.0, maxX - minX), max(0.0, maxY - minY))
    }
}

/**
 * Standard PDF quadrilateral in bottom-up page space:
 * [tl, tr, bl, br] -> 8 doubles [tl.x, tl.y, tr.x, tr.y, bl.x, bl.y, br.x, br.y].
 */
data class PdfQuad(
    val tl: PdfPoint,
    val tr: PdfPoint,
    val bl: PdfPoint,
    val br: PdfPoint
) {
    fun toDoubleList(): List<Double> = listOf(tl.x, tl.y, tr.x, tr.y, bl.x, bl.y, br.x, br.y)

    fun boundingRect(): PdfRect {
        val minX = min(min(tl.x, tr.x), min(bl.x, br.x))
        val maxX = max(max(tl.x, tr.x), max(bl.x, br.x))
        val minY = min(min(tl.y, tr.y), min(bl.y, br.y))
        val maxY = max(max(tl.y, tr.y), max(bl.y, br.y))
        return PdfRect.fromMinMax(minX, minY, maxX, maxY)
    }

    fun offsetBy(dx: Double, dy: Double): PdfQuad = PdfQuad(
        tl = tl.offsetBy(dx, dy),
        tr = tr.offsetBy(dx, dy),
        bl = bl.offsetBy(dx, dy),
        br = br.offsetBy(dx, dy)
    )

    companion object {
        fun fromDoubleList(list: List<Double>): PdfQuad? {
            if (list.size != 8) return null
            return PdfQuad(
                tl = PdfPoint(list[0], list[1]),
                tr = PdfPoint(list[2], list[3]),
                bl = PdfPoint(list[4], list[5]),
                br = PdfPoint(list[6], list[7])
            )
        }

        fun fromRect(r: PdfRect): PdfQuad = PdfQuad(
            tl = PdfPoint(r.minX, r.maxY),
            tr = PdfPoint(r.maxX, r.maxY),
            bl = PdfPoint(r.minX, r.minY),
            br = PdfPoint(r.maxX, r.minY)
        )
    }
}

enum class EraserMode(val rawValue: Int, val title: String) {
    WHOLE(0, "Whole"),
    PARTIAL(1, "Partial")
}

enum class ShapeKind(
    val rawValue: Int,
    val title: String,
    val storageKey: String,
    val defaultColor: ColorRgba,
    val defaultSize: Double,
    val defaultHighlightFill: Boolean
) {
    BOX(
        rawValue = 0,
        title = "Box",
        storageKey = "box",
        defaultColor = ColorRgba(1.0, 0.88, 0.15, 1.0),
        defaultSize = 2.0,
        defaultHighlightFill = true
    ),
    CIRCLE(
        rawValue = 1,
        title = "Circle",
        storageKey = "circle",
        defaultColor = ColorRgba(0.95, 0.28, 0.58, 1.0),
        defaultSize = 2.0,
        defaultHighlightFill = true
    ),
    ARROW(
        rawValue = 2,
        title = "Curved Arrow",
        storageKey = "arrow",
        defaultColor = ColorRgba(1.0, 0.55, 0.0, 1.0),
        defaultSize = 3.0,
        defaultHighlightFill = false
    )
}

enum class ToolType(
    val rawValue: Int,
    val title: String,
    val storageKey: String,
    val sizeRange: ClosedFloatingPointRange<Double>?,
    val usesColor: Boolean,
    val defaultColor: ColorRgba,
    val defaultSize: Double
) {
    SELECT(
        rawValue = 0,
        title = "Mouse",
        storageKey = "select",
        sizeRange = null,
        usesColor = false,
        defaultColor = ColorRgba.CLEAR,
        defaultSize = 0.0
    ),
    HIGHLIGHT(
        rawValue = 1,
        title = "Highlight",
        storageKey = "highlight",
        sizeRange = null,
        usesColor = true,
        defaultColor = ColorRgba(1.0, 0.88, 0.15, 1.0),
        defaultSize = 0.0
    ),
    UNDERLINE(
        rawValue = 2,
        title = "Underline",
        storageKey = "underline",
        sizeRange = null,
        usesColor = true,
        defaultColor = ColorRgba(0.92, 0.20, 0.18, 1.0),
        defaultSize = 0.0
    ),
    STRIKEOUT(
        rawValue = 3,
        title = "Strikethrough",
        storageKey = "strike",
        sizeRange = null,
        usesColor = true,
        defaultColor = ColorRgba(0.92, 0.20, 0.18, 1.0),
        defaultSize = 0.0
    ),
    PEN(
        rawValue = 4,
        title = "Pen",
        storageKey = "pen",
        sizeRange = 1.0..30.0,
        usesColor = true,
        defaultColor = ColorRgba(0.10, 0.48, 0.96, 1.0),
        defaultSize = 3.0
    ),
    MARKER(
        rawValue = 5,
        title = "Marker",
        storageKey = "marker",
        sizeRange = 4.0..40.0,
        usesColor = true,
        defaultColor = ColorRgba(1.0, 0.88, 0.15, 1.0),
        defaultSize = 16.0
    ),
    TEXT(
        rawValue = 6,
        title = "Text",
        storageKey = "text",
        sizeRange = 8.0..72.0,
        usesColor = true,
        defaultColor = ColorRgba(0.08, 0.08, 0.08, 1.0),
        defaultSize = 16.0
    ),
    SHAPE(
        rawValue = 7,
        title = "Shape",
        storageKey = "shape",
        sizeRange = 0.0..20.0,
        usesColor = true,
        defaultColor = ColorRgba(1.0, 0.88, 0.15, 1.0),
        defaultSize = 2.0
    ),
    ERASER(
        rawValue = 8,
        title = "Eraser",
        storageKey = "eraser",
        sizeRange = 4.0..60.0,
        usesColor = false,
        defaultColor = ColorRgba.CLEAR,
        defaultSize = 16.0
    ),
    LASSO(
        rawValue = 9,
        title = "Select Area",
        storageKey = "lasso",
        sizeRange = null,
        usesColor = false,
        defaultColor = ColorRgba.CLEAR,
        defaultSize = 0.0
    );

    companion object {
        val toolbarTools: List<ToolType> = listOf(
            HIGHLIGHT, UNDERLINE, STRIKEOUT, PEN, MARKER, TEXT, SHAPE, ERASER, LASSO
        )
    }
}

enum class ReadingTheme(val title: String) {
    LIGHT("Light"),
    DARK("Dark"),
    SEPIA("Sepia")
}

data class SwatchEntry(
    val name: String,
    val color: ColorRgba
)

object MacPDFSwatches {
    val all: List<SwatchEntry> = listOf(
        SwatchEntry("Yellow", ColorRgba(1.00, 0.88, 0.15, 1.0)),
        SwatchEntry("Orange", ColorRgba(1.00, 0.55, 0.00, 1.0)),
        SwatchEntry("Red", ColorRgba(0.92, 0.20, 0.18, 1.0)),
        SwatchEntry("Pink", ColorRgba(0.95, 0.28, 0.58, 1.0)),
        SwatchEntry("Purple", ColorRgba(0.62, 0.28, 0.85, 1.0)),
        SwatchEntry("Blue", ColorRgba(0.10, 0.48, 0.96, 1.0)),
        SwatchEntry("Cyan", ColorRgba(0.12, 0.72, 0.88, 1.0)),
        SwatchEntry("Green", ColorRgba(0.18, 0.72, 0.30, 1.0)),
        SwatchEntry("Brown", ColorRgba(0.55, 0.35, 0.20, 1.0)),
        SwatchEntry("Black", ColorRgba(0.08, 0.08, 0.08, 1.0)),
        SwatchEntry("Gray", ColorRgba(0.52, 0.52, 0.55, 1.0)),
        SwatchEntry("White", ColorRgba(1.00, 1.00, 1.00, 1.0))
    )

    fun indexOfColor(color: ColorRgba, tolerance: Double = 0.04): Int? {
        val idx = all.indexOfFirst { entry ->
            kotlin.math.abs(entry.color.r - color.r) < tolerance &&
                kotlin.math.abs(entry.color.g - color.g) < tolerance &&
                kotlin.math.abs(entry.color.b - color.b) < tolerance
        }
        return if (idx >= 0) idx else null
    }
}

object GoldenGateTokens {
    const val SWATCH_SELECTED_OUTER_STROKE_DP = 1.75f
    const val SWATCH_SELECTED_GAP_DP = 2.0f

    val accentLight = ColorRgba(0.851, 0.306, 0.165, 1.0)
    val accentDark = ColorRgba(0.941, 0.392, 0.235, 1.0)
    val amberLight = ColorRgba(0.898, 0.604, 0.208, 1.0)
    val amberDark = ColorRgba(0.957, 0.706, 0.322, 1.0)
    val canvasLight = ColorRgba(0.910, 0.902, 0.886, 1.0) // #E8E6E2
    val canvasDark = ColorRgba(0.094, 0.090, 0.090, 1.0)  // #181717

    fun swatchOuterRingColor(color: ColorRgba, isDark: Boolean): ColorRgba {
        val lum = AnnotationGeometry.relativeLuminance(color)
        if (lum > 0.90 && color.saturationComponent < 0.12) {
            return if (isDark) {
                ColorRgba(0.88, 0.86, 0.84, 0.92)
            } else {
                ColorRgba(0.34, 0.31, 0.29, 0.85)
            }
        }
        if (!isDark && lum > 0.70) {
            return ColorRgba(
                r = max(0.0, color.r * 0.86),
                g = max(0.0, color.g * 0.78),
                b = max(0.0, color.b * 0.55),
                a = 0.95
            )
        }
        if (isDark && lum < 0.08) {
            return ColorRgba(0.72, 0.70, 0.68, 0.88)
        }
        return color.withAlpha(0.95)
    }

    fun swatchEdgeBorderColor(color: ColorRgba, isDark: Boolean): ColorRgba {
        val lum = AnnotationGeometry.relativeLuminance(color)
        if (!isDark && lum > 0.78) {
            return ColorRgba(0.20, 0.16, 0.12, 0.22)
        }
        if (isDark && lum < 0.08) {
            return ColorRgba(1.0, 0.97, 0.94, 0.28)
        }
        return ColorRgba(0.0, 0.0, 0.0, if (isDark) 0.22 else 0.09)
    }
}

object MacPDFAnnotationTag {
    const val HIGHLIGHT_PREFIX = "MacPDF-HL-"
    const val HIGHLIGHT_BOX_PREFIX = "MacPDF-HL-Box-"
    const val HIGHLIGHT_CIRCLE_PREFIX = "MacPDF-HL-Circle-"
    const val OUTLINE_BOX_PREFIX = "MacPDF-Outline-Box-"
    const val OUTLINE_CIRCLE_PREFIX = "MacPDF-Outline-Circle-"
    const val ARROW_PREFIX = "MacPDF-Arrow-"
    const val HIGHLIGHT_MARKER_PREFIX = "MacPDF-HL-Marker-"

    fun isMultiplyHighlight(tag: String?): Boolean =
        tag?.startsWith(HIGHLIGHT_PREFIX) == true

    fun isArrow(tag: String?): Boolean =
        tag?.startsWith(ARROW_PREFIX) == true

    fun isMarker(tag: String?): Boolean =
        tag?.startsWith(HIGHLIGHT_MARKER_PREFIX) == true
}

enum class MarkupSubtype(val pdfTypeName: String) {
    HIGHLIGHT("Highlight"),
    UNDERLINE("Underline"),
    STRIKEOUT("StrikeOut")
}

sealed class MacPDFAnnotation {
    abstract val id: String
    abstract val bounds: PdfRect
    abstract val typeName: String

    data class Markup(
        override val id: String = UUID.randomUUID().toString(),
        val subtype: MarkupSubtype,
        override val bounds: PdfRect,
        val color: ColorRgba,
        val quads: List<PdfQuad>
    ) : MacPDFAnnotation() {
        override val typeName: String get() = subtype.pdfTypeName
    }

    /**
     * Ink stroke, Multiply Marker (`tag = MacPDF-HL-Marker-...`), or Curved Arrow (`tag = MacPDF-Arrow-...`).
     * All polyline points in [paths] are stored in PDF page space.
     */
    data class Ink(
        override val id: String = UUID.randomUUID().toString(),
        override val bounds: PdfRect,
        val color: ColorRgba,
        val lineWidth: Double,
        val tag: String? = null,
        val paths: List<List<PdfPoint>>
    ) : MacPDFAnnotation() {
        override val typeName: String get() = "Ink"

        val isArrow: Boolean get() = MacPDFAnnotationTag.isArrow(tag)
        val isMarker: Boolean get() = MacPDFAnnotationTag.isMarker(tag)
    }

    data class Shape(
        override val id: String = UUID.randomUUID().toString(),
        val shapeKind: ShapeKind, // BOX or CIRCLE
        override val bounds: PdfRect,
        val color: ColorRgba,
        val interiorColor: ColorRgba? = null,
        val lineWidth: Double,
        val tag: String? = null
    ) : MacPDFAnnotation() {
        init {
            require(shapeKind == ShapeKind.BOX || shapeKind == ShapeKind.CIRCLE) {
                "Shape annotation only supports BOX or CIRCLE"
            }
        }

        override val typeName: String
            get() = if (shapeKind == ShapeKind.CIRCLE) "Circle" else "Square"

        val isHighlightFill: Boolean
            get() = MacPDFAnnotationTag.isMultiplyHighlight(tag) ||
                (interiorColor != null && interiorColor.a > 0.001)
    }

    data class FreeText(
        override val id: String = UUID.randomUUID().toString(),
        override val bounds: PdfRect,
        val contents: String,
        val fontSize: Double = 16.0,
        val fontColor: ColorRgba = ColorRgba.BLACK,
        val alignment: Int = 0
    ) : MacPDFAnnotation() {
        override val typeName: String get() = "FreeText"
    }
}

data class ToolConfigSnapshot(
    val tool: ToolType = ToolType.SELECT,
    val shapeKind: ShapeKind = ShapeKind.BOX,
    val eraserMode: EraserMode = EraserMode.WHOLE,
    val colors: Map<ToolType, ColorRgba> = ToolType.entries.associateWith { it.defaultColor },
    val sizes: Map<ToolType, Double> = ToolType.entries.associateWith { it.defaultSize },
    val shapeColors: Map<ShapeKind, ColorRgba> = ShapeKind.entries.associateWith { it.defaultColor },
    val shapeSizes: Map<ShapeKind, Double> = ShapeKind.entries.associateWith { it.defaultSize },
    val shapeHighlightFills: Map<ShapeKind, Boolean> = ShapeKind.entries.associateWith { it.defaultHighlightFill }
) {
    fun activeColor(): ColorRgba = colorFor(tool)

    fun colorFor(t: ToolType): ColorRgba =
        if (t == ToolType.SHAPE) {
            shapeColors[shapeKind] ?: shapeKind.defaultColor
        } else {
            colors[t] ?: t.defaultColor
        }

    fun sizeFor(t: ToolType): Double {
        if (t == ToolType.SHAPE) {
            return (shapeSizes[shapeKind] ?: shapeKind.defaultSize).coerceIn(0.0, 20.0)
        }
        val raw = sizes[t] ?: t.defaultSize
        val range = t.sizeRange
        return if (range != null) raw.coerceIn(range.start, range.endInclusive) else raw
    }

    fun highlightFillFor(kind: ShapeKind = shapeKind): Boolean =
        shapeHighlightFills[kind] ?: kind.defaultHighlightFill
}
