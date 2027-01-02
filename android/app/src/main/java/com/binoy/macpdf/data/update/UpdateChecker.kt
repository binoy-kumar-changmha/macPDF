package com.binoy.macpdf.data.update

import com.binoy.macpdf.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL

@Serializable
data class AppUpdateManifest(
    val versionCode: Int,
    val versionName: String,
    val apkUrl: String,
    val releaseNotes: String = ""
)

sealed class UpdateCheckResult {
    data class UpdateAvailable(val manifest: AppUpdateManifest) : UpdateCheckResult()
    data object UpToDate : UpdateCheckResult()
    data class Error(val message: String) : UpdateCheckResult()
}

object UpdateChecker {
    const val DEFAULT_MANIFEST_URL =
        "https://raw.githubusercontent.com/binoy-kumar-changmha/macPDF/main/releases/android-update.json"
    private const val TIMEOUT_MS = 6000
    private const val MAX_BODY_BYTES = 64 * 1024

    private val json = Json { ignoreUnknownKeys = true }

    fun evaluateManifest(jsonText: String, currentVersionCode: Int): UpdateCheckResult {
        return try {
            val manifest = json.decodeFromString(AppUpdateManifest.serializer(), jsonText)
            if (manifest.versionName.isBlank() || !manifest.apkUrl.startsWith("https://")) {
                UpdateCheckResult.Error("Invalid update manifest")
            } else if (manifest.versionCode > currentVersionCode) {
                UpdateCheckResult.UpdateAvailable(manifest)
            } else {
                UpdateCheckResult.UpToDate
            }
        } catch (e: Exception) {
            UpdateCheckResult.Error(e.message ?: "Failed to parse update manifest")
        }
    }

    suspend fun checkForUpdate(
        currentVersionCode: Int = BuildConfig.VERSION_CODE,
        manifestUrl: String = DEFAULT_MANIFEST_URL
    ): UpdateCheckResult = withContext(Dispatchers.IO) {
        var connection: HttpURLConnection? = null
        try {
            val url = URL(manifestUrl)
            connection = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = TIMEOUT_MS
                readTimeout = TIMEOUT_MS
                setRequestProperty("Cache-Control", "no-cache")
                setRequestProperty("Accept", "application/json")
            }
            val code = connection.responseCode
            if (code != HttpURLConnection.HTTP_OK) {
                return@withContext UpdateCheckResult.Error("HTTP $code")
            }
            val body = BufferedReader(InputStreamReader(connection.inputStream, Charsets.UTF_8)).use { reader ->
                val sb = StringBuilder()
                val buf = CharArray(1024)
                var total = 0
                while (true) {
                    val read = reader.read(buf)
                    if (read <= 0) break
                    total += read
                    if (total > MAX_BODY_BYTES) {
                        return@withContext UpdateCheckResult.Error("Manifest too large")
                    }
                    sb.append(buf, 0, read)
                }
                sb.toString()
            }
            evaluateManifest(body, currentVersionCode)
        } catch (e: Exception) {
            UpdateCheckResult.Error(e.message ?: "Network error")
        } finally {
            connection?.disconnect()
        }
    }
}
