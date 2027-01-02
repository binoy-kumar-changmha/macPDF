package com.binoy.macpdf.ui.reader

import android.app.Application
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.binoy.macpdf.BuildConfig
import com.binoy.macpdf.R
import com.binoy.macpdf.data.update.AppUpdateManifest
import com.binoy.macpdf.data.update.UpdateCheckResult
import com.binoy.macpdf.data.update.UpdateChecker
import com.binoy.macpdf.data.update.UpdateNotificationHelper
import com.binoy.macpdf.data.pdf.PdfBoxBridge
import com.binoy.macpdf.data.pdf.PdfLoadOutcome
import com.binoy.macpdf.data.pdf.PdfOutlineEntry
import com.binoy.macpdf.data.pdf.PdfPageCoordinateMapper
import com.binoy.macpdf.data.pdf.PdfPageGeometry
import com.binoy.macpdf.data.pdf.PdfRenderEngine
import com.binoy.macpdf.data.pdf.PdfRepository
import com.binoy.macpdf.data.pdf.PdfTextWord
import com.binoy.macpdf.data.pdf.RecentPdfEntry
import com.binoy.macpdf.domain.model.AnnotationAction
import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.EraserMode
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ReadingTheme
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolConfigSnapshot
import com.binoy.macpdf.domain.model.ToolType
import com.binoy.macpdf.domain.model.UndoRedoManager
import com.binoy.macpdf.ui.components.ResizeHandle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

data class ActivePdfDocumentState(
    val documentId: String = UUID.randomUUID().toString(),
    val sourceUri: Uri,
    val displayName: String,
    val cleanBaseBytes: ByteArray,
    val pageGeometries: List<PdfPageGeometry>,
    val outline: List<PdfOutlineEntry>,
    val isEncrypted: Boolean,
    val canSaveInPlace: Boolean
)

data class FreeTextEditorState(
    val pageIndex: Int,
    val existingAnnotation: MacPDFAnnotation.FreeText?,
    val tapPointPdf: PdfPoint,
    val initialText: String,
    val initialFontSize: Double,
    val initialAlignment: Int,
    val color: ColorRgba
)

data class PasswordPromptState(
    val uri: Uri,
    val displayName: String,
    val isRetry: Boolean
)

data class ReaderUiState(
    val isLoading: Boolean = false,
    val recentDocuments: List<RecentPdfEntry> = emptyList(),
    val activeDocument: ActivePdfDocumentState? = null,
    val annotationsByPage: Map<Int, List<MacPDFAnnotation>> = emptyMap(),
    val toolConfig: ToolConfigSnapshot = ToolConfigSnapshot(),
    val readingTheme: ReadingTheme = ReadingTheme.DARK,
    val isHudVisible: Boolean = true,
    val canUndo: Boolean = false,
    val canRedo: Boolean = false,
    val isDirty: Boolean = false,
    val currentPageIndex: Int = 0,
    val selectedPageIndex: Int? = null,
    val selectedAnnotationIds: Set<String> = emptySet(),
    val freeTextEditor: FreeTextEditorState? = null,
    val passwordPrompt: PasswordPromptState? = null,
    val showConfirmCloseDialog: Boolean = false,
    val availableUpdate: AppUpdateManifest? = null,
    val isCheckingUpdate: Boolean = false,
    val showUpdateDialog: Boolean = false,
    val snackbarMessage: String? = null
)

class ReaderViewModel(application: Application) : AndroidViewModel(application) {
    private val repository = PdfRepository(application.applicationContext)
    private val renderEngine = PdfRenderEngine()
    private val openCloseMutex = Mutex()
    private var activeOpenJob: Job? = null
    private var prefetchJob: Job? = null
    private var updateCheckJob: Job? = null
    private val undoRedoManager = UndoRedoManager()
    private val wordsCache = ConcurrentHashMap<Int, List<PdfTextWord>>()
    private val updatePrefs = application.getSharedPreferences("macpdf_updates", Context.MODE_PRIVATE)

    private val _uiState = MutableStateFlow(
        ReaderUiState(recentDocuments = repository.getRecentDocuments())
    )
    val uiState: StateFlow<ReaderUiState> = _uiState.asStateFlow()

    // Coalesced active erase session tracking so dragging the eraser produces 1 undo step
    private var activeEraseSessionPage: Int? = null
    private var activeEraseSessionBaseline: List<MacPDFAnnotation>? = null

    fun refreshRecentDocuments() {
        _uiState.update { it.copy(recentDocuments = repository.getRecentDocuments()) }
    }

    fun removeRecentDocument(entry: RecentPdfEntry) {
        repository.removeRecentDocument(entry.uriString)
        refreshRecentDocuments()
    }

    fun consumeSnackbar() {
        _uiState.update { it.copy(snackbarMessage = null) }
    }

    fun dismissPasswordPrompt() {
        _uiState.update { it.copy(passwordPrompt = null) }
    }

    fun checkForUpdates(manual: Boolean = false) {
        if (updateCheckJob?.isActive == true) return
        updateCheckJob = viewModelScope.launch {
            _uiState.update { it.copy(isCheckingUpdate = true) }
            when (val result = UpdateChecker.checkForUpdate(BuildConfig.VERSION_CODE)) {
                is UpdateCheckResult.UpdateAvailable -> {
                    val manifest = result.manifest
                    val lastNotified = updatePrefs.getInt("last_notified_version_code", 0)
                    if (manual || lastNotified < manifest.versionCode) {
                        val posted = UpdateNotificationHelper.postUpdateNotificationIfPermitted(
                            getApplication<Application>(),
                            manifest
                        )
                        if (posted || !manual) {
                            updatePrefs.edit().putInt("last_notified_version_code", manifest.versionCode).apply()
                        }
                    }
                    _uiState.update {
                        it.copy(
                            isCheckingUpdate = false,
                            availableUpdate = manifest,
                            showUpdateDialog = manual || it.showUpdateDialog
                        )
                    }
                }
                UpdateCheckResult.UpToDate -> {
                    _uiState.update {
                        it.copy(
                            isCheckingUpdate = false,
                            availableUpdate = null,
                            showUpdateDialog = false,
                            snackbarMessage = if (manual) {
                                "You're up to date (MacPDF v${BuildConfig.VERSION_NAME})"
                            } else {
                                it.snackbarMessage
                            }
                        )
                    }
                }
                is UpdateCheckResult.Error -> {
                    _uiState.update {
                        it.copy(
                            isCheckingUpdate = false,
                            snackbarMessage = if (manual) {
                                "Update check failed: ${result.message}"
                            } else {
                                it.snackbarMessage
                            }
                        )
                    }
                }
            }
        }
    }

    fun openUpdateDialog() {
        if (_uiState.value.availableUpdate != null) {
            _uiState.update { it.copy(showUpdateDialog = true) }
        }
    }

    fun dismissUpdateDialog() {
        _uiState.update { it.copy(showUpdateDialog = false) }
    }

    fun dismissUpdateBanner() {
        _uiState.update { it.copy(availableUpdate = null, showUpdateDialog = false) }
    }

    fun openUri(uri: Uri, password: String? = null) {
        activeOpenJob?.cancel()
        activeOpenJob = viewModelScope.launch {
            openCloseMutex.withLock {
                _uiState.update { it.copy(isLoading = true) }
                val app = getApplication<Application>()
                if (uri.scheme == "content") {
                    repository.takePersistablePermission(uri)
                }
                val displayName = repository.resolveDisplayName(uri)
                val outcome = repository.openDocument(uri, password = password)

                when (outcome) {
                    is PdfLoadOutcome.Success -> {
                        val doc = outcome.document
                        val openCount = withContext(Dispatchers.IO) {
                            renderEngine.closeSafely()
                            renderEngine.openBytes(doc.cleanBaseBytes, app.cacheDir)
                        }
                        if (openCount <= 0) {
                            _uiState.update {
                                it.copy(
                                    isLoading = false,
                                    snackbarMessage = "PDF contains no renderable pages."
                                )
                            }
                            return@withLock
                        }

                        wordsCache.clear()
                        undoRedoManager.clear()

                        val canSaveInPlace = !doc.isEncrypted && (
                            uri.scheme == "file" || uri.scheme == "content"
                            )
                        val active = ActivePdfDocumentState(
                            documentId = UUID.randomUUID().toString(),
                            sourceUri = uri,
                            displayName = displayName,
                            cleanBaseBytes = doc.cleanBaseBytes,
                            pageGeometries = doc.pageGeometries,
                            outline = doc.outline,
                            isEncrypted = doc.isEncrypted,
                            canSaveInPlace = canSaveInPlace
                        )

                        repository.recordRecentDocument(
                            RecentPdfEntry(
                                uriString = uri.toString(),
                                displayName = displayName,
                                pageCount = doc.pageGeometries.size,
                                lastOpenedEpochMs = System.currentTimeMillis()
                            )
                        )

                        _uiState.update { state ->
                            state.copy(
                                isLoading = false,
                                activeDocument = active,
                                annotationsByPage = doc.annotationsByPage,
                                recentDocuments = repository.getRecentDocuments(),
                                canUndo = false,
                                canRedo = false,
                                isDirty = false,
                                currentPageIndex = 0,
                                selectedPageIndex = null,
                                selectedAnnotationIds = emptySet(),
                                freeTextEditor = null,
                                passwordPrompt = null,
                                showConfirmCloseDialog = false,
                                toolConfig = if (doc.isEncrypted) {
                                    state.toolConfig.copy(tool = ToolType.SELECT)
                                } else {
                                    state.toolConfig
                                }
                            )
                        }
                        prefetchAdjacentPages(0)
                    }
                    PdfLoadOutcome.PasswordRequired -> {
                        _uiState.update {
                            it.copy(
                                isLoading = false,
                                passwordPrompt = PasswordPromptState(uri, displayName, isRetry = false)
                            )
                        }
                    }
                    PdfLoadOutcome.InvalidPassword -> {
                        _uiState.update {
                            it.copy(
                                isLoading = false,
                                passwordPrompt = PasswordPromptState(uri, displayName, isRetry = true)
                            )
                        }
                    }
                    is PdfLoadOutcome.Error -> {
                        _uiState.update {
                            it.copy(
                                isLoading = false,
                                passwordPrompt = null,
                                snackbarMessage = outcome.message
                            )
                        }
                    }
                }
            }
        }
    }

    fun openSamplePdf() {
        viewModelScope.launch {
            val sampleUri = withContext(Dispatchers.IO) {
                val app = getApplication<Application>()
                val dir = File(app.filesDir, "pdfs").apply { mkdirs() }
                val target = File(dir, "sample.pdf")
                app.resources.openRawResource(R.raw.sample).use { input ->
                    target.outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
                Uri.fromFile(target)
            }
            openUri(sampleUri)
        }
    }

    fun requestCloseDocument() {
        if (_uiState.value.isDirty) {
            _uiState.update { it.copy(showConfirmCloseDialog = true) }
        } else {
            closeDocumentNow()
        }
    }

    fun dismissCloseDialog() {
        _uiState.update { it.copy(showConfirmCloseDialog = false) }
    }

    fun closeDocumentNow() {
        activeOpenJob?.cancel()
        prefetchJob?.cancel()
        wordsCache.clear()
        undoRedoManager.clear()
        viewModelScope.launch(Dispatchers.IO) {
            openCloseMutex.withLock {
                renderEngine.closeSafely()
            }
        }
        _uiState.update {
            it.copy(
                activeDocument = null,
                annotationsByPage = emptyMap(),
                canUndo = false,
                canRedo = false,
                isDirty = false,
                currentPageIndex = 0,
                selectedPageIndex = null,
                selectedAnnotationIds = emptySet(),
                freeTextEditor = null,
                showConfirmCloseDialog = false
            )
        }
    }

    fun getCachedPageBase(pageIndex: Int): Bitmap? =
        renderEngine.getCachedPage(pageIndex, scale = BASE_RENDER_SCALE, maxDimPx = BASE_RENDER_MAX_DIM_PX)

    suspend fun renderPageBase(pageIndex: Int): Bitmap? =
        renderEngine.renderPage(pageIndex, scale = BASE_RENDER_SCALE, maxDimPx = BASE_RENDER_MAX_DIM_PX)

    private fun prefetchAdjacentPages(centerIndex: Int) {
        val count = _uiState.value.activeDocument?.pageGeometries?.size ?: return
        if (count <= 1) return
        prefetchJob?.cancel()
        prefetchJob = viewModelScope.launch(Dispatchers.IO) {
            val targets = listOf(centerIndex + 1, centerIndex - 1, centerIndex + 2)
                .filter { it in 0 until count }
            for (idx in targets) {
                if (renderEngine.getCachedPage(idx, scale = BASE_RENDER_SCALE, maxDimPx = BASE_RENDER_MAX_DIM_PX) == null) {
                    renderEngine.renderPage(idx, scale = BASE_RENDER_SCALE, maxDimPx = BASE_RENDER_MAX_DIM_PX)
                }
            }
        }
    }

    suspend fun renderThumbnail(pageIndex: Int): Bitmap? =
        renderEngine.renderPage(pageIndex, scale = 0.55f, maxDimPx = 420)

    suspend fun renderHighZoomTile(
        pageIndex: Int,
        fullWidthPx: Int,
        fullHeightPx: Int,
        clipLeftPx: Int,
        clipTopPx: Int,
        tileWidthPx: Int,
        tileHeightPx: Int
    ): Bitmap? = renderEngine.renderViewportTile(
        pageIndex = pageIndex,
        fullWidthPx = fullWidthPx,
        fullHeightPx = fullHeightPx,
        clipLeftPx = clipLeftPx,
        clipTopPx = clipTopPx,
        tileWidthPx = tileWidthPx,
        tileHeightPx = tileHeightPx
    )

    suspend fun getWordsForPage(pageIndex: Int): List<PdfTextWord> {
        wordsCache[pageIndex]?.let { return it }
        val doc = _uiState.value.activeDocument ?: return emptyList()
        val geom = doc.pageGeometries.getOrNull(pageIndex) ?: return emptyList()
        val words = withContext(Dispatchers.IO) {
            PdfBoxBridge.extractTextWords(
                pdfBytes = doc.cleanBaseBytes,
                pageIndex = pageIndex,
                geometry = geom,
                context = getApplication()
            )
        }
        wordsCache[pageIndex] = words
        return words
    }

    fun updateCurrentPage(pageIndex: Int) {
        val count = _uiState.value.activeDocument?.pageGeometries?.size ?: return
        val clamped = pageIndex.coerceIn(0, max(0, count - 1))
        if (_uiState.value.currentPageIndex != clamped) {
            _uiState.update { it.copy(currentPageIndex = clamped) }
            prefetchAdjacentPages(clamped)
        }
    }

    fun cycleReadingTheme() {
        _uiState.update { state ->
            val next = when (state.readingTheme) {
                ReadingTheme.DARK -> ReadingTheme.LIGHT
                ReadingTheme.LIGHT -> ReadingTheme.SEPIA
                ReadingTheme.SEPIA -> ReadingTheme.DARK
            }
            state.copy(readingTheme = next)
        }
    }

    fun toggleHud() {
        _uiState.update { it.copy(isHudVisible = !it.isHudVisible) }
    }

    fun setHudVisible(visible: Boolean) {
        _uiState.update { it.copy(isHudVisible = visible) }
    }

    fun selectTool(tool: ToolType) {
        _uiState.update { state ->
            state.copy(
                toolConfig = state.toolConfig.copy(tool = tool),
                selectedAnnotationIds = if (tool == ToolType.SELECT || tool == ToolType.LASSO) {
                    state.selectedAnnotationIds
                } else {
                    emptySet()
                },
                selectedPageIndex = if (tool == ToolType.SELECT || tool == ToolType.LASSO) {
                    state.selectedPageIndex
                } else {
                    null
                }
            )
        }
    }

    fun selectShapeKind(kind: ShapeKind) {
        _uiState.update { state ->
            state.copy(toolConfig = state.toolConfig.copy(shapeKind = kind))
        }
    }

    fun toggleShapeHighlightFill() {
        _uiState.update { state ->
            val cfg = state.toolConfig
            val nextMap = cfg.shapeHighlightFills.toMutableMap()
            nextMap[cfg.shapeKind] = !cfg.highlightFillFor(cfg.shapeKind)
            state.copy(toolConfig = cfg.copy(shapeHighlightFills = nextMap))
        }
    }

    fun selectEraserMode(mode: EraserMode) {
        _uiState.update { state ->
            state.copy(toolConfig = state.toolConfig.copy(eraserMode = mode))
        }
    }

    fun setActiveColor(color: ColorRgba) {
        _uiState.update { state ->
            val cfg = state.toolConfig
            val nextCfg = if (cfg.tool == ToolType.SHAPE) {
                val map = cfg.shapeColors.toMutableMap()
                map[cfg.shapeKind] = color
                cfg.copy(shapeColors = map)
            } else {
                val map = cfg.colors.toMutableMap()
                map[cfg.tool] = color
                cfg.copy(colors = map)
            }
            state.copy(toolConfig = nextCfg)
        }
    }

    fun setActiveSize(size: Double) {
        _uiState.update { state ->
            val cfg = state.toolConfig
            val nextCfg = if (cfg.tool == ToolType.SHAPE) {
                val map = cfg.shapeSizes.toMutableMap()
                map[cfg.shapeKind] = size.coerceIn(0.0, 20.0)
                cfg.copy(shapeSizes = map)
            } else {
                val map = cfg.sizes.toMutableMap()
                val range = cfg.tool.sizeRange
                map[cfg.tool] = if (range != null) size.coerceIn(range.start, range.endInclusive) else size
                cfg.copy(sizes = map)
            }
            state.copy(toolConfig = nextCfg)
        }
    }

    fun clearSelection() {
        _uiState.update { it.copy(selectedPageIndex = null, selectedAnnotationIds = emptySet()) }
    }

    fun selectAnnotation(pageIndex: Int, annotationId: String) {
        _uiState.update {
            it.copy(
                selectedPageIndex = pageIndex,
                selectedAnnotationIds = setOf(annotationId)
            )
        }
    }

    fun selectLassoRect(pageIndex: Int, rect: PdfRect) {
        val pageAnns = _uiState.value.annotationsByPage[pageIndex].orEmpty()
        val hits = pageAnns.filter {
            AnnotationGeometry.isAreaSelectable(it) && AnnotationGeometry.intersects(it, rect)
        }.map { it.id }.toSet()
        _uiState.update {
            it.copy(
                selectedPageIndex = if (hits.isNotEmpty()) pageIndex else null,
                selectedAnnotationIds = hits
            )
        }
    }

    fun deleteSelectedAnnotations() {
        val state = _uiState.value
        val pageIdx = state.selectedPageIndex ?: return
        val ids = state.selectedAnnotationIds
        if (ids.isEmpty()) return
        val removed = state.annotationsByPage[pageIdx].orEmpty().filter { it.id in ids }
        if (removed.isEmpty()) return
        applyAction(AnnotationAction.Remove(pageIdx, removed))
        _uiState.update { it.copy(selectedPageIndex = null, selectedAnnotationIds = emptySet()) }
    }

    fun commitMoveSelected(pageIndex: Int, dx: Double, dy: Double) {
        if (abs(dx) < 0.25 && abs(dy) < 0.25) return
        val state = _uiState.value
        val ids = state.selectedAnnotationIds
        if (ids.isEmpty()) return
        val existing = state.annotationsByPage[pageIndex].orEmpty().filter { it.id in ids }
        if (existing.isEmpty()) return
        val moved = existing.map { AnnotationGeometry.moveAnnotation(it, dx, dy) }
        applyAction(AnnotationAction.Update(pageIndex, existing, moved))
    }

    fun commitResizeShape(
        pageIndex: Int,
        shapeId: String,
        handle: ResizeHandle,
        deltaDisplayX: Double,
        deltaDisplayY: Double,
        renderedWidth: Double,
        renderedHeight: Double
    ) {
        val state = _uiState.value
        val geom = state.activeDocument?.pageGeometries?.getOrNull(pageIndex) ?: return
        val target = state.annotationsByPage[pageIndex].orEmpty()
            .firstOrNull { it.id == shapeId } as? MacPDFAnnotation.Shape ?: return
        val updated = resizeShapeInDisplaySpace(
            shape = target,
            geometry = geom,
            handle = handle,
            deltaDisplayX = deltaDisplayX,
            deltaDisplayY = deltaDisplayY,
            renderedWidth = renderedWidth,
            renderedHeight = renderedHeight
        )
        applyAction(AnnotationAction.Update(pageIndex, listOf(target), listOf(updated)))
    }

    fun commitMarkupFromQuads(pageIndex: Int, quads: List<PdfQuad>) {
        if (quads.isEmpty()) return
        val cfg = _uiState.value.toolConfig
        val subtype = when (cfg.tool) {
            ToolType.HIGHLIGHT -> MarkupSubtype.HIGHLIGHT
            ToolType.UNDERLINE -> MarkupSubtype.UNDERLINE
            ToolType.STRIKEOUT -> MarkupSubtype.STRIKEOUT
            else -> return
        }
        val created = AnnotationGeometry.createMarkup(quads, subtype, cfg.activeColor())
        if (created.isNotEmpty()) {
            applyAction(AnnotationAction.Add(pageIndex, created))
        }
    }

    fun commitInkStroke(pageIndex: Int, rawPoints: List<PdfPoint>) {
        if (rawPoints.isEmpty()) return
        val cfg = _uiState.value.toolConfig
        val created = when (cfg.tool) {
            ToolType.PEN -> AnnotationGeometry.createInk(
                points = rawPoints,
                width = cfg.sizeFor(ToolType.PEN),
                color = cfg.activeColor(),
                isMarker = false
            )
            ToolType.MARKER -> AnnotationGeometry.createInk(
                points = rawPoints,
                width = cfg.sizeFor(ToolType.MARKER),
                color = cfg.activeColor(),
                isMarker = true
            )
            ToolType.SHAPE -> if (cfg.shapeKind == ShapeKind.ARROW) {
                AnnotationGeometry.createCurvedArrow(
                    points = rawPoints,
                    width = cfg.sizeFor(ToolType.SHAPE),
                    color = cfg.activeColor()
                )
            } else null
            else -> null
        } ?: return
        applyAction(AnnotationAction.Add(pageIndex, listOf(created)))
    }

    fun commitShapeRect(pageIndex: Int, rect: PdfRect) {
        val norm = rect.normalized()
        if (norm.normalizedWidth < 6.0 || norm.normalizedHeight < 6.0) return
        val cfg = _uiState.value.toolConfig
        if (cfg.tool != ToolType.SHAPE || cfg.shapeKind == ShapeKind.ARROW) return
        val created = AnnotationGeometry.createShape(
            kind = cfg.shapeKind,
            bounds = norm,
            borderWidth = cfg.sizeFor(ToolType.SHAPE),
            color = cfg.activeColor(),
            highlightFill = cfg.highlightFillFor()
        )
        applyAction(AnnotationAction.Add(pageIndex, listOf(created)))
    }

    fun beginEraseSession(pageIndex: Int) {
        activeEraseSessionPage = pageIndex
        activeEraseSessionBaseline = _uiState.value.annotationsByPage[pageIndex].orEmpty()
    }

    fun eraseStep(pageIndex: Int, pointPdf: PdfPoint) {
        val cfg = _uiState.value.toolConfig
        val radius = cfg.sizeFor(ToolType.ERASER)
        val current = _uiState.value.annotationsByPage[pageIndex].orEmpty()
        if (current.isEmpty()) return

        var changed = false
        val nextList = mutableListOf<MacPDFAnnotation>()
        for (ann in current) {
            if (!AnnotationGeometry.isErasable(ann)) {
                nextList.add(ann)
                continue
            }
            if (cfg.eraserMode == EraserMode.PARTIAL && ann is MacPDFAnnotation.Ink && !ann.isArrow) {
                val res = AnnotationGeometry.partialEraseInk(ann, pointPdf, radius)
                if (res.changed) {
                    changed = true
                    nextList.addAll(res.replacements)
                } else {
                    nextList.add(ann)
                }
            } else {
                if (AnnotationGeometry.hitTest(ann, pointPdf, radius)) {
                    changed = true
                } else {
                    nextList.add(ann)
                }
            }
        }

        if (changed) {
            _uiState.update { state ->
                val map = state.annotationsByPage.toMutableMap()
                if (nextList.isEmpty()) map.remove(pageIndex) else map[pageIndex] = nextList
                state.copy(annotationsByPage = map, isDirty = true)
            }
        }
    }

    fun endEraseSession() {
        val page = activeEraseSessionPage
        val baseline = activeEraseSessionBaseline
        activeEraseSessionPage = null
        activeEraseSessionBaseline = null
        if (page == null || baseline == null) return

        val finalList = _uiState.value.annotationsByPage[page].orEmpty()
        val baselineIds = baseline.map { it.id }.toSet()
        val finalIds = finalList.map { it.id }.toSet()
        val removed = baseline.filter { it.id !in finalIds }
        val added = finalList.filter { it.id !in baselineIds }

        if (removed.isNotEmpty() || added.isNotEmpty()) {
            undoRedoManager.record(
                AnnotationAction.Replace(
                    pageIndex = page,
                    removed = removed,
                    added = added
                )
            )
            _uiState.update {
                it.copy(
                    canUndo = undoRedoManager.canUndo,
                    canRedo = undoRedoManager.canRedo,
                    isDirty = true
                )
            }
        }
    }

    fun openNewFreeTextDialog(pageIndex: Int, tapPointPdf: PdfPoint) {
        val cfg = _uiState.value.toolConfig
        _uiState.update {
            it.copy(
                freeTextEditor = FreeTextEditorState(
                    pageIndex = pageIndex,
                    existingAnnotation = null,
                    tapPointPdf = tapPointPdf,
                    initialText = "",
                    initialFontSize = cfg.sizeFor(ToolType.TEXT),
                    initialAlignment = 0,
                    color = cfg.colorFor(ToolType.TEXT)
                )
            )
        }
    }

    fun openEditFreeTextDialog(pageIndex: Int, existing: MacPDFAnnotation.FreeText) {
        _uiState.update {
            it.copy(
                freeTextEditor = FreeTextEditorState(
                    pageIndex = pageIndex,
                    existingAnnotation = existing,
                    tapPointPdf = PdfPoint(existing.bounds.minX, existing.bounds.maxY),
                    initialText = existing.contents,
                    initialFontSize = existing.fontSize,
                    initialAlignment = existing.alignment,
                    color = existing.fontColor
                )
            )
        }
    }

    fun dismissFreeTextDialog() {
        _uiState.update { it.copy(freeTextEditor = null) }
    }

    fun saveFreeTextFromDialog(text: String, fontSize: Double, alignment: Int) {
        val editor = _uiState.value.freeTextEditor ?: return
        val existing = editor.existingAnnotation
        if (existing == null) {
            val created = AnnotationGeometry.createFreeText(
                text = text,
                topLeft = editor.tapPointPdf,
                fontSize = fontSize,
                color = editor.color,
                alignment = alignment
            )
            applyAction(AnnotationAction.Add(editor.pageIndex, listOf(created)))
        } else {
            val topLeft = PdfPoint(existing.bounds.minX, existing.bounds.maxY)
            val newBounds = AnnotationGeometry.measureFreeTextBounds(text, fontSize, topLeft)
            val updated = existing.copy(
                bounds = newBounds,
                contents = text,
                fontSize = fontSize,
                alignment = alignment
            )
            applyAction(AnnotationAction.Update(editor.pageIndex, listOf(existing), listOf(updated)))
        }
        _uiState.update { it.copy(freeTextEditor = null) }
    }

    fun deleteFreeTextFromDialog() {
        val editor = _uiState.value.freeTextEditor ?: return
        val existing = editor.existingAnnotation ?: return
        applyAction(AnnotationAction.Remove(editor.pageIndex, listOf(existing)))
        _uiState.update {
            it.copy(
                freeTextEditor = null,
                selectedAnnotationIds = it.selectedAnnotationIds - existing.id
            )
        }
    }

    fun undo() {
        val result = undoRedoManager.undo(_uiState.value.annotationsByPage) ?: return
        _uiState.update {
            it.copy(
                annotationsByPage = result.first,
                canUndo = undoRedoManager.canUndo,
                canRedo = undoRedoManager.canRedo,
                isDirty = true,
                selectedAnnotationIds = emptySet(),
                selectedPageIndex = null
            )
        }
    }

    fun redo() {
        val result = undoRedoManager.redo(_uiState.value.annotationsByPage) ?: return
        _uiState.update {
            it.copy(
                annotationsByPage = result.first,
                canUndo = undoRedoManager.canUndo,
                canRedo = undoRedoManager.canRedo,
                isDirty = true,
                selectedAnnotationIds = emptySet(),
                selectedPageIndex = null
            )
        }
    }

    fun saveInPlace() {
        val doc = _uiState.value.activeDocument ?: return
        if (doc.isEncrypted) {
            _uiState.update { it.copy(snackbarMessage = "Encrypted PDFs cannot be modified.") }
            return
        }
        saveToUri(doc.sourceUri, includeEditableState = true, updateSourceUri = false)
    }

    fun saveToUri(targetUri: Uri, includeEditableState: Boolean, updateSourceUri: Boolean = true) {
        val state = _uiState.value
        val doc = state.activeDocument ?: return
        if (doc.isEncrypted) {
            _uiState.update { it.copy(snackbarMessage = "Encrypted PDFs are read-only.") }
            return
        }

        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }
            val encoded = withContext(Dispatchers.IO) {
                repository.encodeDualLayer(
                    cleanBaseBytes = doc.cleanBaseBytes,
                    annotationsByPage = state.annotationsByPage,
                    includeEditableState = includeEditableState
                )
            }
            if (encoded == null) {
                _uiState.update {
                    it.copy(isLoading = false, snackbarMessage = "Failed to encode PDF.")
                }
                return@launch
            }

            val writeResult = repository.writeValidatedPdfToUri(targetUri, encoded)
            if (writeResult.isSuccess) {
                val resolvedName = if (updateSourceUri) {
                    if (targetUri.scheme == "content") repository.takePersistablePermission(targetUri)
                    repository.resolveDisplayName(targetUri)
                } else {
                    doc.displayName
                }

                if (includeEditableState) {
                    repository.recordRecentDocument(
                        RecentPdfEntry(
                            uriString = targetUri.toString(),
                            displayName = resolvedName,
                            pageCount = doc.pageGeometries.size,
                            lastOpenedEpochMs = System.currentTimeMillis()
                        )
                    )
                }

                _uiState.update { cur ->
                    val nextDoc = if (updateSourceUri && includeEditableState) {
                        doc.copy(sourceUri = targetUri, displayName = resolvedName, canSaveInPlace = true)
                    } else {
                        doc
                    }
                    cur.copy(
                        isLoading = false,
                        activeDocument = nextDoc,
                        recentDocuments = repository.getRecentDocuments(),
                        isDirty = if (includeEditableState) false else cur.isDirty,
                        snackbarMessage = if (includeEditableState) {
                            "Saved $resolvedName"
                        } else {
                            "Exported flattened PDF: $resolvedName"
                        }
                    )
                }
            } else {
                _uiState.update {
                    it.copy(
                        isLoading = false,
                        snackbarMessage = "Save failed: ${writeResult.exceptionOrNull()?.message ?: "Unknown error"}"
                    )
                }
            }
        }
    }

    fun prepareShareIntent(onReady: (Intent) -> Unit) {
        val state = _uiState.value
        val doc = state.activeDocument ?: return
        viewModelScope.launch {
            val shareUri = withContext(Dispatchers.IO) {
                val app = getApplication<Application>()
                val shareDir = File(app.cacheDir, "share").apply { mkdirs() }
                val safeName = doc.displayName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                    .let { if (it.lowercase().endsWith(".pdf")) it else "$it.pdf" }
                val outFile = File(shareDir, safeName)

                val bytes = if (doc.isEncrypted) {
                    doc.cleanBaseBytes
                } else {
                    repository.encodeDualLayer(
                        cleanBaseBytes = doc.cleanBaseBytes,
                        annotationsByPage = state.annotationsByPage,
                        includeEditableState = true
                    ) ?: doc.cleanBaseBytes
                }
                outFile.writeBytes(bytes)
                FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", outFile)
            }
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                putExtra(Intent.EXTRA_STREAM, shareUri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            onReady(Intent.createChooser(intent, "Share ${doc.displayName}"))
        }
    }

    private fun applyAction(action: AnnotationAction) {
        undoRedoManager.record(action)
        val current = _uiState.value.annotationsByPage
        val pageList = current[action.pageIndex].orEmpty().toMutableList()
        when (action) {
            is AnnotationAction.Add -> {
                val ids = pageList.map { it.id }.toSet()
                for (a in action.annotations) {
                    if (a.id !in ids) pageList.add(a)
                }
            }
            is AnnotationAction.Remove -> {
                val ids = action.annotations.map { it.id }.toSet()
                pageList.removeAll { it.id in ids }
            }
            is AnnotationAction.Replace -> {
                val ids = action.removed.map { it.id }.toSet()
                pageList.removeAll { it.id in ids }
                pageList.addAll(action.added)
            }
            is AnnotationAction.Update -> {
                val map = action.updated.associateBy { it.id }
                for (i in pageList.indices) {
                    val rep = map[pageList[i].id]
                    if (rep != null) pageList[i] = rep
                }
            }
        }
        val nextMap = current.toMutableMap()
        if (pageList.isEmpty()) nextMap.remove(action.pageIndex) else nextMap[action.pageIndex] = pageList
        _uiState.update {
            it.copy(
                annotationsByPage = nextMap,
                canUndo = undoRedoManager.canUndo,
                canRedo = undoRedoManager.canRedo,
                isDirty = true
            )
        }
    }

    override fun onCleared() {
        super.onCleared()
        renderEngine.close()
    }

    companion object {
        const val BASE_RENDER_SCALE = 1.75f
        const val BASE_RENDER_MAX_DIM_PX = 1920

        fun resizeShapeInDisplaySpace(
            shape: MacPDFAnnotation.Shape,
            geometry: PdfPageGeometry,
            handle: ResizeHandle,
            deltaDisplayX: Double,
            deltaDisplayY: Double,
            renderedWidth: Double,
            renderedHeight: Double
        ): MacPDFAnnotation.Shape {
            val mapper = PdfPageCoordinateMapper(geometry)
            val disp = mapper.pdfRectToDisplay(shape.bounds, renderedWidth, renderedHeight)
            var left = disp.minX
            var top = disp.minY
            var right = disp.maxX
            var bottom = disp.maxY

            when (handle) {
                ResizeHandle.TOP_LEFT -> { left += deltaDisplayX; top += deltaDisplayY }
                ResizeHandle.TOP -> { top += deltaDisplayY }
                ResizeHandle.TOP_RIGHT -> { right += deltaDisplayX; top += deltaDisplayY }
                ResizeHandle.RIGHT -> { right += deltaDisplayX }
                ResizeHandle.BOTTOM_RIGHT -> { right += deltaDisplayX; bottom += deltaDisplayY }
                ResizeHandle.BOTTOM -> { bottom += deltaDisplayY }
                ResizeHandle.BOTTOM_LEFT -> { left += deltaDisplayX; bottom += deltaDisplayY }
                ResizeHandle.LEFT -> { left += deltaDisplayX }
            }

            val minDisplaySize = max(1.0, 10.0 * mapper.displayScale(renderedWidth))
            if (right - left < minDisplaySize) {
                if (handle == ResizeHandle.LEFT || handle == ResizeHandle.TOP_LEFT || handle == ResizeHandle.BOTTOM_LEFT) {
                    left = right - minDisplaySize
                } else {
                    right = left + minDisplaySize
                }
            }
            if (bottom - top < minDisplaySize) {
                if (handle == ResizeHandle.TOP || handle == ResizeHandle.TOP_LEFT || handle == ResizeHandle.TOP_RIGHT) {
                    top = bottom - minDisplaySize
                } else {
                    bottom = top + minDisplaySize
                }
            }

            val nextBounds = mapper.displayRectToPdf(left, top, right, bottom, renderedWidth, renderedHeight)
            return shape.copy(bounds = nextBounds)
        }
    }
}
