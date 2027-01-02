package com.binoy.macpdf.ui

import android.graphics.Bitmap
import android.graphics.Color
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.data.pdf.PdfPageCoordinateMapper
import com.binoy.macpdf.data.pdf.PdfPageGeometry
import com.binoy.macpdf.data.pdf.RecentPdfEntry
import com.binoy.macpdf.data.update.AppUpdateManifest
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.EraserMode
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ReadingTheme
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolConfigSnapshot
import com.binoy.macpdf.domain.model.ToolType
import com.binoy.macpdf.ui.components.AnnotationToolbar
import com.binoy.macpdf.ui.components.HomeRecentScreen
import com.binoy.macpdf.ui.components.ReaderTopBar
import com.binoy.macpdf.ui.components.ResizeHandle
import com.binoy.macpdf.ui.reader.PdfPageItem
import com.binoy.macpdf.ui.reader.ReaderUiState
import com.binoy.macpdf.ui.reader.ReaderViewModel
import com.binoy.macpdf.ui.theme.GoldenGateColors
import com.binoy.macpdf.ui.theme.GoldenGateTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w412dp-h915dp-xxhdpi")
class ReaderScreenUiTest {
    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun homeRecentScreenDisplaysActionsAndRecentEntries() {
        var openClicked = false
        var sampleClicked = false
        var removedUri: String? = null
        var recentList by mutableStateOf(
            listOf(
                RecentPdfEntry(
                    uriString = "file:///tmp/bayes.pdf",
                    displayName = "bayes.pdf",
                    pageCount = 12,
                    lastOpenedEpochMs = 1_750_000_000_000L
                )
            )
        )

        composeRule.setContent {
            GoldenGateTheme {
                HomeRecentScreen(
                    recentDocuments = recentList,
                    onOpenPdfClick = { openClicked = true },
                    onOpenSampleClick = { sampleClicked = true },
                    onOpenRecentClick = {},
                    onRemoveRecentClick = { entry ->
                        removedUri = entry.uriString
                        recentList = recentList.filterNot { it.uriString == entry.uriString }
                    }
                )
            }
        }

        composeRule.onNodeWithTag("btn_open_pdf").assertIsDisplayed().performClick()
        composeRule.onNodeWithTag("btn_open_sample_pdf").assertIsDisplayed().performClick()
        assertTrue(openClicked)
        assertTrue(sampleClicked)

        composeRule.onNodeWithText("bayes.pdf").assertIsDisplayed()
        composeRule.onNodeWithTag("remove_recent_bayes.pdf").performClick()
        composeRule.waitForIdle()
        assertEquals("file:///tmp/bayes.pdf", removedUri)
    }

    @Test
    fun annotationToolbarSwitchesToolsShapesAndEraserOptions() {
        var config by mutableStateOf(ToolConfigSnapshot(tool = ToolType.SELECT))

        composeRule.setContent {
            GoldenGateTheme {
                AnnotationToolbar(
                    toolConfig = config,
                    isReadOnly = false,
                    onSelectTool = { config = config.copy(tool = it) },
                    onSelectShapeKind = { config = config.copy(shapeKind = it) },
                    onToggleShapeFill = {
                        val next = config.shapeHighlightFills.toMutableMap()
                        next[config.shapeKind] = !config.highlightFillFor()
                        config = config.copy(shapeHighlightFills = next)
                    },
                    onSelectEraserMode = { config = config.copy(eraserMode = it) },
                    onChangeColor = { c ->
                        val next = config.colors.toMutableMap()
                        next[config.tool] = c
                        config = config.copy(colors = next)
                    },
                    onChangeSize = { s ->
                        val next = config.sizes.toMutableMap()
                        next[config.tool] = s
                        config = config.copy(sizes = next)
                    }
                )
            }
        }

        // All 10 tools are simultaneously visible in the compact 2-row portrait layout (zero scrolling)
        composeRule.onNodeWithTag("toolbar_portrait_2row").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_select").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_highlight").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_pen").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_shape").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_eraser").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_lasso").assertIsDisplayed()

        // Switch to Shape -> Box/Circle/Arrow + Fill toggle + size slider appear
        composeRule.onNodeWithTag("tool_shape").performSemanticsAction(SemanticsActions.OnClick)
        composeRule.waitForIdle()
        assertEquals(ToolType.SHAPE, config.tool)
        composeRule.onNodeWithTag("shape_box").assertIsDisplayed()
        composeRule.onNodeWithTag("shape_circle").assertIsDisplayed()
        composeRule.onNodeWithTag("shape_arrow").assertIsDisplayed()
        composeRule.onNodeWithTag("chip_shape_fill").assertIsDisplayed()
        composeRule.onNodeWithTag("slider_tool_size").assertIsDisplayed()

        // Switch ShapeKind to Curved Arrow -> Fill chip hides
        composeRule.onNodeWithTag("shape_arrow").performSemanticsAction(SemanticsActions.OnClick)
        composeRule.waitForIdle()
        assertEquals(ShapeKind.ARROW, config.shapeKind)
        composeRule.onNodeWithTag("chip_shape_fill").assertDoesNotExist()

        // Switch to Eraser -> Whole / Partial + Radius slider appear
        composeRule.onNodeWithTag("tool_eraser").performSemanticsAction(SemanticsActions.OnClick)
        composeRule.waitForIdle()
        assertEquals(ToolType.ERASER, config.tool)
        composeRule.onNodeWithTag("eraser_whole").assertIsDisplayed()
        composeRule.onNodeWithTag("eraser_partial").assertIsDisplayed()
            .performSemanticsAction(SemanticsActions.OnClick)
        composeRule.waitForIdle()
        assertEquals(EraserMode.PARTIAL, config.eraserMode)
    }

    @Test
    fun annotationToolbarSwitchesToSideRailInLandscape() {
        var config by mutableStateOf(ToolConfigSnapshot(tool = ToolType.SELECT))

        composeRule.setContent {
            GoldenGateTheme(darkTheme = true) {
                AnnotationToolbar(
                    toolConfig = config,
                    isReadOnly = false,
                    isLandscape = true,
                    onSelectTool = { config = config.copy(tool = it) },
                    onSelectShapeKind = { config = config.copy(shapeKind = it) },
                    onToggleShapeFill = {},
                    onSelectEraserMode = { config = config.copy(eraserMode = it) },
                    onChangeColor = {},
                    onChangeSize = {}
                )
            }
        }

        composeRule.onNodeWithTag("toolbar_landscape_rail").assertIsDisplayed()
        composeRule.onNodeWithTag("tool_shape").performSemanticsAction(SemanticsActions.OnClick)
        composeRule.waitForIdle()
        assertEquals(ToolType.SHAPE, config.tool)
        composeRule.onNodeWithTag("landscape_options_panel").assertIsDisplayed()
        composeRule.onNodeWithTag("shape_box").assertIsDisplayed()
        composeRule.onNodeWithTag("slider_tool_size").assertIsDisplayed()

        composeRule.onNodeWithTag("btn_collapse_landscape_options").performClick()
        composeRule.waitForIdle()
        composeRule.onNodeWithTag("landscape_options_panel").assertDoesNotExist()
    }

    @Test
    fun darkThemeUsesPureBlackBackgroundDefault() {
        assertEquals(androidx.compose.ui.graphics.Color(0xFF000000), GoldenGateColors.CanvasDark)
        assertEquals(ReadingTheme.DARK, ReaderUiState().readingTheme)
    }

    @Test
    fun homeRecentScreenShowsUpdateBannerWhenUpdateAvailable() {
        var updateClicked = false
        val manifest = AppUpdateManifest(
            versionCode = 250,
            versionName = "2.5.0",
            apkUrl = "https://github.com/binoy-kumar-changmha/macPDF/raw/main/releases/MacPDF-Android.apk",
            releaseNotes = "Faster rendering and improvements"
        )

        composeRule.setContent {
            GoldenGateTheme(darkTheme = true) {
                HomeRecentScreen(
                    recentDocuments = emptyList(),
                    availableUpdate = manifest,
                    onOpenPdfClick = {},
                    onOpenSampleClick = {},
                    onOpenRecentClick = {},
                    onRemoveRecentClick = {},
                    onUpdateClick = { updateClicked = true }
                )
            }
        }

        composeRule.onNodeWithTag("update_available_banner").assertIsDisplayed()
        composeRule.onNodeWithText("Update v2.5.0 Available").assertIsDisplayed()
        composeRule.onNodeWithText("Update").performClick()
        assertTrue(updateClicked)
    }

    @Test
    fun readerTopBarShowsDirtyIndicatorAndTogglesThemeAndHud() {
        var theme by mutableStateOf(ReadingTheme.LIGHT)
        var hudCollapsed = false

        composeRule.setContent {
            GoldenGateTheme {
                ReaderTopBar(
                    documentTitle = "Sample.pdf",
                    isDirty = true,
                    isReadOnly = false,
                    canUndo = true,
                    canRedo = false,
                    readingTheme = theme,
                    canSaveInPlace = true,
                    onBackClick = {},
                    onUndoClick = {},
                    onRedoClick = {},
                    onCycleReadingTheme = {
                        theme = when (theme) {
                            ReadingTheme.LIGHT -> ReadingTheme.DARK
                            ReadingTheme.DARK -> ReadingTheme.SEPIA
                            ReadingTheme.SEPIA -> ReadingTheme.LIGHT
                        }
                    },
                    onOpenPageGrid = {},
                    onOpenOutline = {},
                    onSaveClick = {},
                    onSaveAsClick = {},
                    onExportFlattenedClick = {},
                    onShareClick = {},
                    onCollapseHudClick = { hudCollapsed = true }
                )
            }
        }

        composeRule.onNodeWithTag("dirty_indicator").assertIsDisplayed()
        composeRule.onNodeWithTag("btn_reading_theme").performClick()
        composeRule.waitForIdle()
        assertEquals(ReadingTheme.DARK, theme)

        composeRule.onNodeWithTag("btn_toggle_hud").performClick()
        composeRule.waitForIdle()
        assertTrue(hudCollapsed)
    }

    @Test
    fun switchingDocumentIdResetsPdfPageItemBitmapAndState() {
        val bmpDoc1 = Bitmap.createBitmap(100, 140, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.RED)
        }
        val bmpDoc2 = Bitmap.createBitmap(100, 140, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.BLUE)
        }
        val geom = PdfPageGeometry(0, PdfRect(0.0, 0.0, 400.0, 560.0), PdfRect(0.0, 0.0, 400.0, 560.0), 0)

        var currentDocId by mutableStateOf("doc-1")
        val renderedForDocs = mutableListOf<String>()
        var latestRenderedColor: Int? = null

        composeRule.setContent {
            val listState = rememberLazyListState()
            GoldenGateTheme {
                PdfPageItem(
                    documentId = currentDocId,
                    pageIndex = 0,
                    geometry = geom,
                    pageWidthPx = 300f,
                    pageHeightPx = 420f,
                    viewportWidthPx = 400f,
                    viewportHeightPx = 800f,
                    panX = 0f,
                    lazyListState = listState,
                    zoomScale = 1.0f,
                    readingTheme = ReadingTheme.LIGHT,
                    annotations = emptyList(),
                    selectedAnnotationIds = emptySet(),
                    toolConfig = ToolConfigSnapshot(),
                    isReadOnly = false,
                    renderBase = {
                        renderedForDocs.add(currentDocId)
                        val bmp = if (currentDocId == "doc-1") bmpDoc1 else bmpDoc2
                        latestRenderedColor = bmp.getPixel(10, 10)
                        bmp
                    },
                    renderTile = { _, _, _, _, _, _, _ -> null },
                    loadWords = { emptyList() },
                    onSelectAnnotation = { _, _ -> },
                    onClearSelection = {},
                    onMoveSelected = { _, _, _ -> },
                    onResizeShape = { _, _, _, _, _, _, _ -> },
                    onOpenNewFreeText = { _, _ -> },
                    onOpenEditFreeText = { _, _ -> },
                    onCommitMarkupQuads = { _, _ -> },
                    onCommitInkStroke = { _, _ -> },
                    onCommitShapeRect = { _, _ -> },
                    onBeginErase = {},
                    onEraseStep = { _, _ -> },
                    onEndErase = {},
                    onSelectLassoRect = { _, _ -> },
                    modifier = Modifier.size(100.dp, 140.dp)
                )
            }
        }

        composeRule.waitForIdle()
        composeRule.onNodeWithContentDescription("PDF Page 1").assertIsDisplayed()
        assertEquals(listOf("doc-1"), renderedForDocs)
        assertEquals(Color.RED, latestRenderedColor)

        // Simulate ACTION_VIEW onNewIntent replacing activeDocument with a second PDF
        currentDocId = "doc-2"
        composeRule.waitForIdle()
        composeRule.onNodeWithContentDescription("PDF Page 1").assertIsDisplayed()
        assertEquals(listOf("doc-1", "doc-2"), renderedForDocs)
        assertEquals(Color.BLUE, latestRenderedColor)
    }

    @Test
    fun rotatedPageResizeShapeMovesExactDisplayEdgeAcrossAllRotations() {
        val box = PdfRect(50.0, 100.0, 400.0, 300.0)
        val initialPdfRect = PdfRect(150.0, 180.0, 120.0, 80.0)
        val shape = MacPDFAnnotation.Shape(
            shapeKind = ShapeKind.BOX,
            bounds = initialPdfRect,
            color = ColorRgba.YELLOW,
            interiorColor = null,
            lineWidth = 2.0
        )

        for (rot in listOf(0, 90, 180, 270)) {
            val geom = PdfPageGeometry(0, box, box, rot)
            val mapper = PdfPageCoordinateMapper(geom)
            val rw = geom.displayWidthPoints * 2.0
            val rh = geom.displayHeightPoints * 2.0
            val beforeDisp = mapper.pdfRectToDisplay(shape.bounds, rw, rh)

            // Drag RIGHT handle right by +40px and BOTTOM handle down by +24px in display space
            val resizedRight = ReaderViewModel.resizeShapeInDisplaySpace(
                shape = shape,
                geometry = geom,
                handle = ResizeHandle.RIGHT,
                deltaDisplayX = 40.0,
                deltaDisplayY = 0.0,
                renderedWidth = rw,
                renderedHeight = rh
            )
            val afterRightDisp = mapper.pdfRectToDisplay(resizedRight.bounds, rw, rh)
            assertEquals("rot=$rot RIGHT left unchanged", beforeDisp.minX, afterRightDisp.minX, 1e-4)
            assertEquals("rot=$rot RIGHT top unchanged", beforeDisp.minY, afterRightDisp.minY, 1e-4)
            assertEquals("rot=$rot RIGHT bottom unchanged", beforeDisp.maxY, afterRightDisp.maxY, 1e-4)
            assertEquals("rot=$rot RIGHT moved +40", beforeDisp.maxX + 40.0, afterRightDisp.maxX, 1e-4)

            val resizedTopLeft = ReaderViewModel.resizeShapeInDisplaySpace(
                shape = shape,
                geometry = geom,
                handle = ResizeHandle.TOP_LEFT,
                deltaDisplayX = -20.0,
                deltaDisplayY = -16.0,
                renderedWidth = rw,
                renderedHeight = rh
            )
            val afterTlDisp = mapper.pdfRectToDisplay(resizedTopLeft.bounds, rw, rh)
            assertEquals("rot=$rot TOP_LEFT left moved -20", beforeDisp.minX - 20.0, afterTlDisp.minX, 1e-4)
            assertEquals("rot=$rot TOP_LEFT top moved -16", beforeDisp.minY - 16.0, afterTlDisp.minY, 1e-4)
            assertEquals("rot=$rot TOP_LEFT right anchored", beforeDisp.maxX, afterTlDisp.maxX, 1e-4)
            assertEquals("rot=$rot TOP_LEFT bottom anchored", beforeDisp.maxY, afterTlDisp.maxY, 1e-4)
        }
    }
}
