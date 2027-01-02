package com.binoy.macpdf.data.pdf

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

@Serializable
data class RecentPdfEntry(
    val uriString: String,
    val displayName: String,
    val pageCount: Int,
    val lastOpenedEpochMs: Long
)

class PdfRepository(private val context: Context) {
    private val prefs = context.getSharedPreferences("macpdf_recent_docs", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    private val nonWinAnsiRenderer: NonWinAnsiTextRenderer by lazy {
        PdfBoxBridge.createNonWinAnsiRenderer(context)
    }

    suspend fun readBytesFromUri(uri: Uri): ByteArray = withContext(Dispatchers.IO) {
        context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IOException("Unable to open input stream for URI: $uri")
    }

    fun resolveDisplayName(uri: Uri): String {
        if (uri.scheme == "file") {
            return uri.lastPathSegment ?: "Document.pdf"
        }
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = c.getString(idx)
                    if (!name.isNullOrBlank()) return name
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "Document.pdf"
    }

    fun takePersistablePermission(uri: Uri) {
        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            context.contentResolver.takePersistableUriPermission(uri, flags)
        } catch (_: SecurityException) {
            try {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: SecurityException) {
            }
        }
    }

    suspend fun openDocument(uri: Uri, password: String? = null): PdfLoadOutcome = withContext(Dispatchers.IO) {
        try {
            val bytes = readBytesFromUri(uri)
            PdfBoxBridge.loadAndPrepare(bytes, password = password, context = context)
        } catch (e: Exception) {
            PdfLoadOutcome.Error("Failed to read PDF: ${e.message}", e)
        }
    }

    fun encodeDualLayer(
        cleanBaseBytes: ByteArray,
        annotationsByPage: Map<Int, List<MacPDFAnnotation>>,
        includeEditableState: Boolean = true
    ): ByteArray? = ClassicPdfCodec.encode(
        cleanBaseBytes = cleanBaseBytes,
        annotationsByPage = annotationsByPage,
        includeEditableState = includeEditableState,
        nonWinAnsiTextRenderer = nonWinAnsiRenderer
    )

    /**
     * Safely validates [bytes] in a temporary file (`%PDF-...%%EOF`) *before* opening or
     * truncating the target SAF [uri], using `"wt"` with `"w"` and stream fallbacks for DocumentProviders.
     */
    suspend fun writeValidatedPdfToUri(uri: Uri, bytes: ByteArray): Result<Unit> = withContext(Dispatchers.IO) {
        var tempFile: File? = null
        try {
            if (!isValidPdfContainer(bytes)) {
                return@withContext Result.failure(
                    IllegalStateException("Encoded PDF failed %PDF-...%%EOF validation; target URI untouched.")
                )
            }

            tempFile = File.createTempFile("macpdf_save_verify_", ".pdf", context.cacheDir)
            FileOutputStream(tempFile).use { fos ->
                fos.write(bytes)
                fos.fd.sync()
            }

            val written = tempFile.readBytes()
            if (written.size != bytes.size || !isValidPdfContainer(written)) {
                return@withContext Result.failure(
                    IOException("Temp-file verification failed prior to SAF write.")
                )
            }

            writeBytesSafely(uri, written)
            Result.success(Unit)
        } catch (e: Exception) {
            Result.failure(e)
        } finally {
            tempFile?.delete()
        }
    }

    private fun writeBytesSafely(uri: Uri, bytes: ByteArray) {
        if (uri.scheme == "file") {
            val target = File(requireNotNull(uri.path) { "Missing file path" })
            FileOutputStream(target, false).use { fos ->
                fos.write(bytes)
                fos.fd.sync()
            }
            return
        }

        // Try ParcelFileDescriptor with "wt" first, then "w" fallback, then OutputStream fallback
        val pfdModes = listOf("wt", "w")
        for (mode in pfdModes) {
            try {
                val pfd = context.contentResolver.openFileDescriptor(uri, mode)
                if (pfd != null) {
                    pfd.use { descriptor ->
                        FileOutputStream(descriptor.fileDescriptor).use { fos ->
                            if (mode == "w") {
                                fos.channel.truncate(0)
                            }
                            fos.write(bytes)
                            fos.flush()
                            try {
                                descriptor.fileDescriptor.sync()
                            } catch (_: Exception) {
                            }
                        }
                    }
                    return
                }
            } catch (_: Exception) {
                // try next mode / stream
            }
        }

        val osModes = listOf("wt", "w")
        for (mode in osModes) {
            try {
                val os = context.contentResolver.openOutputStream(uri, mode)
                if (os != null) {
                    os.use {
                        it.write(bytes)
                        it.flush()
                    }
                    return
                }
            } catch (_: Exception) {
            }
        }

        val os = context.contentResolver.openOutputStream(uri)
            ?: throw IOException("Unable to open output stream for URI: $uri")
        os.use {
            it.write(bytes)
            it.flush()
        }
    }

    fun getRecentDocuments(): List<RecentPdfEntry> {
        val raw = prefs.getString("recent_list", null) ?: return emptyList()
        return try {
            json.decodeFromString(ListSerializer(RecentPdfEntry.serializer()), raw)
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun recordRecentDocument(entry: RecentPdfEntry) {
        val current = getRecentDocuments().filterNot { it.uriString == entry.uriString }.toMutableList()
        current.add(0, entry)
        val trimmed = current.take(20)
        prefs.edit()
            .putString("recent_list", json.encodeToString(ListSerializer(RecentPdfEntry.serializer()), trimmed))
            .apply()
    }

    fun removeRecentDocument(uriString: String) {
        val next = getRecentDocuments().filterNot { it.uriString == uriString }
        prefs.edit()
            .putString("recent_list", json.encodeToString(ListSerializer(RecentPdfEntry.serializer()), next))
            .apply()
    }

    companion object {
        fun isValidPdfContainer(bytes: ByteArray): Boolean {
            if (bytes.size < 32) return false
            if (bytes[0] != '%'.code.toByte() ||
                bytes[1] != 'P'.code.toByte() ||
                bytes[2] != 'D'.code.toByte() ||
                bytes[3] != 'F'.code.toByte() ||
                bytes[4] != '-'.code.toByte()
            ) {
                return false
            }
            val tailStart = (bytes.size - 1024).coerceAtLeast(0)
            val tail = String(bytes, tailStart, bytes.size - tailStart, Charsets.ISO_8859_1)
            return tail.contains("%%EOF") && tail.contains("startxref")
        }
    }
}
