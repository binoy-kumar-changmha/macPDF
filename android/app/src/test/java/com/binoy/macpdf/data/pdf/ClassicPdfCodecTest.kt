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
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.common.PDRectangle
import com.tom_roush.pdfbox.pdmodel.interactive.annotation.PDAnnotationLink
import com.tom_roush.pdfbox.pdmodel.interactive.annotation.PDAnnotationSquareCircle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream

class ClassicPdfCodecTest {
    private fun buildSyntheticMultiPageClassicPdf(): ByteArray {
        val objects = linkedMapOf<Int, String>()
        objects[1] = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
        // Shared /Resources on /Pages (with indirect /XObject on page 1)
        objects[2] = "2 0 obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources 5 0 R >>\nendobj\n"
        // Page 1: indirect /Contents array [6 0 R], indirect /Resources 5 0 R, unmanaged /Link 7 0 R
        objects[3] = "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 8 0 R /Annots [7 0 R] >>\nendobj\n"
        // Page 2: non-zero MediaBox, Rotate 90, NO /Contents at all!
        objects[4] = "4 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [50 100 450 400] /Rotate 90 >>\nendobj\n"
        objects[5] = "5 0 obj\n<< /Font << /F0 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> /XObject 9 0 R >>\nendobj\n"
        val p1Stream = "BT /F0 14 Tf 72 720 Td (Hello MacPDF) Tj ET"
        objects[6] = "6 0 obj\n<< /Length ${p1Stream.length} >>\nstream\n$p1Stream\nendstream\nendobj\n"
        objects[7] = "7 0 obj\n<< /Type /Annot /Subtype /Link /Rect [72 700 180 735] >>\nendobj\n"
        objects[8] = "8 0 obj\n[ 6 0 R ]\nendobj\n"
        objects[9] = "9 0 obj\n<< >>\nendobj\n"

        val out = ByteArrayOutputStream()
        out.write("%PDF-1.4\n".toByteArray(Charsets.US_ASCII))
        val offsets = IntArray(10)
        for (i in 1..9) {
            offsets[i] = out.size()
            out.write(objects[i]!!.toByteArray(Charsets.US_ASCII))
        }
        val xrefOffset = out.size()
        out.write("xref\n0 10\n0000000000 65535 f \n".toByteArray(Charsets.US_ASCII))
        for (i in 1..9) {
            out.write(String.format("%010d 00000 n \n", offsets[i]).toByteArray(Charsets.US_ASCII))
        }
        out.write("trailer\n<< /Size 10 /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    @Test
    fun encodeAndDecodeAllAnnotationTypesWithIndirectContentsAndSharedResources() {
        val base = buildSyntheticMultiPageClassicPdf()
        assertTrue(ClassicPdfCodec.isClassicXrefPdf(base))

        val yellow = MacPDFSwatches.all[0].color
        val red = MacPDFSwatches.all[2].color
        val blue = MacPDFSwatches.all[5].color

        val page0Anns = listOf(
            AnnotationGeometry.createMarkup(
                listOf(PdfQuad.fromRect(PdfRect(72.0, 716.0, 95.0, 16.0))),
                MarkupSubtype.HIGHLIGHT,
                yellow
            ).first(),
            AnnotationGeometry.createMarkup(
                listOf(PdfQuad.fromRect(PdfRect(72.0, 690.0, 90.0, 14.0))),
                MarkupSubtype.UNDERLINE,
                red
            ).first(),
            AnnotationGeometry.createMarkup(
                listOf(PdfQuad.fromRect(PdfRect(72.0, 670.0, 90.0, 14.0))),
                MarkupSubtype.STRIKEOUT,
                red
            ).first(),
            AnnotationGeometry.createInk(
                listOf(PdfPoint(100.0, 600.0), PdfPoint(150.0, 620.0), PdfPoint(200.0, 605.0)),
                width = 3.0,
                color = blue,
                isMarker = false
            )!!,
            AnnotationGeometry.createInk(
                listOf(PdfPoint(100.0, 560.0), PdfPoint(220.0, 560.0)),
                width = 16.0,
                color = yellow,
                isMarker = true
            )!!,
            AnnotationGeometry.createCurvedArrow(
                listOf(PdfPoint(100.0, 500.0), PdfPoint(180.0, 530.0), PdfPoint(260.0, 510.0)),
                width = 3.0,
                color = MacPDFSwatches.all[1].color
            )!!,
            AnnotationGeometry.createShape(
                ShapeKind.BOX,
                PdfRect(100.0, 400.0, 120.0, 50.0),
                borderWidth = 2.0,
                color = yellow,
                highlightFill = true
            ),
            AnnotationGeometry.createShape(
                ShapeKind.CIRCLE,
                PdfRect(260.0, 400.0, 70.0, 70.0),
                borderWidth = 2.5,
                color = MacPDFSwatches.all[3].color,
                highlightFill = false
            ),
            AnnotationGeometry.createFreeText(
                text = "Café — naïve €10",
                topLeft = PdfPoint(72.0, 350.0),
                fontSize = 16.0,
                color = ColorRgba.BLACK
            )
        )

        val page1Anns = listOf(
            AnnotationGeometry.createFreeText(
                text = "α + β → 中",
                topLeft = PdfPoint(100.0, 300.0),
                fontSize = 16.0,
                color = red
            )
        )

        val encoded = ClassicPdfCodec.encode(
            cleanBaseBytes = base,
            annotationsByPage = mapOf(0 to page0Anns, 1 to page1Anns),
            includeEditableState = true
        )
        assertNotNull(encoded)
        encoded!!

        val encodedPdf = ClassicPdfCodec.parseClassicPdf(encoded)
        assertNotNull(encodedPdf)

        // Verify /MacPDFOv stream properties: BBox = MediaBox, NO /Group, /BM /Multiply present
        val ovObj = encodedPdf!!.objects.values.firstOrNull { obj ->
            obj.rawBytes.toString(Charsets.ISO_8859_1).contains("/MacPDFOverlay true")
        }
        assertNotNull(ovObj)
        val ovHeader = ovObj!!.rawBytes.toString(Charsets.ISO_8859_1)
        assertTrue(ovHeader.contains("/BBox [0.0000 0.0000 612.0000 792.0000]"))
        assertFalse(ovHeader.contains("/Group"))

        // Page 2 /MacPDFOv must have non-zero BBox [50 100 450 400]
        val allOvHeaders = encodedPdf.objects.values
            .map { it.rawBytes.toString(Charsets.ISO_8859_1) }
            .filter { it.contains("/MacPDFOverlay true") }
        assertEquals(2, allOvHeaders.size)
        assertTrue(allOvHeaders.any { it.contains("/BBox [50.0000 100.0000 450.0000 400.0000]") })

        // Verify non-WinAnsi Unicode never wrote raw UTF-8 into a /WinAnsiEncoding stream
        for (obj in encodedPdf.objects.values) {
            val s = obj.rawBytes.toString(Charsets.UTF_8)
            if (s.contains("/WinAnsiEncoding") && s.contains("Tj")) {
                assertFalse("Raw UTF-8 must never appear with /WinAnsiEncoding", s.contains("α"))
                assertFalse("Raw UTF-8 must never appear with /WinAnsiEncoding", s.contains("中"))
            }
        }

        // Verify unmanaged /Link is still intact and zero managed /Annots exist
        PDDocument.load(encoded).use { doc ->
            assertEquals(2, doc.numberOfPages)
            val p0Annots = doc.getPage(0).annotations
            assertEquals(1, p0Annots.size)
            assertEquals("Link", p0Annots[0].subtype)
        }

        // Decode back and verify lossless restoration + cleanBase stripping
        val decoded = ClassicPdfCodec.decode(encoded)
        assertNotNull(decoded)
        decoded!!
        assertEquals(9, decoded.annotationsByPage[0]?.size)
        assertEquals(1, decoded.annotationsByPage[1]?.size)
        assertFalse(ClassicPdfCodec.hasMacPdfState(decoded.cleanBaseBytes))
        val cleanText = decoded.cleanBaseBytes.toString(Charsets.ISO_8859_1)
        assertFalse(cleanText.contains("/MacPDFOv"))
        assertFalse(cleanText.contains("/MacPDFWrapper"))

        // Flattened export omits /MacPDFState while keeping /MacPDFOv
        val flattened = ClassicPdfCodec.encode(
            cleanBaseBytes = decoded.cleanBaseBytes,
            annotationsByPage = decoded.annotationsByPage,
            includeEditableState = false
        )!!
        assertFalse(ClassicPdfCodec.hasMacPdfState(flattened))
        assertTrue(flattened.toString(Charsets.ISO_8859_1).contains("/MacPDFOverlay true"))
        assertNull(ClassicPdfCodec.decode(flattened))
    }

    @Test
    fun pdfBoxBridgeNormalizesXRefStreamAndImportsExistingManagedAnnots() {
        // Create a PDF 1.5 XRefStream PDF with one managed Square annotation and one unmanaged Link
        val rawBytes = PDDocument().use { doc ->
            val page = PDPage(PDRectangle.LETTER)
            doc.addPage(page)
            PDPageContentStream(doc, page).use { cs ->
                cs.addRect(72f, 700f, 100f, 16f)
                cs.fill()
            }

            val sq = PDAnnotationSquareCircle(PDAnnotationSquareCircle.SUB_TYPE_SQUARE).apply {
                rectangle = PDRectangle(70f, 690f, 120f, 30f)
            }
            val link = PDAnnotationLink().apply {
                rectangle = PDRectangle(70f, 650f, 80f, 20f)
            }
            page.setAnnotations(listOf(sq, link))

            doc.document.setIsXRefStream(true)
            val out = ByteArrayOutputStream()
            doc.save(out)
            out.toByteArray()
        }

        // Confirm rawBytes is NOT classic xref initially
        assertFalse(ClassicPdfCodec.isClassicXrefPdf(rawBytes))

        val outcome = PdfBoxBridge.loadAndPrepare(rawBytes)
        assertTrue(outcome is PdfLoadOutcome.Success)
        val prepared = (outcome as PdfLoadOutcome.Success).document

        // cleanBaseBytes MUST now be classic xref, have 1 imported managed Square, and keep only Link in /Annots
        assertTrue(ClassicPdfCodec.isClassicXrefPdf(prepared.cleanBaseBytes))
        assertEquals(1, prepared.annotationsByPage[0]?.size)
        assertTrue(prepared.annotationsByPage[0]?.first() is MacPDFAnnotation.Shape)

        PDDocument.load(prepared.cleanBaseBytes).use { cleanDoc ->
            val remaining = cleanDoc.getPage(0).annotations
            assertEquals(1, remaining.size)
            assertEquals("Link", remaining[0].subtype)
        }
    }

    @Test
    fun parseClassicPdfSkipsUnallocatedZeroOffsetInUseXrefEntries() {
        val objs = linkedMapOf(
            1 to "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
            2 to "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
            3 to "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>\nendobj\n"
        )
        val out = ByteArrayOutputStream()
        out.write("%PDF-1.4\n".toByteArray(Charsets.US_ASCII))
        val offsets = IntArray(5)
        for (i in 1..3) {
            offsets[i] = out.size()
            out.write(objs[i]!!.toByteArray(Charsets.US_ASCII))
        }
        val xrefOffset = out.size()
        // Object 4 has `0000000000 00000 n` (emitted by Quartz CGContext for unallocated slots)
        out.write("xref\n0 5\n0000000000 65535 f \n".toByteArray(Charsets.US_ASCII))
        for (i in 1..3) {
            out.write(String.format("%010d 00000 n \n", offsets[i]).toByteArray(Charsets.US_ASCII))
        }
        out.write("0000000000 00000 n \n".toByteArray(Charsets.US_ASCII))
        out.write("trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n".toByteArray(Charsets.US_ASCII))

        val bytes = out.toByteArray()
        val parsed = ClassicPdfCodec.parseClassicPdf(bytes)
        assertNotNull("PDF with 0000000000 00000 n xref entry must parse cleanly", parsed)
        assertNull(parsed!!.objects[4])
        assertEquals(1, ClassicPdfCodec.collectLeafPages(parsed).size)

        val note = AnnotationGeometry.createFreeText(
            text = "Quartz parity",
            topLeft = PdfPoint(72.0, 700.0),
            fontSize = 14.0,
            color = ColorRgba.BLACK
        )
        val encoded = ClassicPdfCodec.encode(bytes, mapOf(0 to listOf(note)), includeEditableState = true)
        assertNotNull(encoded)
        val decoded = ClassicPdfCodec.decode(encoded!!)
        assertNotNull(decoded)
        assertEquals(1, decoded!!.annotationsByPage[0]?.size)
    }

    @Test
    fun nonWinAnsiRendererSupportsIndirectResourcesAndIndirectFontDicts() {
        val base = buildSyntheticMultiPageClassicPdf()

        val indirectSnippetRenderer = NonWinAnsiTextRenderer { _, _ ->
            // Build a 1-page classic PDF where /Resources -> 4 0 R -> /Font 5 0 R -> /TT1 6 0 R
            val objs = linkedMapOf(
                1 to "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
                2 to "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
                3 to "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources 4 0 R /Contents 7 0 R >>\nendobj\n",
                4 to "4 0 obj\n<< /Font 5 0 R >>\nendobj\n",
                5 to "5 0 obj\n<< /TT1 6 0 R >>\nendobj\n",
                6 to "6 0 obj\n<< /Type /Font /Subtype /Type0 /BaseFont /TestCJKFont /Encoding /Identity-H >>\nendobj\n",
                7 to "7 0 obj\n<< /Length 42 >>\nstream\nBT /TT1 16 Tf 72 300 Td <00410042> Tj ET\nendstream\nendobj\n"
            )
            val out = ByteArrayOutputStream()
            out.write("%PDF-1.4\n".toByteArray(Charsets.US_ASCII))
            val offsets = IntArray(8)
            for (i in 1..7) {
                offsets[i] = out.size()
                out.write(objs[i]!!.toByteArray(Charsets.US_ASCII))
            }
            val xrefOffset = out.size()
            out.write("xref\n0 8\n0000000000 65535 f \n".toByteArray(Charsets.US_ASCII))
            for (i in 1..7) {
                out.write(String.format("%010d 00000 n \n", offsets[i]).toByteArray(Charsets.US_ASCII))
            }
            out.write("trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n".toByteArray(Charsets.US_ASCII))
            out.toByteArray()
        }

        val unicodeNote = AnnotationGeometry.createFreeText(
            text = "日本語 α+β",
            topLeft = PdfPoint(72.0, 320.0),
            fontSize = 16.0,
            color = ColorRgba.BLACK
        )
        val encoded = ClassicPdfCodec.encode(
            cleanBaseBytes = base,
            annotationsByPage = mapOf(0 to listOf(unicodeNote)),
            includeEditableState = true,
            nonWinAnsiTextRenderer = indirectSnippetRenderer
        )
        assertNotNull(encoded)

        val parsed = ClassicPdfCodec.parseClassicPdf(encoded!!)!!
        val ovObj = parsed.objects.values.firstOrNull {
            it.rawBytes.toString(Charsets.ISO_8859_1).contains("/MacPDFOverlay true")
        }
        assertNotNull(ovObj)
        val ovDictStr = ovObj!!.rawBytes.toString(Charsets.ISO_8859_1)
        assertTrue("Overlay /Resources /Font must contain remapped /FU1", ovDictStr.contains("/FU1 "))

        // Verify the remapped font ref points to a valid remapped /TestCJKFont object in destination objects
        val fu1Match = Regex("/FU1\\s+(\\d+)\\s+0\\s+R").find(ovDictStr)
        assertNotNull(fu1Match)
        val fontObjNum = fu1Match!!.groupValues[1].toInt()
        val fontObj = parsed.objects[fontObjNum]
        assertNotNull("Remapped font object $fontObjNum must exist in output PDF", fontObj)
        assertTrue(fontObj!!.rawBytes.toString(Charsets.ISO_8859_1).contains("/BaseFont /TestCJKFont"))

        // Verify the decoded overlay stream renamed /TT1 -> /FU1
        val ovStreamStr = ClassicPdfCodec.extractDecodedStreamBytes(ovObj.rawBytes, parsed.objects)!!
            .toString(Charsets.ISO_8859_1)
        assertTrue("Overlay stream must use renamed font /FU1", ovStreamStr.contains("/FU1 16 Tf"))
        assertFalse("Original snippet font key /TT1 must not remain in overlay stream", ovStreamStr.contains("/TT1 "))
    }
}
