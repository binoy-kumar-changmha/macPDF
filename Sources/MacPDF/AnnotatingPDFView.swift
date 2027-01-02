import AppKit
import PDFKit

final class AnnotatingPDFView: PDFView {
    private static let selectionAccent = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.94, green: 0.39, blue: 0.24, alpha: 1.0)
            : NSColor(srgbRed: 0.85, green: 0.31, blue: 0.16, alpha: 1.0)
    }

    private final class InlineTextEditor: NSTextView {
        var onCommit: (() -> Void)?
        var onCancel: (() -> Void)?
        var onTextChanged: (() -> Void)?
        var visualScale: CGFloat = 1.0

        override func draw(_ dirtyRect: NSRect) {
            let inv = 1.0 / max(0.05, visualScale)
            let borderRect = bounds.insetBy(dx: 0.75 * inv, dy: 0.75 * inv)
            let path = NSBezierPath(roundedRect: borderRect, xRadius: 4.0 * inv, yRadius: 4.0 * inv)
            let dash: [CGFloat] = [4.0 * inv, 3.0 * inv]
            path.setLineDash(dash, count: 2, phase: 0)
            path.lineWidth = 1.0 * inv
            AnnotatingPDFView.selectionAccent.withAlphaComponent(0.85).setStroke()
            path.stroke()
            super.draw(dirtyRect)
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Keypad Enter
                if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                    insertNewline(nil)
                } else {
                    onCommit?()
                }
                return
            }
            if event.keyCode == 53 { // Esc
                onCancel?()
                return
            }
            super.keyDown(with: event)
        }

        override func didChangeText() {
            super.didChangeText()
            onTextChanged?()
        }
    }

    private struct InlineEditSession {
        let editor: InlineTextEditor
        let page: PDFPage
        let topLeft: CGPoint
        let existing: PDFAnnotation?
        var fontSize: CGFloat
        var color: NSColor
        let alignment: NSTextAlignment
    }

    enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private enum ShapeInteraction {
        case none
        case drawingBoxOrCircle(page: PDFPage, start: CGPoint, current: CGPoint, shift: Bool)
        case drawingArrow(page: PDFPage, points: [CGPoint])
        case resizing(annotation: PDFAnnotation, page: PDFPage, handle: ResizeHandle, startBounds: CGRect, currentBounds: CGRect, startPoint: CGPoint, shift: Bool)
    }

    private enum SelectionInteraction {
        case none
        case marquee(page: PDFPage, start: CGPoint, current: CGPoint, additive: Bool, prior: [(annotation: PDFAnnotation, page: PDFPage)])
        case movingGroup(page: PDFPage, items: [(annotation: PDFAnnotation, startBounds: CGRect)], startPoint: CGPoint, currentDelta: CGPoint, moved: Bool, clickedFreeText: PDFAnnotation?)
    }

    private final class OverlayView: NSView {
        weak var owner: AnnotatingPDFView?
        private var trackingArea: NSTrackingArea?

        override var acceptsFirstResponder: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard bounds.contains(point), let owner = owner else { return nil }
            if let editor = owner.inlineEdit?.editor {
                let ptInEditor = editor.convert(point, from: self)
                if editor.bounds.contains(ptInEditor) {
                    return editor.hitTest(ptInEditor) ?? editor
                }
            }
            let ptInOwner = convert(point, to: owner)
            if owner.isPointOnScroller(pointInSelf: ptInOwner) {
                return nil
            }
            if owner.state.tool == .select {
                if owner.isDirectInteractionActive {
                    return self
                }
                if owner.shouldInterceptInSelectMode(atViewPoint: ptInOwner) {
                    return self
                }
                return nil
            }
            return self
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func draw(_ dirtyRect: NSRect) {
            owner?.drawOverlay(in: self)
        }

        override func mouseDown(with event: NSEvent) {
            owner?.handleOverlayMouseDown(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            owner?.handleOverlayMouseDragged(with: event)
        }

        override func mouseUp(with event: NSEvent) {
            owner?.handleOverlayMouseUp(with: event)
        }

        override func mouseMoved(with event: NSEvent) {
            owner?.handleOverlayMouseMoved(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            owner?.handleOverlayMouseExited(with: event)
        }

        override func cursorUpdate(with event: NSEvent) {
            owner?.handleOverlayCursorUpdate(with: event)
        }

        override func resetCursorRects() {
            owner?.handleOverlayResetCursorRects(in: self)
        }

        override func keyDown(with event: NSEvent) {
            owner?.handleOverlayKeyDown(with: event)
        }

        override func scrollWheel(with event: NSEvent) {
            if (event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)),
               abs(event.scrollingDeltaY) > 0.01 {
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 0.008 : 0.06
                let factor = max(0.8, min(1.25, 1.0 + event.scrollingDeltaY * scale))
                owner?.zoom(by: factor, centeredAtWindowPoint: event.locationInWindow)
                return
            }
            owner?.pdfScrollView?.scrollWheel(with: event)
        }

        override func magnify(with event: NSEvent) {
            owner?.zoom(by: 1.0 + event.magnification, centeredAtWindowPoint: event.locationInWindow)
        }

        override func smartMagnify(with event: NSEvent) {
            owner?.handleSmartMagnify(atWindowPoint: event.locationInWindow)
        }
    }

    var state = ToolState.shared
    weak var docUndo: UndoManager?
    var onDocumentMutated: (() -> Void)?

    private var strokePage: PDFPage?
    private var strokePoints: [CGPoint] = []
    private var strokeDirtyRect: CGRect?
    private var markupStart: (page: PDFPage, point: CGPoint)?
    private var ocrPreviewRects: (page: PDFPage, rects: [CGRect])?
    private var eraserCursorViewPoint: NSPoint?
    private var cachedEraserCursor: (diameter: Int, cursor: NSCursor)?

    // Whole-eraser batch
    private var erasedDuringDrag: [(PDFPage, PDFAnnotation)] = []

    // Partial-eraser batch
    private var partialOriginalsRemoved: [(PDFPage, PDFAnnotation)] = []
    private var partialFinalAdded: [(PDFPage, PDFAnnotation)] = []
    private var partialCreatedIds: Set<ObjectIdentifier> = []

    // Unified selection & interaction state (shapes, text notes, ink, marquee groups)
    private var selectedItems: [(annotation: PDFAnnotation, page: PDFPage)] = []
    private var selectionInteraction: SelectionInteraction = .none
    private var shapeInteraction: ShapeInteraction = .none

    private struct ShapeStyle: Equatable {
        let color: NSColor
        let interiorColor: NSColor?
        let lineWidth: CGFloat
        let tag: String
        let opacity: Double?

        static func == (lhs: ShapeStyle, rhs: ShapeStyle) -> Bool {
            lhs.tag == rhs.tag &&
            abs(lhs.lineWidth - rhs.lineWidth) < 0.01 &&
            lhs.opacity == rhs.opacity &&
            lhs.color.isEqual(rhs.color) &&
            (lhs.interiorColor?.isEqual(rhs.interiorColor) ?? (rhs.interiorColor == nil))
        }
    }

    private var inlineEdit: InlineEditSession?
    private var lastObservedTool: Tool = ToolState.shared.tool
    private var lastObservedShapeKind: ShapeKind = ToolState.shared.shapeKind
    private var lastObservedShapeColor: NSColor = ToolState.shared.color(for: .shape)
    private var lastObservedShapeSize: CGFloat = ToolState.shared.size(for: .shape)
    private var lastObservedShapeHighlightFill: Bool = ToolState.shared.shapeHighlightFill
    private var pendingLayerScaleRefresh = false
    private var scaleObserver: NSObjectProtocol?
    private var pageChangedObserver: NSObjectProtocol?
    private var visiblePagesObserver: NSObjectProtocol?
    private var clipBoundsObserver: NSObjectProtocol?
    private var eventMonitor: Any?

    var activeInlineEditorForTest: NSTextView? { inlineEdit?.editor }
    var selectedAnnotationsForTest: [PDFAnnotation] { selectedItems.map(\.annotation) }
    var selectedShapeForTest: PDFAnnotation? {
        if selectedItems.count == 1 && MacPDFAnnotationTag.isMacPDFShape(selectedItems[0].annotation) {
            return selectedItems[0].annotation
        }
        return nil
    }

    var hasActiveInteraction: Bool {
        if inlineEdit != nil || strokePage != nil || markupStart != nil || !erasedDuringDrag.isEmpty || !partialOriginalsRemoved.isEmpty {
            return true
        }
        switch shapeInteraction {
        case .none: break
        default: return true
        }
        switch selectionInteraction {
        case .none: break
        default: return true
        }
        return false
    }

    private var isDirectInteractionActive: Bool {
        switch selectionInteraction {
        case .none: break
        default: return true
        }
        switch shapeInteraction {
        case .resizing: return true
        default: return false
        }
    }

    func commitInlineTextEditForTest() {
        commitInlineTextEdit()
    }

    func selectAreaForTest(rect: CGRect, on page: PDFPage) {
        let hits = page.annotations.filter {
            AnnotationFactory.isAreaSelectable($0) && AnnotationFactory.intersects($0, rect: rect)
        }
        selectedItems = hits.map { ($0, page) }
        overlay.needsDisplay = true
    }

    func moveSelectedForTest(by delta: CGPoint) {
        guard !selectedItems.isEmpty else { return }
        var byPage: [ObjectIdentifier: (page: PDFPage, anns: [PDFAnnotation])] = [:]
        for item in selectedItems {
            let pid = ObjectIdentifier(item.page)
            if var existing = byPage[pid] {
                existing.anns.append(item.annotation)
                byPage[pid] = existing
            } else {
                byPage[pid] = (item.page, [item.annotation])
            }
        }
        for (_, group) in byPage {
            moveAnnotations(group.anns, on: group.page, by: delta, name: "Move Selection")
        }
    }

    private lazy var overlay: OverlayView = {
        let v = OverlayView(frame: bounds)
        v.owner = self
        v.autoresizingMask = [.width, .height]
        return v
    }()

    override var document: PDFDocument? {
        didSet {
            ensureOverlayOnTop()
            attachClipBoundsObserver()
            scheduleRefreshAnnotationLayerScale()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupOverlay()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupOverlay()
    }

    deinit {
        if let obs = scaleObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = pageChangedObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = visiblePagesObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = clipBoundsObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func setupOverlay() {
        minScaleFactor = 0.25
        maxScaleFactor = 10.0
        ensureOverlayOnTop()

        scaleObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewScaleChanged,
            object: self,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.window?.invalidateCursorRects(for: self.overlay)
            self.window?.invalidateCursorRects(for: self)
            self.overlay.needsDisplay = true
            self.layoutInlineEditor()
            self.scheduleRefreshAnnotationLayerScale()
        }

        pageChangedObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleRefreshAnnotationLayerScale()
        }

        visiblePagesObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewVisiblePagesChanged,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleRefreshAnnotationLayerScale()
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            guard let self = self,
                  !self.isHiddenOrHasHiddenAncestor,
                  let win = self.window,
                  event.window === win else { return event }
            if event.type == .leftMouseDown {
                if let session = self.inlineEdit {
                    let ptInSelf = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(ptInSelf) {
                        let ptInEditor = session.editor.convert(event.locationInWindow, from: nil)
                        if !session.editor.bounds.contains(ptInEditor) {
                            self.commitInlineTextEdit()
                            return nil
                        }
                    }
                }
                if self.state.tool == .select,
                   self.canAnnotate,
                   event.clickCount == 2,
                   let (pg, pt) = self.pagePoint(event) {
                    if let existingText = self.freeTextHit(on: pg, at: pt) {
                        let topLeft = CGPoint(x: existingText.bounds.minX, y: existingText.bounds.maxY)
                        self.beginInlineTextEdit(on: pg, topLeft: topLeft, existing: existingText)
                        return nil
                    }
                    if let existingShape = self.shapeHit(on: pg, at: pt) {
                        if MacPDFAnnotationTag.isArrow(existingShape) {
                            self.state.shapeKind = .arrow
                        } else if existingShape.type == "Circle" {
                            self.state.shapeKind = .circle
                        } else {
                            self.state.shapeKind = .box
                        }
                        self.state.tool = .shape
                        self.selectedItems = [(existingShape, pg)]
                        self.overlay.needsDisplay = true
                        return nil
                    }
                }
            } else if event.type == .scrollWheel {
                if self.state.tool == .select,
                   (event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)),
                   abs(event.scrollingDeltaY) > 0.01 {
                    let scale: CGFloat = event.hasPreciseScrollingDeltas ? 0.008 : 0.06
                    let factor = max(0.8, min(1.25, 1.0 + event.scrollingDeltaY * scale))
                    self.zoom(by: factor, centeredAtWindowPoint: event.locationInWindow)
                    return nil
                }
            } else if event.type == .keyDown {
                guard win.attachedSheet == nil else { return event }
                if self.inlineEdit == nil && !(win.firstResponder is NSTextView) {
                    if (event.keyCode == 51 || event.keyCode == 117), !self.selectedItems.isEmpty {
                        self.cancelActiveInteractionsOnly()
                        let toRemove = self.selectedItems
                        self.selectedItems.removeAll()
                        self.removeAnnotations(toRemove.map { ($0.page, $0.annotation) }, name: toRemove.count > 1 ? "Delete Selection" : "Delete")
                        self.overlay.needsDisplay = true
                        return nil
                    }
                    if !self.selectedItems.isEmpty {
                        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
                        let delta: CGPoint?
                        switch event.keyCode {
                        case 123: delta = CGPoint(x: -step, y: 0)
                        case 124: delta = CGPoint(x: step, y: 0)
                        case 125: delta = CGPoint(x: 0, y: -step)
                        case 126: delta = CGPoint(x: 0, y: step)
                        default: delta = nil
                        }
                        if let delta = delta {
                            self.cancelActiveInteractionsOnly()
                            var byPage: [ObjectIdentifier: (page: PDFPage, anns: [PDFAnnotation])] = [:]
                            for item in self.selectedItems {
                                let pid = ObjectIdentifier(item.page)
                                if var existing = byPage[pid] {
                                    existing.anns.append(item.annotation)
                                    byPage[pid] = existing
                                } else {
                                    byPage[pid] = (item.page, [item.annotation])
                                }
                            }
                            for (_, group) in byPage {
                                self.moveAnnotations(group.anns, on: group.page, by: delta, name: "Nudge")
                            }
                            return nil
                        }
                    }
                    if event.keyCode == 53 {
                        if !self.selectedItems.isEmpty {
                            self.cancelActiveInteractionsOnly()
                            self.selectedItems.removeAll()
                            self.overlay.needsDisplay = true
                            return nil
                        }
                        if self.state.tool != .select {
                            self.cancelActiveInteractionsOnly()
                            self.state.tool = .select
                            win.invalidateCursorRects(for: self.overlay)
                            win.invalidateCursorRects(for: self)
                            return nil
                        }
                    }
                    let chars = event.charactersIgnoringModifiers ?? ""
                    if event.keyCode == 69 || (event.modifierFlags.contains(.command) && chars == "+") {
                        self.zoomIn(nil)
                        self.scheduleRefreshAnnotationLayerScale()
                        return nil
                    }
                    if event.keyCode == 78 {
                        self.zoomOut(nil)
                        self.scheduleRefreshAnnotationLayerScale()
                        return nil
                    }
                }
            }
            return event
        }
    }

    private func attachClipBoundsObserver() {
        if let obs = clipBoundsObserver {
            NotificationCenter.default.removeObserver(obs)
            clipBoundsObserver = nil
        }
        guard let clipView = pdfScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        clipBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            self?.layoutInlineEditor()
            self?.scheduleRefreshAnnotationLayerScale()
        }
    }

    override func layout() {
        super.layout()
        ensureOverlayOnTop()
        layoutInlineEditor()
        scheduleRefreshAnnotationLayerScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        scheduleRefreshAnnotationLayerScale()
    }

    func ensureOverlayOnTop() {
        overlay.frame = bounds
        if overlay.superview !== self || subviews.last !== overlay {
            overlay.removeFromSuperview()
            addSubview(overlay, positioned: .above, relativeTo: nil)
        }
    }

    override var acceptsFirstResponder: Bool { true }

    var pdfScrollView: NSScrollView? {
        documentView?.enclosingScrollView
    }

    // MARK: - Crisp Retina Annotation Layer Scale & Multiply Blend

    func scheduleRefreshAnnotationLayerScale() {
        guard !pendingLayerScaleRefresh else { return }
        pendingLayerScaleRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pendingLayerScaleRefresh = false
            self.refreshAnnotationLayerScaleNow()
        }
    }

    func refreshAnnotationLayerScaleNow() {
        guard let docView = documentView, let rootLayer = docView.layer else { return }
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let desired = min(8.0, max(2.0, scaleFactor * backing))
        let box = self.displayBox

        // Build per-page Multiply-highlight annotation bounds in each page's transformed display space
        var pageEntries: [(docFrame: CGRect, multiplyRects: [CGRect])] = []
        for pg in visiblePages {
            let pageBounds = pg.bounds(for: box)
            let tx = pg.transform(for: box)
            let viewRect = convert(pageBounds, from: pg)
            let docRect = docView.convert(viewRect, from: self)
            let rects = pg.annotations
                .filter { MacPDFAnnotationTag.isMultiplyHighlight($0) }
                .map { $0.bounds.applying(tx).standardized }
            pageEntries.append((docFrame: docRect, multiplyRects: rects))
        }

        updateAnnotationEffectLayers(in: rootLayer, desiredScale: desired, pageEntries: pageEntries, activeMultiplyRects: nil)
    }

    private func updateAnnotationEffectLayers(
        in layer: CALayer,
        desiredScale: CGFloat,
        pageEntries: [(docFrame: CGRect, multiplyRects: [CGRect])],
        activeMultiplyRects: [CGRect]?
    ) {
        let name = String(describing: type(of: layer))
        var nextMultiplyRects = activeMultiplyRects

        if name == "PDFPageLayer" {
            if let match = pageEntries.first(where: {
                abs($0.docFrame.midX - layer.frame.midX) < 12.0 &&
                abs($0.docFrame.midY - layer.frame.midY) < 12.0 &&
                abs($0.docFrame.width - layer.frame.width) < 12.0 &&
                abs($0.docFrame.height - layer.frame.height) < 12.0
            }) {
                nextMultiplyRects = match.multiplyRects
            } else {
                nextMultiplyRects = nil
            }
        }

        if name.contains("AnnotationEffect") && !name.contains("Markup") {
            let area = max(1.0, layer.bounds.width * layer.bounds.height)
            let maxSafe = sqrt(16_000_000.0 / area)
            let targetScale = max(1.0, min(desiredScale, maxSafe))
            var changed = false

            if abs(layer.contentsScale - targetScale) > 0.05 {
                layer.contentsScale = targetScale
                changed = true
            }

            let shouldMultiply: Bool
            if let rects = nextMultiplyRects {
                shouldMultiply = rects.contains { r in
                    r.insetBy(dx: -4, dy: -4).intersects(layer.frame) &&
                    abs(r.width - layer.frame.width) < 8 &&
                    abs(r.height - layer.frame.height) < 8
                }
            } else {
                shouldMultiply = false
            }

            let curFilter = layer.compositingFilter as? String
            if shouldMultiply && curFilter != "multiplyBlendMode" {
                layer.compositingFilter = "multiplyBlendMode"
                changed = true
            } else if !shouldMultiply && curFilter == "multiplyBlendMode" {
                layer.compositingFilter = nil
                changed = true
            }

            if changed {
                layer.setNeedsDisplay()
            }
        }

        for sub in layer.sublayers ?? [] {
            updateAnnotationEffectLayers(
                in: sub,
                desiredScale: desiredScale,
                pageEntries: pageEntries,
                activeMultiplyRects: nextMultiplyRects
            )
        }
    }

    // MARK: - Universal Zoom

    func zoom(by factor: CGFloat, centeredAtWindowPoint winPt: NSPoint) {
        guard document != nil, let sv = pdfScrollView, let docView = sv.documentView else { return }
        let clampedFactor = max(0.5, min(2.0, factor))
        autoScales = false
        let newMag = max(minScaleFactor, min(maxScaleFactor, sv.magnification * clampedFactor))
        let docPt = docView.convert(winPt, from: nil)
        sv.setMagnification(newMag, centeredAt: docPt)
        overlay.needsDisplay = true
        layoutInlineEditor()
        scheduleRefreshAnnotationLayerScale()
    }

    func handleSmartMagnify(atWindowPoint winPt: NSPoint) {
        guard document != nil else { return }
        if autoScales || scaleFactor <= scaleFactorForSizeToFit * 1.15 {
            let target = min(maxScaleFactor, scaleFactorForSizeToFit * 1.75)
            let factor = max(1.1, target / max(0.01, scaleFactor))
            zoom(by: factor, centeredAtWindowPoint: winPt)
        } else {
            autoScales = true
            layoutInlineEditor()
            scheduleRefreshAnnotationLayerScale()
        }
    }

    func isPointOnScroller(pointInSelf: NSPoint) -> Bool {
        guard let scrollView = pdfScrollView else { return false }
        for scroller in [scrollView.verticalScroller, scrollView.horizontalScroller] {
            guard let scroller = scroller, !scroller.isHidden, scroller.superview != nil else { continue }
            let pt = scroller.convert(pointInSelf, from: self)
            if scroller.bounds.contains(pt) {
                return true
            }
        }
        return false
    }

    func pagePoint(_ event: NSEvent) -> (PDFPage, CGPoint)? {
        let viewPt = convert(event.locationInWindow, from: nil)
        guard let pg = page(for: viewPt, nearest: false) else { return nil }
        return (pg, convert(viewPt, to: pg))
    }

    private func nearestPagePoint(_ event: NSEvent) -> (PDFPage, CGPoint)? {
        let viewPt = convert(event.locationInWindow, from: nil)
        guard let pg = page(for: viewPt, nearest: true) else { return nil }
        return (pg, convert(viewPt, to: pg))
    }

    private func pointOnPage(_ event: NSEvent, page: PDFPage) -> CGPoint {
        let viewPt = convert(event.locationInWindow, from: nil)
        return convert(viewPt, to: page)
    }

    private var canAnnotate: Bool {
        guard let doc = document else { return false }
        return !doc.isLocked
    }

    // MARK: - Mutation & Undo API

    func addAnnotations(_ items: [(PDFPage, PDFAnnotation)], name: String) {
        guard !items.isEmpty else { return }
        var touched: [PDFPage] = []
        for (page, annotation) in items {
            page.addAnnotation(annotation)
            if !touched.contains(where: { $0 === page }) {
                touched.append(page)
            }
        }
        for page in touched {
            notifyAnnotationChange(on: page)
        }
        docUndo?.registerUndo(withTarget: self) { target in
            target.removeAnnotations(items, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func removeAnnotations(_ items: [(PDFPage, PDFAnnotation)], name: String) {
        guard !items.isEmpty else { return }
        var touched: [PDFPage] = []
        for (page, annotation) in items {
            selectedItems.removeAll { $0.annotation === annotation }
            page.removeAnnotation(annotation)
            if !touched.contains(where: { $0 === page }) {
                touched.append(page)
            }
        }
        for page in touched {
            notifyAnnotationChange(on: page)
        }
        overlay.needsDisplay = true
        docUndo?.registerUndo(withTarget: self) { target in
            target.addAnnotations(items, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func replaceAnnotations(removed: [(PDFPage, PDFAnnotation)], added: [(PDFPage, PDFAnnotation)], name: String) {
        guard !removed.isEmpty || !added.isEmpty else { return }
        var touchedPages: [PDFPage] = []
        for (page, annotation) in removed {
            selectedItems.removeAll { $0.annotation === annotation }
            page.removeAnnotation(annotation)
            if !touchedPages.contains(where: { $0 === page }) {
                touchedPages.append(page)
            }
        }
        for (page, annotation) in added {
            page.addAnnotation(annotation)
            if !touchedPages.contains(where: { $0 === page }) {
                touchedPages.append(page)
            }
        }
        for page in touchedPages {
            notifyAnnotationChange(on: page)
        }
        overlay.needsDisplay = true
        docUndo?.registerUndo(withTarget: self) { target in
            target.replaceAnnotations(removed: added, added: removed, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func moveAnnotations(_ annotations: [PDFAnnotation], on page: PDFPage, by delta: CGPoint, name: String) {
        guard !annotations.isEmpty, (abs(delta.x) > 0.01 || abs(delta.y) > 0.01) else { return }
        for ann in annotations {
            AnnotationFactory.moveAnnotation(ann, by: delta)
        }
        notifyAnnotationChange(on: page)
        overlay.needsDisplay = true
        let reverse = CGPoint(x: -delta.x, y: -delta.y)
        docUndo?.registerUndo(withTarget: self) { target in
            target.moveAnnotations(annotations, on: page, by: reverse, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func setBounds(_ annotation: PDFAnnotation, on page: PDFPage, to newBounds: CGRect, name: String) {
        let oldBounds = annotation.bounds
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        annotation.bounds = newBounds
        notifyAnnotationChange(on: page)
        docUndo?.registerUndo(withTarget: self) { target in
            target.setBounds(annotation, on: page, to: oldBounds, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func setShapeBounds(_ annotation: PDFAnnotation, on page: PDFPage, to newBounds: CGRect, name: String) {
        let oldBounds = annotation.bounds
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        annotation.bounds = newBounds
        notifyAnnotationChange(on: page)
        overlay.needsDisplay = true
        docUndo?.registerUndo(withTarget: self) { target in
            target.setShapeBounds(annotation, on: page, to: oldBounds, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    private func currentShapeStyle(for kind: ShapeKind) -> ShapeStyle {
        let color = state.color(forShape: kind).usingColorSpace(.sRGB) ?? state.color(forShape: kind)
        let lw = state.size(forShape: kind)
        let hl = state.highlightFill(forShape: kind)
        if hl {
            let op = AnnotationFactory.shapeHighlightOpacity(for: color)
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.highlightCirclePrefix : MacPDFAnnotationTag.highlightBoxPrefix
            return ShapeStyle(
                color: color.withAlphaComponent(0.78),
                interiorColor: color.withAlphaComponent(op),
                lineWidth: max(0, lw),
                tag: "\(prefix)\(UUID().uuidString)",
                opacity: Double(op)
            )
        } else {
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.outlineCirclePrefix : MacPDFAnnotationTag.outlineBoxPrefix
            return ShapeStyle(
                color: color.withAlphaComponent(1.0),
                interiorColor: .clear,
                lineWidth: max(1.0, lw),
                tag: "\(prefix)\(UUID().uuidString)",
                opacity: nil
            )
        }
    }

    private func setShapeStyle(_ annotation: PDFAnnotation, on page: PDFPage, to newStyle: ShapeStyle, name: String) {
        let oldBorder = annotation.border?.lineWidth ?? 0
        let oldOpacity = (annotation.value(forAnnotationKey: AnnotationFactory.opacityKey) as? NSNumber)?.doubleValue
        let oldStyle = ShapeStyle(
            color: annotation.color,
            interiorColor: annotation.interiorColor,
            lineWidth: oldBorder,
            tag: MacPDFAnnotationTag.tag(annotation),
            opacity: oldOpacity
        )
        let border = PDFBorder()
        border.lineWidth = newStyle.lineWidth
        annotation.border = border
        annotation.color = newStyle.color
        annotation.interiorColor = newStyle.interiorColor
        annotation.setValue(newStyle.tag, forAnnotationKey: MacPDFAnnotationTag.nameKey)
        if let op = newStyle.opacity {
            annotation.interiorColor = (annotation.interiorColor ?? annotation.color).withAlphaComponent(CGFloat(op))
        }
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        notifyAnnotationChange(on: page)
        overlay.needsDisplay = true

        docUndo?.registerUndo(withTarget: self) { target in
            target.setShapeStyle(annotation, on: page, to: oldStyle, name: name)
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func setText(_ annotation: PDFAnnotation, on page: PDFPage, to newText: String, name: String) {
        let fontSize = annotation.font?.pointSize ?? 16.0
        let color = annotation.fontColor ?? .black
        setFreeText(annotation, on: page, text: newText, fontSize: fontSize, color: color, name: name)
    }

    private func setFreeText(
        _ annotation: PDFAnnotation,
        on page: PDFPage,
        text newText: String,
        fontSize newFontSize: CGFloat,
        color newColor: NSColor,
        name: String
    ) {
        let oldText = annotation.contents ?? ""
        let oldBounds = annotation.bounds
        let oldFont = annotation.font
        let oldColor = annotation.fontColor

        let newFont = AnnotationFactory.freeTextFont(size: newFontSize)
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        annotation.font = newFont
        annotation.fontColor = newColor.usingColorSpace(.sRGB) ?? newColor
        AnnotationFactory.resizeFreeText(annotation, text: newText)
        let newBounds = annotation.bounds
        notifyAnnotationChange(on: page)

        docUndo?.registerUndo(withTarget: self) { target in
            annotation.removeValue(forAnnotationKey: .appearanceDictionary)
            annotation.contents = oldText
            annotation.bounds = oldBounds
            annotation.font = oldFont
            annotation.fontColor = oldColor
            target.notifyAnnotationChange(on: page)
            target.docUndo?.registerUndo(withTarget: target) { inner in
                inner.setFreeText(annotation, on: page, text: newText, fontSize: newFontSize, color: newColor, name: name)
            }
            target.docUndo?.setActionName(name)
            target.onDocumentMutated?()
            _ = newBounds
        }
        docUndo?.setActionName(name)
        onDocumentMutated?()
    }

    func commitPendingEditsBeforeClose() {
        if inlineEdit != nil {
            commitInlineTextEdit()
        }
    }

    @discardableResult
    func createFreeText(_ text: String, on page: PDFPage, at point: CGPoint) -> PDFAnnotation {
        let fontSize = state.size(for: .text)
        let color = state.color(for: .text)
        let annotation = AnnotationFactory.freeText(text, at: point, fontSize: fontSize, color: color)
        addAnnotations([(page, annotation)], name: "Add Text")
        return annotation
    }

    private func notifyAnnotationChange(on page: PDFPage) {
        annotationsChanged(on: page)
        setNeedsDisplay(bounds)
        if let docView = documentView {
            docView.setNeedsDisplay(docView.bounds)
        }
        scheduleRefreshAnnotationLayerScale()
    }

    // MARK: - Inline Transparent Text Box

    private func beginInlineTextEdit(on page: PDFPage, topLeft: CGPoint, existing: PDFAnnotation?) {
        if inlineEdit != nil {
            commitInlineTextEdit()
        }

        let fontSize = existing?.font?.pointSize ?? state.size(for: .text)
        let color = existing?.fontColor ?? state.color(for: .text)
        let alignment = existing?.alignment ?? .left
        let initial = existing?.contents ?? ""

        if let existing = existing {
            existing.shouldDisplay = false
            notifyAnnotationChange(on: page)
        }

        // Explicitly construct TextKit 1 so macOS 12-15 never switches to TextKit 2
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.usesFontLeading = true
        let textContainer = NSTextContainer(containerSize: NSSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)

        let editor = InlineTextEditor(frame: NSRect(x: 0, y: 0, width: 120, height: 32), textContainer: textContainer)
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isFieldEditor = false
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.string = initial

        editor.onCommit = { [weak self] in
            self?.commitInlineTextEdit()
        }
        editor.onCancel = { [weak self] in
            self?.cancelInlineTextEdit()
        }
        editor.onTextChanged = { [weak self] in
            self?.layoutInlineEditor()
        }

        overlay.addSubview(editor)
        inlineEdit = InlineEditSession(
            editor: editor,
            page: page,
            topLeft: topLeft,
            existing: existing,
            fontSize: fontSize,
            color: color,
            alignment: alignment
        )
        layoutInlineEditor()
        window?.makeFirstResponder(editor)
        if !initial.isEmpty {
            editor.setSelectedRange(NSRange(location: initial.utf16.count, length: 0))
        }
    }

    private func effectiveScale(forPageRect pageRect: CGRect, viewRect: CGRect, on page: PDFPage) -> CGFloat {
        let normRot = ((page.rotation % 360) + 360) % 360
        let isQuarterTurn = (normRot == 90 || normRot == 270)
        let mappedWidth = isQuarterTurn ? viewRect.height : viewRect.width
        return (pageRect.width > 0 && mappedWidth > 0) ? (mappedWidth / pageRect.width) : scaleFactor
    }

    private func layoutInlineEditor() {
        guard let session = inlineEdit else { return }
        let editor = session.editor
        let sampleText = editor.string.isEmpty ? " " : editor.string
        let pageRect = AnnotationFactory.measureFreeTextBounds(
            text: sampleText,
            fontSize: session.fontSize,
            topLeft: session.topLeft
        )
        let vr = overlay.convert(convert(pageRect, from: session.page), from: self)
        let safeScale = max(0.05, effectiveScale(forPageRect: pageRect, viewRect: vr, on: session.page))
        let font = AnnotationFactory.freeTextFont(size: session.fontSize)

        let para = NSMutableParagraphStyle()
        para.alignment = session.alignment
        para.lineBreakMode = .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: session.color,
            .paragraphStyle: para
        ]

        editor.font = font
        editor.textColor = session.color
        editor.insertionPointColor = session.color
        editor.alignment = session.alignment
        editor.defaultParagraphStyle = para
        editor.typingAttributes = attrs
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }

        let insetX = AnnotationFactory.freeTextInsetX
        let insetY = AnnotationFactory.freeTextInsetY
        editor.textContainerInset = NSSize(width: insetX, height: insetY)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.containerSize = NSSize(
            width: max(1.0, pageRect.width - insetX * 2.0),
            height: CGFloat.greatestFiniteMagnitude
        )
        editor.layoutManager?.usesFontLeading = true
        editor.visualScale = safeScale
        editor.frame = vr
        editor.bounds = NSRect(x: 0, y: 0, width: vr.width / safeScale, height: vr.height / safeScale)
        if let tc = editor.textContainer {
            editor.layoutManager?.ensureLayout(for: tc)
        }
        editor.needsDisplay = true
    }

    private func commitInlineTextEdit() {
        guard let session = inlineEdit else { return }
        inlineEdit = nil
        session.editor.removeFromSuperview()

        let isEmpty = session.editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var committedText = session.editor.string
        while let last = committedText.last, last.isNewline {
            committedText.removeLast()
        }
        if let existing = session.existing {
            existing.shouldDisplay = true
            if isEmpty {
                removeAnnotations([(session.page, existing)], name: "Delete Text")
            } else {
                let oldText = existing.contents ?? ""
                let oldFontSize = existing.font?.pointSize ?? session.fontSize
                let oldColor = existing.fontColor ?? session.color
                let styleChanged = abs(oldFontSize - session.fontSize) > 0.1 || !oldColor.isEqual(session.color)
                if committedText != oldText || styleChanged {
                    setFreeText(existing, on: session.page, text: committedText, fontSize: session.fontSize, color: session.color, name: "Edit Text")
                } else {
                    notifyAnnotationChange(on: session.page)
                }
            }
        } else if !isEmpty {
            let annotation = AnnotationFactory.freeText(committedText, at: session.topLeft, fontSize: session.fontSize, color: session.color)
            addAnnotations([(session.page, annotation)], name: "Add Text")
            selectedItems = [(annotation, session.page)]
            overlay.needsDisplay = true
        }

        window?.makeFirstResponder(self)
    }

    private func cancelInlineTextEdit() {
        guard let session = inlineEdit else { return }
        inlineEdit = nil
        session.editor.removeFromSuperview()
        if let existing = session.existing {
            existing.shouldDisplay = true
            notifyAnnotationChange(on: session.page)
        }
        window?.makeFirstResponder(self)
    }

    private func commitEraserDragIfNeeded() {
        var didMutate = false
        if !erasedDuringDrag.isEmpty {
            let removed = erasedDuringDrag
            erasedDuringDrag = []
            didMutate = true
            docUndo?.registerUndo(withTarget: self) { target in
                target.addAnnotations(removed, name: "Erase")
            }
            docUndo?.setActionName("Erase")
        }
        if !partialOriginalsRemoved.isEmpty || !partialFinalAdded.isEmpty {
            let removed = partialOriginalsRemoved
            let added = partialFinalAdded
            partialOriginalsRemoved = []
            partialFinalAdded = []
            partialCreatedIds.removeAll()
            didMutate = true
            docUndo?.registerUndo(withTarget: self) { target in
                target.replaceAnnotations(removed: added, added: removed, name: "Erase")
            }
            docUndo?.setActionName("Erase")
        }
        if didMutate {
            onDocumentMutated?()
        }
    }

    func cancelActiveInteractionsOnly() {
        commitEraserDragIfNeeded()

        switch selectionInteraction {
        case .movingGroup(let pg, let items, _, _, let moved, _):
            if moved {
                for item in items {
                    item.annotation.shouldDisplay = true
                }
                notifyAnnotationChange(on: pg)
            }
        default:
            break
        }
        selectionInteraction = .none

        switch shapeInteraction {
        case .resizing(let ann, let pg, _, _, _, _, _):
            ann.shouldDisplay = true
            notifyAnnotationChange(on: pg)
        default:
            break
        }
        shapeInteraction = .none

        markupStart = nil
        ocrPreviewRects = nil
        strokePage = nil
        strokePoints = []
        strokeDirtyRect = nil
        eraserCursorViewPoint = nil
        overlay.needsDisplay = true
    }

    func resetTransientState() {
        cancelInlineTextEdit()
        cancelActiveInteractionsOnly()
        selectedItems.removeAll()
        clearSelection()
        overlay.needsDisplay = true
    }

    private func shouldInterceptInSelectMode(atViewPoint viewPt: NSPoint) -> Bool {
        guard canAnnotate else { return false }
        let winPt = convert(viewPt, to: nil)
        if let sel = singleSelectedResizableBoxOrCircle(),
           handleHit(for: sel.annotation, on: sel.page, atWindowPoint: winPt) != nil {
            return true
        }
        guard let pg = page(for: viewPt, nearest: false) else { return false }
        let pt = convert(viewPt, to: pg)
        if freeTextHit(on: pg, at: pt) != nil { return true }
        if shapeHit(on: pg, at: pt) != nil { return true }
        // Only allow direct Ink drag in Mouse mode when not clicking selectable PDF text
        if let word = pg.selectionForWord(at: pt),
           !(word.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return false
        }
        return inkHit(on: pg, at: pt, radius: 3.5) != nil
    }

    private func singleSelectedResizableBoxOrCircle() -> (annotation: PDFAnnotation, page: PDFPage)? {
        if selectedItems.count == 1 && MacPDFAnnotationTag.isResizableBoxOrCircle(selectedItems[0].annotation) {
            return selectedItems[0]
        }
        return nil
    }

    // MARK: - Overlay Event Handlers

    private func beginMovingGroup(page: PDFPage, startPoint: CGPoint, clickedFreeText: PDFAnnotation?) {
        let onPage = selectedItems.filter { $0.page === page }.map { (annotation: $0.annotation, startBounds: $0.annotation.bounds) }
        guard !onPage.isEmpty else { return }
        selectionInteraction = .movingGroup(
            page: page,
            items: onPage,
            startPoint: startPoint,
            currentDelta: .zero,
            moved: false,
            clickedFreeText: clickedFreeText
        )
        overlay.needsDisplay = true
    }

    private func unionSelectedBounds(on page: PDFPage) -> CGRect? {
        let onPage = selectedItems.filter { $0.page === page }
        guard var rect = onPage.first?.annotation.bounds else { return nil }
        for item in onPage.dropFirst() {
            rect = rect.union(item.annotation.bounds)
        }
        return rect
    }

    private func toggleSelection(annotation: PDFAnnotation, page: PDFPage) {
        if let idx = selectedItems.firstIndex(where: { $0.annotation === annotation }) {
            selectedItems.remove(at: idx)
        } else {
            selectedItems.append((annotation, page))
        }
    }

    private func selectableHit(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        if let ft = freeTextHit(on: page, at: point) { return ft }
        if let sh = shapeHit(on: page, at: point) { return sh }
        return inkHit(on: page, at: point, radius: 5.0)
    }

    private func handleOverlayMouseDown(with event: NSEvent) {
        if inlineEdit != nil {
            commitInlineTextEdit()
            return
        }
        window?.makeFirstResponder(self)
        switch state.tool {
        case .select:
            guard canAnnotate else { return }
            if let sel = singleSelectedResizableBoxOrCircle(),
               let handle = handleHit(for: sel.annotation, on: sel.page, atWindowPoint: event.locationInWindow) {
                let pt = pointOnPage(event, page: sel.page)
                sel.annotation.shouldDisplay = false
                annotationsChanged(on: sel.page)
                shapeInteraction = .resizing(
                    annotation: sel.annotation,
                    page: sel.page,
                    handle: handle,
                    startBounds: sel.annotation.bounds,
                    currentBounds: sel.annotation.bounds,
                    startPoint: pt,
                    shift: event.modifierFlags.contains(.shift)
                )
                overlay.needsDisplay = true
                return
            }
            guard let (pg, pt) = pagePoint(event) else { return }
            let hit = freeTextHit(on: pg, at: pt) ?? shapeHit(on: pg, at: pt) ?? inkHit(on: pg, at: pt, radius: 3.5)
            guard let target = hit else {
                if !selectedItems.isEmpty {
                    selectedItems.removeAll()
                    overlay.needsDisplay = true
                }
                return
            }
            if event.clickCount >= 2 && target.type == "FreeText" {
                selectedItems = [(target, pg)]
                let topLeft = CGPoint(x: target.bounds.minX, y: target.bounds.maxY)
                beginInlineTextEdit(on: pg, topLeft: topLeft, existing: target)
                return
            }
            if event.modifierFlags.contains(.shift) {
                toggleSelection(annotation: target, page: pg)
                overlay.needsDisplay = true
                return
            }
            if !selectedItems.contains(where: { $0.annotation === target }) {
                selectedItems = [(target, pg)]
            }
            beginMovingGroup(page: pg, startPoint: pt, clickedFreeText: nil)

        case .lasso:
            guard canAnnotate else { return }
            if let sel = singleSelectedResizableBoxOrCircle(),
               let handle = handleHit(for: sel.annotation, on: sel.page, atWindowPoint: event.locationInWindow) {
                let pt = pointOnPage(event, page: sel.page)
                sel.annotation.shouldDisplay = false
                annotationsChanged(on: sel.page)
                shapeInteraction = .resizing(
                    annotation: sel.annotation,
                    page: sel.page,
                    handle: handle,
                    startBounds: sel.annotation.bounds,
                    currentBounds: sel.annotation.bounds,
                    startPoint: pt,
                    shift: event.modifierFlags.contains(.shift)
                )
                overlay.needsDisplay = true
                return
            }
            guard let (pg, pt) = pagePoint(event) else {
                selectedItems.removeAll()
                overlay.needsDisplay = true
                return
            }
            let isShift = event.modifierFlags.contains(.shift)
            if let hit = selectableHit(on: pg, at: pt) {
                if event.clickCount >= 2 && hit.type == "FreeText" {
                    selectedItems = [(hit, pg)]
                    let topLeft = CGPoint(x: hit.bounds.minX, y: hit.bounds.maxY)
                    beginInlineTextEdit(on: pg, topLeft: topLeft, existing: hit)
                    return
                }
                if isShift {
                    toggleSelection(annotation: hit, page: pg)
                    overlay.needsDisplay = true
                    return
                }
                if !selectedItems.contains(where: { $0.annotation === hit }) {
                    selectedItems = [(hit, pg)]
                }
                beginMovingGroup(page: pg, startPoint: pt, clickedFreeText: nil)
                return
            }
            // Clicking inside the union box of a multi-item selection drags the whole group
            if !isShift, selectedItems.count >= 2, let uRect = unionSelectedBounds(on: pg), uRect.insetBy(dx: -4, dy: -4).contains(pt) {
                beginMovingGroup(page: pg, startPoint: pt, clickedFreeText: nil)
                return
            }
            let prior = isShift ? selectedItems : []
            if !isShift {
                selectedItems.removeAll()
            }
            selectionInteraction = .marquee(page: pg, start: pt, current: pt, additive: isShift, prior: prior)
            overlay.needsDisplay = true

        case .highlight, .underline, .strike:
            guard canAnnotate, let (pg, pt) = pagePoint(event) else {
                markupStart = nil
                ocrPreviewRects = nil
                clearSelection()
                overlay.needsDisplay = true
                return
            }
            markupStart = (pg, pt)
            ocrPreviewRects = nil
            if pg.selectionForWord(at: pt) == nil {
                ImageTextOCR.shared.warmUpAsync(page: pg)
            }
            if event.clickCount == 2 {
                if let wordSel = pg.selectionForWord(at: pt),
                   !(wordSel.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    currentSelection = wordSel
                } else if let r = ImageTextOCR.shared.wordRect(on: pg, at: pt) {
                    clearSelection()
                    ocrPreviewRects = (pg, [r])
                }
            } else if event.clickCount == 3 {
                if let lineSel = pg.selectionForLine(at: pt),
                   !(lineSel.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    currentSelection = lineSel
                } else if let r = ImageTextOCR.shared.lineRect(on: pg, at: pt) {
                    clearSelection()
                    ocrPreviewRects = (pg, [r])
                }
            } else {
                clearSelection()
            }
            overlay.needsDisplay = true

        case .pen, .marker:
            guard canAnnotate, let (pg, pt) = pagePoint(event) else { return }
            strokePage = pg
            strokePoints = [pt]
            let viewPt = overlay.convert(convert(pt, from: pg), from: self)
            let pad = max(8.0, state.size(for: state.tool) * scaleFactor + 8.0)
            let dirty = CGRect(x: viewPt.x - pad, y: viewPt.y - pad, width: pad * 2, height: pad * 2)
            strokeDirtyRect = dirty
            overlay.setNeedsDisplay(dirty)

        case .text:
            guard canAnnotate, let (pg, pt) = pagePoint(event) else { return }
            if let existing = freeTextHit(on: pg, at: pt) {
                selectedItems = [(existing, pg)]
                beginMovingGroup(page: pg, startPoint: pt, clickedFreeText: existing)
            } else {
                selectedItems.removeAll()
                selectionInteraction = .none
                overlay.needsDisplay = true
            }

        case .shape:
            guard canAnnotate else { return }
            if let sel = singleSelectedResizableBoxOrCircle(),
               let handle = handleHit(for: sel.annotation, on: sel.page, atWindowPoint: event.locationInWindow) {
                let pt = pointOnPage(event, page: sel.page)
                sel.annotation.shouldDisplay = false
                annotationsChanged(on: sel.page)
                shapeInteraction = .resizing(
                    annotation: sel.annotation,
                    page: sel.page,
                    handle: handle,
                    startBounds: sel.annotation.bounds,
                    currentBounds: sel.annotation.bounds,
                    startPoint: pt,
                    shift: event.modifierFlags.contains(.shift)
                )
                overlay.needsDisplay = true
                return
            }
            guard let (pg, pt) = pagePoint(event) else {
                selectedItems.removeAll()
                overlay.needsDisplay = true
                return
            }
            if let existing = shapeHit(on: pg, at: pt) {
                selectedItems = [(existing, pg)]
                beginMovingGroup(page: pg, startPoint: pt, clickedFreeText: nil)
                return
            }
            selectedItems.removeAll()
            if state.shapeKind == .arrow {
                shapeInteraction = .drawingArrow(page: pg, points: [pt])
            } else {
                shapeInteraction = .drawingBoxOrCircle(
                    page: pg,
                    start: pt,
                    current: pt,
                    shift: event.modifierFlags.contains(.shift)
                )
            }
            overlay.needsDisplay = true

        case .eraser:
            guard canAnnotate else { return }
            erasedDuringDrag = []
            partialOriginalsRemoved = []
            partialFinalAdded = []
            partialCreatedIds.removeAll()
            updateEraserOverlay(with: event)
            eraseAtEvent(event)
        }
    }

    private func handleOverlayMouseDragged(with event: NSEvent) {
        // Handle unified marquee / group move (works in .select, .lasso, .text, .shape!)
        switch selectionInteraction {
        case .marquee(let pg, let start, _, let additive, let prior):
            let cur = pointOnPage(event, page: pg)
            selectionInteraction = .marquee(page: pg, start: start, current: cur, additive: additive, prior: prior)
            let rect = CGRect(
                x: min(start.x, cur.x),
                y: min(start.y, cur.y),
                width: abs(cur.x - start.x),
                height: abs(cur.y - start.y)
            )
            var next = prior
            for ann in pg.annotations where AnnotationFactory.isAreaSelectable(ann) && AnnotationFactory.intersects(ann, rect: rect) {
                if !next.contains(where: { $0.annotation === ann }) {
                    next.append((ann, pg))
                }
            }
            selectedItems = next
            overlay.needsDisplay = true
            return

        case .movingGroup(let pg, let items, let startPt, _, var moved, let clickedFT):
            let pt = pointOnPage(event, page: pg)
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            if !moved && hypot(dx, dy) > 2.5 {
                moved = true
                // Hide once for ultra-smooth 120 FPS overlay preview dragging (zero CALayer thrashing!)
                for item in items {
                    item.annotation.shouldDisplay = false
                }
                annotationsChanged(on: pg)
                setNeedsDisplay(bounds)
            }
            selectionInteraction = .movingGroup(
                page: pg,
                items: items,
                startPoint: startPt,
                currentDelta: moved ? CGPoint(x: dx, y: dy) : .zero,
                moved: moved,
                clickedFreeText: clickedFT
            )
            overlay.needsDisplay = true
            return

        case .none:
            break
        }

        // Handle live Box/Circle resize (120 FPS overlay preview)
        if case .resizing(let ann, let pg, let handle, let startBounds, _, let startPt, _) = shapeInteraction {
            let pt = pointOnPage(event, page: pg)
            let shift = event.modifierFlags.contains(.shift)
            let nextBounds = resizedBounds(startBounds, handle: handle, delta: CGPoint(x: pt.x - startPt.x, y: pt.y - startPt.y), keepAspect: shift)
            shapeInteraction = .resizing(
                annotation: ann,
                page: pg,
                handle: handle,
                startBounds: startBounds,
                currentBounds: nextBounds,
                startPoint: startPt,
                shift: shift
            )
            overlay.needsDisplay = true
            return
        }

        switch state.tool {
        case .select, .lasso, .text:
            break

        case .highlight, .underline, .strike:
            guard canAnnotate, let start = markupStart, let (curPg, curPt) = nearestPagePoint(event) else { return }
            if let sel = document?.selection(from: start.page, at: start.point, to: curPg, at: curPt),
               let str = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty {
                currentSelection = sel
                ocrPreviewRects = nil
            } else {
                clearSelection()
                let endPtOnStart = (curPg === start.page) ? curPt : pointOnPage(event, page: start.page)
                let rects = ImageTextOCR.shared.cachedHighlightRects(on: start.page, from: start.point, to: endPtOnStart)
                ocrPreviewRects = (start.page, rects)
            }
            overlay.needsDisplay = true

        case .pen, .marker:
            guard let pg = strokePage else { return }
            let pt = pointOnPage(event, page: pg)
            if let last = strokePoints.last {
                if hypot(pt.x - last.x, pt.y - last.y) >= 1.0 {
                    strokePoints.append(pt)
                    let prevView = overlay.convert(convert(last, from: pg), from: self)
                    let curView = overlay.convert(convert(pt, from: pg), from: self)
                    let pad = max(10.0, state.size(for: state.tool) * scaleFactor + 10.0)
                    let segRect = CGRect(
                        x: min(prevView.x, curView.x) - pad,
                        y: min(prevView.y, curView.y) - pad,
                        width: abs(curView.x - prevView.x) + pad * 2,
                        height: abs(curView.y - prevView.y) + pad * 2
                    )
                    strokeDirtyRect = strokeDirtyRect?.union(segRect) ?? segRect
                    overlay.setNeedsDisplay(segRect)
                }
            } else {
                strokePoints.append(pt)
                overlay.needsDisplay = true
            }

        case .shape:
            switch shapeInteraction {
            case .none, .resizing:
                break
            case .drawingBoxOrCircle(let pg, let start, _, _):
                let cur = pointOnPage(event, page: pg)
                shapeInteraction = .drawingBoxOrCircle(
                    page: pg,
                    start: start,
                    current: cur,
                    shift: event.modifierFlags.contains(.shift)
                )
                overlay.needsDisplay = true
            case .drawingArrow(let pg, var pts):
                let pt = pointOnPage(event, page: pg)
                if let last = pts.last {
                    if hypot(pt.x - last.x, pt.y - last.y) >= 1.5 {
                        pts.append(pt)
                        shapeInteraction = .drawingArrow(page: pg, points: pts)
                        overlay.needsDisplay = true
                    }
                } else {
                    pts.append(pt)
                    shapeInteraction = .drawingArrow(page: pg, points: pts)
                    overlay.needsDisplay = true
                }
            }

        case .eraser:
            guard canAnnotate else { return }
            updateEraserOverlay(with: event)
            eraseAtEvent(event)
        }
    }

    private func handleOverlayMouseUp(with event: NSEvent) {
        // Finish marquee or group move first
        let activeSel = selectionInteraction
        selectionInteraction = .none
        switch activeSel {
        case .marquee:
            overlay.needsDisplay = true
            return
        case .movingGroup(let pg, let items, _, let delta, let moved, let clickedFT):
            if moved {
                for item in items {
                    item.annotation.shouldDisplay = true
                }
                let actionName: String
                if items.count > 1 {
                    actionName = "Move Selection"
                } else if items.first?.annotation.type == "FreeText" {
                    actionName = "Move Text"
                } else if items.first.map({ MacPDFAnnotationTag.isMacPDFShape($0.annotation) }) == true {
                    actionName = "Move Shape"
                } else {
                    actionName = "Move Mark"
                }
                moveAnnotations(items.map(\.annotation), on: pg, by: delta, name: actionName)
            } else if let ft = clickedFT {
                let topLeft = CGPoint(x: ft.bounds.minX, y: ft.bounds.maxY)
                beginInlineTextEdit(on: pg, topLeft: topLeft, existing: ft)
            }
            overlay.needsDisplay = true
            return
        case .none:
            break
        }

        // Finish Box/Circle resize
        if case .resizing(let ann, let pg, _, let startBounds, let currentBounds, _, _) = shapeInteraction {
            shapeInteraction = .none
            ann.shouldDisplay = true
            if !currentBounds.equalTo(startBounds) {
                setShapeBounds(ann, on: pg, to: currentBounds, name: "Resize Shape")
            } else {
                notifyAnnotationChange(on: pg)
            }
            overlay.needsDisplay = true
            return
        }

        switch state.tool {
        case .select, .lasso:
            break

        case .highlight, .underline, .strike:
            let subtype = currentMarkupSubtype()
            if let start = markupStart, let (curPg, curPt) = nearestPagePoint(event) {
                let dragDist = hypot(curPt.x - start.point.x, curPt.y - start.point.y)
                if (currentSelection == nil || (currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)),
                   dragDist >= 1.0,
                   let sel = document?.selection(from: start.page, at: start.point, to: curPg, at: curPt),
                   !(sel.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    currentSelection = sel
                }

                if let sel = currentSelection,
                   !(sel.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                    markupStart = nil
                    ocrPreviewRects = nil
                    applyMarkupIfNeeded(ignoreMouseButtons: true)
                    overlay.needsDisplay = true
                    return
                }

                if let subtype = subtype {
                    let rects: [CGRect]
                    if dragDist < 2.0, let existingOCR = ocrPreviewRects, existingOCR.page === start.page {
                        rects = existingOCR.rects
                    } else {
                        let endPtOnStart = (curPg === start.page) ? curPt : pointOnPage(event, page: start.page)
                        rects = ImageTextOCR.shared.highlightRects(on: start.page, from: start.point, to: endPtOnStart)
                    }
                    if !rects.isEmpty {
                        let items = AnnotationFactory.markup(rects: rects, on: start.page, type: subtype, color: state.color(for: state.tool))
                        if !items.isEmpty {
                            addAnnotations(items, name: state.tool.title)
                        }
                    }
                }
            }
            markupStart = nil
            ocrPreviewRects = nil
            clearSelection()
            overlay.needsDisplay = true

        case .pen, .marker:
            defer {
                strokePage = nil
                strokePoints = []
                strokeDirtyRect = nil
                overlay.needsDisplay = true
            }
            guard canAnnotate, let pg = strokePage, !strokePoints.isEmpty else { return }
            let tool = state.tool
            let baseColor = state.color(for: tool).usingColorSpace(.sRGB) ?? state.color(for: tool)
            let isMarker = (tool == .marker)
            let width = state.size(for: tool)
            if let ink = AnnotationFactory.ink(points: strokePoints, width: width, color: baseColor, isMarker: isMarker) {
                addAnnotations([(pg, ink)], name: tool.title)
            }

        case .text:
            guard canAnnotate else { return }
            if let (pg, pt) = pagePoint(event) {
                let topLeft = CGPoint(x: pt.x, y: pt.y + state.size(for: .text) * 0.6)
                beginInlineTextEdit(on: pg, topLeft: topLeft, existing: nil)
            }

        case .shape:
            let interaction = shapeInteraction
            shapeInteraction = .none
            switch interaction {
            case .none, .resizing:
                break
            case .drawingBoxOrCircle(let pg, let start, let current, let shift):
                let rect = boxOrCircleRect(start: start, current: current, square: shift)
                if rect.width >= 6.0 || rect.height >= 6.0 {
                    let finalRect = CGRect(
                        x: rect.minX,
                        y: rect.minY,
                        width: max(12.0, rect.width),
                        height: max(12.0, rect.height)
                    )
                    let kind: ShapeKind = (state.shapeKind == .circle) ? .circle : .box
                    let ann = AnnotationFactory.shape(
                        kind: kind,
                        bounds: finalRect,
                        borderWidth: state.size(forShape: kind),
                        color: state.color(forShape: kind),
                        highlightFill: state.highlightFill(forShape: kind)
                    )
                    addAnnotations([(pg, ann)], name: "Add \(kind.title)")
                    selectedItems = [(ann, pg)]
                }
            case .drawingArrow(let pg, let points):
                if let arrow = AnnotationFactory.curvedArrow(
                    points: points,
                    width: max(1.5, state.size(forShape: .arrow)),
                    color: state.color(forShape: .arrow)
                ) {
                    addAnnotations([(pg, arrow)], name: "Add Arrow")
                    selectedItems = [(arrow, pg)]
                }
            }
            overlay.needsDisplay = true

        case .eraser:
            commitEraserDragIfNeeded()
            updateEraserOverlay(with: event)
        }
    }

    private func handleOverlayMouseMoved(with event: NSEvent) {
        updateCursor(with: event)
    }

    private func handleOverlayMouseExited(with event: NSEvent) {
        if eraserCursorViewPoint != nil {
            eraserCursorViewPoint = nil
            overlay.needsDisplay = true
        }
    }

    private func handleOverlayCursorUpdate(with event: NSEvent) {
        currentCursor().set()
    }

    private func handleOverlayResetCursorRects(in view: NSView) {
        view.discardCursorRects()
        view.addCursorRect(view.bounds, cursor: currentCursor())
    }

    private func handleOverlayKeyDown(with event: NSEvent) {
        keyDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 51 || event.keyCode == 117),
           inlineEdit == nil,
           !selectedItems.isEmpty {
            let toRemove = selectedItems
            selectedItems.removeAll()
            removeAnnotations(toRemove.map { ($0.page, $0.annotation) }, name: toRemove.count > 1 ? "Delete Selection" : "Delete")
            overlay.needsDisplay = true
            return
        }
        // Arrow-key nudge for selected annotations (1 pt, Shift = 10 pt)
        if inlineEdit == nil && !selectedItems.isEmpty {
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
            let delta: CGPoint?
            switch event.keyCode {
            case 123: delta = CGPoint(x: -step, y: 0)
            case 124: delta = CGPoint(x: step, y: 0)
            case 125: delta = CGPoint(x: 0, y: -step)
            case 126: delta = CGPoint(x: 0, y: step)
            default: delta = nil
            }
            if let delta = delta {
                var byPage: [ObjectIdentifier: (page: PDFPage, anns: [PDFAnnotation])] = [:]
                for item in selectedItems {
                    let pid = ObjectIdentifier(item.page)
                    if var existing = byPage[pid] {
                        existing.anns.append(item.annotation)
                        byPage[pid] = existing
                    } else {
                        byPage[pid] = (item.page, [item.annotation])
                    }
                }
                for (_, group) in byPage {
                    moveAnnotations(group.anns, on: group.page, by: delta, name: "Nudge")
                }
                return
            }
        }
        if event.keyCode == 53 { // Esc
            if inlineEdit != nil {
                cancelInlineTextEdit()
                return
            }
            if !selectedItems.isEmpty {
                selectedItems.removeAll()
                overlay.needsDisplay = true
                return
            }
            cancelActiveInteractionsOnly()
            state.tool = .select
            window?.invalidateCursorRects(for: overlay)
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyDown(with: event)
    }

    func clearAnnotationSelection() {
        if !selectedItems.isEmpty {
            selectedItems.removeAll()
            overlay.needsDisplay = true
        }
    }

    func applyPendingSelectionForToolChange(isFocusedWindow: Bool = true) {
        if !isFocusedWindow {
            if state.tool != lastObservedTool {
                cancelActiveInteractionsOnly()
                lastObservedTool = state.tool
                window?.invalidateCursorRects(for: overlay)
                window?.invalidateCursorRects(for: self)
            }
            lastObservedShapeKind = state.shapeKind
            lastObservedShapeColor = state.color(forShape: state.shapeKind)
            lastObservedShapeSize = state.size(forShape: state.shapeKind)
            lastObservedShapeHighlightFill = state.highlightFill(forShape: state.shapeKind)
            return
        }

        if state.tool != lastObservedTool {
            if inlineEdit != nil {
                commitInlineTextEdit()
            }
            cancelActiveInteractionsOnly()
            if state.tool != .shape && state.tool != .lasso && state.tool != .select && state.tool != .text {
                selectedItems.removeAll()
            }
            lastObservedTool = state.tool
            lastObservedShapeKind = state.shapeKind
            lastObservedShapeColor = state.color(forShape: state.shapeKind)
            lastObservedShapeSize = state.size(forShape: state.shapeKind)
            lastObservedShapeHighlightFill = state.highlightFill(forShape: state.shapeKind)
            if window?.isKeyWindow == true,
               state.tool == .highlight || state.tool == .underline || state.tool == .strike {
                applyMarkupIfNeeded(ignoreMouseButtons: false)
                if let page = currentPage,
                   (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ImageTextOCR.shared.warmUpAsync(page: page)
                }
            }
            if state.tool != .eraser {
                eraserCursorViewPoint = nil
                overlay.needsDisplay = true
            }
            refreshCursorImmediately()
        } else {
            if var session = inlineEdit, state.tool == .text {
                session.fontSize = state.size(for: .text)
                session.color = state.color(for: .text)
                inlineEdit = session
                layoutInlineEditor()
            }
            if state.tool == .shape {
                let curKind = state.shapeKind
                let curColor = state.color(forShape: curKind)
                let curSize = state.size(forShape: curKind)
                let curFill = state.highlightFill(forShape: curKind)

                if curKind != lastObservedShapeKind {
                    lastObservedShapeKind = curKind
                    selectedItems.removeAll()
                    overlay.needsDisplay = true
                } else if let sel = singleSelectedResizableBoxOrCircle() {
                    let selKind: ShapeKind = (sel.annotation.type == "Circle") ? .circle : .box
                    let styleChanged = !curColor.isEqual(lastObservedShapeColor) ||
                        abs(curSize - lastObservedShapeSize) > 0.01 ||
                        curFill != lastObservedShapeHighlightFill
                    if styleChanged && selKind == curKind {
                        let nextStyle = currentShapeStyle(for: selKind)
                        setShapeStyle(sel.annotation, on: sel.page, to: nextStyle, name: "Style Shape")
                    }
                }
                lastObservedShapeColor = curColor
                lastObservedShapeSize = curSize
                lastObservedShapeHighlightFill = curFill
            }
            if state.tool == .eraser {
                cachedEraserCursor = nil
                window?.invalidateCursorRects(for: overlay)
                window?.invalidateCursorRects(for: self)
                overlay.needsDisplay = true
            }
        }
    }

    // MARK: - Helpers

    private func currentMarkupSubtype() -> PDFAnnotationSubtype? {
        switch state.tool {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strike: return .strikeOut
        default: return nil
        }
    }

    private func applyMarkupIfNeeded(ignoreMouseButtons: Bool) {
        guard canAnnotate else { return }
        if !ignoreMouseButtons && NSEvent.pressedMouseButtons != 0 {
            return
        }
        guard let selection = currentSelection,
              let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              let subtype = currentMarkupSubtype() else {
            return
        }

        let color = state.color(for: state.tool)
        let items = AnnotationFactory.markup(selection: selection, type: subtype, color: color)
        if !items.isEmpty {
            addAnnotations(items, name: state.tool.title)
        }
        clearSelection()
    }

    private func freeTextHit(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            if annotation.type == "FreeText" && annotation.bounds.insetBy(dx: -6, dy: -6).contains(point) {
                return annotation
            }
        }
        return nil
    }

    private func shapeHit(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            if MacPDFAnnotationTag.isMacPDFShape(annotation) && AnnotationFactory.hit(annotation, at: point, radius: 5.0) {
                return annotation
            }
        }
        return nil
    }

    private func inkHit(on page: PDFPage, at point: CGPoint, radius: CGFloat) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            if annotation.type == "Ink" && AnnotationFactory.hit(annotation, at: point, radius: radius) {
                return annotation
            }
        }
        return nil
    }

    private func handlePoint(_ handle: ResizeHandle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .top: return CGPoint(x: r.midX, y: r.maxY)
        case .topRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.minY)
        case .bottom: return CGPoint(x: r.midX, y: r.minY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.minY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    private func handleHit(for annotation: PDFAnnotation, on page: PDFPage, atWindowPoint winPt: NSPoint) -> ResizeHandle? {
        let viewPt = convert(winPt, from: nil)
        var bestHandle: ResizeHandle?
        var bestDist: CGFloat = 9.0
        for handle in ResizeHandle.allCases {
            let hpPage = handlePoint(handle, in: annotation.bounds)
            let hpView = convert(hpPage, from: page)
            let d = hypot(viewPt.x - hpView.x, viewPt.y - hpView.y)
            if d <= bestDist {
                bestDist = d
                bestHandle = handle
            }
        }
        return bestHandle
    }

    private func boxOrCircleRect(start: CGPoint, current: CGPoint, square: Bool) -> CGRect {
        var dx = current.x - start.x
        var dy = current.y - start.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = (dx >= 0 ? side : -side)
            dy = (dy >= 0 ? side : -side)
        }
        let x = min(start.x, start.x + dx)
        let y = min(start.y, start.y + dy)
        return CGRect(x: x, y: y, width: abs(dx), height: abs(dy))
    }

    private func resizedBounds(_ start: CGRect, handle: ResizeHandle, delta: CGPoint, keepAspect: Bool) -> CGRect {
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        let minSize: CGFloat = 12.0

        switch handle {
        case .topLeft:
            minX = min(maxX - minSize, start.minX + delta.x)
            maxY = max(minY + minSize, start.maxY + delta.y)
        case .top:
            maxY = max(minY + minSize, start.maxY + delta.y)
        case .topRight:
            maxX = max(minX + minSize, start.maxX + delta.x)
            maxY = max(minY + minSize, start.maxY + delta.y)
        case .right:
            maxX = max(minX + minSize, start.maxX + delta.x)
        case .bottomRight:
            maxX = max(minX + minSize, start.maxX + delta.x)
            minY = min(maxY - minSize, start.minY + delta.y)
        case .bottom:
            minY = min(maxY - minSize, start.minY + delta.y)
        case .bottomLeft:
            minX = min(maxX - minSize, start.minX + delta.x)
            minY = min(maxY - minSize, start.minY + delta.y)
        case .left:
            minX = min(maxX - minSize, start.minX + delta.x)
        }

        if keepAspect && start.height > 1.0 && start.width > 1.0 {
            let aspect = start.width / start.height
            let minScale = max(minSize / start.width, minSize / start.height)

            switch handle {
            case .left, .right:
                let curW = max(minSize, max(minSize * aspect, maxX - minX))
                let targetH = curW / aspect
                let midY = start.midY
                minY = midY - targetH * 0.5
                maxY = midY + targetH * 0.5
                if handle == .left { minX = maxX - curW } else { maxX = minX + curW }

            case .top, .bottom:
                let curH = max(minSize, max(minSize / aspect, maxY - minY))
                let targetW = curH * aspect
                let midX = start.midX
                minX = midX - targetW * 0.5
                maxX = midX + targetW * 0.5
                if handle == .bottom { minY = maxY - curH } else { maxY = minY + curH }

            case .topLeft, .topRight, .bottomRight, .bottomLeft:
                let scaleW = (maxX - minX) / start.width
                let scaleH = (maxY - minY) / start.height
                let s = max(minScale, max(scaleW, scaleH))
                let targetW = start.width * s
                let targetH = start.height * s
                if handle == .topLeft || handle == .bottomLeft {
                    minX = maxX - targetW
                } else {
                    maxX = minX + targetW
                }
                if handle == .bottomLeft || handle == .bottomRight {
                    minY = maxY - targetH
                } else {
                    maxY = minY + targetH
                }
            }
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func eraseAtEvent(_ event: NSEvent) {
        guard let (pg, pt) = pagePoint(event) else { return }
        let radius = state.size(for: .eraser) / 2.0

        switch state.eraserMode {
        case .whole:
            var hits: [PDFAnnotation] = []
            for annotation in pg.annotations.reversed() {
                if AnnotationFactory.hit(annotation, at: pt, radius: radius) {
                    hits.append(annotation)
                }
            }
            guard !hits.isEmpty else { return }
            for annotation in hits {
                selectedItems.removeAll { $0.annotation === annotation }
                pg.removeAnnotation(annotation)
                erasedDuringDrag.append((pg, annotation))
            }
            notifyAnnotationChange(on: pg)

        case .partial:
            var didModify = false
            let snapshot = pg.annotations
            for annotation in snapshot.reversed() {
                if annotation.type == "Ink" && !MacPDFAnnotationTag.isArrow(annotation) {
                    let result = AnnotationFactory.partialEraseInk(annotation, center: pt, radius: radius)
                    if result.changed {
                        didModify = true
                        selectedItems.removeAll { $0.annotation === annotation }
                        pg.removeAnnotation(annotation)
                        let objId = ObjectIdentifier(annotation)
                        if partialCreatedIds.contains(objId) {
                            partialCreatedIds.remove(objId)
                            partialFinalAdded.removeAll { $0.1 === annotation }
                        } else {
                            partialOriginalsRemoved.append((pg, annotation))
                        }
                        for rep in result.replacements {
                            pg.addAnnotation(rep)
                            partialFinalAdded.append((pg, rep))
                            partialCreatedIds.insert(ObjectIdentifier(rep))
                        }
                    }
                } else if AnnotationFactory.hit(annotation, at: pt, radius: radius) {
                    didModify = true
                    selectedItems.removeAll { $0.annotation === annotation }
                    pg.removeAnnotation(annotation)
                    erasedDuringDrag.append((pg, annotation))
                }
            }
            if didModify {
                notifyAnnotationChange(on: pg)
            }
        }
    }

    private func updateEraserOverlay(with event: NSEvent) {
        if state.tool == .eraser {
            eraserCursorViewPoint = convert(event.locationInWindow, from: nil)
        } else {
            eraserCursorViewPoint = nil
        }
        overlay.needsDisplay = true
    }

    func refreshCursorImmediately() {
        if state.tool != .eraser && eraserCursorViewPoint != nil {
            eraserCursorViewPoint = nil
            overlay.needsDisplay = true
        }
        window?.invalidateCursorRects(for: overlay)
        window?.invalidateCursorRects(for: self)
        guard let win = window, win.isKeyWindow else { return }
        let mouseInWin = win.mouseLocationOutsideOfEventStream
        let viewRectInWin = convert(bounds, to: nil)
        if viewRectInWin.contains(mouseInWin) {
            currentCursor().set()
        }
    }

    private func currentCursor() -> NSCursor {
        switch state.tool {
        case .select:
            return .arrow
        case .highlight, .underline, .strike, .text:
            return .iBeam
        case .pen, .marker, .shape, .lasso:
            return .crosshair
        case .eraser:
            return makeEraserCursor()
        }
    }

    private func updateCursor(with event: NSEvent) {
        currentCursor().set()
        if state.tool == .eraser {
            updateEraserOverlay(with: event)
        } else if eraserCursorViewPoint != nil {
            eraserCursorViewPoint = nil
            overlay.needsDisplay = true
        }
    }

    private func makeEraserCursor() -> NSCursor {
        let diameter = Int(round(min(64.0, max(8.0, state.size(for: .eraser) * scaleFactor))))
        if let cached = cachedEraserCursor, cached.diameter == diameter {
            return cached.cursor
        }
        let d = CGFloat(diameter)
        let imgSize = NSSize(width: d + 4, height: d + 4)
        let image = NSImage(size: imgSize, flipped: false) { rect in
            let circleRect = rect.insetBy(dx: 2, dy: 2)
            NSColor.white.withAlphaComponent(0.35).setFill()
            NSBezierPath(ovalIn: circleRect).fill()
            NSColor.black.withAlphaComponent(0.8).setStroke()
            let stroke = NSBezierPath(ovalIn: circleRect)
            stroke.lineWidth = 1.2
            stroke.stroke()
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: NSPoint(x: imgSize.width / 2, y: imgSize.height / 2))
        cachedEraserCursor = (diameter, cursor)
        return cursor
    }

    private func drawAnnotationPreview(_ ann: PDFAnnotation, on page: PDFPage, offset delta: CGPoint, overrideBounds: CGRect? = nil, in view: NSView) {
        let b = (overrideBounds ?? ann.bounds).offsetBy(dx: delta.x, dy: delta.y)
        let vr = view.convert(convert(b, from: page), from: self)
        let t = ann.type ?? ""

        if t == "FreeText" {
            let text = ann.contents ?? ""
            guard !text.isEmpty, let cg = NSGraphicsContext.current?.cgContext else { return }
            let effectiveScale = effectiveScale(forPageRect: b, viewRect: vr, on: page)
            AnnotationFactory.drawFreeTextContent(
                text: text,
                in: vr,
                fontSize: ann.font?.pointSize ?? 16.0,
                color: ann.fontColor ?? .black,
                alignment: ann.alignment,
                scale: effectiveScale,
                context: cg
            )
        } else if t == "Square" || t == "Circle" {
            let isCircle = (t == "Circle")
            let isHL = MacPDFAnnotationTag.isMultiplyHighlight(ann)
            let lw = max(0, ann.border?.lineWidth ?? 0) * scaleFactor
            let inset = max(1.0, lw * 0.5 + 1.0)
            let sr = vr.insetBy(dx: inset, dy: inset)
            guard sr.width > 0.5 && sr.height > 0.5 else { return }
            let path = isCircle ? NSBezierPath(ovalIn: sr) : NSBezierPath(rect: sr)
            if isHL, let cg = NSGraphicsContext.current?.cgContext {
                let baseFill = (ann.interiorColor ?? ann.color).usingColorSpace(.sRGB) ?? ann.color
                let stored = (ann.value(forAnnotationKey: AnnotationFactory.opacityKey) as? NSNumber)?.doubleValue
                let op = stored.map { CGFloat($0) } ?? AnnotationFactory.shapeHighlightOpacity(for: baseFill)
                cg.saveGState()
                cg.setBlendMode(.multiply)
                baseFill.withAlphaComponent(op).setFill()
                path.fill()
                cg.restoreGState()
            }
            if lw > 0 {
                let sc = ann.color.usingColorSpace(.sRGB) ?? ann.color
                sc.withAlphaComponent(isHL ? 0.78 : 1.0).setStroke()
                path.lineWidth = lw
                path.stroke()
            }
        } else if t == "Ink", let paths = ann.paths, !paths.isEmpty {
            let origin = ann.bounds.origin
            let lw = max(1.0, ann.border?.lineWidth ?? 2.0) * scaleFactor
            let isArrow = MacPDFAnnotationTag.isArrow(ann)
            let isMarker = MacPDFAnnotationTag.tag(ann).hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix)
            let baseColor = ann.color.usingColorSpace(.sRGB) ?? ann.color

            if isArrow && paths.count >= 2 {
                let shaftPts = AnnotationFactory.extractPoints(from: paths[0]).map {
                    view.convert(convert(CGPoint(x: $0.x + origin.x + delta.x, y: $0.y + origin.y + delta.y), from: page), from: self)
                }
                let headPts = AnnotationFactory.extractPoints(from: paths[1]).map {
                    view.convert(convert(CGPoint(x: $0.x + origin.x + delta.x, y: $0.y + origin.y + delta.y), from: page), from: self)
                }
                if shaftPts.count >= 2 {
                    let sp = NSBezierPath()
                    sp.lineCapStyle = .round; sp.lineJoinStyle = .round; sp.lineWidth = lw
                    sp.move(to: shaftPts[0])
                    for p in shaftPts.dropFirst() { sp.line(to: p) }
                    baseColor.setStroke(); sp.stroke()
                }
                if headPts.count >= 3 {
                    let hp = NSBezierPath()
                    hp.move(to: headPts[0]); hp.line(to: headPts[1]); hp.line(to: headPts[2]); hp.close()
                    baseColor.setFill(); hp.fill()
                }
            } else {
                let storedOp = (ann.value(forAnnotationKey: AnnotationFactory.opacityKey) as? NSNumber)?.doubleValue
                let drawOp: CGFloat = isMarker
                    ? (storedOp.map { CGFloat($0) } ?? AnnotationFactory.markerOpacity(for: baseColor))
                    : 1.0
                let strokeColor = baseColor.withAlphaComponent(drawOp)
                if let cg = NSGraphicsContext.current?.cgContext, isMarker {
                    cg.saveGState()
                    cg.setBlendMode(.multiply)
                }
                for bez in paths {
                    let pts = AnnotationFactory.extractPoints(from: bez)
                    guard !pts.isEmpty else { continue }
                    let p = NSBezierPath()
                    p.lineCapStyle = .round; p.lineJoinStyle = .round; p.lineWidth = lw
                    let first = view.convert(convert(CGPoint(x: pts[0].x + origin.x + delta.x, y: pts[0].y + origin.y + delta.y), from: page), from: self)
                    p.move(to: first)
                    for pt in pts.dropFirst() {
                        p.line(to: view.convert(convert(CGPoint(x: pt.x + origin.x + delta.x, y: pt.y + origin.y + delta.y), from: page), from: self))
                    }
                    strokeColor.setStroke()
                    p.stroke()
                }
                if let cg = NSGraphicsContext.current?.cgContext, isMarker {
                    cg.restoreGState()
                }
            }
        }
    }

    private func drawOverlay(in view: NSView) {
        // 1. Live OCR image-text highlight/underline/strike preview
        if let ocr = ocrPreviewRects, !ocr.rects.isEmpty {
            let baseColor = (state.color(for: state.tool).usingColorSpace(.sRGB)) ?? state.color(for: state.tool)
            let hlOp = AnnotationFactory.highlightOpacity(for: baseColor)
            for r in ocr.rects {
                let vr = view.convert(convert(r, from: ocr.page), from: self)
                switch state.tool {
                case .highlight:
                    if let cg = NSGraphicsContext.current?.cgContext {
                        cg.saveGState()
                        cg.setBlendMode(.multiply)
                        cg.setFillColor(baseColor.withAlphaComponent(hlOp).cgColor)
                        cg.fill(vr)
                        cg.restoreGState()
                    }
                case .underline:
                    baseColor.setStroke()
                    let path = NSBezierPath()
                    path.lineWidth = max(1.5, 1.5 * scaleFactor)
                    path.move(to: NSPoint(x: vr.minX, y: vr.minY + 1))
                    path.line(to: NSPoint(x: vr.maxX, y: vr.minY + 1))
                    path.stroke()
                case .strike:
                    baseColor.setStroke()
                    let path = NSBezierPath()
                    path.lineWidth = max(1.5, 1.5 * scaleFactor)
                    path.move(to: NSPoint(x: vr.minX, y: vr.midY))
                    path.line(to: NSPoint(x: vr.maxX, y: vr.midY))
                    path.stroke()
                default:
                    break
                }
            }
        }

        // 2. Live Pen / Marker stroke preview
        if let pg = strokePage, !strokePoints.isEmpty {
            let tool = state.tool
            let baseColor = state.color(for: tool).usingColorSpace(.sRGB) ?? state.color(for: tool)
            let isMarker = (tool == .marker)
            let op: CGFloat = isMarker ? AnnotationFactory.markerOpacity(for: baseColor) : 1.0
            let drawColor = baseColor.withAlphaComponent(op)
            let lineWidth = state.size(for: tool) * scaleFactor

            let smoothed = AnnotationFactory.smoothInkPoints(strokePoints)
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = lineWidth

            let first = view.convert(convert(smoothed[0], from: pg), from: self)
            path.move(to: first)
            for pt in smoothed.dropFirst() {
                let vp = view.convert(convert(pt, from: pg), from: self)
                path.line(to: vp)
            }

            if isMarker, let cg = NSGraphicsContext.current?.cgContext {
                cg.saveGState()
                cg.setBlendMode(.multiply)
                drawColor.setStroke()
                path.stroke()
                cg.restoreGState()
            } else {
                drawColor.setStroke()
                path.stroke()
            }
        }

        // 3. Live Shape drawing preview (Box, Circle, Smooth Curved Arrow) + Live 120fps Resize preview
        switch shapeInteraction {
        case .drawingBoxOrCircle(let pg, let start, let current, let shift):
            let pageRect = boxOrCircleRect(start: start, current: current, square: shift)
            let viewRect = view.convert(convert(pageRect, from: pg), from: self)
            let kind: ShapeKind = (state.shapeKind == .circle) ? .circle : .box
            let baseColor = state.color(forShape: kind).usingColorSpace(.sRGB) ?? state.color(forShape: kind)
            let hl = state.highlightFill(forShape: kind)
            let lw = state.size(forShape: kind) * scaleFactor
            let shapePath = (kind == .circle) ? NSBezierPath(ovalIn: viewRect) : NSBezierPath(rect: viewRect)
            if hl {
                let op = AnnotationFactory.shapeHighlightOpacity(for: baseColor)
                if let cg = NSGraphicsContext.current?.cgContext {
                    cg.saveGState()
                    cg.setBlendMode(.multiply)
                    baseColor.withAlphaComponent(op).setFill()
                    shapePath.fill()
                    cg.restoreGState()
                }
            }
            let effectiveLW = hl ? lw : max(1.0 * scaleFactor, lw)
            if effectiveLW > 0 {
                baseColor.withAlphaComponent(hl ? 0.78 : 1.0).setStroke()
                shapePath.lineWidth = effectiveLW
                shapePath.stroke()
            }

        case .drawingArrow(let pg, let points):
            let lw = max(1.5, state.size(forShape: .arrow))
            if let geom = AnnotationFactory.arrowGeometry(from: points, width: lw) {
                let color = state.color(forShape: .arrow).usingColorSpace(.sRGB) ?? state.color(forShape: .arrow)
                let shaftPath = NSBezierPath()
                shaftPath.lineCapStyle = .round
                shaftPath.lineJoinStyle = .round
                shaftPath.lineWidth = lw * scaleFactor

                let p0 = view.convert(convert(geom.shaft[0], from: pg), from: self)
                shaftPath.move(to: p0)
                for pt in geom.shaft.dropFirst() {
                    shaftPath.line(to: view.convert(convert(pt, from: pg), from: self))
                }
                color.setStroke()
                shaftPath.stroke()

                let headPath = NSBezierPath()
                headPath.move(to: view.convert(convert(geom.wingL, from: pg), from: self))
                headPath.line(to: view.convert(convert(geom.tip, from: pg), from: self))
                headPath.line(to: view.convert(convert(geom.wingR, from: pg), from: self))
                headPath.close()
                color.setFill()
                headPath.fill()
            }

        case .resizing(let ann, let pg, _, _, let currentBounds, _, _):
            drawAnnotationPreview(ann, on: pg, offset: .zero, overrideBounds: currentBounds, in: view)

        case .none:
            break
        }

        // 4. Live 120fps group drag preview
        var activeDragDelta: CGPoint = .zero
        if case .movingGroup(let pg, let items, _, let delta, let moved, _) = selectionInteraction, moved {
            activeDragDelta = delta
            for item in items {
                drawAnnotationPreview(item.annotation, on: pg, offset: delta, in: view)
            }
        }

        // 5. Marquee selection rectangle
        if case .marquee(let pg, let start, let current, _, _) = selectionInteraction {
            let pageRect = CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
            let vr = view.convert(convert(pageRect, from: pg), from: self)
            AnnotatingPDFView.selectionAccent.withAlphaComponent(0.12).setFill()
            NSBezierPath(rect: vr).fill()
            let border = NSBezierPath(rect: vr)
            border.setLineDash([4, 3], count: 2, phase: 0)
            border.lineWidth = 1.25
            AnnotatingPDFView.selectionAccent.withAlphaComponent(0.9).setStroke()
            border.stroke()
        }

        // 6. Selection outlines & resize handles
        if !selectedItems.isEmpty {
            let resizeOverride: (ann: PDFAnnotation, bounds: CGRect)? = {
                if case .resizing(let ann, _, _, _, let cb, _, _) = shapeInteraction {
                    return (ann, cb)
                }
                return nil
            }()

            for item in selectedItems {
                let isDragged = {
                    if case .movingGroup(_, let items, _, _, let moved, _) = selectionInteraction, moved {
                        return items.contains { $0.annotation === item.annotation }
                    }
                    return false
                }()
                let baseBounds = (resizeOverride?.ann === item.annotation ? resizeOverride!.bounds : item.annotation.bounds)
                let drawBounds = isDragged ? baseBounds.offsetBy(dx: activeDragDelta.x, dy: activeDragDelta.y) : baseBounds
                let vr = view.convert(convert(drawBounds, from: item.page), from: self)
                let dashPath = NSBezierPath(rect: vr)
                let dash: [CGFloat] = [4, 3]
                dashPath.setLineDash(dash, count: 2, phase: 0)
                dashPath.lineWidth = 1.15
                AnnotatingPDFView.selectionAccent.withAlphaComponent(selectedItems.count > 1 ? 0.8 : 1.0).setStroke()
                dashPath.stroke()

                if selectedItems.count == 1 && MacPDFAnnotationTag.isResizableBoxOrCircle(item.annotation) {
                    for handle in ResizeHandle.allCases {
                        let hp = view.convert(convert(handlePoint(handle, in: drawBounds), from: item.page), from: self)
                        let handleRect = NSRect(x: hp.x - 4.5, y: hp.y - 4.5, width: 9, height: 9)
                        let circle = NSBezierPath(ovalIn: handleRect)
                        NSColor.white.setFill()
                        circle.fill()
                        AnnotatingPDFView.selectionAccent.setStroke()
                        circle.lineWidth = 1.5
                        circle.stroke()
                    }
                }
            }

            // Union bounding box outline for multi-item selection
            if selectedItems.count >= 2, let firstPage = selectedItems.first?.page,
               selectedItems.allSatisfy({ $0.page === firstPage }),
               let uRect = unionSelectedBounds(on: firstPage) {
                let shifted = uRect.offsetBy(dx: activeDragDelta.x, dy: activeDragDelta.y).insetBy(dx: -3, dy: -3)
                let vr = view.convert(convert(shifted, from: firstPage), from: self)
                let outer = NSBezierPath(roundedRect: vr, xRadius: 4, yRadius: 4)
                outer.lineWidth = 1.25
                AnnotatingPDFView.selectionAccent.withAlphaComponent(0.7).setStroke()
                outer.stroke()
            }
        }

        // 7. Eraser cursor ring
        if state.tool == .eraser, let centerInSelf = eraserCursorViewPoint {
            let center = view.convert(centerInSelf, from: self)
            let radius = (state.size(for: .eraser) / 2.0) * scaleFactor
            let circleRect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let path = NSBezierPath(ovalIn: circleRect)
            NSColor.systemRed.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.systemRed.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }
    }
}
