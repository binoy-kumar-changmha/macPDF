package com.binoy.macpdf

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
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
        enableEdgeToEdge()
        handleIncomingIntent(intent)

        setContent {
            val uiState by viewModel.uiState.collectAsState()
            val darkTheme = when {
                uiState.activeDocument != null -> uiState.readingTheme == ReadingTheme.DARK
                else -> isSystemInDarkTheme()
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
