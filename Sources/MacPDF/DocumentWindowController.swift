import AppKit
import PDFKit
import QuartzCore
import UniformTypeIdentifiers

private final class ShortcutHintBadgeView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let prefixLabel = NSTextField(labelWithString: "Press")
    private let keysStack = NSStackView()
    private let contentStack = NSStackView()
    private(set) var displaySummary: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        shadow = NSShadow()
        shadow?.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow?.shadowOffset = NSSize(width: 0, height: -2)
        shadow?.shadowBlurRadius = 8

        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = GoldenGateTheme.labelPrimary

        prefixLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        prefixLabel.textColor = GoldenGateTheme.labelSecondary

        keysStack.orientation = .horizontal
        keysStack.alignment = .centerY
        keysStack.spacing = 3

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 5
        contentStack.edgeInsets = NSEdgeInsets(top: 4, left: 9, bottom: 4, right: 8)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(prefixLabel)
        contentStack.addArrangedSubview(keysStack)
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        titleLabel.textColor = GoldenGateTheme.labelPrimary
        prefixLabel.textColor = GoldenGateTheme.labelSecondary
        needsDisplay = true
    }

    func configure(title: String, keys: [String]) {
        titleLabel.stringValue = title
        for v in keysStack.arrangedSubviews {
            keysStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        prefixLabel.isHidden = keys.isEmpty
        keysStack.isHidden = keys.isEmpty
        if keys.count == 1 {
            keysStack.addArrangedSubview(KeycapChipView(keyText: keys[0]))
            displaySummary = "\(title) · Press \(keys[0])"
        } else if keys.count == 2 {
            keysStack.addArrangedSubview(KeycapChipView(keyText: keys[0]))
            let sep = NSTextField(labelWithString: "/")
            sep.font = NSFont.systemFont(ofSize: 10, weight: .regular)
            sep.textColor = GoldenGateTheme.labelTertiary
            keysStack.addArrangedSubview(sep)
            keysStack.addArrangedSubview(KeycapChipView(keyText: keys[1]))
            displaySummary = "\(title) · Press \(keys[0]) / \(keys[1])"
        } else if !keys.isEmpty {
            for (idx, key) in keys.enumerated() {
                if idx > 0 {
                    let sep = NSTextField(labelWithString: "/")
                    sep.font = NSFont.systemFont(ofSize: 10, weight: .regular)
                    sep.textColor = GoldenGateTheme.labelTertiary
                    keysStack.addArrangedSubview(sep)
                }
                keysStack.addArrangedSubview(KeycapChipView(keyText: key))
            }
            displaySummary = "\(title) · Press \(keys.joined(separator: " / "))"
        } else {
            displaySummary = title
        }
        layoutSubtreeIfNeeded()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = GoldenGateTheme.isDark(effectiveAppearance)
            let radius = bounds.height * 0.5
            let path = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                xRadius: radius - 0.5,
                yRadius: radius - 0.5
            )
            GoldenGateTheme.capsuleFill.withAlphaComponent(isDark ? 0.94 : 0.96).setFill()
            path.fill()
            GoldenGateTheme.capsuleBorder.setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }
    }
}

private final class KeycapChipView: NSView {
    private let keyLabel = NSTextField(labelWithString: "")

    init(keyText: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        translatesAutoresizingMaskIntoConstraints = false

        keyLabel.stringValue = keyText
        keyLabel.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
        keyLabel.textColor = GoldenGateTheme.accent
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyLabel)

        NSLayoutConstraint.activate([
            keyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4.5),
            keyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4.5),
            keyLabel.topAnchor.constraint(equalTo: topAnchor, constant: 1.5),
            keyLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        keyLabel.textColor = GoldenGateTheme.accent
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            GoldenGateTheme.accentSoftFill.setFill()
            path.fill()
            GoldenGateTheme.accentSoftBorder.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
    }
}

private final class RestoreToolbarPillView: NSButton {
    var onHoverChanged: ((Bool) -> Void)?
    private var isHovering = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        alphaValue = 0.42
        setAccessibilityLabel("Show Toolbar")
        setAccessibilityHelp("Show Toolbar — Press N")
        toolTip = nil
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 32),
            heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetHoverState() {
        isHovering = false
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        needsDisplay = true
        onHoverChanged?(true)
        if !isHidden {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                self.animator().alphaValue = 1.0
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
        onHoverChanged?(false)
        if !isHidden {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                self.animator().alphaValue = 0.42
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = GoldenGateTheme.isDark(effectiveAppearance)
            let radius = bounds.height * 0.5
            let outerRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: outerRect, xRadius: radius - 0.5, yRadius: radius - 0.5)

            GoldenGateTheme.capsuleFill.setFill()
            path.fill()

            GoldenGateTheme.capsuleHighlight.withAlphaComponent(isDark ? 0.10 : 0.70).setStroke()
            let innerPath = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25),
                xRadius: max(0, radius - 1.25),
                yRadius: max(0, radius - 1.25)
            )
            innerPath.lineWidth = 0.75
            innerPath.stroke()

            GoldenGateTheme.capsuleBorder.setStroke()
            path.lineWidth = 1.0
            path.stroke()

            let tint = isHovering ? GoldenGateTheme.labelPrimary : GoldenGateTheme.labelSecondary
            let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            if let img = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Show Toolbar")?
                .withSymbolConfiguration(config) {
                let imgSize = img.size
                let drawRect = NSRect(
                    x: round((bounds.width - imgSize.width) * 0.5),
                    y: round((bounds.height - imgSize.height) * 0.5),
                    width: imgSize.width,
                    height: imgSize.height
                )
                img.draw(
                    in: drawRect,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0,
                    respectFlipped: true,
                    hints: nil
                )
            } else {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: tint
                ]
                let text = "▼" as NSString
                let sz = text.size(withAttributes: attrs)
                text.draw(
                    at: NSPoint(x: (bounds.width - sz.width) * 0.5, y: (bounds.height - sz.height) * 0.5),
                    withAttributes: attrs
                )
            }
        }
    }
}

final class GoldenGateSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 1.0 }
    override var dividerColor: NSColor { GoldenGateTheme.hairline }
}

final class DocumentWindowController: NSWindowController, NSMenuItemValidation, NSWindowDelegate {
    private let toolbarContainer = NSView()
    private let toolbarView = ToolBarView()
    private let restoreToolbarPill = RestoreToolbarPillView()
    private let shortcutHintBadge = ShortcutHintBadgeView()
    private var shortcutHintWorkItem: DispatchWorkItem?
    private var shortcutHintLeadingConstraint: NSLayoutConstraint?
    private var shortcutHintTopConstraint: NSLayoutConstraint?
    private var toolbarContainerHeightConstraint: NSLayoutConstraint!
    private(set) var isToolbarCollapsed = false

    private let splitView = GoldenGateSplitView()
    private let thumbnailView = PDFThumbnailView()
    private let pdfView = AnnotatingPDFView()
    private let pageOverviewView = PageOverviewView()
    private(set) var isPageOverviewVisible = false
    private var isExtractingPages = false

    private var toolObserverId: UUID?
    private var pageObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var didConfigureTabbing = false

    var annotatingPDFView: AnnotatingPDFView { pdfView }
    var toolbar: ToolBarView { toolbarView }
    var overviewViewForTest: PageOverviewView { pageOverviewView }
    var sidebarWidth: CGFloat { thumbnailView.frame.width }
    var restoreToolbarButtonForTest: NSButton { restoreToolbarPill }
    var toolbarHeightForTest: CGFloat { toolbarContainer.frame.height }
    var shortcutHintTextForTest: String? {
        shortcutHintBadge.isHidden ? nil : shortcutHintBadge.displaySummary
    }

    func showShortcutHintForTest(title: String, keys: [String], anchor: NSView) {
        presentShortcutHint(title: title, keys: keys, anchorView: anchor, animated: false)
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 1140, height: 500)
        window.titlebarAppearsTransparent = false
        window.backgroundColor = GoldenGateTheme.canvasBackground
        window.center()
        window.setFrameAutosaveName("MacPDFWindow")
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "MacPDFDocumentTab"

        super.init(window: window)
        window.delegate = self
        setupUI()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        pdfView.commitPendingEditsBeforeClose()
        (document as? PDFDoc)?.flushAutosaveImmediately()
        return true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var document: AnyObject? {
        didSet {
            if let doc = document as? PDFDoc {
                loadPDF(from: doc)
            }
        }
    }

    deinit {
        shortcutHintWorkItem?.cancel()
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let id = toolObserverId {
            ToolState.shared.removeObserver(id)
        }
        if let obs = pageObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        toolbarContainer.translatesAutoresizingMaskIntoConstraints = false
        toolbarContainer.wantsLayer = true
        toolbarContainer.layer?.masksToBounds = true
        toolbarView.translatesAutoresizingMaskIntoConstraints = false
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        pageOverviewView.translatesAutoresizingMaskIntoConstraints = false
        pageOverviewView.isHidden = true
        restoreToolbarPill.isHidden = true
        restoreToolbarPill.target = self
        restoreToolbarPill.action = #selector(toggleToolbarAction(_:))

        toolbarContainer.addSubview(toolbarView)
        contentView.addSubview(toolbarContainer)
        contentView.addSubview(splitView)
        contentView.addSubview(pageOverviewView)
        contentView.addSubview(restoreToolbarPill)
        contentView.addSubview(shortcutHintBadge)

        toolbarContainerHeightConstraint = toolbarContainer.heightAnchor.constraint(equalToConstant: GoldenGateTheme.toolbarHeight)

        NSLayoutConstraint.activate([
            toolbarContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            toolbarContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            toolbarContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            toolbarContainerHeightConstraint,

            toolbarView.topAnchor.constraint(equalTo: toolbarContainer.topAnchor),
            toolbarView.leadingAnchor.constraint(equalTo: toolbarContainer.leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: toolbarContainer.trailingAnchor),
            toolbarView.bottomAnchor.constraint(equalTo: toolbarContainer.bottomAnchor),

            splitView.topAnchor.constraint(equalTo: toolbarContainer.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            pageOverviewView.topAnchor.constraint(equalTo: toolbarContainer.bottomAnchor),
            pageOverviewView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pageOverviewView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pageOverviewView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            restoreToolbarPill.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            restoreToolbarPill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6)
        ])

        thumbnailView.frame = NSRect(x: 0, y: 0, width: 168, height: 820)
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.thumbnailSize = NSSize(width: 114, height: 146)
        thumbnailView.backgroundColor = GoldenGateTheme.sidebarBackground
        thumbnailView.pdfView = pdfView

        let thumbMin = thumbnailView.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        let thumbMax = thumbnailView.widthAnchor.constraint(lessThanOrEqualToConstant: 240)
        let thumbPref = thumbnailView.widthAnchor.constraint(equalToConstant: 168)
        thumbPref.priority = .defaultHigh
        NSLayoutConstraint.activate([thumbMin, thumbMax, thumbPref])

        pdfView.autoScales = true
        pdfView.minScaleFactor = 0.25
        pdfView.maxScaleFactor = 10.0
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = GoldenGateTheme.canvasBackground

        splitView.addArrangedSubview(thumbnailView)
        splitView.addArrangedSubview(pdfView)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        toolbarView.onSidebar = { [weak self] in self?.toggleSidebarAction(nil) }
        toolbarView.onPageOverview = { [weak self] in self?.togglePageOverviewAction(nil) }
        toolbarView.onZoomIn = { [weak self] in self?.zoomInAction(nil) }
        toolbarView.onZoomOut = { [weak self] in self?.zoomOutAction(nil) }
        toolbarView.onFit = { [weak self] in self?.zoomFitAction(nil) }
        toolbarView.onToggleToolbar = { [weak self] in self?.toggleToolbarAction(nil) }
        toolbarView.onShortcutHover = { [weak self] title, keys, anchor, hovering in
            self?.handleShortcutHover(title: title, keys: keys, anchorView: anchor, hovering: hovering)
        }
        restoreToolbarPill.onHoverChanged = { [weak self, weak restoreToolbarPill] hovering in
            guard let self, let pill = restoreToolbarPill else { return }
            self.handleShortcutHover(title: "Show Toolbar", keys: ["N"], anchorView: pill, hovering: hovering)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.window === self.window,
                  self.window?.isKeyWindow == true else {
                return event
            }
            return self.handleSingleKeyShortcut(event) ? nil : event
        }

        pageOverviewView.onClose = { [weak self] in
            self?.setPageOverviewVisible(false)
        }
        pageOverviewView.onOpenPage = { [weak self] pageIndex in
            guard let self else { return }
            self.setPageOverviewVisible(false)
            if let page = self.pdfView.document?.page(at: pageIndex) {
                self.pdfView.go(to: page)
            }
            self.updatePageLabel()
        }
        pageOverviewView.onExtract = { [weak self] indices in
            self?.presentExtractSavePanel(for: indices)
        }

        toolObserverId = ToolState.shared.addObserver { [weak self] in
            guard let self else { return }
            let isFocusedWindow = (self.window?.isKeyWindow == true || self.window?.isMainWindow == true)
            if isFocusedWindow && self.isPageOverviewVisible && ToolState.shared.tool != .select {
                self.setPageOverviewVisible(false)
            }
            self.pdfView.applyPendingSelectionForToolChange(isFocusedWindow: isFocusedWindow)
        }

        pageObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: pdfView,
            queue: .main
        ) { [weak self] _ in
            self?.updatePageLabel()
        }

        if let win = window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                self?.hideShortcutHint()
                self?.pdfView.cancelActiveInteractionsOnly()
                self?.pageOverviewView.cancelPendingInteractions()
            }
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pdfView.commitPendingEditsBeforeClose()
            (self?.document as? PDFDoc)?.flushAutosaveImmediately()
        }

        pdfView.onDocumentMutated = { [weak self] in
            (self?.document as? PDFDoc)?.scheduleAutosave()
        }
    }

    private func loadPDF(from doc: PDFDoc) {
        pdfView.resetTransientState()
        pdfView.document = doc.pdf
        pdfView.docUndo = doc.undoManager
        doc.isInteractionActive = { [weak self] in
            self?.pdfView.hasActiveInteraction ?? false
        }
        doc.onSaveStateChanged = { [weak self] status in
            self?.toolbarView.setSaveStatus(status)
        }
        updatePageLabel()

        if let pdf = doc.pdf, pdf.isLocked {
            setPageOverviewVisible(false)
            DispatchQueue.main.async { [weak self] in
                self?.promptForPassword()
            }
        } else if isPageOverviewVisible {
            pageOverviewView.configure(document: doc.pdf, preserveSelection: false)
            pageOverviewView.focusGrid()
        } else {
            window?.makeFirstResponder(pdfView)
        }
    }

    func reloadDocument() {
        if let doc = document as? PDFDoc {
            loadPDF(from: doc)
        }
    }

    private func promptForPassword(errorMessage: String? = nil) {
        guard let pdf = (document as? PDFDoc)?.pdf, pdf.isLocked else { return }
        guard let win = window else { return }

        let alert = NSAlert()
        alert.messageText = "Password Required"
        alert.informativeText = errorMessage ?? "This PDF is locked. Enter the password to view and annotate it."
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field

        alert.beginSheetModal(for: win) { [weak self] response in
            guard let self = self else { return }
            if response == .alertFirstButtonReturn {
                if pdf.unlock(withPassword: field.stringValue) {
                    self.pdfView.document = pdf
                    self.updatePageLabel()
                } else {
                    DispatchQueue.main.async { [weak self] in
                        self?.promptForPassword(errorMessage: "Incorrect password. Please try again.")
                    }
                }
            } else {
                (self.document as? NSDocument)?.close()
            }
        }
    }

    private func updatePageLabel() {
        guard let pdf = pdfView.document, pdf.pageCount > 0 else {
            toolbarView.setPageText("Page 0 of 0")
            return
        }
        let currentIdx: Int
        if let current = pdfView.currentPage {
            let idx = pdf.index(for: current)
            currentIdx = (idx == NSNotFound) ? 1 : (idx + 1)
        } else {
            currentIdx = 1
        }
        toolbarView.setPageText("Page \(currentIdx) of \(pdf.pageCount)")
    }

    // MARK: - Tabbing

    override func showWindow(_ sender: Any?) {
        guard let win = window else {
            super.showWindow(sender)
            return
        }
        if !didConfigureTabbing {
            didConfigureTabbing = true
            let existingHost = NSApp.orderedWindows.first {
                $0 !== win &&
                $0.isVisible &&
                $0.windowController is DocumentWindowController &&
                $0.tabbingIdentifier == "MacPDFDocumentTab"
            }
            if let host = existingHost {
                host.addTabbedWindow(win, ordered: .above)
                win.makeKeyAndOrderFront(sender)
                return
            }
            super.showWindow(sender)
            if win.tabGroup?.isTabBarVisible == false {
                win.toggleTabBar(nil)
            }
            return
        }
        super.showWindow(sender)
    }

    override func newWindowForTab(_ sender: Any?) {
        NSDocumentController.shared.openDocument(nil)
    }

    // MARK: - Actions

    @objc func selectToolFromMenu(_ sender: NSMenuItem) {
        guard let tool = Tool(rawValue: sender.tag) else { return }
        if tool == ToolState.shared.tool && tool != .select {
            ToolState.shared.tool = .select
        } else {
            ToolState.shared.tool = tool
        }
    }

    @objc func deselectToolAction(_ sender: Any?) {
        ToolState.shared.tool = .select
    }

    @objc func zoomInAction(_ sender: Any?) {
        if isPageOverviewVisible {
            pageOverviewView.zoomInGrid()
            return
        }
        pdfView.zoomIn(sender)
        pdfView.scheduleRefreshAnnotationLayerScale()
    }

    @objc func zoomOutAction(_ sender: Any?) {
        if isPageOverviewVisible {
            pageOverviewView.zoomOutGrid()
            return
        }
        pdfView.zoomOut(sender)
        pdfView.scheduleRefreshAnnotationLayerScale()
    }

    @objc func zoomFitAction(_ sender: Any?) {
        if isPageOverviewVisible {
            pageOverviewView.resetGridZoom()
            return
        }
        pdfView.autoScales = true
        pdfView.scheduleRefreshAnnotationLayerScale()
    }

    @objc func toggleSidebarAction(_ sender: Any?) {
        if isPageOverviewVisible {
            setPageOverviewVisible(false)
        }
        thumbnailView.isHidden.toggle()
        splitView.adjustSubviews()
    }

    @objc func toggleToolbarAction(_ sender: Any?) {
        setToolbarCollapsed(!isToolbarCollapsed, animated: true)
    }

    func setToolbarCollapsed(_ collapsed: Bool, animated: Bool = true) {
        guard collapsed != isToolbarCollapsed else { return }
        isToolbarCollapsed = collapsed

        if collapsed {
            hideShortcutHint()
            toolbarView.prepareForCollapse()
            restoreToolbarPill.isHidden = false
            if animated {
                restoreToolbarPill.alphaValue = 0
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.22
                    context.allowsImplicitAnimation = true
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    self.toolbarContainerHeightConstraint.animator().constant = 0
                    self.toolbarView.animator().alphaValue = 0
                    self.restoreToolbarPill.animator().alphaValue = 0.42
                    self.window?.contentView?.layoutSubtreeIfNeeded()
                }, completionHandler: { [weak self] in
                    guard let self, self.isToolbarCollapsed else { return }
                    self.toolbarContainer.isHidden = true
                    self.toolbarView.isHidden = true
                })
            } else {
                toolbarContainerHeightConstraint.constant = 0
                toolbarView.alphaValue = 0
                toolbarContainer.isHidden = true
                toolbarView.isHidden = true
                restoreToolbarPill.alphaValue = 0.42
                window?.contentView?.layoutSubtreeIfNeeded()
            }
        } else {
            toolbarContainer.isHidden = false
            toolbarView.isHidden = false
            if animated {
                toolbarView.alphaValue = 0
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.22
                    context.allowsImplicitAnimation = true
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    self.toolbarContainerHeightConstraint.animator().constant = GoldenGateTheme.toolbarHeight
                    self.toolbarView.animator().alphaValue = 1.0
                    self.restoreToolbarPill.animator().alphaValue = 0
                    self.window?.contentView?.layoutSubtreeIfNeeded()
                }, completionHandler: { [weak self] in
                    guard let self, !self.isToolbarCollapsed else { return }
                    self.restoreToolbarPill.isHidden = true
                    self.restoreToolbarPill.resetHoverState()
                })
            } else {
                toolbarContainerHeightConstraint.constant = GoldenGateTheme.toolbarHeight
                toolbarView.alphaValue = 1.0
                restoreToolbarPill.alphaValue = 0
                restoreToolbarPill.isHidden = true
                restoreToolbarPill.resetHoverState()
                window?.contentView?.layoutSubtreeIfNeeded()
            }
        }
    }

    // MARK: - Single-Key Shortcuts & Hover Hint Badge

    @discardableResult
    func handleSingleKeyShortcut(_ event: NSEvent) -> Bool {
        guard window?.attachedSheet == nil else { return false }
        if window?.firstResponder is NSText { return false }
        if pdfView.activeInlineEditorForTest != nil { return false }
        guard let doc = pdfView.document, !doc.isLocked, doc.pageCount > 0 else { return false }

        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return false }

        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        guard !key.isEmpty else { return false }

        if let targetTool = Tool.tool(forSingleKey: key) {
            hideShortcutHint()
            if isPageOverviewVisible {
                setPageOverviewVisible(false)
            }
            ToolState.shared.tool = (ToolState.shared.tool == targetTool) ? .select : targetTool
            pdfView.refreshCursorImmediately()
            return true
        }

        if key == "[" || key == "]" {
            if isPageOverviewVisible {
                if key == "[" {
                    pageOverviewView.zoomOutGrid()
                } else {
                    pageOverviewView.zoomInGrid()
                }
                return true
            }
            let tool = ToolState.shared.tool
            if tool.sizeRange != nil {
                let baseStep: CGFloat = (tool == .marker || tool == .eraser) ? 2.0 : 1.0
                let step: CGFloat = event.modifierFlags.contains(.shift) ? baseStep * 4.0 : baseStep
                ToolState.shared.stepSize(delta: key == "[" ? -step : step, for: tool)
                return true
            }
            return false
        }

        if key == "b" {
            toggleSidebarAction(nil)
            return true
        }

        if key == "g" {
            togglePageOverviewAction(nil)
            return true
        }

        if key == "n" {
            hideShortcutHint()
            toggleToolbarAction(nil)
            return true
        }

        return false
    }

    private func handleShortcutHover(title: String, keys: [String], anchorView: NSView, hovering: Bool) {
        shortcutHintWorkItem?.cancel()
        shortcutHintWorkItem = nil
        if !hovering {
            hideShortcutHint()
            return
        }
        let work = DispatchWorkItem { [weak self, weak anchorView] in
            guard let self, let anchorView, anchorView.window === self.window else { return }
            self.presentShortcutHint(title: title, keys: keys, anchorView: anchorView, animated: true)
        }
        shortcutHintWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func presentShortcutHint(title: String, keys: [String], anchorView: NSView, animated: Bool) {
        guard let contentView = window?.contentView else { return }
        shortcutHintBadge.configure(title: title, keys: keys)
        let badgeSize = shortcutHintBadge.fittingSize
        let anchorFrame = anchorView.convert(anchorView.bounds, to: contentView)

        let margin: CGFloat = 8.0
        var desiredX = anchorFrame.midX - badgeSize.width * 0.5
        desiredX = max(margin, min(contentView.bounds.width - badgeSize.width - margin, desiredX))
        let topOffsetFromTop = max(4.0, (contentView.bounds.height - anchorFrame.minY) + 6.0)

        shortcutHintLeadingConstraint?.isActive = false
        shortcutHintTopConstraint?.isActive = false
        let leading = shortcutHintBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: desiredX)
        let top = shortcutHintBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: topOffsetFromTop)
        shortcutHintLeadingConstraint = leading
        shortcutHintTopConstraint = top
        NSLayoutConstraint.activate([leading, top])

        shortcutHintBadge.isHidden = false
        if animated {
            shortcutHintBadge.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                self.shortcutHintBadge.animator().alphaValue = 1.0
            }
        } else {
            shortcutHintBadge.alphaValue = 1.0
        }
    }

    private func hideShortcutHint() {
        shortcutHintWorkItem?.cancel()
        shortcutHintWorkItem = nil
        shortcutHintBadge.isHidden = true
    }

    @objc func togglePageOverviewAction(_ sender: Any?) {
        guard let doc = pdfView.document, !doc.isLocked, doc.pageCount > 0 else { return }
        setPageOverviewVisible(!isPageOverviewVisible)
    }

    @objc func extractSelectedPagesAction(_ sender: Any?) {
        guard let doc = pdfView.document, !doc.isLocked, doc.pageCount > 0 else { return }
        if !isPageOverviewVisible {
            setPageOverviewVisible(true)
            return
        }
        let selected = pageOverviewView.selectedPageIndices
        guard !selected.isEmpty else { return }
        presentExtractSavePanel(for: selected)
    }

    func setPageOverviewVisible(_ visible: Bool) {
        if visible {
            guard let doc = pdfView.document, !doc.isLocked, doc.pageCount > 0 else { return }
            pdfView.commitPendingEditsBeforeClose()
            pdfView.clearAnnotationSelection()
            if ToolState.shared.tool != .select {
                ToolState.shared.tool = .select
            }
            pageOverviewView.configure(document: doc, preserveSelection: false)
            isPageOverviewVisible = true
            pageOverviewView.isHidden = false
            splitView.isHidden = true
            toolbarView.setPageOverviewActive(true)
            pageOverviewView.focusGrid()
        } else {
            pageOverviewView.cancelPendingInteractions()
            isPageOverviewVisible = false
            pageOverviewView.isHidden = true
            splitView.isHidden = false
            toolbarView.setPageOverviewActive(false)
            window?.makeFirstResponder(pdfView)
        }
    }

    private func presentExtractSavePanel(for indices: [Int]) {
        guard !isExtractingPages,
              let window,
              let sourceDoc = pdfView.document,
              !sourceDoc.isLocked,
              !indices.isEmpty else { return }
        pdfView.commitPendingEditsBeforeClose()

        // Open NSSavePanel immediately with ZERO pre-extraction delay.
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.title = "Extract Pages"
        panel.prompt = "Extract"
        panel.nameFieldStringValue = PDFPageExtractor.suggestedFilename(
            for: (document as? PDFDoc)?.fileURL,
            indices: indices
        )
        if let dir = (document as? PDFDoc)?.fileURL?.deletingLastPathComponent() {
            panel.directoryURL = dir
        }

        let openCheck = NSButton(checkboxWithTitle: "Open extracted PDF in a new tab", target: nil, action: nil)
        openCheck.state = .on
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 32))
        openCheck.translatesAutoresizingMaskIntoConstraints = false
        accessory.addSubview(openCheck)
        NSLayoutConstraint.activate([
            openCheck.leadingAnchor.constraint(equalTo: accessory.leadingAnchor, constant: 12),
            openCheck.trailingAnchor.constraint(lessThanOrEqualTo: accessory.trailingAnchor, constant: -12),
            openCheck.centerYAnchor.constraint(equalTo: accessory.centerYAnchor)
        ])
        panel.accessoryView = accessory

        let currentDocURL = (document as? PDFDoc)?.fileURL?.standardizedFileURL
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard let self, response == .OK, let destURL = panel.url else { return }
            if let currentDocURL, destURL.standardizedFileURL == currentDocURL {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Cannot Overwrite Open Document"
                alert.informativeText = "Please choose a different filename for the extracted PDF."
                if let window {
                    alert.beginSheetModal(for: window)
                } else {
                    alert.runModal()
                }
                return
            }

            let shouldOpenAfter = (openCheck.state == .on)
            self.isExtractingPages = true
            self.toolbarView.setExtractInProgress(true)

            // Defer extraction & write by one runloop tick so the Save sheet dismisses cleanly first.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self else { return }
                defer {
                    self.isExtractingPages = false
                    self.toolbarView.setExtractInProgress(false)
                }

                guard let extracted = PDFPageExtractor.extract(pages: indices, from: sourceDoc) else {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Could not extract pages"
                    alert.informativeText = "MacPDF was unable to extract the selected pages."
                    if let window {
                        alert.beginSheetModal(for: window)
                    } else {
                        alert.runModal()
                    }
                    return
                }

                if !PDFPageExtractor.write(extracted, to: destURL) {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Could not save extracted PDF"
                    alert.informativeText = "MacPDF was unable to write to \"\(destURL.lastPathComponent)\"."
                    if let window {
                        alert.beginSheetModal(for: window)
                    } else {
                        alert.runModal()
                    }
                    return
                }

                if shouldOpenAfter {
                    NSDocumentController.shared.openDocument(withContentsOf: destURL, display: true) { [weak self] newDoc, _, _ in
                        if newDoc != nil {
                            self?.setPageOverviewVisible(false)
                        }
                    }
                }
            }
        }
    }

    @objc func exportFlattenedPDFAction(_ sender: Any?) {
        guard let window, let doc = document as? PDFDoc, let pdf = doc.pdf, !pdf.isLocked, pdf.pageCount > 0 else {
            return
        }
        pdfView.commitPendingEditsBeforeClose()
        doc.flushAutosaveImmediately()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.title = "Export Flattened PDF (For Sharing)"
        panel.prompt = "Export"
        let baseName = doc.fileURL?.deletingPathExtension().lastPathComponent ?? "Document"
        panel.nameFieldStringValue = "\(baseName) (Flattened).pdf"
        if let dir = doc.fileURL?.deletingLastPathComponent() {
            panel.directoryURL = dir
        }

        let currentURL = doc.fileURL?.standardizedFileURL
        panel.beginSheetModal(for: window) { [weak window] response in
            guard response == .OK, let destURL = panel.url else { return }
            if let currentURL, destURL.standardizedFileURL == currentURL {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Cannot Overwrite Open Document"
                alert.informativeText = "Please choose a different filename for the flattened copy so you keep your editable original."
                if let window {
                    alert.beginSheetModal(for: window)
                } else {
                    alert.runModal()
                }
                return
            }
            if !doc.exportFlattenedPDF(to: destURL) {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Could not export flattened PDF"
                alert.informativeText = "MacPDF was unable to write to \"\(destURL.lastPathComponent)\"."
                if let window {
                    alert.beginSheetModal(for: window)
                } else {
                    alert.runModal()
                }
            }
        }
    }

    @objc func nextPageAction(_ sender: Any?) {
        pdfView.goToNextPage(sender)
    }

    @objc func prevPageAction(_ sender: Any?) {
        pdfView.goToPreviousPage(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let hasPages = (pdfView.document?.pageCount ?? 0) > 0
        let unlocked = (pdfView.document != nil) && !(pdfView.document?.isLocked ?? true) && hasPages
        switch menuItem.action {
        case #selector(selectToolFromMenu(_:)):
            menuItem.state = (menuItem.tag == ToolState.shared.tool.rawValue) ? .on : .off
            return unlocked
        case #selector(deselectToolAction(_:)):
            return unlocked && ToolState.shared.tool != .select
        case #selector(zoomInAction(_:)):
            return unlocked && (isPageOverviewVisible ? pageOverviewView.canZoomInGrid : pdfView.canZoomIn)
        case #selector(zoomOutAction(_:)):
            return unlocked && (isPageOverviewVisible ? pageOverviewView.canZoomOutGrid : pdfView.canZoomOut)
        case #selector(zoomFitAction(_:)), #selector(toggleSidebarAction(_:)):
            return unlocked
        case #selector(toggleToolbarAction(_:)):
            menuItem.title = isToolbarCollapsed ? "Show Toolbar" : "Hide Toolbar"
            return true
        case #selector(togglePageOverviewAction(_:)):
            menuItem.state = isPageOverviewVisible ? .on : .off
            return unlocked
        case #selector(extractSelectedPagesAction(_:)):
            return unlocked && (!isPageOverviewVisible || !pageOverviewView.selectedPageIndices.isEmpty)
        case #selector(exportFlattenedPDFAction(_:)):
            return unlocked
        case #selector(nextPageAction(_:)):
            return unlocked && !isPageOverviewVisible && pdfView.canGoToNextPage
        case #selector(prevPageAction(_:)):
            return unlocked && !isPageOverviewVisible && pdfView.canGoToPreviousPage
        default:
            return true
        }
    }
}
