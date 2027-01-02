package com.binoy.macpdf.data.pdf

import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import kotlin.math.max
import kotlin.math.min

data class PdfPageGeometry(
    val pageIndex: Int,
    val mediaBox: PdfRect,
    val cropBox: PdfRect,
    val rotation: Int
) {
    /**
     * Effective visible box in unrotated PDF user space (`cropBox` intersected with `mediaBox`).
     */
    val displayBox: PdfRect by lazy {
        val m = mediaBox.normalized()
        val c = cropBox.normalized()
        val x0 = max(m.minX, c.minX)
        val y0 = max(m.minY, c.minY)
        val x1 = min(m.maxX, c.maxX)
        val y1 = min(m.maxY, c.maxY)
        if (x1 > x0 && y1 > y0) {
            PdfRect.fromMinMax(x0, y0, x1, y1)
        } else {
            m
        }
    }

    val normalizedRotation: Int = ((rotation % 360) + 360) % 360

    val displayWidthPoints: Double
        get() = if (normalizedRotation == 90 || normalizedRotation == 270) {
            displayBox.normalizedHeight
        } else {
            displayBox.normalizedWidth
        }

    val displayHeightPoints: Double
        get() = if (normalizedRotation == 90 || normalizedRotation == 270) {
            displayBox.normalizedWidth
        } else {
            displayBox.normalizedHeight
        }
}

/**
 * Exact bidirectional coordinate mapper between rendered Android display coordinates
 * (top-left origin, +Y down) and PDF page user space (bottom-up, unrotated).
 */
class PdfPageCoordinateMapper(val geometry: PdfPageGeometry) {
    private val box = geometry.displayBox
    private val bx = box.minX
    private val by = box.minY
    private val bw = max(1e-6, box.normalizedWidth)
    private val bh = max(1e-6, box.normalizedHeight)
    private val rot = geometry.normalizedRotation

    fun displayToPdf(viewX: Double, viewY: Double, renderedWidth: Double, renderedHeight: Double): PdfPoint {
        val w = max(1e-6, renderedWidth)
        val h = max(1e-6, renderedHeight)
        val nx = viewX / w
        val ny = viewY / h
        return normalizedDisplayToPdf(nx, ny)
    }

    fun normalizedDisplayToPdf(nx: Double, ny: Double): PdfPoint {
        return when (rot) {
            90 -> PdfPoint(
                x = bx + ny * bw,
                y = by + nx * bh
            )
            180 -> PdfPoint(
                x = bx + (1.0 - nx) * bw,
                y = by + ny * bh
            )
            270 -> PdfPoint(
                x = bx + (1.0 - ny) * bw,
                y = by + (1.0 - nx) * bh
            )
            else -> PdfPoint(
                x = bx + nx * bw,
                y = by + (1.0 - ny) * bh
            )
        }
    }

    fun pdfToDisplay(pdfX: Double, pdfY: Double, renderedWidth: Double, renderedHeight: Double): PdfPoint {
        val n = pdfToNormalizedDisplay(pdfX, pdfY)
        return PdfPoint(n.x * renderedWidth, n.y * renderedHeight)
    }

    fun pdfToNormalizedDisplay(pdfX: Double, pdfY: Double): PdfPoint {
        val ux = (pdfX - bx) / bw
        val uy = (pdfY - by) / bh
        return when (rot) {
            90 -> PdfPoint(x = uy, y = ux)
            180 -> PdfPoint(x = 1.0 - ux, y = uy)
            270 -> PdfPoint(x = 1.0 - uy, y = 1.0 - ux)
            else -> PdfPoint(x = ux, y = 1.0 - uy)
        }
    }

    fun displayRectToPdf(
        left: Double,
        top: Double,
        right: Double,
        bottom: Double,
        renderedWidth: Double,
        renderedHeight: Double
    ): PdfRect {
        val p1 = displayToPdf(left, top, renderedWidth, renderedHeight)
        val p2 = displayToPdf(right, bottom, renderedWidth, renderedHeight)
        return PdfRect.fromMinMax(
            minX = min(p1.x, p2.x),
            minY = min(p1.y, p2.y),
            maxX = max(p1.x, p2.x),
            maxY = max(p1.y, p2.y)
        )
    }

    fun pdfRectToDisplay(
        pdfRect: PdfRect,
        renderedWidth: Double,
        renderedHeight: Double
    ): PdfRect {
        val r = pdfRect.normalized()
        val c1 = pdfToDisplay(r.minX, r.minY, renderedWidth, renderedHeight)
        val c2 = pdfToDisplay(r.maxX, r.maxY, renderedWidth, renderedHeight)
        return PdfRect.fromMinMax(
            minX = min(c1.x, c2.x),
            minY = min(c1.y, c2.y),
            maxX = max(c1.x, c2.x),
            maxY = max(c1.y, c2.y)
        )
    }

    fun pdfQuadToDisplay(
        quad: PdfQuad,
        renderedWidth: Double,
        renderedHeight: Double
    ): List<PdfPoint> = listOf(
        pdfToDisplay(quad.tl.x, quad.tl.y, renderedWidth, renderedHeight),
        pdfToDisplay(quad.tr.x, quad.tr.y, renderedWidth, renderedHeight),
        pdfToDisplay(quad.br.x, quad.br.y, renderedWidth, renderedHeight),
        pdfToDisplay(quad.bl.x, quad.bl.y, renderedWidth, renderedHeight)
    )

    fun displayDeltaToPdf(
        dx: Double,
        dy: Double,
        renderedWidth: Double,
        renderedHeight: Double
    ): PdfPoint {
        val p0 = displayToPdf(0.0, 0.0, renderedWidth, renderedHeight)
        val p1 = displayToPdf(dx, dy, renderedWidth, renderedHeight)
        return PdfPoint(p1.x - p0.x, p1.y - p0.y)
    }

    /**
     * Points-per-pixel scale factor for stroke widths / font sizes on screen.
     */
    fun displayScale(renderedWidth: Double): Double =
        renderedWidth / max(1e-6, geometry.displayWidthPoints)
}
