package com.binoy.macpdf.data.pdf

import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfRect
import org.junit.Assert.assertEquals
import org.junit.Test

class CoordinateMapperTest {
    private val nonZeroBox = PdfRect(50.0, 100.0, 400.0, 300.0) // bx=50, by=100, bw=400, bh=300

    @Test
    fun concreteCornerMappingsForAllFourRotations() {
        // Rotation 0: display 400x300
        val m0 = PdfPageCoordinateMapper(PdfPageGeometry(0, nonZeroBox, nonZeroBox, 0))
        assertPointEquals(PdfPoint(50.0, 400.0), m0.displayToPdf(0.0, 0.0, 400.0, 300.0))
        assertPointEquals(PdfPoint(450.0, 100.0), m0.displayToPdf(400.0, 300.0, 400.0, 300.0))

        // Rotation 90: display 300x400 -> (0,0) maps to (bx, by) = (50, 100)
        val m90 = PdfPageCoordinateMapper(PdfPageGeometry(0, nonZeroBox, nonZeroBox, 90))
        assertPointEquals(PdfPoint(50.0, 100.0), m90.displayToPdf(0.0, 0.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(50.0, 400.0), m90.displayToPdf(300.0, 0.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(450.0, 100.0), m90.displayToPdf(0.0, 400.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(450.0, 400.0), m90.displayToPdf(300.0, 400.0, 300.0, 400.0))

        // Rotation 180: display 400x300
        val m180 = PdfPageCoordinateMapper(PdfPageGeometry(0, nonZeroBox, nonZeroBox, 180))
        assertPointEquals(PdfPoint(450.0, 100.0), m180.displayToPdf(0.0, 0.0, 400.0, 300.0))
        assertPointEquals(PdfPoint(50.0, 400.0), m180.displayToPdf(400.0, 300.0, 400.0, 300.0))

        // Rotation 270: display 300x400 -> (0,0) maps to (bx+bw, by+bh) = (450, 400)
        val m270 = PdfPageCoordinateMapper(PdfPageGeometry(0, nonZeroBox, nonZeroBox, 270))
        assertPointEquals(PdfPoint(450.0, 400.0), m270.displayToPdf(0.0, 0.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(450.0, 100.0), m270.displayToPdf(300.0, 0.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(50.0, 400.0), m270.displayToPdf(0.0, 400.0, 300.0, 400.0))
        assertPointEquals(PdfPoint(50.0, 100.0), m270.displayToPdf(300.0, 400.0, 300.0, 400.0))
    }

    @Test
    fun roundTripDisplayToPdfAndBackAcrossRotationsAndCropBox() {
        val media = PdfRect(0.0, 0.0, 612.0, 792.0)
        val crop = PdfRect(50.0, 100.0, 400.0, 300.0)
        val samplePdfPoints = listOf(
            PdfPoint(50.0, 100.0),
            PdfPoint(125.5, 210.25),
            PdfPoint(300.0, 250.0),
            PdfPoint(449.5, 399.5)
        )

        for (rot in listOf(0, 90, 180, 270)) {
            val geom = PdfPageGeometry(0, media, crop, rot)
            val mapper = PdfPageCoordinateMapper(geom)
            val rw = geom.displayWidthPoints * 2.0
            val rh = geom.displayHeightPoints * 2.0

            for (pt in samplePdfPoints) {
                val disp = mapper.pdfToDisplay(pt.x, pt.y, rw, rh)
                val back = mapper.displayToPdf(disp.x, disp.y, rw, rh)
                assertEquals("rot=$rot x", pt.x, back.x, 1e-4)
                assertEquals("rot=$rot y", pt.y, back.y, 1e-4)
            }
        }
    }

    private fun assertPointEquals(expected: PdfPoint, actual: PdfPoint) {
        assertEquals(expected.x, actual.x, 1e-4)
        assertEquals(expected.y, actual.y, 1e-4)
    }
}
