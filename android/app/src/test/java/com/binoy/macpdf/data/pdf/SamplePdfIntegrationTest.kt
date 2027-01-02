package com.binoy.macpdf.data.pdf

import android.content.Context
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MacPDFSwatches
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.ShapeKind
import com.tom_roush.pdfbox.pdmodel.PDDocument
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SamplePdfIntegrationTest {
    private fun loadSamplePdfBytes(): ByteArray {
        val stream = javaClass.classLoader!!.getResourceAsStream("sample.pdf")
        assertNotNull("sample.pdf must exist in src/test/resources", stream)
        return stream!!.use { it.readBytes() }
    }

    @Test
    fun samplePdfDualLayerRoundTripAndTextQuadExtraction() = runTest {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val sampleBytes = loadSamplePdfBytes()

        val outcome = PdfBoxBridge.loadAndPrepare(sampleBytes, context = context)
        assertTrue(outcome is PdfLoadOutcome.Success)
        val prepared = (outcome as PdfLoadOutcome.Success).document
        assertTrue(prepared.pageGeometries.isNotEmpty())
        assertTrue(ClassicPdfCodec.isClassicXrefPdf(prepared.cleanBaseBytes))

        val wordsPage0 = PdfBoxBridge.extractTextWords(
            pdfBytes = prepared.cleanBaseBytes,
            pageIndex = 0,
            geometry = prepared.pageGeometries[0],
            context = context
        )
        assertTrue("Expected extracted words on page 0 of sample.pdf", wordsPage0.isNotEmpty())

        val targetWord = wordsPage0.firstOrNull {
            it.text.contains("Bayes", ignoreCase = true) ||
                it.text.contains("Theorem", ignoreCase = true)
        } ?: wordsPage0.first()

        val yellow = MacPDFSwatches.all[0].color
        val orange = MacPDFSwatches.all[1].color
        val blue = MacPDFSwatches.all[5].color

        val hl = AnnotationGeometry.createMarkup(
            quads = listOf(targetWord.quad),
            subtype = MarkupSubtype.HIGHLIGHT,
            color = yellow
        ).first()
        val pen = AnnotationGeometry.createInk(
            points = listOf(PdfPoint(90.0, 200.0), PdfPoint(140.0, 230.0), PdfPoint(200.0, 210.0)),
            width = 3.0,
            color = blue
        )!!
        val arrow = AnnotationGeometry.createCurvedArrow(
            points = listOf(PdfPoint(120.0, 300.0), PdfPoint(200.0, 350.0), PdfPoint(280.0, 330.0)),
            width = 3.0,
            color = orange
        )!!
        val box = AnnotationGeometry.createShape(
            kind = ShapeKind.BOX,
            bounds = targetWord.bounds.insetBy(-4.0, -4.0),
            borderWidth = 2.0,
            color = yellow,
            highlightFill = true
        )
        val freeText = AnnotationGeometry.createFreeText(
            text = "Android round-trip note",
            topLeft = PdfPoint(72.0, 420.0),
            fontSize = 15.0,
            color = ColorRgba.BLACK
        )

        val repo = PdfRepository(context)
        val encoded = repo.encodeDualLayer(
            cleanBaseBytes = prepared.cleanBaseBytes,
            annotationsByPage = mapOf(0 to listOf(hl, pen, arrow, box, freeText)),
            includeEditableState = true
        )
        assertNotNull(encoded)
        encoded!!
        assertTrue(PdfRepository.isValidPdfContainer(encoded))

        // Verify PDFBox opens the dual-layer output cleanly with same page count
        PDDocument.load(encoded).use { doc ->
            assertEquals(prepared.pageGeometries.size, doc.numberOfPages)
        }

        // Verify lossless decode
        val decoded = ClassicPdfCodec.decode(encoded)
        assertNotNull(decoded)
        assertEquals(5, decoded!!.annotationsByPage[0]?.size)
        val restoredNote = decoded.annotationsByPage[0]!!.last() as MacPDFAnnotation.FreeText
        assertEquals("Android round-trip note", restoredNote.contents)

        // Verify safe SAF/File write validation blocks invalid bytes without touching existing file
        val outFile = File(context.cacheDir, "safe_write_test.pdf")
        outFile.writeBytes(encoded)
        val badResult = repo.writeValidatedPdfToUri(Uri.fromFile(outFile), "not a pdf".toByteArray())
        assertTrue(badResult.isFailure)
        assertTrue(PdfRepository.isValidPdfContainer(outFile.readBytes()))

        val goodResult = repo.writeValidatedPdfToUri(Uri.fromFile(outFile), encoded)
        assertTrue(goodResult.isSuccess)
        assertFalse(outFile.readBytes().isEmpty())
    }
}
