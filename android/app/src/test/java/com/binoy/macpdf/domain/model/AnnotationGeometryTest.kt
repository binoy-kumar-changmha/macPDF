package com.binoy.macpdf.domain.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnnotationGeometryTest {
    @Test
    fun luminanceAndOpacityMatchSwiftThresholds() {
        val yellow = MacPDFSwatches.all[0].color // (1.0, 0.88, 0.15) -> lum ~ 0.853 >= 0.65
        val orange = MacPDFSwatches.all[1].color // (1.0, 0.55, 0.00) -> lum ~ 0.606 in [0.42, 0.65)
        val cyan = MacPDFSwatches.all[6].color   // (0.12, 0.72, 0.88) -> lum ~ 0.604
        val blue = MacPDFSwatches.all[5].color   // (0.10, 0.48, 0.96) -> lum ~ 0.434
        val brown = MacPDFSwatches.all[8].color  // (0.55, 0.35, 0.20) -> lum ~ 0.381 in [0.22, 0.42)
        val black = MacPDFSwatches.all[9].color  // (0.08, 0.08, 0.08) -> lum 0.08 < 0.22

        assertEquals(0.58, AnnotationGeometry.highlightOpacity(yellow), 1e-6)
        assertEquals(0.46, AnnotationGeometry.highlightOpacity(orange), 1e-6)
        assertEquals(0.46, AnnotationGeometry.highlightOpacity(cyan), 1e-6)
        assertEquals(0.46, AnnotationGeometry.highlightOpacity(blue), 1e-6)
        assertEquals(0.38, AnnotationGeometry.highlightOpacity(brown), 1e-6)
        assertEquals(0.30, AnnotationGeometry.highlightOpacity(black), 1e-6)

        assertEquals(0.50, AnnotationGeometry.markerOpacity(yellow), 1e-6)
        assertEquals(0.42, AnnotationGeometry.markerOpacity(orange), 1e-6)
        assertEquals(0.34, AnnotationGeometry.markerOpacity(brown), 1e-6)
        assertEquals(0.26, AnnotationGeometry.markerOpacity(black), 1e-6)

        assertEquals(0.54, AnnotationGeometry.shapeHighlightOpacity(yellow), 1e-6)
        assertEquals(0.42, AnnotationGeometry.shapeHighlightOpacity(orange), 1e-6)
        assertEquals(0.34, AnnotationGeometry.shapeHighlightOpacity(brown), 1e-6)
        assertEquals(0.26, AnnotationGeometry.shapeHighlightOpacity(black), 1e-6)
    }

    @Test
    fun curvedArrowProducesShaftAndThreePointTriangleHead() {
        val raw = (0..12).map { i ->
            PdfPoint(100.0 + i * 10.0, 200.0 + kotlin.math.sin(i * 0.4) * 20.0)
        }
        val arrow = AnnotationGeometry.createCurvedArrow(raw, width = 3.0, color = MacPDFSwatches.all[1].color)
        assertNotNull(arrow)
        arrow!!
        assertTrue(arrow.isArrow)
        assertEquals(2, arrow.paths.size)
        assertTrue(arrow.paths[0].size >= 2)
        assertEquals(3, arrow.paths[1].size)
        assertTrue(AnnotationGeometry.hitTest(arrow, arrow.paths[0].first(), radius = 6.0))
    }

    @Test
    fun partialEraseInkSplitsStrokeAndPreservesMarkerTag() {
        val pts = (0..100).map { i -> PdfPoint(10.0 + i * 2.0, 100.0) }
        val marker = AnnotationGeometry.createInk(pts, width = 12.0, color = ColorRgba.YELLOW, isMarker = true)!!
        assertTrue(marker.isMarker)

        val outside = AnnotationGeometry.partialEraseInk(marker, PdfPoint(110.0, 300.0), radius = 10.0)
        assertFalse(outside.changed)

        val middleCut = AnnotationGeometry.partialEraseInk(marker, PdfPoint(110.0, 100.0), radius = 20.0)
        assertTrue(middleCut.changed)
        assertEquals(2, middleCut.replacements.size)
        assertTrue(middleCut.replacements.all { it.isMarker })
        assertTrue(middleCut.replacements[0].paths[0].last().x < 95.0)
        assertTrue(middleCut.replacements[1].paths[0].first().x > 125.0)
    }

    @Test
    fun segmentIntersectsRectAndMoveAnnotation() {
        val rect = PdfRect(100.0, 100.0, 50.0, 50.0)
        assertTrue(AnnotationGeometry.segmentIntersectsRect(PdfPoint(50.0, 125.0), PdfPoint(200.0, 125.0), rect))
        assertFalse(AnnotationGeometry.segmentIntersectsRect(PdfPoint(50.0, 200.0), PdfPoint(200.0, 200.0), rect))

        val ink = AnnotationGeometry.createInkRaw(
            listOf(PdfPoint(110.0, 110.0), PdfPoint(140.0, 140.0)),
            width = 3.0,
            color = ColorRgba.BLACK
        )!!
        assertTrue(AnnotationGeometry.intersects(ink, rect))
        val moved = AnnotationGeometry.moveAnnotation(ink, 200.0, 200.0) as MacPDFAnnotation.Ink
        assertFalse(AnnotationGeometry.intersects(moved, rect))
        assertEquals(310.0, moved.paths[0][0].x, 1e-6)
        assertEquals(310.0, moved.paths[0][0].y, 1e-6)
    }

    @Test
    fun undoRedoManagerRestoresAcrossActions() {
        val mgr = UndoRedoManager()
        val box = AnnotationGeometry.createShape(
            ShapeKind.BOX,
            PdfRect(20.0, 20.0, 80.0, 40.0),
            borderWidth = 2.0,
            color = ColorRgba.YELLOW,
            highlightFill = true
        )
        val moved = AnnotationGeometry.moveAnnotation(box, 10.0, 15.0)

        var state: Map<Int, List<MacPDFAnnotation>> = mapOf(0 to listOf(box))
        mgr.record(AnnotationAction.Add(0, listOf(box)))
        state = mapOf(0 to listOf(moved))
        mgr.record(AnnotationAction.Update(0, listOf(box), listOf(moved)))

        val afterUndoMove = mgr.undo(state)!!
        state = afterUndoMove.first
        assertEquals(20.0, state[0]!!.first().bounds.minX, 1e-6)

        val afterUndoAdd = mgr.undo(state)!!
        state = afterUndoAdd.first
        assertTrue(state[0].isNullOrEmpty())

        val afterRedoAdd = mgr.redo(state)!!
        state = afterRedoAdd.first
        assertEquals(1, state[0]?.size)

        val afterRedoMove = mgr.redo(state)!!
        state = afterRedoMove.first
        assertEquals(30.0, state[0]!!.first().bounds.minX, 1e-6)
    }
}
