import AppKit
import PDFKit

final class AnnotatingPDFView: PDFView {
    private final class InlineTextEditor: NSTextView {
        var onCommit: (() -> Void)?
        var onCancel: (() -> Void)?
        var onTextChanged: (() -> Void)?

        override func draw(_ dirtyRect: NSRect) {
            let borderRect = bounds.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(roundedRect: borderRect, xRadius: 4, yRadius: 4)
            let dash: [CGFloat] = [4, 3]
            path.setLineDash(dash, count: 2, phase: 0)
            path.lineWidth = 1.0
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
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
    }

    enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private enum ShapeInteraction {
        case none
        case drawingBoxOrCircle(page: PDFPage, start: CGPoint, current: CGPoint, shift: Bool)
        case drawingArrow(page: PDFPage, points: [CGPoint])
        case moving(annotation: PDFAnnotation, page: PDFPage, startBounds: CGRect, startPoint: CGPoint, moved: Bool)
        case resizing(annotation: PDFAnnotation, page: PDFPage, handle: ResizeHandle, startBounds: CGRect, startPoint: CGPoint, shift: Bool)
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
            if owner.state.tool == .select {
                return nil
            }
            let ptInOwner = convert(point, to: owner)
            if owner.isPointOnScroller(pointInSelf: ptInOwner) {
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

    private var strokePage: PDFPage?
    private var strokePoints: [CGPoint] = []
    private var markupStart: (page: PDFPage, point: CGPoint)?
    private var ocrPreviewRects: (page: PDFPage, rects: [CGRect])?
    private var eraserCursorViewPoint: NSPoint?

    // Whole-eraser batch
    private var erasedDuringDrag: [(PDFPage, PDFAnnotation)] = []

    // Partial-eraser batch
    private var partialOriginalsRemoved: [(PDFPage, PDFAnnotation)] = []
    private var partialFinalAdded: [(PDFPage, PDFAnnotation)] = []
    private var partialCreatedIds: Set<ObjectIdentifier> = []

    // Shape selection & interaction
    private var selectedShape: (annotation: PDFAnnotation, page: PDFPage)?
    private var shapeInteraction: ShapeInteraction = .none

    private struct ShapeStyle: Equatable {
        let color: NSColor
        let interiorColor: NSColor?
        let lineWidth: CGFloat
        let tag: String

        static func == (lhs: ShapeStyle, rhs: ShapeStyle) -> Bool {
            lhs.tag == rhs.tag &&
            abs(lhs.lineWidth - rhs.lineWidth) < 0.01 &&
            lhs.color.isEqual(rhs.color) &&
            (lhs.interiorColor?.isEqual(rhs.interiorColor) ?? (rhs.interiorColor == nil))
        }
    }

    private var draggingText: (annotation: PDFAnnotation, page: PDFPage, startBounds: CGRect, startPoint: CGPoint, moved: Bool)?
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
    var selectedShapeForTest: PDFAnnotation? { selectedShape?.annotation }

    func commitInlineTextEditForTest() {
        commitInlineTextEdit()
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
            guard let self = self, let win = self.window, event.window === win else { return event }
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
                        self.state.tool = .shape
                        self.selectedShape = (existingShape, pg)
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
                    if (event.keyCode == 51 || event.keyCode == 117), let sel = self.selectedShape {
                        self.cancelActiveInteractionsOnly()
                        self.selectedShape = nil
                        self.removeAnnotations([(sel.page, sel.annotation)], name: "Delete Shape")
                        self.overlay.needsDisplay = true
                        return nil
                    }
                    if event.keyCode == 53 {
                        if self.selectedShape != nil {
                            self.cancelActiveInteractionsOnly()
                            self.selectedShape = nil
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
        for (page, annotation) in items {
            page.addAnnotation(annotation)
            notifyAnnotationChange(on: page)
        }
        docUndo?.registerUndo(withTarget: self) { target in
            target.removeAnnotations(items, name: name)
        }
        docUndo?.setActionName(name)
    }

    func removeAnnotations(_ items: [(PDFPage, PDFAnnotation)], name: String) {
        guard !items.isEmpty else { return }
        for (page, annotation) in items {
            if selectedShape?.annotation === annotation {
                selectedShape = nil
            }
            page.removeAnnotation(annotation)
            notifyAnnotationChange(on: page)
        }
        overlay.needsDisplay = true
        docUndo?.registerUndo(withTarget: self) { target in
            target.addAnnotations(items, name: name)
        }
        docUndo?.setActionName(name)
    }

    func replaceAnnotations(removed: [(PDFPage, PDFAnnotation)], added: [(PDFPage, PDFAnnotation)], name: String) {
        guard !removed.isEmpty || !added.isEmpty else { return }
        var touchedPages: [PDFPage] = []
        for (page, annotation) in removed {
            if selectedShape?.annotation === annotation {
                selectedShape = nil
            }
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
    }

    func setBounds(_ annotation: PDFAnnotation, on page: PDFPage, to newBounds: CGRect, name: String) {
        let oldBounds = annotation.bounds
        annotation.bounds = newBounds
        notifyAnnotationChange(on: page)
        docUndo?.registerUndo(withTarget: self) { target in
            target.setBounds(annotation, on: page, to: oldBounds, name: name)
        }
        docUndo?.setActionName(name)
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
    }

    private func currentShapeStyle(for kind: ShapeKind) -> ShapeStyle {
        let color = state.color(for: .shape)
        let lw = state.size(for: .shape)
        let hl = state.shapeHighlightFill
        if hl {
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.highlightCirclePrefix : MacPDFAnnotationTag.highlightBoxPrefix
            return ShapeStyle(
                color: color.withAlphaComponent(0.95),
                interiorColor: color.withAlphaComponent(0.55),
                lineWidth: max(0, lw),
                tag: "\(prefix)\(UUID().uuidString)"
            )
        } else {
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.outlineCirclePrefix : MacPDFAnnotationTag.outlineBoxPrefix
            return ShapeStyle(
                color: color.withAlphaComponent(1.0),
                interiorColor: .clear,
                lineWidth: max(1.0, lw),
                tag: "\(prefix)\(UUID().uuidString)"
            )
        }
    }

    private func setShapeStyle(_ annotation: PDFAnnotation, on page: PDFPage, to newStyle: ShapeStyle, name: String) {
        let oldBorder = annotation.border?.lineWidth ?? 0
        let oldStyle = ShapeStyle(
            color: annotation.color,
            interiorColor: annotation.interiorColor,
            lineWidth: oldBorder,
            tag: MacPDFAnnotationTag.tag(annotation)
        )
        let border = PDFBorder()
        border.lineWidth = newStyle.lineWidth
        annotation.border = border
        annotation.color = newStyle.color
        annotation.interiorColor = newStyle.interiorColor
        annotation.setValue(newStyle.tag, forAnnotationKey: MacPDFAnnotationTag.nameKey)
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        notifyAnnotationChange(on: page)
        overlay.needsDisplay = true

        docUndo?.registerUndo(withTarget: self) { target in
            target.setShapeStyle(annotation, on: page, to: oldStyle, name: name)
        }
        docUndo?.setActionName(name)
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

        let newFont = NSFont.systemFont(ofSize: newFontSize)
        annotation.font = newFont
        annotation.fontColor = newColor
        AnnotationFactory.resizeFreeText(annotation, text: newText)
        let newBounds = annotation.bounds
        notifyAnnotationChange(on: page)

        docUndo?.registerUndo(withTarget: self) { target in
            annotation.contents = oldText
            annotation.bounds = oldBounds
            annotation.font = oldFont
            annotation.fontColor = oldColor
            target.notifyAnnotationChange(on: page)
            target.docUndo?.registerUndo(withTarget: target) { inner in
                inner.setFreeText(annotation, on: page, text: newText, fontSize: newFontSize, color: newColor, name: name)
            }
            target.docUndo?.setActionName(name)
            _ = newBounds
        }
        docUndo?.setActionName(name)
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
        refreshAnnotationLayerScaleNow()
        scheduleRefreshAnnotationLayerScale()
    }

    // MARK: - Inline Transparent Text Box

    private func beginInlineTextEdit(on page: PDFPage, topLeft: CGPoint, existing: PDFAnnotation?) {
        if inlineEdit != nil {
            commitInlineTextEdit()
        }

        let fontSize = existing?.font?.pointSize ?? state.size(for: .text)
        let color = existing?.fontColor ?? state.color(for: .text)
        let initial = existing?.contents ?? ""

        if let existing = existing {
            existing.shouldDisplay = false
            notifyAnnotationChange(on: page)
        }

        let editor = InlineTextEditor(frame: NSRect(x: 0, y: 0, width: 120, height: 32))
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isFieldEditor = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainerInset = NSSize(width: 4, height: 3)
        editor.textContainer?.lineFragmentPadding = 2
        editor.textContainer?.widthTracksTextView = true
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
            color: color
        )
        layoutInlineEditor()
        window?.makeFirstResponder(editor)
        if !initial.isEmpty {
            editor.setSelectedRange(NSRange(location: initial.utf16.count, length: 0))
        }
    }

    private func layoutInlineEditor() {
        guard let session = inlineEdit else { return }
        let editor = session.editor
        let scaledFont = NSFont.systemFont(ofSize: max(6.0, session.fontSize * scaleFactor))
        editor.font = scaledFont
        editor.textColor = session.color
        editor.insertionPointColor = session.color

        let maxWidth = max(140.0, 400.0 * scaleFactor)
        let minWidth = max(100.0, 72.0 * scaleFactor)
        let sampleText = editor.string.isEmpty ? " " : editor.string
        let measured = NSAttributedString(string: sampleText, attributes: [.font: scaledFont]).boundingRect(
            with: NSSize(width: maxWidth - 16.0, height: 10000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let boxWidth = min(maxWidth, max(minWidth, ceil(measured.width) + 24.0))
        let boxHeight = max(scaledFont.pointSize + 14.0, ceil(measured.height) + 12.0)

        let viewPt = convert(session.topLeft, from: session.page)
        let overlayTopLeft = overlay.convert(viewPt, from: self)
        editor.frame = NSRect(
            x: overlayTopLeft.x,
            y: overlayTopLeft.y - boxHeight,
            width: boxWidth,
            height: boxHeight
        )
        editor.textContainer?.containerSize = NSSize(width: max(20, boxWidth - 8), height: CGFloat.greatestFiniteMagnitude)
        editor.needsDisplay = true
    }

    private func commitInlineTextEdit() {
        guard let session = inlineEdit else { return }
        inlineEdit = nil
        session.editor.removeFromSuperview()

        let trimmed = session.editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = session.existing {
            existing.shouldDisplay = true
            if trimmed.isEmpty {
                removeAnnotations([(session.page, existing)], name: "Delete Text")
            } else {
                let oldText = existing.contents ?? ""
                let oldFontSize = existing.font?.pointSize ?? session.fontSize
                let oldColor = existing.fontColor ?? session.color
                let styleChanged = abs(oldFontSize - session.fontSize) > 0.1 || !oldColor.isEqual(session.color)
                if trimmed != oldText || styleChanged {
                    setFreeText(existing, on: session.page, text: trimmed, fontSize: session.fontSize, color: session.color, name: "Edit Text")
                } else {
                    notifyAnnotationChange(on: session.page)
                }
            }
        } else if !trimmed.isEmpty {
            let annotation = AnnotationFactory.freeText(trimmed, at: session.topLeft, fontSize: session.fontSize, color: session.color)
            addAnnotations([(session.page, annotation)], name: "Add Text")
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
        if !erasedDuringDrag.isEmpty {
            let removed = erasedDuringDrag
            erasedDuringDrag = []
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
            docUndo?.registerUndo(withTarget: self) { target in
                target.replaceAnnotations(removed: added, added: removed, name: "Erase")
            }
            docUndo?.setActionName("Erase")
        }
    }

    func cancelActiveInteractionsOnly() {
        commitEraserDragIfNeeded()

        if let drag = draggingText {
            drag.annotation.bounds = drag.startBounds
            notifyAnnotationChange(on: drag.page)
            draggingText = nil
        }

        switch shapeInteraction {
        case .moving(let ann, let pg, let startBounds, _, _),
             .resizing(let ann, let pg, _, let startBounds, _, _):
            ann.removeValue(forAnnotationKey: .appearanceDictionary)
            ann.bounds = startBounds
            notifyAnnotationChange(on: pg)
        default:
            break
        }
        shapeInteraction = .none

        markupStart = nil
        ocrPreviewRects = nil
        strokePage = nil
        strokePoints = []
        eraserCursorViewPoint = nil
        overlay.needsDisplay = true
    }

    func resetTransientState() {
        cancelInlineTextEdit()
        cancelActiveInteractionsOnly()
        selectedShape = nil
        clearSelection()
        overlay.needsDisplay = true
    }

    // MARK: - Overlay Event Handlers

    private func handleOverlayMouseDown(with event: NSEvent) {
        if inlineEdit != nil {
            commitInlineTextEdit()
            return
        }
        window?.makeFirstResponder(self)
        switch state.tool {
        case .select:
            break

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
            overlay.needsDisplay = true

        case .text:
            guard canAnnotate, let (pg, pt) = pagePoint(event) else { return }
            if let existing = freeTextHit(on: pg, at: pt) {
                draggingText = (existing, pg, existing.bounds, pt, false)
            } else {
                draggingText = nil
            }

        case .shape:
            guard canAnnotate else { return }
            if let sel = selectedShape,
               MacPDFAnnotationTag.isResizableBoxOrCircle(sel.annotation),
               let handle = handleHit(for: sel.annotation, on: sel.page, atWindowPoint: event.locationInWindow) {
                let pt = pointOnPage(event, page: sel.page)
                shapeInteraction = .resizing(
                    annotation: sel.annotation,
                    page: sel.page,
                    handle: handle,
                    startBounds: sel.annotation.bounds,
                    startPoint: pt,
                    shift: event.modifierFlags.contains(.shift)
                )
                return
            }
            guard let (pg, pt) = pagePoint(event) else {
                selectedShape = nil
                overlay.needsDisplay = true
                return
            }
            if let existing = shapeHit(on: pg, at: pt) {
                selectedShape = (existing, pg)
                shapeInteraction = .moving(
                    annotation: existing,
                    page: pg,
                    startBounds: existing.bounds,
                    startPoint: pt,
                    moved: false
                )
                overlay.needsDisplay = true
                return
            }
            selectedShape = nil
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
        switch state.tool {
        case .select:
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
                    overlay.needsDisplay = true
                }
            } else {
                strokePoints.append(pt)
                overlay.needsDisplay = true
            }

        case .text:
            guard var drag = draggingText else { return }
            let pt = pointOnPage(event, page: drag.page)
            let dx = pt.x - drag.startPoint.x
            let dy = pt.y - drag.startPoint.y
            if !drag.moved && hypot(dx, dy) > 3.0 {
                drag.moved = true
            }
            if drag.moved {
                drag.annotation.bounds = drag.startBounds.offsetBy(dx: dx, dy: dy)
                notifyAnnotationChange(on: drag.page)
            }
            draggingText = drag

        case .shape:
            switch shapeInteraction {
            case .none:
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
            case .moving(let ann, let pg, let startBounds, let startPt, var moved):
                let pt = pointOnPage(event, page: pg)
                let dx = pt.x - startPt.x
                let dy = pt.y - startPt.y
                if !moved && hypot(dx, dy) > 2.5 {
                    moved = true
                }
                if moved {
                    ann.removeValue(forAnnotationKey: .appearanceDictionary)
                    ann.bounds = startBounds.offsetBy(dx: dx, dy: dy)
                    notifyAnnotationChange(on: pg)
                }
                shapeInteraction = .moving(annotation: ann, page: pg, startBounds: startBounds, startPoint: startPt, moved: moved)
                overlay.needsDisplay = true
            case .resizing(let ann, let pg, let handle, let startBounds, let startPt, _):
                let pt = pointOnPage(event, page: pg)
                let shift = event.modifierFlags.contains(.shift)
                let nextBounds = resizedBounds(startBounds, handle: handle, delta: CGPoint(x: pt.x - startPt.x, y: pt.y - startPt.y), keepAspect: shift)
                ann.removeValue(forAnnotationKey: .appearanceDictionary)
                ann.bounds = nextBounds
                notifyAnnotationChange(on: pg)
                shapeInteraction = .resizing(annotation: ann, page: pg, handle: handle, startBounds: startBounds, startPoint: startPt, shift: shift)
                overlay.needsDisplay = true
            }

        case .eraser:
            guard canAnnotate else { return }
            updateEraserOverlay(with: event)
            eraseAtEvent(event)
        }
    }

    private func handleOverlayMouseUp(with event: NSEvent) {
        switch state.tool {
        case .select:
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
                overlay.needsDisplay = true
            }
            guard canAnnotate, let pg = strokePage, !strokePoints.isEmpty else { return }
            let tool = state.tool
            let baseColor = state.color(for: tool)
            let isMarker = (tool == .marker)
            let finalColor = isMarker ? baseColor.withAlphaComponent(0.45) : baseColor.withAlphaComponent(1.0)
            let width = state.size(for: tool)
            if let ink = AnnotationFactory.ink(points: strokePoints, width: width, color: finalColor, isMarker: isMarker) {
                addAnnotations([(pg, ink)], name: tool.title)
            }

        case .text:
            guard canAnnotate else { return }
            if let drag = draggingText {
                draggingText = nil
                if drag.moved {
                    let finalBounds = drag.annotation.bounds
                    drag.annotation.bounds = drag.startBounds
                    setBounds(drag.annotation, on: drag.page, to: finalBounds, name: "Move Text")
                } else {
                    drag.annotation.bounds = drag.startBounds
                    let topLeft = CGPoint(x: drag.annotation.bounds.minX, y: drag.annotation.bounds.maxY)
                    beginInlineTextEdit(on: drag.page, topLeft: topLeft, existing: drag.annotation)
                }
            } else if let (pg, pt) = pagePoint(event) {
                let topLeft = CGPoint(x: pt.x, y: pt.y + state.size(for: .text) * 0.6)
                beginInlineTextEdit(on: pg, topLeft: topLeft, existing: nil)
            }

        case .shape:
            let interaction = shapeInteraction
            shapeInteraction = .none
            switch interaction {
            case .none:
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
                        borderWidth: state.size(for: .shape),
                        color: state.color(for: .shape),
                        highlightFill: state.shapeHighlightFill
                    )
                    addAnnotations([(pg, ann)], name: "Add \(kind.title)")
                    selectedShape = (ann, pg)
                }
            case .drawingArrow(let pg, let points):
                if let arrow = AnnotationFactory.curvedArrow(
                    points: points,
                    width: max(1.5, state.size(for: .shape)),
                    color: state.color(for: .shape)
                ) {
                    addAnnotations([(pg, arrow)], name: "Add Arrow")
                }
            case .moving(let ann, let pg, let startBounds, _, let moved):
                if moved {
                    let finalBounds = ann.bounds
                    ann.bounds = startBounds
                    setShapeBounds(ann, on: pg, to: finalBounds, name: "Move Shape")
                }
            case .resizing(let ann, let pg, _, let startBounds, _, _):
                let finalBounds = ann.bounds
                if !finalBounds.equalTo(startBounds) {
                    ann.bounds = startBounds
                    setShapeBounds(ann, on: pg, to: finalBounds, name: "Resize Shape")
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
           let sel = selectedShape {
            selectedShape = nil
            removeAnnotations([(sel.page, sel.annotation)], name: "Delete Shape")
            overlay.needsDisplay = true
            return
        }
        if event.keyCode == 53 { // Esc
            if inlineEdit != nil {
                cancelInlineTextEdit()
                return
            }
            if selectedShape != nil {
                selectedShape = nil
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

    func applyPendingSelectionForToolChange() {
        if state.tool != lastObservedTool {
            if inlineEdit != nil {
                commitInlineTextEdit()
            }
            cancelActiveInteractionsOnly()
            if state.tool != .shape {
                selectedShape = nil
            }
            lastObservedTool = state.tool
            lastObservedShapeKind = state.shapeKind
            lastObservedShapeColor = state.color(for: .shape)
            lastObservedShapeSize = state.size(for: .shape)
            lastObservedShapeHighlightFill = state.shapeHighlightFill
            if window?.isKeyWindow == true,
               state.tool == .highlight || state.tool == .underline || state.tool == .strike {
                applyMarkupIfNeeded(ignoreMouseButtons: false)
            }
            if state.tool != .eraser {
                eraserCursorViewPoint = nil
                overlay.needsDisplay = true
            }
            window?.invalidateCursorRects(for: overlay)
            window?.invalidateCursorRects(for: self)
        } else {
            if var session = inlineEdit, state.tool == .text {
                session.fontSize = state.size(for: .text)
                session.color = state.color(for: .text)
                inlineEdit = session
                layoutInlineEditor()
            }
            if state.tool == .shape {
                let curColor = state.color(for: .shape)
                let curSize = state.size(for: .shape)
                let curFill = state.shapeHighlightFill

                if state.shapeKind != lastObservedShapeKind {
                    lastObservedShapeKind = state.shapeKind
                    selectedShape = nil
                    overlay.needsDisplay = true
                } else if let sel = selectedShape, MacPDFAnnotationTag.isResizableBoxOrCircle(sel.annotation) {
                    let styleChanged = !curColor.isEqual(lastObservedShapeColor) ||
                        abs(curSize - lastObservedShapeSize) > 0.01 ||
                        curFill != lastObservedShapeHighlightFill
                    if styleChanged {
                        let kind: ShapeKind = (sel.annotation.type == "Circle") ? .circle : .box
                        let nextStyle = currentShapeStyle(for: kind)
                        setShapeStyle(sel.annotation, on: sel.page, to: nextStyle, name: "Style Shape")
                    }
                }
                lastObservedShapeColor = curColor
                lastObservedShapeSize = curSize
                lastObservedShapeHighlightFill = curFill
            }
            if state.tool == .eraser {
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
            if annotation.type == "FreeText" && annotation.bounds.insetBy(dx: -4, dy: -4).contains(point) {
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
                if selectedShape?.annotation === annotation {
                    selectedShape = nil
                }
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
                    if selectedShape?.annotation === annotation {
                        selectedShape = nil
                    }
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

    private func currentCursor() -> NSCursor {
        switch state.tool {
        case .select:
            return .arrow
        case .highlight, .underline, .strike, .text:
            return .iBeam
        case .pen, .marker, .shape:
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
        let diameter = min(64.0, max(8.0, state.size(for: .eraser) * scaleFactor))
        let imgSize = NSSize(width: diameter + 4, height: diameter + 4)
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
        return NSCursor(image: image, hotSpot: NSPoint(x: imgSize.width / 2, y: imgSize.height / 2))
    }

    private func drawOverlay(in view: NSView) {
        // 1. Live OCR image-text highlight/underline/strike preview
        if let ocr = ocrPreviewRects, !ocr.rects.isEmpty {
            let baseColor = state.color(for: state.tool)
            for r in ocr.rects {
                let vr = view.convert(convert(r, from: ocr.page), from: self)
                switch state.tool {
                case .highlight:
                    if let cg = NSGraphicsContext.current?.cgContext {
                        cg.saveGState()
                        cg.setBlendMode(.multiply)
                        cg.setFillColor(baseColor.withAlphaComponent(0.55).cgColor)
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
            let baseColor = state.color(for: tool)
            let isMarker = (tool == .marker)
            let drawColor = isMarker ? baseColor.withAlphaComponent(0.45) : baseColor.withAlphaComponent(1.0)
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

        // 3. Live Shape drawing preview (Box, Circle, Smooth Curved Arrow)
        switch shapeInteraction {
        case .drawingBoxOrCircle(let pg, let start, let current, let shift):
            let pageRect = boxOrCircleRect(start: start, current: current, square: shift)
            let viewRect = view.convert(convert(pageRect, from: pg), from: self)
            let baseColor = state.color(for: .shape)
            let lw = state.size(for: .shape) * scaleFactor
            let isCircle = (state.shapeKind == .circle)
            let shapePath = isCircle ? NSBezierPath(ovalIn: viewRect) : NSBezierPath(rect: viewRect)
            if state.shapeHighlightFill {
                if let cg = NSGraphicsContext.current?.cgContext {
                    cg.saveGState()
                    cg.setBlendMode(.multiply)
                    baseColor.withAlphaComponent(0.55).setFill()
                    shapePath.fill()
                    cg.restoreGState()
                }
            }
            let effectiveLW = state.shapeHighlightFill ? lw : max(1.0 * scaleFactor, lw)
            if effectiveLW > 0 {
                baseColor.withAlphaComponent(0.95).setStroke()
                shapePath.lineWidth = effectiveLW
                shapePath.stroke()
            }

        case .drawingArrow(let pg, let points):
            let lw = max(1.5, state.size(for: .shape))
            if let geom = AnnotationFactory.arrowGeometry(from: points, width: lw) {
                let color = state.color(for: .shape)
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

        default:
            break
        }

        // 4. Selection handles on selected Box / Circle / Arrow
        if let sel = selectedShape {
            let vr = view.convert(convert(sel.annotation.bounds, from: sel.page), from: self)
            let dashPath = NSBezierPath(rect: vr)
            let dash: [CGFloat] = [4, 3]
            dashPath.setLineDash(dash, count: 2, phase: 0)
            dashPath.lineWidth = 1.2
            NSColor.controlAccentColor.setStroke()
            dashPath.stroke()

            if MacPDFAnnotationTag.isResizableBoxOrCircle(sel.annotation) {
                for handle in ResizeHandle.allCases {
                    let hp = view.convert(convert(handlePoint(handle, in: sel.annotation.bounds), from: sel.page), from: self)
                    let handleRect = NSRect(x: hp.x - 4.5, y: hp.y - 4.5, width: 9, height: 9)
                    let circle = NSBezierPath(ovalIn: handleRect)
                    NSColor.white.setFill()
                    circle.fill()
                    NSColor.controlAccentColor.setStroke()
                    circle.lineWidth = 1.5
                    circle.stroke()
                }
            }
        }

        // 5. Eraser cursor ring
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
