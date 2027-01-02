package com.binoy.macpdf.data.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class UpdateCheckerTest {
    @Test
    fun newerVersionCodeReturnsUpdateAvailable() {
        val json = """
            {
              "versionCode": 240,
              "versionName": "2.4.0",
              "apkUrl": "https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF-Android.apk",
              "releaseNotes": "OLED black theme and side rail",
              "unknownFutureField": true
            }
        """.trimIndent()

        val result = UpdateChecker.evaluateManifest(json, currentVersionCode = 230)
        assertTrue(result is UpdateCheckResult.UpdateAvailable)
        val avail = result as UpdateCheckResult.UpdateAvailable
        assertEquals(240, avail.manifest.versionCode)
        assertEquals("2.4.0", avail.manifest.versionName)
        assertTrue(avail.manifest.apkUrl.startsWith("https://"))
    }

    @Test
    fun sameOrOlderVersionCodeReturnsUpToDate() {
        val json = """
            {
              "versionCode": 240,
              "versionName": "2.4.0",
              "apkUrl": "https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF-Android.apk"
            }
        """.trimIndent()

        assertTrue(UpdateChecker.evaluateManifest(json, 240) is UpdateCheckResult.UpToDate)
        assertTrue(UpdateChecker.evaluateManifest(json, 250) is UpdateCheckResult.UpToDate)
    }

    @Test
    fun nonHttpsApkUrlReturnsError() {
        val json = """
            {
              "versionCode": 999,
              "versionName": "9.9.9",
              "apkUrl": "http://example.com/evil.apk"
            }
        """.trimIndent()

        assertTrue(UpdateChecker.evaluateManifest(json, 230) is UpdateCheckResult.Error)
    }

    @Test
    fun malformedJsonReturnsError() {
        assertTrue(UpdateChecker.evaluateManifest("{bad json", 230) is UpdateCheckResult.Error)
    }

    @Test
    fun repoAndroidUpdateManifestIsValid() {
        val candidates = listOf(
            File("../releases/android-update.json"),
            File("../../releases/android-update.json"),
            File("releases/android-update.json")
        )
        val manifestFile = candidates.firstOrNull { it.exists() }
        assertTrue("releases/android-update.json not found", manifestFile != null)
        val text = manifestFile!!.readText()
        val result = UpdateChecker.evaluateManifest(text, currentVersionCode = 230)
        assertTrue("Expected UpdateAvailable from repo manifest, got $result", result is UpdateCheckResult.UpdateAvailable)
    }
}
