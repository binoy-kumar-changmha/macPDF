package com.binoy.macpdf.data.pdf

import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MacPDFSwatches
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ShapeKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MacPDFStateJsonTest {
    @Test
    fun roundTripAllSevenManagedAnnotationTypes() {
        val yellow = MacPDFSwatches.all[0].color
        val red = MacPDFSwatches.all[2].color
        val blue = MacPDFSwatches.all[5].color
        val pink = MacPDFSwatches.all[3].color

        val hl = AnnotationGeometry.createMarkup(
            quads = listOf(PdfQuad.fromRect(PdfRect(72.0, 700.0, 120.0, 14.0))),
            subtype = MarkupSubtype.HIGHLIGHT,
            color = yellow
        ).first()
        val ul = AnnotationGeometry.createMarkup(
            quads = listOf(PdfQuad.fromRect(PdfRect(72.0, 680.0, 100.0, 12.0))),
            subtype = MarkupSubtype.UNDERLINE,
            color = red
        ).first()
        val st = AnnotationGeometry.createMarkup(
            quads = listOf(PdfQuad.fromRect(PdfRect(72.0, 660.0, 90.0, 12.0))),
            subtype = MarkupSubtype.STRIKEOUT,
            color = red
        ).first()
        val pen = AnnotationGeometry.createInk(
            points = listOf(PdfPoint(80.0, 500.0), PdfPoint(120.0, 520.0), PdfPoint(160.0, 505.0)),
            width = 3.0,
            color = blue,
            isMarker = false
        )!!
        val marker = AnnotationGeometry.createInk(
            points = listOf(PdfPoint(80.0, 460.0), PdfPoint(180.0, 460.0)),
            width = 16.0,
            color = yellow,
            isMarker = true
        )!!
        val arrow = AnnotationGeometry.createCurvedArrow(
            points = listOf(PdfPoint(90.0, 400.0), PdfPoint(150.0, 430.0), PdfPoint(220.0, 410.0)),
            width = 3.0,
            color = MacPDFSwatches.all[1].color
        )!!
        val box = AnnotationGeometry.createShape(
            kind = ShapeKind.BOX,
            bounds = PdfRect(100.0, 300.0, 120.0, 60.0),
            borderWidth = 2.0,
            color = yellow,
            highlightFill = true
        )
        val circle = AnnotationGeometry.createShape(
            kind = ShapeKind.CIRCLE,
            bounds = PdfRect(250.0, 300.0, 80.0, 80.0),
            borderWidth = 3.0,
            color = pink,
            highlightFill = false
        )
        val freeText = AnnotationGeometry.createFreeText(
            text = "Line 1\nLine 2 centered",
            topLeft = PdfPoint(72.0, 260.0),
            fontSize = 18.0,
            color = red,
            alignment = 1
        )

        val originals = listOf(hl, ul, st, pen, marker, arrow, box, circle, freeText)
        val jsonBytes = MacPDFStateJson.encodePageState(originals)
        assertNotNull(jsonBytes)

        val jsonStr = jsonBytes!!.toString(Charsets.UTF_8)
        assertTrue(jsonStr.contains("\"version\":1"))
        assertTrue(jsonStr.contains("\"color\":[0.0,0.0,0.0,0.0]"))
        assertTrue(jsonStr.contains("\"alignment\":1"))

        val decoded = MacPDFStateJson.decodePageState(jsonBytes)
        assertNotNull(decoded)
        assertEquals(originals.size, decoded!!.size)

        val dFreeText = decoded.last() as MacPDFAnnotation.FreeText
        assertEquals("Line 1\nLine 2 centered", dFreeText.contents)
        assertEquals(18.0, dFreeText.fontSize, 1e-6)
        assertEquals(1, dFreeText.alignment)
        assertEquals(red.r, dFreeText.fontColor.r, 1e-6)
        assertEquals(red.g, dFreeText.fontColor.g, 1e-6)
        assertEquals(red.b, dFreeText.fontColor.b, 1e-6)

        val dArrow = decoded[5] as MacPDFAnnotation.Ink
        assertTrue(dArrow.isArrow)
        assertEquals(2, dArrow.paths.size)
        assertEquals(3, dArrow.paths[1].size)
    }
}
