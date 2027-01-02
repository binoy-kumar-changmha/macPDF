package com.binoy.macpdf

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalView
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.binoy.macpdf.data.update.UpdateNotificationHelper
import com.binoy.macpdf.domain.model.ReadingTheme
import com.binoy.macpdf.ui.components.HomeRecentScreen
import com.binoy.macpdf.ui.reader.PasswordPromptDialog
import com.binoy.macpdf.ui.reader.PdfReaderScreen
import com.binoy.macpdf.ui.reader.ReaderViewModel
import com.binoy.macpdf.ui.theme.GoldenGateTheme

class MainActivity : ComponentActivity() {
    private val viewModel: ReaderViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT)
        )
        handleIncomingIntent(intent)

        setContent {
            val uiState by viewModel.uiState.collectAsState()
            val darkTheme = when {
                uiState.activeDocument != null -> uiState.readingTheme == ReadingTheme.DARK
                else -> true
            }

            val view = LocalView.current
            if (!view.isInEditMode) {
                SideEffect {
                    val controller = WindowCompat.getInsetsController(window, view)
                    controller.isAppearanceLightStatusBars = !darkTheme
                    controller.isAppearanceLightNavigationBars = !darkTheme
                }
            }

            val notifPermissionLauncher = rememberLauncherForActivityResult(
                contract = ActivityResultContracts.RequestPermission()
            ) { _ -> }

            LaunchedEffect(Unit) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    val prefs = getSharedPreferences("macpdf_updates", Context.MODE_PRIVATE)
                    val asked = prefs.getBoolean("asked_post_notifications", false)
                    val granted = ContextCompat.checkSelfPermission(
                        this@MainActivity,
                        Manifest.permission.POST_NOTIFICATIONS
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!asked && !granted) {
                        prefs.edit().putBoolean("asked_post_notifications", true).apply()
                        notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                    }
                }
                viewModel.checkForUpdates(manual = false)
            }

            val openDocumentLauncher = rememberLauncherForActivityResult(
                contract = ActivityResultContracts.OpenDocument()
            ) { uri: Uri? ->
                if (uri != null) {
                    viewModel.openUri(uri)
                }
            }

            val saveAsLauncher = rememberLauncherForActivityResult(
                contract = ActivityResultContracts.CreateDocument("application/pdf")
            ) { uri: Uri? ->
                if (uri != null) {
                    viewModel.saveToUri(uri, includeEditableState = true, updateSourceUri = true)
                }
            }

            val exportFlattenedLauncher = rememberLauncherForActivityResult(
                contract = ActivityResultContracts.CreateDocument("application/pdf")
            ) { uri: Uri? ->
                if (uri != null) {
                    viewModel.saveToUri(uri, includeEditableState = false, updateSourceUri = false)
                }
            }

            GoldenGateTheme(darkTheme = darkTheme) {
                val activeDoc = uiState.activeDocument
                if (activeDoc == null) {
                    HomeRecentScreen(
                        recentDocuments = uiState.recentDocuments,
                        availableUpdate = uiState.availableUpdate,
                        isCheckingUpdate = uiState.isCheckingUpdate,
                        snackbarMessage = uiState.snackbarMessage,
                        onConsumeSnackbar = { viewModel.consumeSnackbar() },
                        onOpenPdfClick = {
                            openDocumentLauncher.launch(arrayOf("application/pdf"))
                        },
                        onOpenSampleClick = {
                            viewModel.openSamplePdf()
                        },
                        onOpenRecentClick = { entry ->
                            viewModel.openUri(Uri.parse(entry.uriString))
                        },
                        onRemoveRecentClick = { entry ->
                            viewModel.removeRecentDocument(entry)
                        },
                        onCheckUpdatesClick = {
                            viewModel.checkForUpdates(manual = true)
                        },
                        onUpdateClick = {
                            val manifest = uiState.availableUpdate
                            if (manifest != null) {
                                UpdateNotificationHelper.openDownloadUrl(this@MainActivity, manifest.apkUrl)
                            } else {
                                viewModel.openUpdateDialog()
                            }
                        },
                        onDismissUpdateBanner = {
                            viewModel.dismissUpdateBanner()
                        }
                    )
                } else {
                    PdfReaderScreen(
                        uiState = uiState,
                        viewModel = viewModel,
                        onRequestSaveAs = {
                            saveAsLauncher.launch(suggestedFilename(activeDoc.displayName, "_annotated"))
                        },
                        onRequestExportFlattened = {
                            exportFlattenedLauncher.launch(suggestedFilename(activeDoc.displayName, "_flattened"))
                        },
                        onSharePdf = {
                            viewModel.prepareShareIntent { shareIntent ->
                                startActivity(shareIntent)
                            }
                        },
                        onCheckUpdatesClick = {
                            viewModel.checkForUpdates(manual = true)
                        }
                    )
                }

                uiState.passwordPrompt?.let { prompt ->
                    PasswordPromptDialog(
                        state = prompt,
                        onSubmit = { pwd -> viewModel.openUri(prompt.uri, password = pwd) },
                        onDismiss = { viewModel.dismissPasswordPrompt() }
                    )
                }

                val updateManifest = uiState.availableUpdate
                if (uiState.showUpdateDialog && updateManifest != null) {
                    AlertDialog(
                        onDismissRequest = { viewModel.dismissUpdateDialog() },
                        title = { Text("MacPDF v${updateManifest.versionName} Available") },
                        text = {
                            Text(
                                updateManifest.releaseNotes.ifBlank {
                                    "A newer version of MacPDF for Android is ready to download and install."
                                }
                            )
                        },
                        confirmButton = {
                            Button(
                                onClick = {
                                    viewModel.dismissUpdateDialog()
                                    UpdateNotificationHelper.openDownloadUrl(
                                        this@MainActivity,
                                        updateManifest.apkUrl
                                    )
                                }
                            ) {
                                Text("Download APK")
                            }
                        },
                        dismissButton = {
                            TextButton(onClick = { viewModel.dismissUpdateDialog() }) {
                                Text("Later")
                            }
                        }
                    )
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_VIEW) {
            val uri = intent.data
            if (uri != null) {
                viewModel.openUri(uri)
            }
        }
    }

    private fun suggestedFilename(baseName: String, suffix: String): String {
        val stem = baseName.removeSuffix(".pdf").removeSuffix(".PDF")
        return "$stem$suffix.pdf"
    }
}
