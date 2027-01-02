package com.binoy.macpdf

import android.graphics.Color
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.binoy.macpdf.data.pdf.PdfRenderEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PdfRendererInstrumentationTest {
    @Test
    fun rendersBundledSamplePdfPageZero() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val bytes = context.resources.openRawResource(R.raw.sample).use { it.readBytes() }
        assertTrue(bytes.isNotEmpty())

        PdfRenderEngine().use { engine ->
            val pageCount = engine.openBytes(bytes, context.cacheDir)
            assertTrue("Expected at least 1 page in sample.pdf", pageCount >= 1)

            val bitmap = engine.renderPage(pageIndex = 0, scale = 1.5f)
            assertNotNull("Expected rendered page 0 bitmap", bitmap)
            bitmap!!
            assertTrue(bitmap.width > 100 && bitmap.height > 100)

            var hasNonWhitePixel = false
            val stepX = (bitmap.width / 40).coerceAtLeast(1)
            val stepY = (bitmap.height / 40).coerceAtLeast(1)
            loop@ for (y in 0 until bitmap.height step stepY) {
                for (x in 0 until bitmap.width step stepX) {
                    if (bitmap.getPixel(x, y) != Color.WHITE) {
                        hasNonWhitePixel = true
                        break@loop
                    }
                }
            }
            assertTrue("Sample PDF page 0 should render visible content", hasNonWhitePixel)
        }
    }
}
