package com.binoy.macpdf.ui.reader

import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.data.pdf.PdfBoxBridge
import com.binoy.macpdf.data.pdf.PdfPageCoordinateMapper
import com.binoy.macpdf.data.pdf.PdfPageGeometry
import com.binoy.macpdf.data.pdf.PdfTextWord
import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ReadingTheme
import com.binoy.macpdf.domain.model.ShapeKind
import com.binoy.macpdf.domain.model.ToolConfigSnapshot
import com.binoy.macpdf.domain.model.ToolType
import com.binoy.macpdf.ui.components.AnnotationOverlayCanvas
import com.binoy.macpdf.ui.components.AnnotationToolbar
import com.binoy.macpdf.ui.components.FreeTextEditorDialog
import com.binoy.macpdf.ui.components.LiveGestureOverlay
import com.binoy.macpdf.ui.components.OutlineSheet
import com.binoy.macpdf.ui.components.PageGridSheet
import com.binoy.macpdf.ui.components.ReaderTopBar
import com.binoy.macpdf.ui.components.ResizeHandle
import com.binoy.macpdf.ui.components.hitTestResizeHandle
import com.binoy.macpdf.ui.theme.GoldenGateColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

@Composable
fun PdfReaderScreen(
    uiState: ReaderUiState,
    viewModel: ReaderViewModel,
    onRequestSaveAs: () -> Unit,
    onRequestExportFlattened: () -> Unit,
    onSharePdf: () -> Unit,
    onCheckUpdatesClick: () -> Unit = {}
) {
    val doc = uiState.activeDocument ?: return
    val snackbarHostState = remember { SnackbarHostState() }
    val coroutineScope = rememberCoroutineScope()
    val lazyListState = rememberLazyListState()
    val configuration = LocalConfiguration.current
    val isLandscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    var showPageGrid by remember { mutableStateOf(false) }
    var showOutline by remember { mutableStateOf(false) }
    var showJumpDialog by remember { mutableStateOf(false) }

    var zoomScale by remember { mutableFloatStateOf(1.0f) }
    var panX by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(doc.documentId) {
        zoomScale = 1.0f
        panX = 0f
        lazyListState.scrollToItem(0)
    }

    LaunchedEffect(uiState.snackbarMessage) {
        val msg = uiState.snackbarMessage
        if (msg != null) {
            snackbarHostState.showSnackbar(msg)
            viewModel.consumeSnackbar()
        }
    }

    // Track current visible page index cleanly
    val firstVisiblePage by remember {
        derivedStateOf { lazyListState.firstVisibleItemIndex }
    }
    LaunchedEffect(firstVisiblePage) {
        viewModel.updateCurrentPage(firstVisiblePage)
    }

    BackHandler {
        viewModel.requestCloseDocument()
    }

    val canvasBgColor = when (uiState.readingTheme) {
        ReadingTheme.LIGHT -> GoldenGateColors.CanvasLight
        ReadingTheme.DARK -> GoldenGateColors.CanvasDark
        ReadingTheme.SEPIA -> GoldenGateColors.SepiaCanvas
    }

    val isDarkChrome = uiState.readingTheme == ReadingTheme.DARK

    Scaffold(
        snackbarHost = { SnackbarHost(hostState = snackbarHostState) },
        containerColor = canvasBgColor
    ) { innerPadding ->
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .background(canvasBgColor)
                .padding(horizontal = 0.dp)
        ) {
            val density = LocalDensity.current
            val endRailReserveDp = if (isLandscape && uiState.isHudVisible) 90.dp else 0.dp
            val viewportWidthPx = with(density) { (maxWidth - endRailReserveDp).toPx() }.coerceAtLeast(120f)
            val viewportHeightPx = with(density) { maxHeight.toPx() }
            val horizontalPadPx = with(density) { 20.dp.toPx() }
            val basePageWidthPx = max(120f, viewportWidthPx - horizontalPadPx)

            fun clampPanX(targetPan: Float, scale: Float): Float {
                val pageW = basePageWidthPx * scale
                return if (pageW <= viewportWidthPx) {
                    0f
                } else {
                    val maxOffset = (pageW - viewportWidthPx) / 2f + 24f
                    targetPan.coerceIn(-maxOffset, maxOffset)
                }
            }

            LaunchedEffect(viewportWidthPx, isLandscape) {
                panX = clampPanX(panX, zoomScale)
            }

            // Pinch-to-zoom & 2-finger pan overlay across the whole viewport
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(Unit) {
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false)
                            var transforming = false
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                val pressed = event.changes.count { it.pressed }
                                if (pressed == 0) break
                                if (pressed >= 2) {
                                    transforming = true
                                    val zoomChange = event.calculateZoom()
                                    val pan = event.calculatePan()
                                    val nextZoom = (zoomScale * zoomChange).coerceIn(0.5f, 6.0f)
                                    zoomScale = nextZoom
                                    panX = clampPanX(panX + pan.x, nextZoom)
                                    if (abs(pan.y) > 0.25f) {
                                        lazyListState.dispatchRawDelta(-pan.y)
                                    }
                                    event.changes.forEach { if (it.positionChanged()) it.consume() }
                                } else if (transforming) {
                                    event.changes.forEach { it.consume() }
                                }
                            }
                        }
                    }
                    .then(
                        if (uiState.toolConfig.tool == ToolType.SELECT) {
                            Modifier
                                .pointerInput(zoomScale) {
                                    detectTapGestures(
                                        onDoubleTap = {
                                            val target = if (zoomScale > 1.35f) 1.0f else 2.5f
                                            zoomScale = target
                                            panX = clampPanX(if (target <= 1.05f) 0f else panX, target)
                                        }
                                    )
                                }
                                .pointerInput(zoomScale) {
                                    if (zoomScale > 1.05f) {
                                        detectHorizontalDragGestures { _, dragAmount ->
                                            panX = clampPanX(panX + dragAmount, zoomScale)
                                        }
                                    }
                                }
                        } else {
                            Modifier
                        }
                    )
            ) {
                val topContentPad = if (isLandscape) {
                    innerPadding.calculateTopPadding() + if (uiState.isHudVisible) 48.dp else 10.dp
                } else {
                    innerPadding.calculateTopPadding() + if (uiState.isHudVisible) 68.dp else 14.dp
                }
                val bottomContentPad = if (isLandscape) {
                    innerPadding.calculateBottomPadding() + 14.dp
                } else {
                    innerPadding.calculateBottomPadding() + if (uiState.isHudVisible) 136.dp else 18.dp
                }

                LazyColumn(
                    state = lazyListState,
                    userScrollEnabled = uiState.toolConfig.tool == ToolType.SELECT,
                    contentPadding = PaddingValues(
                        top = topContentPad,
                        bottom = bottomContentPad,
                        end = endRailReserveDp
                    ),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier
                        .fillMaxSize()
                        .testTag("pdf_pages_list")
                ) {
                    items(
                        count = doc.pageGeometries.size,
                        key = { idx -> "${doc.documentId}_$idx" }
                    ) { pageIdx ->
                        val geom = doc.pageGeometries[pageIdx]
                        val aspect = (geom.displayHeightPoints / max(1.0, geom.displayWidthPoints)).toFloat()
                        val pageWidthPx = basePageWidthPx * zoomScale
                        val pageHeightPx = pageWidthPx * aspect
                        val pageWidthDp = with(density) { pageWidthPx.toDp() }
                        val pageHeightDp = with(density) { pageHeightPx.toDp() }

                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(pageHeightDp),
                            contentAlignment = Alignment.TopCenter
                        ) {
                            PdfPageItem(
                                documentId = doc.documentId,
                                pageIndex = pageIdx,
                                geometry = geom,
                                pageWidthPx = pageWidthPx,
                                pageHeightPx = pageHeightPx,
                                viewportWidthPx = viewportWidthPx,
                                viewportHeightPx = viewportHeightPx,
                                panX = panX,
                                lazyListState = lazyListState,
                                zoomScale = zoomScale,
                                readingTheme = uiState.readingTheme,
                                annotations = uiState.annotationsByPage[pageIdx].orEmpty(),
                                selectedAnnotationIds = if (uiState.selectedPageIndex == pageIdx) {
                                    uiState.selectedAnnotationIds
                                } else {
                                    emptySet()
                                },
                                toolConfig = uiState.toolConfig,
                                isReadOnly = doc.isEncrypted,
                                getCachedBase = { viewModel.getCachedPageBase(it) },
                                renderBase = { viewModel.renderPageBase(it) },
                                renderTile = { p, fw, fh, cl, ct, tw, th ->
                                    viewModel.renderHighZoomTile(p, fw, fh, cl, ct, tw, th)
                                },
                                loadWords = { viewModel.getWordsForPage(it) },
                                onSelectAnnotation = { p, id -> viewModel.selectAnnotation(p, id) },
                                onClearSelection = { viewModel.clearSelection() },
                                onMoveSelected = { p, dx, dy -> viewModel.commitMoveSelected(p, dx, dy) },
                                onResizeShape = { p, id, handle, dxDisp, dyDisp, rw, rh ->
                                    viewModel.commitResizeShape(p, id, handle, dxDisp, dyDisp, rw, rh)
                                },
                                onOpenNewFreeText = { p, pt -> viewModel.openNewFreeTextDialog(p, pt) },
                                onOpenEditFreeText = { p, ft -> viewModel.openEditFreeTextDialog(p, ft) },
                                onCommitMarkupQuads = { p, q -> viewModel.commitMarkupFromQuads(p, q) },
                                onCommitInkStroke = { p, pts -> viewModel.commitInkStroke(p, pts) },
                                onCommitShapeRect = { p, rect -> viewModel.commitShapeRect(p, rect) },
                                onBeginErase = { viewModel.beginEraseSession(it) },
                                onEraseStep = { p, pt -> viewModel.eraseStep(p, pt) },
                                onEndErase = { viewModel.endEraseSession() },
                                onSelectLassoRect = { p, rect -> viewModel.selectLassoRect(p, rect) },
                                modifier = Modifier
                                    .requiredSize(pageWidthDp, pageHeightDp)
                                    .offset { IntOffset(panX.roundToInt(), 0) }
                            )
                        }
                    }
                }
            }

            // Collapsible Top Bar
            AnimatedVisibility(
                visible = uiState.isHudVisible,
                enter = fadeIn() + slideInVertically { -it },
                exit = fadeOut() + slideOutVertically { -it },
                modifier = Modifier.align(Alignment.TopCenter)
            ) {
                ReaderTopBar(
                    documentTitle = doc.displayName,
                    isDirty = uiState.isDirty,
                    isReadOnly = doc.isEncrypted,
                    canUndo = uiState.canUndo,
                    canRedo = uiState.canRedo,
                    readingTheme = uiState.readingTheme,
                    canSaveInPlace = doc.canSaveInPlace,
                    onBackClick = { viewModel.requestCloseDocument() },
                    onUndoClick = { viewModel.undo() },
                    onRedoClick = { viewModel.redo() },
                    onCycleReadingTheme = { viewModel.cycleReadingTheme() },
                    onOpenPageGrid = { showPageGrid = true },
                    onOpenOutline = { showOutline = true },
                    onSaveClick = { viewModel.saveInPlace() },
                    onSaveAsClick = onRequestSaveAs,
                    onExportFlattenedClick = onRequestExportFlattened,
                    onShareClick = onSharePdf,
                    onCollapseHudClick = { viewModel.setHudVisible(false) },
                    isLandscape = isLandscape,
                    onCheckUpdatesClick = onCheckUpdatesClick
                )
            }

            // Unobtrusive top-center restore pill when HUD is collapsed
            AnimatedVisibility(
                visible = !uiState.isHudVisible,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 8.dp)
            ) {
                Surface(
                    shape = CircleShape,
                    color = MaterialTheme.colorScheme.surface.copy(alpha = 0.85f),
                    shadowElevation = 4.dp,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { viewModel.setHudVisible(true) }
                        .testTag("btn_restore_hud")
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.KeyboardArrowDown,
                            contentDescription = "Show Toolbar",
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(modifier = Modifier.width(4.dp))
                        Text("Toolbar", style = MaterialTheme.typography.labelMedium)
                    }
                }
            }

            // Landscape auto-rotation side rail toolbar
            if (isLandscape) {
                AnimatedVisibility(
                    visible = uiState.isHudVisible,
                    enter = fadeIn() + slideInHorizontally { it },
                    exit = fadeOut() + slideOutHorizontally { it },
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .padding(top = innerPadding.calculateTopPadding() + 44.dp)
                ) {
                    AnnotationToolbar(
                        toolConfig = uiState.toolConfig,
                        isReadOnly = doc.isEncrypted,
                        onSelectTool = { viewModel.selectTool(it) },
                        onSelectShapeKind = { viewModel.selectShapeKind(it) },
                        onToggleShapeFill = { viewModel.toggleShapeHighlightFill() },
                        onSelectEraserMode = { viewModel.selectEraserMode(it) },
                        onChangeColor = { viewModel.setActiveColor(it) },
                        onChangeSize = { viewModel.setActiveSize(it) },
                        isDark = isDarkChrome,
                        isLandscape = true
                    )
                }
            }

            // Page jump pill + Selection quick actions + Portrait 2-row bottom dock
            Column(
                modifier = Modifier
                    .align(if (isLandscape) Alignment.BottomStart else Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(end = if (isLandscape) endRailReserveDp else 0.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    // Selection quick action pill
                    if (uiState.selectedAnnotationIds.isNotEmpty()) {
                        val selectedAnns = uiState.selectedPageIndex?.let { idx ->
                            uiState.annotationsByPage[idx].orEmpty()
                                .filter { it.id in uiState.selectedAnnotationIds }
                        }.orEmpty()
                        val singleFreeText = selectedAnns.singleOrNull() as? MacPDFAnnotation.FreeText

                        Surface(
                            shape = RoundedCornerShape(20.dp),
                            color = MaterialTheme.colorScheme.surface,
                            shadowElevation = 6.dp
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    text = "${selectedAnns.size} selected",
                                    style = MaterialTheme.typography.labelMedium
                                )
                                if (singleFreeText != null && uiState.selectedPageIndex != null) {
                                    TextButton(
                                        onClick = {
                                            viewModel.openEditFreeTextDialog(
                                                uiState.selectedPageIndex,
                                                singleFreeText
                                            )
                                        }
                                    ) {
                                        Icon(Icons.Default.Edit, null, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(4.dp))
                                        Text("Edit")
                                    }
                                }
                                TextButton(onClick = { viewModel.deleteSelectedAnnotations() }) {
                                    Icon(
                                        Icons.Default.Delete,
                                        null,
                                        tint = MaterialTheme.colorScheme.error,
                                        modifier = Modifier.size(16.dp)
                                    )
                                    Spacer(Modifier.width(4.dp))
                                    Text("Delete", color = MaterialTheme.colorScheme.error)
                                }
                                TextButton(onClick = { viewModel.clearSelection() }) {
                                    Icon(Icons.Default.Close, null, modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    } else {
                        Spacer(modifier = Modifier.width(1.dp))
                    }

                    // Page jump indicator pill ("3 / 12")
                    Surface(
                        shape = RoundedCornerShape(16.dp),
                        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.90f),
                        shadowElevation = 4.dp,
                        modifier = Modifier
                            .clip(RoundedCornerShape(16.dp))
                            .clickable { showJumpDialog = true }
                            .testTag("page_jump_pill")
                    ) {
                        Text(
                            text = "${uiState.currentPageIndex + 1} / ${doc.pageGeometries.size}",
                            style = MaterialTheme.typography.labelMedium,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
                        )
                    }
                }

                if (!isLandscape) {
                    AnimatedVisibility(
                        visible = uiState.isHudVisible,
                        enter = fadeIn() + slideInVertically { it },
                        exit = fadeOut() + slideOutVertically { it }
                    ) {
                        AnnotationToolbar(
                            toolConfig = uiState.toolConfig,
                            isReadOnly = doc.isEncrypted,
                            onSelectTool = { viewModel.selectTool(it) },
                            onSelectShapeKind = { viewModel.selectShapeKind(it) },
                            onToggleShapeFill = { viewModel.toggleShapeHighlightFill() },
                            onSelectEraserMode = { viewModel.selectEraserMode(it) },
                            onChangeColor = { viewModel.setActiveColor(it) },
                            onChangeSize = { viewModel.setActiveSize(it) },
                            isDark = isDarkChrome,
                            isLandscape = false
                        )
                    }
                }
            }

            if (uiState.isLoading) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color.Black.copy(alpha = 0.25f)),
                    contentAlignment = Alignment.Center
                ) {
                    CircularProgressIndicator()
                }
            }
        }
    }

    if (showPageGrid) {
        PageGridSheet(
            pageCount = doc.pageGeometries.size,
            currentPageIndex = uiState.currentPageIndex,
            annotationsByPage = uiState.annotationsByPage,
            renderThumbnail = { viewModel.renderThumbnail(it) },
            onSelectPage = { target ->
                coroutineScope.launch {
                    lazyListState.scrollToItem(target)
                    viewModel.updateCurrentPage(target)
                }
            },
            onDismiss = { showPageGrid = false }
        )
    }

    if (showOutline) {
        OutlineSheet(
            outline = doc.outline,
            onSelectPage = { target ->
                coroutineScope.launch {
                    lazyListState.scrollToItem(target)
                    viewModel.updateCurrentPage(target)
                }
            },
            onDismiss = { showOutline = false }
        )
    }

    if (showJumpDialog) {
        JumpToPageDialog(
            currentPage = uiState.currentPageIndex + 1,
            pageCount = doc.pageGeometries.size,
            onJump = { pageOneBased ->
                val idx = (pageOneBased - 1).coerceIn(0, doc.pageGeometries.size - 1)
                showJumpDialog = false
                coroutineScope.launch {
                    lazyListState.scrollToItem(idx)
                    viewModel.updateCurrentPage(idx)
                }
            },
            onDismiss = { showJumpDialog = false }
        )
    }

    uiState.freeTextEditor?.let { editor ->
        FreeTextEditorDialog(
            initialText = editor.initialText,
            initialFontSize = editor.initialFontSize,
            initialAlignment = editor.initialAlignment,
            isNew = editor.existingAnnotation == null,
            onSave = { text, fontSize, align ->
                viewModel.saveFreeTextFromDialog(text, fontSize, align)
            },
            onDelete = if (editor.existingAnnotation != null) {
                { viewModel.deleteFreeTextFromDialog() }
            } else {
                null
            },
            onDismiss = { viewModel.dismissFreeTextDialog() }
        )
    }

    if (uiState.showConfirmCloseDialog) {
        AlertDialog(
            onDismissRequest = { viewModel.dismissCloseDialog() },
            title = { Text("Unsaved Annotations") },
            text = { Text("You have unsaved changes. Save before closing this PDF?") },
            confirmButton = {
                if (doc.canSaveInPlace && !doc.isEncrypted) {
                    Button(
                        onClick = {
                            viewModel.saveInPlace()
                            viewModel.closeDocumentNow()
                        }
                    ) {
                        Text("Save & Close")
                    }
                } else {
                    Button(onClick = { viewModel.closeDocumentNow() }) {
                        Text("Discard & Close")
                    }
                }
            },
            dismissButton = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (doc.canSaveInPlace && !doc.isEncrypted) {
                        TextButton(onClick = { viewModel.closeDocumentNow() }) {
                            Text("Discard", color = MaterialTheme.colorScheme.error)
                        }
                    }
                    TextButton(onClick = { viewModel.dismissCloseDialog() }) {
                        Text("Cancel")
                    }
                }
            }
        )
    }
}

@Composable
internal fun PdfPageItem(
    documentId: String,
    pageIndex: Int,
    geometry: PdfPageGeometry,
    pageWidthPx: Float,
    pageHeightPx: Float,
    viewportWidthPx: Float,
    viewportHeightPx: Float,
    panX: Float,
    lazyListState: LazyListState,
    zoomScale: Float,
    readingTheme: ReadingTheme,
    annotations: List<MacPDFAnnotation>,
    selectedAnnotationIds: Set<String>,
    toolConfig: ToolConfigSnapshot,
    isReadOnly: Boolean,
    getCachedBase: (Int) -> Bitmap? = { null },
    renderBase: suspend (Int) -> Bitmap?,
    renderTile: suspend (Int, Int, Int, Int, Int, Int, Int) -> Bitmap?,
    loadWords: suspend (Int) -> List<PdfTextWord>,
    onSelectAnnotation: (Int, String) -> Unit,
    onClearSelection: () -> Unit,
    onMoveSelected: (Int, Double, Double) -> Unit,
    onResizeShape: (Int, String, ResizeHandle, Double, Double, Double, Double) -> Unit,
    onOpenNewFreeText: (Int, PdfPoint) -> Unit,
    onOpenEditFreeText: (Int, MacPDFAnnotation.FreeText) -> Unit,
    onCommitMarkupQuads: (Int, List<com.binoy.macpdf.domain.model.PdfQuad>) -> Unit,
    onCommitInkStroke: (Int, List<PdfPoint>) -> Unit,
    onCommitShapeRect: (Int, PdfRect) -> Unit,
    onBeginErase: (Int) -> Unit,
    onEraseStep: (Int, PdfPoint) -> Unit,
    onEndErase: () -> Unit,
    onSelectLassoRect: (Int, PdfRect) -> Unit,
    modifier: Modifier = Modifier
) {
    val mapper = remember(documentId, geometry) { PdfPageCoordinateMapper(geometry) }
    var baseBitmap by remember(documentId, pageIndex) { mutableStateOf(getCachedBase(pageIndex)) }
    var highZoomTile by remember(documentId, pageIndex) { mutableStateOf<HighZoomTileState?>(null) }
    var pageWords by remember(documentId, pageIndex) { mutableStateOf<List<PdfTextWord>>(emptyList()) }
    val liveOverlayState = remember(documentId, pageIndex) { mutableStateOf<LiveGestureOverlay?>(null) }

    // Keep latest mutable references for pointerInput blocks
    val latestAnnotations by rememberUpdatedState(annotations)
    val latestSelectedIds by rememberUpdatedState(selectedAnnotationIds)
    val latestToolConfig by rememberUpdatedState(toolConfig)
    val latestWidthPx by rememberUpdatedState(pageWidthPx)
    val latestHeightPx by rememberUpdatedState(pageHeightPx)
    val latestWords by rememberUpdatedState(pageWords)

    LaunchedEffect(documentId, pageIndex) {
        val cached = getCachedBase(pageIndex)
        baseBitmap = cached
        highZoomTile = null
        pageWords = emptyList()
        liveOverlayState.value = null
        if (cached == null) {
            baseBitmap = renderBase(pageIndex)
        }
    }

    LaunchedEffect(documentId, pageIndex, toolConfig.tool) {
        if (toolConfig.tool == ToolType.HIGHLIGHT ||
            toolConfig.tool == ToolType.UNDERLINE ||
            toolConfig.tool == ToolType.STRIKEOUT
        ) {
            if (pageWords.isEmpty()) {
                pageWords = loadWords(pageIndex)
            }
        }
    }

    // High-zoom crisp tile re-rendering for zoom >= 2.5x
    LaunchedEffect(documentId, pageIndex, zoomScale, panX, pageWidthPx, pageHeightPx) {
        if (zoomScale < 2.5f) {
            highZoomTile = null
            return@LaunchedEffect
        }
        snapshotFlow {
            lazyListState.layoutInfo.visibleItemsInfo.firstOrNull { it.index == pageIndex }?.offset?.toFloat() ?: 0f
        }.collectLatest { itemOffsetYPx ->
            delay(90)
            val fullW = pageWidthPx.roundToInt().coerceAtLeast(1)
            val fullH = pageHeightPx.roundToInt().coerceAtLeast(1)
            val pageLeftInViewport = (viewportWidthPx - pageWidthPx) / 2f + panX
            val pageTopInViewport = itemOffsetYPx

            val visLeft = max(0f, -pageLeftInViewport)
            val visTop = max(0f, -pageTopInViewport)
            val visRight = min(pageWidthPx, viewportWidthPx - pageLeftInViewport)
            val visBottom = min(pageHeightPx, viewportHeightPx - pageTopInViewport)

            if (visRight > visLeft + 8f && visBottom > visTop + 8f) {
                val clipL = visLeft.roundToInt().coerceIn(0, fullW - 1)
                val clipT = visTop.roundToInt().coerceIn(0, fullH - 1)
                val tileW = (visRight - visLeft).roundToInt().coerceIn(1, min(2000, fullW - clipL))
                val tileH = (visBottom - visTop).roundToInt().coerceIn(1, min(2000, fullH - clipT))

                val bmp = renderTile(
                    pageIndex,
                    fullW,
                    fullH,
                    clipL,
                    clipT,
                    tileW,
                    tileH
                )
                if (bmp != null) {
                    highZoomTile = HighZoomTileState(bmp, clipL, clipT, tileW, tileH)
                }
            }
        }
    }

    val coroutineScope = rememberCoroutineScope()
    val density = LocalDensity.current

    Box(
        modifier = modifier
            .shadow(4.dp, RoundedCornerShape(4.dp))
            .clip(RoundedCornerShape(4.dp))
            .background(Color.White)
    ) {
        // Offscreen compositing layer so BlendMode.Multiply blends directly against the page bitmap
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        ) {
            val bmp = baseBitmap
            val imageBitmap = remember(bmp) {
                bmp?.takeIf { !it.isRecycled }?.asImageBitmap()
            }
            if (imageBitmap != null) {
                Image(
                    bitmap = imageBitmap,
                    contentDescription = "PDF Page ${pageIndex + 1}",
                    contentScale = ContentScale.FillBounds,
                    modifier = Modifier.fillMaxSize()
                )
            }

            val tile = highZoomTile
            val tileImageBitmap = remember(tile) {
                tile?.bitmap?.takeIf { !it.isRecycled }?.asImageBitmap()
            }
            if (tile != null && tileImageBitmap != null) {
                val tileWDp = with(density) { tile.tileW.toDp() }
                val tileHDp = with(density) { tile.tileH.toDp() }
                Image(
                    bitmap = tileImageBitmap,
                    contentDescription = null,
                    contentScale = ContentScale.FillBounds,
                    modifier = Modifier
                        .offset { IntOffset(tile.clipLeft, tile.clipTop) }
                        .requiredSize(tileWDp, tileHDp)
                )
            }

            PageAnnotationLayer(
                mapper = mapper,
                annotations = annotations,
                selectedIds = selectedAnnotationIds,
                liveOverlayState = liveOverlayState,
                modifier = Modifier.fillMaxSize()
            )
        }

        // Safe non-destructive reading theme tint applied *after* BlendMode.Multiply compositing
        when (readingTheme) {
            ReadingTheme.DARK -> Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.03f))
            )
            ReadingTheme.SEPIA -> Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0x1EEAD9B8))
            )
            ReadingTheme.LIGHT -> Unit
        }

        // Interactive page gesture layer
        if (!isReadOnly) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(documentId, pageIndex, latestToolConfig.tool) {
                        val activeTool = latestToolConfig.tool
                        if (activeTool == ToolType.SELECT) {
                            awaitEachGesture {
                                val down = awaitFirstDown(requireUnconsumed = false)
                                val rw = latestWidthPx.toDouble()
                                val rh = latestHeightPx.toDouble()
                                val scale = mapper.displayScale(rw)
                                val downPdf = mapper.displayToPdf(down.position.x.toDouble(), down.position.y.toDouble(), rw, rh)

                                val selectedId = latestSelectedIds.singleOrNull()
                                val selectedShape = latestAnnotations.firstOrNull { it.id == selectedId } as? MacPDFAnnotation.Shape
                                val resizeHandle = if (selectedShape != null) {
                                    hitTestResizeHandle(mapper, selectedShape, down.position.x, down.position.y, rw, rh)
                                } else null

                                val hitSelectedBody = latestAnnotations.any {
                                    it.id in latestSelectedIds && AnnotationGeometry.hitTest(it, downPdf, 14.0 / max(0.3, scale))
                                }

                                if (resizeHandle != null || hitSelectedBody) {
                                    down.consume()
                                    var totalDxPx = 0f
                                    var totalDyPx = 0f
                                    var moved = false
                                    while (true) {
                                        val ev = awaitPointerEvent()
                                        if (ev.changes.count { it.pressed } >= 2) break
                                        val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                                        if (!ch.pressed) {
                                            if (moved) {
                                                if (resizeHandle != null && selectedShape != null) {
                                                    onResizeShape(
                                                        pageIndex,
                                                        selectedShape.id,
                                                        resizeHandle,
                                                        totalDxPx.toDouble(),
                                                        totalDyPx.toDouble(),
                                                        rw,
                                                        rh
                                                    )
                                                } else {
                                                    val deltaPdf = mapper.displayDeltaToPdf(
                                                        totalDxPx.toDouble(),
                                                        totalDyPx.toDouble(),
                                                        rw,
                                                        rh
                                                    )
                                                    onMoveSelected(pageIndex, deltaPdf.x, deltaPdf.y)
                                                }
                                            }
                                            break
                                        }
                                        val delta = ch.position - ch.previousPosition
                                        if (hypot(delta.x, delta.y) > 0.5f) {
                                            moved = true
                                            totalDxPx += delta.x
                                            totalDyPx += delta.y
                                            ch.consume()
                                        }
                                    }
                                    if (!moved && hitSelectedBody) {
                                        val singleFt = latestAnnotations.firstOrNull { it.id == selectedId } as? MacPDFAnnotation.FreeText
                                        if (singleFt != null) {
                                            onOpenEditFreeText(pageIndex, singleFt)
                                        }
                                    }
                                } else {
                                    // Tap detection without blocking LazyColumn scroll
                                    var totalMove = 0f
                                    var upTime = down.uptimeMillis
                                    while (true) {
                                        val ev = awaitPointerEvent()
                                        if (ev.changes.count { it.pressed } >= 2) {
                                            totalMove = 999f
                                            break
                                        }
                                        val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                                        totalMove += hypot(
                                            ch.position.x - ch.previousPosition.x,
                                            ch.position.y - ch.previousPosition.y
                                        )
                                        upTime = ch.uptimeMillis
                                        if (!ch.pressed) break
                                    }
                                    if (totalMove < 12f && (upTime - down.uptimeMillis) < 350L) {
                                        val hit = latestAnnotations.asReversed().firstOrNull {
                                            AnnotationGeometry.hitTest(it, downPdf, 14.0 / max(0.3, scale))
                                        }
                                        if (hit != null) {
                                            onSelectAnnotation(pageIndex, hit.id)
                                        } else if (latestSelectedIds.isNotEmpty()) {
                                            onClearSelection()
                                        }
                                    }
                                }
                            }
                        } else {
                            // Dedicated 1-finger annotation tool gesture (2-finger cancels into pan/zoom)
                            awaitEachGesture {
                                val down = awaitFirstDown(requireUnconsumed = true)
                                val cfg = latestToolConfig
                                val rw = latestWidthPx.toDouble()
                                val rh = latestHeightPx.toDouble()
                                val startPdf = mapper.displayToPdf(down.position.x.toDouble(), down.position.y.toDouble(), rw, rh)

                                if (cfg.tool == ToolType.TEXT) {
                                    down.consume()
                                    val existingFt = latestAnnotations.asReversed()
                                        .filterIsInstance<MacPDFAnnotation.FreeText>()
                                        .firstOrNull { AnnotationGeometry.hitTest(it, startPdf, 10.0) }
                                    if (existingFt != null) {
                                        onOpenEditFreeText(pageIndex, existingFt)
                                    } else {
                                        onOpenNewFreeText(pageIndex, startPdf)
                                    }
                                    return@awaitEachGesture
                                }

                                if ((cfg.tool == ToolType.HIGHLIGHT || cfg.tool == ToolType.UNDERLINE || cfg.tool == ToolType.STRIKEOUT) &&
                                    latestWords.isEmpty()
                                ) {
                                    coroutineScope.launch {
                                        pageWords = loadWords(pageIndex)
                                    }
                                }

                                if (cfg.tool == ToolType.ERASER) {
                                    onBeginErase(pageIndex)
                                    onEraseStep(pageIndex, startPdf)
                                }

                                val inkPts = mutableListOf(startPdf)
                                var currentPdf = startPdf
                                var canceledByMultiTouch = false

                                liveOverlayState.value = buildLiveOverlay(
                                    cfg = cfg,
                                    startPdf = startPdf,
                                    currentPdf = currentPdf,
                                    inkPts = inkPts,
                                    words = latestWords
                                )

                                while (true) {
                                    val ev = awaitPointerEvent()
                                    if (ev.changes.count { it.pressed } >= 2) {
                                        canceledByMultiTouch = true
                                        liveOverlayState.value = null
                                        if (cfg.tool == ToolType.ERASER) onEndErase()
                                        break
                                    }
                                    val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                                    if (!ch.pressed) {
                                        ch.consume()
                                        break
                                    }
                                    ch.consume()
                                    currentPdf = mapper.displayToPdf(ch.position.x.toDouble(), ch.position.y.toDouble(), rw, rh)
                                    if (cfg.tool == ToolType.PEN || cfg.tool == ToolType.MARKER ||
                                        (cfg.tool == ToolType.SHAPE && cfg.shapeKind == ShapeKind.ARROW)
                                    ) {
                                        val prevPt = inkPts.lastOrNull()
                                        if (prevPt == null || hypot(currentPdf.x - prevPt.x, currentPdf.y - prevPt.y) >= 1.4) {
                                            inkPts.add(currentPdf)
                                        }
                                    } else if (cfg.tool == ToolType.ERASER) {
                                        onEraseStep(pageIndex, currentPdf)
                                    }
                                    liveOverlayState.value = buildLiveOverlay(
                                        cfg = cfg,
                                        startPdf = startPdf,
                                        currentPdf = currentPdf,
                                        inkPts = inkPts,
                                        words = latestWords
                                    )
                                }

                                liveOverlayState.value = null
                                if (!canceledByMultiTouch) {
                                    when (cfg.tool) {
                                        ToolType.HIGHLIGHT, ToolType.UNDERLINE, ToolType.STRIKEOUT -> {
                                            val quads = PdfBoxBridge.selectWordQuads(latestWords, startPdf, currentPdf)
                                            onCommitMarkupQuads(pageIndex, quads)
                                        }
                                        ToolType.PEN, ToolType.MARKER -> {
                                            onCommitInkStroke(pageIndex, inkPts)
                                        }
                                        ToolType.SHAPE -> {
                                            if (cfg.shapeKind == ShapeKind.ARROW) {
                                                onCommitInkStroke(pageIndex, inkPts)
                                            } else {
                                                val rect = PdfRect.fromMinMax(
                                                    min(startPdf.x, currentPdf.x),
                                                    min(startPdf.y, currentPdf.y),
                                                    max(startPdf.x, currentPdf.x),
                                                    max(startPdf.y, currentPdf.y)
                                                )
                                                onCommitShapeRect(pageIndex, rect)
                                            }
                                        }
                                        ToolType.ERASER -> onEndErase()
                                        ToolType.LASSO -> {
                                            val rect = PdfRect.fromMinMax(
                                                min(startPdf.x, currentPdf.x),
                                                min(startPdf.y, currentPdf.y),
                                                max(startPdf.x, currentPdf.x),
                                                max(startPdf.y, currentPdf.y)
                                            )
                                            onSelectLassoRect(pageIndex, rect)
                                        }
                                        else -> Unit
                                    }
                                }
                            }
                        }
                    }
            )
        }
    }
}

@Composable
private fun PageAnnotationLayer(
    mapper: PdfPageCoordinateMapper,
    annotations: List<MacPDFAnnotation>,
    selectedIds: Set<String>,
    liveOverlayState: androidx.compose.runtime.State<LiveGestureOverlay?>,
    modifier: Modifier = Modifier
) {
    AnnotationOverlayCanvas(
        mapper = mapper,
        annotations = annotations,
        selectedIds = selectedIds,
        liveOverlay = liveOverlayState.value,
        modifier = modifier
    )
}

private fun buildLiveOverlay(
    cfg: ToolConfigSnapshot,
    startPdf: PdfPoint,
    currentPdf: PdfPoint,
    inkPts: List<PdfPoint>,
    words: List<PdfTextWord>
): LiveGestureOverlay {
    val rect = PdfRect.fromMinMax(
        min(startPdf.x, currentPdf.x),
        min(startPdf.y, currentPdf.y),
        max(startPdf.x, currentPdf.x),
        max(startPdf.y, currentPdf.y)
    )
    val quads = if (cfg.tool == ToolType.HIGHLIGHT || cfg.tool == ToolType.UNDERLINE || cfg.tool == ToolType.STRIKEOUT) {
        PdfBoxBridge.selectWordQuads(words, startPdf, currentPdf)
    } else {
        emptyList()
    }
    return LiveGestureOverlay(
        activeTool = cfg.tool,
        shapeKind = cfg.shapeKind,
        shapeHighlightFill = cfg.highlightFillFor(),
        color = cfg.activeColor(),
        strokeWidthPt = cfg.sizeFor(cfg.tool),
        inkPoints = inkPts.toList(),
        shapeRect = if (cfg.tool == ToolType.SHAPE && cfg.shapeKind != ShapeKind.ARROW) rect else null,
        textQuads = quads,
        lassoRect = if (cfg.tool == ToolType.LASSO) rect else null,
        eraserPoint = if (cfg.tool == ToolType.ERASER) currentPdf else null,
        eraserRadiusPt = cfg.sizeFor(ToolType.ERASER)
    )
}

private data class HighZoomTileState(
    val bitmap: Bitmap,
    val clipLeft: Int,
    val clipTop: Int,
    val tileW: Int,
    val tileH: Int
)

@Composable
private fun JumpToPageDialog(
    currentPage: Int,
    pageCount: Int,
    onJump: (Int) -> Unit,
    onDismiss: () -> Unit
) {
    var input by remember { mutableStateOf(currentPage.toString()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Jump to Page") },
        text = {
            OutlinedTextField(
                value = input,
                onValueChange = { s -> input = s.filter { it.isDigit() } },
                label = { Text("Page (1–$pageCount)") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                singleLine = true
            )
        },
        confirmButton = {
            FilledTonalButton(
                onClick = {
                    val parsed = input.toIntOrNull() ?: currentPage
                    onJump(parsed.coerceIn(1, pageCount))
                }
            ) {
                Text("Go")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancel")
            }
        }
    )
}

@Composable
fun PasswordPromptDialog(
    state: PasswordPromptState,
    onSubmit: (String) -> Unit,
    onDismiss: () -> Unit
) {
    var password by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Password Required") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = if (state.isRetry) {
                        "Incorrect password for \"${state.displayName}\". Please try again."
                    } else {
                        "Enter the password to open \"${state.displayName}\" (read-only)."
                    },
                    style = MaterialTheme.typography.bodyMedium
                )
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text("PDF Password") },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true
                )
            }
        },
        confirmButton = {
            Button(
                onClick = { onSubmit(password) },
                enabled = password.isNotEmpty()
            ) {
                Text("Unlock")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancel")
            }
        }
    )
}
