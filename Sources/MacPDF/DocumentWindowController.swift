import AppKit
import PDFKit
import UniformTypeIdentifiers

final class GoldenGateSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 1.0 }
    override var dividerColor: NSColor { GoldenGateTheme.hairline }
}

final class DocumentWindowController: NSWindowController, NSMenuItemValidation, NSWindowDelegate {
    private let toolbarView = ToolBarView()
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
    private var didConfigureTabbing = false

    var annotatingPDFView: AnnotatingPDFView { pdfView }
    var toolbar: ToolBarView { toolbarView }
    var overviewViewForTest: PageOverviewView { pageOverviewView }
    var sidebarWidth: CGFloat { thumbnailView.frame.width }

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

        toolbarView.translatesAutoresizingMaskIntoConstraints = false
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        pageOverviewView.translatesAutoresizingMaskIntoConstraints = false
        pageOverviewView.isHidden = true

        contentView.addSubview(toolbarView)
        contentView.addSubview(splitView)
        contentView.addSubview(pageOverviewView)

        NSLayoutConstraint.activate([
            toolbarView.topAnchor.constraint(equalTo: contentView.topAnchor),
            toolbarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            splitView.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            pageOverviewView.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            pageOverviewView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pageOverviewView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pageOverviewView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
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
