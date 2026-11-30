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
    private var eraserCursorViewPoint: NSPoint?

    // Whole-eraser batch
    private var erasedDuringDrag: [(PDFPage, PDFAnnotation)] = []

    // Partial-eraser batch
    private var partialOriginalsRemoved: [(PDFPage, PDFAnnotation)] = []
    private var partialFinalAdded: [(PDFPage, PDFAnnotation)] = []
    private var partialCreatedIds: Set<ObjectIdentifier> = []

    private var draggingText: (annotation: PDFAnnotation, page: PDFPage, startBounds: CGRect, startPoint: CGPoint, moved: Bool)?
    private var inlineEdit: InlineEditSession?
    private var lastObservedTool: Tool = ToolState.shared.tool
    private var pendingLayerScaleRefresh = false
    private var scaleObserver: NSObjectProtocol?
    private var pageChangedObserver: NSObjectProtocol?
    private var visiblePagesObserver: NSObjectProtocol?
    private var clipBoundsObserver: NSObjectProtocol?
    private var eventMonitor: Any?

    var activeInlineEditorForTest: NSTextView? { inlineEdit?.editor }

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
            guard let self = self, event.window === self.window else { return event }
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
                   let (pg, pt) = self.pagePoint(event),
                   let existing = self.freeTextHit(on: pg, at: pt) {
                    let topLeft = CGPoint(x: existing.bounds.minX, y: existing.bounds.maxY)
                    self.beginInlineTextEdit(on: pg, topLeft: topLeft, existing: existing)
                    return nil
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
                guard self.window?.attachedSheet == nil else { return event }
                if self.inlineEdit == nil, event.keyCode == 53, self.state.tool != .select {
                    self.cancelActiveInteractionsOnly()
                    self.state.tool = .select
                    self.window?.invalidateCursorRects(for: self.overlay)
                    self.window?.invalidateCursorRects(for: self)
                    return nil
                }
                if !(self.window?.firstResponder is NSTextView) {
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

    // MARK: - Crisp Retina Annotation Layer Scale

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
        guard let rootLayer = documentView?.layer else { return }
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let desired = min(8.0, max(2.0, scaleFactor * backing))
        updateAnnotationEffectLayers(in: rootLayer, desiredScale: desired)
    }

    private func updateAnnotationEffectLayers(in layer: CALayer, desiredScale: CGFloat) {
        let name = String(describing: type(of: layer))
        if name.contains("AnnotationEffect") {
            let area = max(1.0, layer.bounds.width * layer.bounds.height)
            let maxSafe = sqrt(16_000_000.0 / area)
            let targetScale = max(1.0, min(desiredScale, maxSafe))
            if abs(layer.contentsScale - targetScale) > 0.05 {
                layer.contentsScale = targetScale
                layer.setNeedsDisplay()
            }
        }
        for sub in layer.sublayers ?? [] {
            updateAnnotationEffectLayers(in: sub, desiredScale: desiredScale)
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
            page.removeAnnotation(annotation)
            notifyAnnotationChange(on: page)
        }
        docUndo?.registerUndo(withTarget: self) { target in
            target.addAnnotations(items, name: name)
        }
        docUndo?.setActionName(name)
    }

    func replaceAnnotations(removed: [(PDFPage, PDFAnnotation)], added: [(PDFPage, PDFAnnotation)], name: String) {
        guard !removed.isEmpty || !added.isEmpty else { return }
        var touchedPages: [PDFPage] = []
        for (page, annotation) in removed {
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

    func setText(_ annotation: PDFAnnotation, on page: PDFPage, to newText: String, name: String) {
        let oldText = annotation.contents ?? ""
        let oldBounds = annotation.bounds
        AnnotationFactory.resizeFreeText(annotation, text: newText)
        notifyAnnotationChange(on: page)
        docUndo?.registerUndo(withTarget: self) { target in
            annotation.contents = oldText
            annotation.bounds = oldBounds
            target.notifyAnnotationChange(on: page)
            target.docUndo?.registerUndo(withTarget: target) { inner in
                inner.setText(annotation, on: page, to: newText, name: name)
            }
            target.docUndo?.setActionName(name)
        }
        docUndo?.setActionName(name)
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
                let oldColor = existing.fontColor
                let styleChanged = abs(oldFontSize - session.fontSize) > 0.1 || oldColor != session.color
                if styleChanged {
                    existing.font = NSFont.systemFont(ofSize: session.fontSize)
                    existing.fontColor = session.color
                }
                if trimmed != oldText || styleChanged {
                    setText(existing, on: session.page, to: trimmed, name: "Edit Text")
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

        markupStart = nil
        strokePage = nil
        strokePoints = []
        eraserCursorViewPoint = nil
        overlay.needsDisplay = true
    }

    func resetTransientState() {
        cancelInlineTextEdit()
        cancelActiveInteractionsOnly()
        clearSelection()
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
                clearSelection()
                return
            }
            markupStart = (pg, pt)
            if event.clickCount == 2 {
                currentSelection = pg.selectionForWord(at: pt)
            } else if event.clickCount == 3 {
                currentSelection = pg.selectionForLine(at: pt)
            } else {
                clearSelection()
            }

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
            currentSelection = document?.selection(from: start.page, at: start.point, to: curPg, at: curPt)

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
            if let start = markupStart, let (curPg, curPt) = nearestPagePoint(event) {
                if currentSelection == nil || (currentSelection?.string?.isEmpty ?? true) {
                    if hypot(curPt.x - start.point.x, curPt.y - start.point.y) >= 1.0 {
                        currentSelection = document?.selection(from: start.page, at: start.point, to: curPg, at: curPt)
                    }
                }
            }
            markupStart = nil
            applyMarkupIfNeeded(ignoreMouseButtons: true)

        case .pen, .marker:
            defer {
                strokePage = nil
                strokePoints = []
                overlay.needsDisplay = true
            }
            guard canAnnotate, let pg = strokePage, !strokePoints.isEmpty else { return }
            let tool = state.tool
            let baseColor = state.color(for: tool)
            let finalColor = (tool == .marker) ? baseColor.withAlphaComponent(0.35) : baseColor.withAlphaComponent(1.0)
            let width = state.size(for: tool)
            if let ink = AnnotationFactory.ink(points: strokePoints, width: width, color: finalColor) {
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
        if event.keyCode == 53 { // Esc
            if inlineEdit != nil {
                cancelInlineTextEdit()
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
            lastObservedTool = state.tool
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
            if state.tool == .eraser {
                window?.invalidateCursorRects(for: overlay)
                window?.invalidateCursorRects(for: self)
                overlay.needsDisplay = true
            }
        }
    }

    // MARK: - Helpers

    private func applyMarkupIfNeeded(ignoreMouseButtons: Bool) {
        guard canAnnotate else { return }
        if !ignoreMouseButtons && NSEvent.pressedMouseButtons != 0 {
            return
        }
        guard let selection = currentSelection,
              let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return
        }

        let subtype: PDFAnnotationSubtype
        switch state.tool {
        case .highlight: subtype = .highlight
        case .underline: subtype = .underline
        case .strike: subtype = .strikeOut
        default: return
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
                pg.removeAnnotation(annotation)
                erasedDuringDrag.append((pg, annotation))
            }
            notifyAnnotationChange(on: pg)

        case .partial:
            var didModify = false
            let snapshot = pg.annotations
            for annotation in snapshot.reversed() {
                if annotation.type == "Ink" {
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
        case .pen, .marker:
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
        if let pg = strokePage, !strokePoints.isEmpty {
            let tool = state.tool
            let baseColor = state.color(for: tool)
            let drawColor = (tool == .marker) ? baseColor.withAlphaComponent(0.35) : baseColor.withAlphaComponent(1.0)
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
            drawColor.setStroke()
            path.stroke()
        }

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
