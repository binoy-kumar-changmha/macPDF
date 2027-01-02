package com.binoy.macpdf.data.pdf

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.LruCache
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.coroutineContext
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Thread-safe wrapper around Android's [PdfRenderer] enforcing:
 * - Single-open-`Page`-at-a-time mutex synchronization (PdfRenderer throws if two pages are open).
 * - Megabyte-bounded [LruCache] (`maxMemory / 8`, clamped to 16..96 MB).
 * - Base `2.0x` rendering and viewport-clipped tile rendering for zoom `>= 2.5x`.
 */
class PdfRenderEngine : AutoCloseable {
    private val mutex = Mutex()
    private var descriptor: ParcelFileDescriptor? = null
    private var renderer: PdfRenderer? = null
    private var ownedTempFile: File? = null

    val pageCount: Int
        get() = renderer?.pageCount ?: 0

    private val maxCacheBytes: Int =
        (Runtime.getRuntime().maxMemory() / 8L)
            .toInt()
            .coerceIn(16 * 1024 * 1024, 96 * 1024 * 1024)

    private val bitmapCache = object : LruCache<String, Bitmap>(maxCacheBytes) {
        override fun sizeOf(key: String, value: Bitmap): Int =
            max(1, value.allocationByteCount)
    }

    suspend fun open(file: File, deleteFileOnClose: Boolean = false): Int = withContext(Dispatchers.IO) {
        mutex.withLock {
            closeInternal()
            val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            val pdfRenderer = PdfRenderer(pfd)
            descriptor = pfd
            renderer = pdfRenderer
            ownedTempFile = if (deleteFileOnClose) file else null
            pdfRenderer.pageCount
        }
    }

    suspend fun openBytes(bytes: ByteArray, cacheDir: File): Int = withContext(Dispatchers.IO) {
        val temp = File.createTempFile("macpdf_render_", ".pdf", cacheDir)
        temp.writeBytes(bytes)
        open(temp, deleteFileOnClose = true)
    }

    /**
     * Synchronously returns a cached full-page bitmap if already rendered, avoiding any
     * white-frame flicker during fast scrolling or screen rotation.
     */
    fun getCachedPage(
        pageIndex: Int,
        scale: Float = 1.75f,
        maxDimPx: Int = 1920
    ): Bitmap? {
        val cacheKey = "base_${pageIndex}_${(scale * 100).roundToInt()}_$maxDimPx"
        return bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }
    }

    /**
     * Renders a full page bitmap at [scale] (default `2.0f` for crisp phone display),
     * capping longest dimension to [maxDimPx] to prevent OOM on oversized pages.
     */
    suspend fun renderPage(
        pageIndex: Int,
        scale: Float = 2.0f,
        maxDimPx: Int = 2400
    ): Bitmap? = withContext(Dispatchers.IO) {
        coroutineContext.ensureActive()
        val cacheKey = "base_${pageIndex}_${(scale * 100).roundToInt()}_$maxDimPx"
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withContext it }

        mutex.withLock {
            coroutineContext.ensureActive()
            bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withLock it }
            val r = renderer ?: return@withLock null
            if (pageIndex < 0 || pageIndex >= r.pageCount) return@withLock null

            var page: PdfRenderer.Page? = null
            try {
                page = r.openPage(pageIndex)
                val rawW = max(1f, page.width * scale)
                val rawH = max(1f, page.height * scale)
                val clampFactor = min(1f, maxDimPx.toFloat() / max(rawW, rawH))
                val w = max(1, (rawW * clampFactor).roundToInt())
                val h = max(1, (rawH * clampFactor).roundToInt())

                val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                bmp.eraseColor(Color.WHITE)
                page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                bitmapCache.put(cacheKey, bmp)
                bmp
            } catch (_: OutOfMemoryError) {
                bitmapCache.evictAll()
                null
            } finally {
                page?.close()
            }
        }
    }

    /**
     * Renders a viewport-clipped high-zoom tile (`zoom >= 2.5x`) without allocating a huge full-page bitmap.
     * [clipLeftPx], [clipTopPx], [tileWidthPx], [tileHeightPx] are in the coordinate space of a page
     * scaled to [fullWidthPx] x [fullHeightPx].
     */
    suspend fun renderViewportTile(
        pageIndex: Int,
        fullWidthPx: Int,
        fullHeightPx: Int,
        clipLeftPx: Int,
        clipTopPx: Int,
        tileWidthPx: Int,
        tileHeightPx: Int
    ): Bitmap? = withContext(Dispatchers.IO) {
        val safeW = tileWidthPx.coerceIn(1, 2400)
        val safeH = tileHeightPx.coerceIn(1, 2400)
        val cacheKey = "tile_${pageIndex}_${fullWidthPx}x${fullHeightPx}_${clipLeftPx}_${clipTopPx}_${safeW}x${safeH}"
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withContext it }

        mutex.withLock {
            bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withLock it }
            val r = renderer ?: return@withLock null
            if (pageIndex < 0 || pageIndex >= r.pageCount) return@withLock null

            var page: PdfRenderer.Page? = null
            try {
                page = r.openPage(pageIndex)
                val sx = fullWidthPx.toFloat() / max(1, page.width).toFloat()
                val sy = fullHeightPx.toFloat() / max(1, page.height).toFloat()
                val matrix = Matrix().apply {
                    setScale(sx, sy)
                    postTranslate(-clipLeftPx.toFloat(), -clipTopPx.toFloat())
                }
                val bmp = Bitmap.createBitmap(safeW, safeH, Bitmap.Config.ARGB_8888)
                bmp.eraseColor(Color.WHITE)
                val destClip = Rect(0, 0, safeW, safeH)
                page.render(bmp, destClip, matrix, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                bitmapCache.put(cacheKey, bmp)
                bmp
            } catch (_: OutOfMemoryError) {
                bitmapCache.evictAll()
                null
            } finally {
                page?.close()
            }
        }
    }

    suspend fun clearCache() {
        withContext(Dispatchers.IO) {
            mutex.withLock {
                bitmapCache.evictAll()
            }
        }
    }

    suspend fun closeSafely() {
        withContext(Dispatchers.IO) {
            mutex.withLock {
                closeInternal()
            }
        }
    }

    override fun close() {
        runBlocking {
            mutex.withLock {
                closeInternal()
            }
        }
    }

    private fun closeInternal() {
        bitmapCache.evictAll()
        try {
            renderer?.close()
        } catch (_: Exception) {
        } finally {
            renderer = null
        }
        try {
            descriptor?.close()
        } catch (_: Exception) {
        } finally {
            descriptor = null
        }
        ownedTempFile?.let { file ->
            if (file.exists()) {
                file.delete()
            }
        }
        ownedTempFile = null
    }
}
