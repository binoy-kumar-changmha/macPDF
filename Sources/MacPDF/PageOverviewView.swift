import AppKit
import PDFKit

private enum OverviewTheme {
    static let accent = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0xF0 / 255.0, green: 0x64 / 255.0, blue: 0x3C / 255.0, alpha: 1.0) // #F0643C
            : NSColor(srgbRed: 0xD9 / 255.0, green: 0x4E / 255.0, blue: 0x2A / 255.0, alpha: 1.0) // #D94E2A
    }

    static let backdrop = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0x1D / 255.0, green: 0x1A / 255.0, blue: 0x18 / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 0xF6 / 255.0, green: 0xF2 / 255.0, blue: 0xEC / 255.0, alpha: 1.0)
    }

    static let headerTint = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0x27 / 255.0, green: 0x22 / 255.0, blue: 0x1F / 255.0, alpha: 0.62)
            : NSColor(srgbRed: 0xFC / 255.0, green: 0xF9 / 255.0, blue: 0xF4 / 255.0, alpha: 0.72)
    }

    static let divider = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 0.94, blue: 0.88, alpha: 0.12)
            : NSColor(srgbRed: 0.25, green: 0.16, blue: 0.10, alpha: 0.11)
    }

    static let paperBorder = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(white: 1.0, alpha: 0.14)
            : NSColor(srgbRed: 0.25, green: 0.16, blue: 0.10, alpha: 0.14)
    }

    static let hoverBorder = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0xF0 / 255.0, green: 0x64 / 255.0, blue: 0x3C / 255.0, alpha: 0.55)
            : NSColor(srgbRed: 0xD9 / 255.0, green: 0x4E / 255.0, blue: 0x2A / 255.0, alpha: 0.50)
    }

    static let unselectedLabel = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.92, green: 0.88, blue: 0.84, alpha: 0.70)
            : NSColor(srgbRed: 0.24, green: 0.19, blue: 0.16, alpha: 0.72)
    }
}

final class PageOverviewView: NSView, NSMenuItemValidation {
    var onExtract: (([Int]) -> Void)?
    var onOpenPage: ((Int) -> Void)?
    var onClose: (() -> Void)?

    private let headerBar = NSVisualEffectView()
    private let headerTintView = NSView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "Click to select • Shift-click range • Drag marquee • Double-click to open")
    private let selectAllButton = NSButton(title: "Select All", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private let zoomOutIcon = NSButton()
    private let zoomSlider = NSSlider(value: 160, minValue: 100, maxValue: 280, target: nil, action: nil)
    private let zoomInIcon = NSButton()
    private let extractButton = NSButton(title: "Extract Pages…", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    private let headerDivider = NSView()

    private let scrollView = NSScrollView()
    private let gridView = PageGridView()

    private(set) var document: PDFDocument?

    var selectedPageIndices: [Int] {
        gridView.selectedPages.sorted()
    }

    var gridCardWidth: CGFloat {
        gridView.cardWidth
    }

    var canZoomInGrid: Bool { gridView.cardWidth < 279.5 }
    var canZoomOutGrid: Bool { gridView.cardWidth > 100.5 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true

        headerBar.material = .headerView
        headerBar.blendingMode = .withinWindow
        headerBar.state = .followsWindowActiveState
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        headerTintView.wantsLayer = true
        headerTintView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTintView)

        headerDivider.wantsLayer = true
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)

        summaryLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        summaryLabel.textColor = .labelColor
        summaryLabel.setContentHuggingPriority(.required, for: .horizontal)

        hintLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        selectAllButton.bezelStyle = .rounded
        selectAllButton.controlSize = .small
        selectAllButton.target = self
        selectAllButton.action = #selector(selectAllTapped)

        clearButton.bezelStyle = .rounded
        clearButton.controlSize = .small
        clearButton.target = self
        clearButton.action = #selector(clearTapped)

        zoomOutIcon.bezelStyle = .texturedRounded
        zoomOutIcon.controlSize = .small
        zoomOutIcon.isBordered = false
        zoomOutIcon.contentTintColor = .secondaryLabelColor
        zoomOutIcon.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Smaller Thumbnails")
        zoomOutIcon.target = self
        zoomOutIcon.action = #selector(zoomOutTapped)

        zoomSlider.controlSize = .small
        zoomSlider.isContinuous = true
        zoomSlider.trackFillColor = OverviewTheme.accent
        zoomSlider.target = self
        zoomSlider.action = #selector(zoomSliderChanged(_:))
        zoomSlider.toolTip = "Thumbnail Zoom (Pinch or ⌘-Scroll)"
        zoomSlider.widthAnchor.constraint(equalToConstant: 110).isActive = true

        zoomInIcon.bezelStyle = .texturedRounded
        zoomInIcon.controlSize = .small
        zoomInIcon.isBordered = false
        zoomInIcon.contentTintColor = .secondaryLabelColor
        zoomInIcon.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Larger Thumbnails")
        zoomInIcon.target = self
        zoomInIcon.action = #selector(zoomInTapped)

        extractButton.bezelStyle = .rounded
        extractButton.controlSize = .regular
        extractButton.target = self
        extractButton.action = #selector(extractTapped)
        if let sym = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: "Extract") {
            extractButton.image = sym
            extractButton.imagePosition = .imageLeading
        }

        doneButton.bezelStyle = .rounded
        doneButton.controlSize = .regular
        doneButton.target = self
        doneButton.action = #selector(doneTapped)

        let leftStack = NSStackView(views: [summaryLabel, hintLabel])
        leftStack.orientation = .horizontal
        leftStack.spacing = 10
        leftStack.alignment = .centerY

        let zoomStack = NSStackView(views: [zoomOutIcon, zoomSlider, zoomInIcon])
        zoomStack.orientation = .horizontal
        zoomStack.spacing = 4
        zoomStack.alignment = .centerY

        let rightStack = NSStackView(views: [selectAllButton, clearButton, zoomStack, extractButton, doneButton])
        rightStack.orientation = .horizontal
        rightStack.spacing = 8
        rightStack.alignment = .centerY
        rightStack.setContentHuggingPriority(.required, for: .horizontal)

        let mainStack = NSStackView(views: [leftStack, NSView(), rightStack])
        mainStack.orientation = .horizontal
        mainStack.spacing = 12
        mainStack.alignment = .centerY
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(mainStack)

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = OverviewTheme.backdrop
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = gridView
        addSubview(scrollView)

        gridView.onSelectionChanged = { [weak self] in
            self?.updateControls()
        }
        gridView.onOpenPage = { [weak self] index in
            self?.onOpenPage?(index)
        }
        gridView.onCardWidthChanged = { [weak self] newWidth in
            self?.zoomSlider.doubleValue = Double(newWidth)
        }
        gridView.onEscape = { [weak self] in
            self?.onClose?()
        }

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 48),

            headerTintView.topAnchor.constraint(equalTo: headerBar.topAnchor),
            headerTintView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerTintView.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            headerTintView.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),

            mainStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -16),
            mainStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateAppearanceColors()
        updateControls()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
        gridView.needsDisplay = true
    }

    private func updateAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            headerTintView.layer?.backgroundColor = OverviewTheme.headerTint.cgColor
            headerDivider.layer?.backgroundColor = OverviewTheme.divider.cgColor
            scrollView.backgroundColor = OverviewTheme.backdrop
            zoomSlider.trackFillColor = OverviewTheme.accent
        }
    }

    func configure(document: PDFDocument?, preserveSelection: Bool = false) {
        self.document = document
        gridView.setDocument(document, preserveSelection: preserveSelection)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
        updateControls()
    }

    /// Clears cached thumbnails (call after page content/annotation mutations or rotations).
    func invalidateThumbnails() {
        gridView.invalidateThumbnails()
    }

    func focusGrid() {
        window?.makeFirstResponder(gridView)
    }

    func zoomInGrid() {
        gridView.setCardWidth(gridView.cardWidth + 24)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
    }

    func zoomOutGrid() {
        gridView.setCardWidth(gridView.cardWidth - 24)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
    }

    func resetGridZoom() {
        gridView.setCardWidth(160)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
    }

    override func layout() {
        super.layout()
        relayoutGrid()
    }

    @objc private func clipBoundsChanged() {
        gridView.updateLayoutIfWidthChanged(availableWidth: scrollView.contentView.bounds.width)
    }

    private func relayoutGrid() {
        let width = max(200, scrollView.contentView.bounds.width)
        gridView.relayout(availableWidth: width)
    }

    private var lastReportedTitle: String = ""

    private func updateControls() {
        let total = document?.pageCount ?? 0
        let count = gridView.selectedPages.count
        if total == 0 {
            summaryLabel.stringValue = "No Document"
        } else if count == 0 {
            summaryLabel.stringValue = total == 1 ? "1 Page" : "\(total) Pages"
        } else if count == 1, let first = gridView.selectedPages.first {
            summaryLabel.stringValue = "Page \(first + 1) selected"
        } else {
            summaryLabel.stringValue = "\(count) of \(total) selected"
        }

        selectAllButton.isEnabled = total > 0 && count < total
        clearButton.isEnabled = count > 0
        extractButton.isEnabled = count > 0
        extractButton.bezelColor = count > 0 ? OverviewTheme.accent : nil
        let newTitle = count > 0 ? "Extract \(count) \(count == 1 ? "Page" : "Pages")…" : "Extract Pages…"
        if newTitle != lastReportedTitle {
            lastReportedTitle = newTitle
            extractButton.title = newTitle
        }
    }

    func cancelPendingInteractions() {
        gridView.cancelMarqueeDrag()
    }

    override func selectAll(_ sender: Any?) {
        gridView.selectAllPages()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(selectAll(_:)) {
            return (document?.pageCount ?? 0) > 0
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onClose?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Forward Delete
            if !gridView.selectedPages.isEmpty {
                gridView.clearSelection()
                return
            }
        }
        super.keyDown(with: event)
    }

    @objc private func selectAllTapped() {
        gridView.selectAllPages()
        focusGrid()
    }

    @objc private func clearTapped() {
        gridView.clearSelection()
        focusGrid()
    }

    @objc private func zoomOutTapped() {
        zoomOutGrid()
        focusGrid()
    }

    @objc private func zoomInTapped() {
        zoomInGrid()
        focusGrid()
    }

    @objc private func zoomSliderChanged(_ sender: NSSlider) {
        gridView.setCardWidth(CGFloat(sender.doubleValue))
        relayoutGrid()
    }

    @objc private func extractTapped() {
        let selected = selectedPageIndices
        guard !selected.isEmpty else { return }
        onExtract?(selected)
    }

    @objc private func doneTapped() {
        onClose?()
    }

    // MARK: - Test Hooks

    func toggleSelectPageForTest(_ index: Int, shift: Bool = false) {
        gridView.toggleSelect(index: index, shift: shift)
    }

    func selectAllPagesForTest() {
        gridView.selectAllPages()
    }

    func clearSelectionForTest() {
        gridView.clearSelection()
    }

    func setGridCardWidthForTest(_ width: CGFloat) {
        gridView.setCardWidth(width)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
    }
}

private final class CachedThumbnail: NSObject {
    let image: NSImage
    let pixelWidth: CGFloat
    let fingerprint: Int

    init(image: NSImage, pixelWidth: CGFloat, fingerprint: Int) {
        self.image = image
        self.pixelWidth = pixelWidth
        self.fingerprint = fingerprint
    }
}

private struct RenderJobKey: Hashable {
    let index: Int
    let isPreview: Bool
    let fingerprint: Int
}

private struct BackgroundRenderJob {
    let index: Int
    let pageNumber: Int
    let generation: Int
    let pixelWidth: CGFloat
    let isPreview: Bool
    let fingerprint: Int
    let effectiveSize: CGSize
    let effectiveRotation: Int
    let cgDocument: CGPDFDocument
}

private struct MainRenderJob {
    let index: Int
    let pixelWidth: CGFloat
    let isPreview: Bool
    let fingerprint: Int
}

private final class PageGridView: NSView, NSMenuItemValidation {
    var onSelectionChanged: (() -> Void)?
    var onOpenPage: ((Int) -> Void)?
    var onCardWidthChanged: ((CGFloat) -> Void)?
    var onEscape: (() -> Void)?

    private(set) var selectedPages: Set<Int> = []
    private(set) var cardWidth: CGFloat = 160

    private weak var document: PDFDocument?
    private var lastClickedIndex: Int?
    private var hoveredIndex: Int?
    private var trackingArea: NSTrackingArea?

    private var itemRects: [NSRect] = []
    private var lastLayoutWidth: CGFloat = 0

    private let padding: CGFloat = 24
    private let spacing: CGFloat = 18
    private let labelHeight: CGFloat = 26

    // Warm, bounded thumbnail cache (cleared only when document changes or invalidated)
    private var renderGeneration: Int = 0
    private let thumbnailCache: NSCache<NSNumber, CachedThumbnail> = {
        let cache = NSCache<NSNumber, CachedThumbnail>()
        cache.countLimit = 240
        return cache
    }()

    // Bounded concurrent background rendering for annotation-free pages (CGPDFDocument)
    private let renderQueue = DispatchQueue(
        label: "com.macpdf.page-overview.thumbnails",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let maxConcurrentBGRenders = 4
    private var activeBGRenderCount = 0
    private var pendingBGRenders: [BackgroundRenderJob] = []
    private var queuedBGKeys: Set<RenderJobKey> = []
    private var inFlightBGKeys: Set<RenderJobKey> = []

    // Main-thread queue for pages with live PDFAnnotations (PDFKit annotation drawing is main-thread only)
    private var pendingMainRenders: [MainRenderJob] = []
    private var queuedMainKeys: Set<RenderJobKey> = []
    private var isMainPumpScheduled = false

    // Drag marquee state
    private var dragOrigin: NSPoint?
    private var dragMovedEnough = false
    private var marqueeRect: NSRect?
    private var preDragSelection: Set<Int> = []
    private var dragClickedIndex: Int?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private static func jobKey(index: Int, isPreview: Bool, fingerprint: Int) -> RenderJobKey {
        RenderJobKey(index: index, isPreview: isPreview, fingerprint: fingerprint)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let newHover = itemRects.firstIndex { $0.contains(pt) }
        if newHover != hoveredIndex {
            let oldHover = hoveredIndex
            hoveredIndex = newHover
            if let oldHover, oldHover < itemRects.count {
                setNeedsDisplay(itemRects[oldHover].insetBy(dx: -8, dy: -8))
            }
            if let newHover, newHover < itemRects.count {
                setNeedsDisplay(itemRects[newHover].insetBy(dx: -8, dy: -8))
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let oldHover = hoveredIndex {
            hoveredIndex = nil
            if oldHover < itemRects.count {
                setNeedsDisplay(itemRects[oldHover].insetBy(dx: -8, dy: -8))
            }
        }
    }

    func cancelMarqueeDrag() {
        guard dragOrigin != nil || marqueeRect != nil || dragMovedEnough || dragClickedIndex != nil else { return }
        dragOrigin = nil
        dragMovedEnough = false
        marqueeRect = nil
        preDragSelection.removeAll()
        dragClickedIndex = nil
        needsDisplay = true
    }

    private func resetRenderQueues() {
        renderGeneration += 1
        pendingBGRenders.removeAll()
        queuedBGKeys.removeAll()
        inFlightBGKeys.removeAll()
        pendingMainRenders.removeAll()
        queuedMainKeys.removeAll()
    }

    func invalidateThumbnails() {
        resetRenderQueues()
        thumbnailCache.removeAllObjects()
        needsDisplay = true
    }

    func setDocument(_ doc: PDFDocument?, preserveSelection: Bool) {
        let isSameDocument = (doc === document)
        resetRenderQueues()
        cancelMarqueeDrag()
        hoveredIndex = nil

        // Keep thumbnailCache warm when reopening Page Overview for the same PDFDocument.
        if !isSameDocument {
            thumbnailCache.removeAllObjects()
        }

        if !preserveSelection || !isSameDocument {
            selectedPages.removeAll()
            lastClickedIndex = nil
        } else {
            let maxCount = doc?.pageCount ?? 0
            selectedPages = selectedPages.filter { $0 >= 0 && $0 < maxCount }
        }
        document = doc
        needsDisplay = true
    }

    func setCardWidth(_ width: CGFloat) {
        let clamped = min(280, max(100, width))
        guard abs(clamped - cardWidth) > 0.25 else { return }
        cardWidth = clamped
        onCardWidthChanged?(cardWidth)
        relayout(availableWidth: max(200, lastLayoutWidth))
        needsDisplay = true
    }

    func updateLayoutIfWidthChanged(availableWidth: CGFloat) {
        if abs(availableWidth - lastLayoutWidth) > 1 {
            relayout(availableWidth: availableWidth)
        }
    }

    func relayout(availableWidth: CGFloat) {
        lastLayoutWidth = availableWidth
        guard let doc = document, doc.pageCount > 0 else {
            itemRects = []
            frame = NSRect(x: 0, y: 0, width: availableWidth, height: 200)
            needsDisplay = true
            return
        }

        let innerWidth = max(cardWidth, availableWidth - padding * 2)
        let columns = max(1, Int(floor((innerWidth + spacing) / (cardWidth + spacing))))
        let gridUsedWidth = CGFloat(columns) * cardWidth + CGFloat(columns - 1) * spacing
        let startX = max(padding, floor((availableWidth - gridUsedWidth) / 2))

        let thumbAreaHeight = round(cardWidth * 1.32)
        let itemHeight = thumbAreaHeight + labelHeight + 10

        var rects: [NSRect] = []
        rects.reserveCapacity(doc.pageCount)

        for i in 0..<doc.pageCount {
            let col = i % columns
            let row = i / columns
            let x = startX + CGFloat(col) * (cardWidth + spacing)
            let y = padding + CGFloat(row) * (itemHeight + spacing)
            rects.append(NSRect(x: x, y: y, width: cardWidth, height: itemHeight))
        }

        let rows = Int(ceil(Double(doc.pageCount) / Double(columns)))
        let totalHeight = padding * 2 + CGFloat(rows) * itemHeight + CGFloat(max(0, rows - 1)) * spacing

        let clipHeight = enclosingScrollView?.contentView.bounds.height ?? 0
        let newFrame = NSRect(x: 0, y: 0, width: availableWidth, height: max(totalHeight, clipHeight))
        if itemRects == rects && frame.size == newFrame.size {
            return
        }
        itemRects = rects
        frame = newFrame
        needsDisplay = true
    }

    func toggleSelect(index: Int, shift: Bool) {
        guard let doc = document, index >= 0, index < doc.pageCount else { return }
        if shift, let anchor = lastClickedIndex {
            let lo = min(anchor, index)
            let hi = max(anchor, index)
            for i in lo...hi {
                selectedPages.insert(i)
            }
        } else {
            if selectedPages.contains(index) {
                selectedPages.remove(index)
            } else {
                selectedPages.insert(index)
            }
            lastClickedIndex = index
        }
        onSelectionChanged?()
        needsDisplay = true
    }

    func selectAllPages() {
        guard let doc = document, doc.pageCount > 0 else { return }
        selectedPages = Set(0..<doc.pageCount)
        onSelectionChanged?()
        needsDisplay = true
    }

    func clearSelection() {
        selectedPages.removeAll()
        lastClickedIndex = nil
        onSelectionChanged?()
        needsDisplay = true
    }

    override func selectAll(_ sender: Any?) {
        selectAllPages()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(selectAll(_:)) {
            return (document?.pageCount ?? 0) > 0
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Forward Delete
            if !selectedPages.isEmpty {
                clearSelection()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func magnify(with event: NSEvent) {
        let factor = max(0.5, 1.0 + event.magnification)
        setCardWidth(cardWidth * factor)
    }

    override func scrollWheel(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) || mods.contains(.option) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                setCardWidth(cardWidth + delta * 1.4)
            }
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        let hitIndex = itemRects.firstIndex { $0.contains(pt) }

        if event.clickCount >= 2, let idx = hitIndex {
            onOpenPage?(idx)
            return
        }

        dragOrigin = pt
        dragMovedEnough = false
        marqueeRect = nil
        preDragSelection = selectedPages
        dragClickedIndex = hitIndex
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !dragMovedEnough {
            if hypot(pt.x - origin.x, pt.y - origin.y) < 5 {
                return
            }
            dragMovedEnough = true
        }

        autoscroll(with: event)
        let rect = NSRect(
            x: min(origin.x, pt.x),
            y: min(origin.y, pt.y),
            width: abs(pt.x - origin.x),
            height: abs(pt.y - origin.y)
        )
        marqueeRect = rect

        var updated = preDragSelection
        for (i, cardRect) in itemRects.enumerated() where cardRect.intersects(rect) {
            updated.insert(i)
        }
        if updated != selectedPages {
            selectedPages = updated
            onSelectionChanged?()
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragOrigin = nil
            dragMovedEnough = false
            marqueeRect = nil
            dragClickedIndex = nil
            needsDisplay = true
        }

        if dragMovedEnough {
            if let last = itemRects.indices.last(where: { marqueeRect?.intersects(itemRects[$0]) == true }) {
                lastClickedIndex = last
            }
            return
        }

        if let idx = dragClickedIndex {
            let isShift = event.modifierFlags.contains(.shift)
            toggleSelect(index: idx, shift: isShift)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let doc = document else { return }

        let targetPixelWidth = round(cardWidth * 2.0)
        let previewPixelWidth = max(96, round(cardWidth * 0.75))
        let accent = OverviewTheme.accent
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        for (index, itemRect) in itemRects.enumerated() {
            guard itemRect.intersects(dirtyRect) else { continue }
            guard let page = doc.page(at: index) else { continue }

            let isSelected = selectedPages.contains(index)
            let isHovered = (hoveredIndex == index)
            let thumbAreaRect = NSRect(
                x: itemRect.minX + 5,
                y: itemRect.minY + 5,
                width: itemRect.width - 10,
                height: itemRect.height - labelHeight - 10
            )

            // Fit page aspect ratio inside thumbAreaRect (respecting page rotation)
            let pageSize = effectivePageSize(page)
            let pageW = max(1, pageSize.width)
            let pageH = max(1, pageSize.height)
            let scale = min(thumbAreaRect.width / pageW, thumbAreaRect.height / pageH)
            let paperW = round(pageW * scale)
            let paperH = round(pageH * scale)
            let paperRect = NSRect(
                x: round(thumbAreaRect.midX - paperW / 2),
                y: round(thumbAreaRect.midY - paperH / 2),
                width: paperW,
                height: paperH
            )
            let paperPath = NSBezierPath(roundedRect: paperRect, xRadius: 5, yRadius: 5)

            // Warm subtle drop shadow + Golden Gate glow when selected
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            if isSelected {
                shadow.shadowBlurRadius = 12
                shadow.shadowOffset = NSSize(width: 0, height: -2)
                shadow.shadowColor = accent.withAlphaComponent(isDark ? 0.42 : 0.30)
            } else if isHovered {
                shadow.shadowBlurRadius = 10
                shadow.shadowOffset = NSSize(width: 0, height: -2.5)
                shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.40 : 0.18)
            } else {
                shadow.shadowBlurRadius = 6
                shadow.shadowOffset = NSSize(width: 0, height: -1.5)
                shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.34 : 0.11)
            }
            shadow.set()
            NSColor.white.setFill()
            paperPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            // Rendered page thumbnail (warm cache keyed by per-page content/annotation/rotation fingerprint)
            let key = NSNumber(value: index)
            let fingerprint = pageFingerprint(page)
            let cached = thumbnailCache.object(forKey: key)
            let isCacheFresh = (cached?.fingerprint == fingerprint)
            if isCacheFresh, let img = cached?.image {
                NSGraphicsContext.saveGraphicsState()
                paperPath.addClip()
                img.draw(
                    in: paperRect,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0,
                    respectFlipped: true,
                    hints: nil
                )
                NSGraphicsContext.restoreGraphicsState()
            } else {
                // Crisp subtle placeholder sheen while preview renders (typically <5 ms)
                NSColor(srgbRed: 0.985, green: 0.978, blue: 0.968, alpha: 1.0).setFill()
                paperPath.fill()
            }

            let freshWidth = isCacheFresh ? (cached?.pixelWidth ?? 0) : 0
            if !isCacheFresh {
                enqueueThumbnailRender(
                    index: index,
                    page: page,
                    document: doc,
                    pixelWidth: previewPixelWidth,
                    isPreview: true,
                    fingerprint: fingerprint
                )
            }
            if !isCacheFresh || freshWidth < targetPixelWidth * 0.78 {
                enqueueThumbnailRender(
                    index: index,
                    page: page,
                    document: doc,
                    pixelWidth: targetPixelWidth,
                    isPreview: false,
                    fingerprint: fingerprint
                )
            }

            // Border & selection overlay
            if isSelected {
                accent.withAlphaComponent(isDark ? 0.13 : 0.08).setFill()
                paperPath.fill()

                let outerGlow = NSBezierPath(roundedRect: paperRect.insetBy(dx: -3, dy: -3), xRadius: 8, yRadius: 8)
                outerGlow.lineWidth = 2.0
                accent.withAlphaComponent(0.22).setStroke()
                outerGlow.stroke()

                let ring = NSBezierPath(roundedRect: paperRect.insetBy(dx: -1.5, dy: -1.5), xRadius: 6.5, yRadius: 6.5)
                ring.lineWidth = 2.75
                accent.setStroke()
                ring.stroke()
            } else if isHovered {
                let border = NSBezierPath(roundedRect: paperRect.insetBy(dx: -0.5, dy: -0.5), xRadius: 5.5, yRadius: 5.5)
                border.lineWidth = 1.5
                OverviewTheme.hoverBorder.setStroke()
                border.stroke()
            } else {
                let border = NSBezierPath(roundedRect: paperRect, xRadius: 5, yRadius: 5)
                border.lineWidth = 0.75
                OverviewTheme.paperBorder.setStroke()
                border.stroke()
            }

            // Corner checkmark badge
            drawBadge(selected: isSelected, hovered: isHovered, in: paperRect, accent: accent)

            // Page number pill / label
            let labelRect = NSRect(
                x: itemRect.minX,
                y: itemRect.maxY - labelHeight,
                width: itemRect.width,
                height: labelHeight - 2
            )
            drawPageLabel("Page \(index + 1)", selected: isSelected, hovered: isHovered, in: labelRect, accent: accent)
        }

        // Golden Gate marquee rectangle overlay
        if let marquee = marqueeRect {
            let marqueePath = NSBezierPath(roundedRect: marquee, xRadius: 3, yRadius: 3)
            accent.withAlphaComponent(isDark ? 0.18 : 0.13).setFill()
            marqueePath.fill()
            marqueePath.lineWidth = 1.5
            accent.setStroke()
            marqueePath.stroke()
        }
    }

    private func drawBadge(selected: Bool, hovered: Bool, in paperRect: NSRect, accent: NSColor) {
        let badgeSize: CGFloat = 20
        let badgeRect = NSRect(
            x: paperRect.maxX - badgeSize - 6,
            y: paperRect.minY + 6,
            width: badgeSize,
            height: badgeSize
        )
        if selected {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: badgeRect.insetBy(dx: -1.5, dy: -1.5)).fill()

            accent.setFill()
            NSBezierPath(ovalIn: badgeRect).fill()

            // Crisp checkmark stroke
            let check = NSBezierPath()
            check.lineWidth = 2.0
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.move(to: NSPoint(x: badgeRect.minX + 5.5, y: badgeRect.midY + 0.5))
            check.line(to: NSPoint(x: badgeRect.minX + 8.5, y: badgeRect.maxY - 6.0))
            check.line(to: NSPoint(x: badgeRect.maxX - 5.0, y: badgeRect.minY + 6.0))
            NSColor.white.setStroke()
            check.stroke()
        } else if hovered || paperRect.width >= 90 {
            NSColor.black.withAlphaComponent(hovered ? 0.34 : 0.20).setFill()
            NSBezierPath(ovalIn: badgeRect).fill()
            let ring = NSBezierPath(ovalIn: badgeRect.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 1.25
            NSColor.white.withAlphaComponent(hovered ? 0.95 : 0.80).setStroke()
            ring.stroke()
        }
    }

    private func drawPageLabel(_ text: String, selected: Bool, hovered: Bool, in rect: NSRect, accent: NSColor) {
        let weight: NSFont.Weight = selected ? .semibold : (hovered ? .medium : .regular)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: weight)
        let textColor: NSColor = selected ? .white : (hovered ? .labelColor : OverviewTheme.unselectedLabel)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        if selected {
            let pillW = min(rect.width - 8, size.width + 14)
            let pillH = size.height + 4
            let pillRect = NSRect(
                x: round(rect.midX - pillW / 2),
                y: round(rect.midY - pillH / 2),
                width: pillW,
                height: pillH
            )
            accent.setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2).fill()
        }
        let drawPt = NSPoint(
            x: round(rect.midX - size.width / 2),
            y: round(rect.midY - size.height / 2)
        )
        str.draw(at: drawPt)
    }

    private func effectivePageSize(_ page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .cropBox)
        let normRot = ((page.rotation % 360) + 360) % 360
        if normRot == 90 || normRot == 270 {
            return CGSize(width: bounds.height, height: bounds.width)
        }
        return bounds.size
    }

    private func hasVisibleLiveAnnotations(_ page: PDFPage) -> Bool {
        let anns = page.annotations
        guard !anns.isEmpty else { return false }
        for ann in anns {
            let type = ann.type ?? ""
            if type == "Popup" { continue }
            if type == "Link" {
                if (ann.border?.lineWidth ?? 0) > 0 { return true }
                continue
            }
            return true
        }
        return false
    }

    private func pageFingerprint(_ page: PDFPage) -> Int {
        var hasher = Hasher()
        hasher.combine(page.rotation)
        let crop = page.bounds(for: .cropBox)
        hasher.combine(crop.origin.x.bitPattern)
        hasher.combine(crop.origin.y.bitPattern)
        hasher.combine(crop.size.width.bitPattern)
        hasher.combine(crop.size.height.bitPattern)
        if let ref = page.pageRef {
            hasher.combine(ObjectIdentifier(ref))
        } else {
            hasher.combine(0)
        }

        let anns = page.annotations
        hasher.combine(anns.count)
        for ann in anns {
            let type = ann.type ?? ""
            if type == "Popup" { continue }
            hasher.combine(type)
            hasher.combine(ann.shouldDisplay)
            let b = ann.bounds
            hasher.combine(b.origin.x.bitPattern)
            hasher.combine(b.origin.y.bitPattern)
            hasher.combine(b.size.width.bitPattern)
            hasher.combine(b.size.height.bitPattern)
            hasher.combine(ann.contents)
            hasher.combine(ann.border?.lineWidth.bitPattern)
            hasher.combine(ann.font?.pointSize.bitPattern)
            hasher.combine(ann.paths?.count)
            hasher.combine(ann.quadrilateralPoints?.count)
            hasher.combine(MacPDFAnnotationTag.tag(ann))
            hashColor(ann.color, into: &hasher)
            if let interior = ann.interiorColor {
                hashColor(interior, into: &hasher)
            }
            if let fontColor = ann.fontColor {
                hashColor(fontColor, into: &hasher)
            }
        }
        return hasher.finalize()
    }

    private func hashColor(_ color: NSColor, into hasher: inout Hasher) {
        if let srgb = color.usingColorSpace(.sRGB) {
            hasher.combine(srgb.redComponent.bitPattern)
            hasher.combine(srgb.greenComponent.bitPattern)
            hasher.combine(srgb.blueComponent.bitPattern)
            hasher.combine(srgb.alphaComponent.bitPattern)
        } else {
            hasher.combine(color.description)
        }
    }

    private func enqueueThumbnailRender(
        index: Int,
        page: PDFPage,
        document: PDFDocument,
        pixelWidth: CGFloat,
        isPreview: Bool,
        fingerprint: Int
    ) {
        let key = Self.jobKey(index: index, isPreview: isPreview, fingerprint: fingerprint)
        if let cached = thumbnailCache.object(forKey: NSNumber(value: index)),
           cached.fingerprint == fingerprint,
           cached.pixelWidth >= pixelWidth * (isPreview ? 0.90 : 0.78) {
            return
        }

        if !hasVisibleLiveAnnotations(page),
           let cgDoc = document.documentRef,
           cgDoc.isUnlocked,
           cgDoc.numberOfPages == document.pageCount,
           page.pageRef === cgDoc.page(at: index + 1) {
            guard !queuedBGKeys.contains(key), !inFlightBGKeys.contains(key) else { return }
            let effectiveSize = effectivePageSize(page)
            let effectiveRotation = ((page.rotation % 360) + 360) % 360
            let job = BackgroundRenderJob(
                index: index,
                pageNumber: index + 1,
                generation: renderGeneration,
                pixelWidth: pixelWidth,
                isPreview: isPreview,
                fingerprint: fingerprint,
                effectiveSize: effectiveSize,
                effectiveRotation: effectiveRotation,
                cgDocument: cgDoc
            )
            queuedBGKeys.insert(key)
            pendingBGRenders.append(job)
            pumpBGRenderQueue()
        } else {
            guard !queuedMainKeys.contains(key) else { return }
            queuedMainKeys.insert(key)
            pendingMainRenders.append(
                MainRenderJob(index: index, pixelWidth: pixelWidth, isPreview: isPreview, fingerprint: fingerprint)
            )
            scheduleMainThumbnailPump()
        }
    }

    private func pumpBGRenderQueue() {
        let visibleRect = enclosingScrollView?.documentVisibleRect ?? bounds
        let keepRect = visibleRect.insetBy(dx: 0, dy: -420)

        if pendingBGRenders.count > 48 {
            pendingBGRenders = pendingBGRenders.filter { job in
                let keep = job.index < itemRects.count && itemRects[job.index].intersects(keepRect)
                if !keep {
                    queuedBGKeys.remove(Self.jobKey(index: job.index, isPreview: job.isPreview, fingerprint: job.fingerprint))
                }
                return keep
            }
        }

        while activeBGRenderCount < maxConcurrentBGRenders && !pendingBGRenders.isEmpty {
            // Priority: visible preview -> visible full -> offscreen preview -> offscreen full
            let pickPos = pickNextBGIndex(visibleRect: visibleRect)
            let job = pendingBGRenders.remove(at: pickPos)
            let key = Self.jobKey(index: job.index, isPreview: job.isPreview, fingerprint: job.fingerprint)
            queuedBGKeys.remove(key)

            if let cached = thumbnailCache.object(forKey: NSNumber(value: job.index)),
               cached.fingerprint == job.fingerprint,
               cached.pixelWidth >= job.pixelWidth * (job.isPreview ? 0.90 : 0.78) {
                continue
            }

            if let doc = document, let page = doc.page(at: job.index), pageFingerprint(page) != job.fingerprint {
                continue
            }

            activeBGRenderCount += 1
            inFlightBGKeys.insert(key)
            let gen = job.generation

            renderQueue.async { [weak self] in
                let rendered = Self.renderCGPageThumbnail(job: job)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.activeBGRenderCount = max(0, self.activeBGRenderCount - 1)
                    if self.renderGeneration == gen {
                        self.inFlightBGKeys.remove(key)
                        if let rendered,
                           let doc = self.document,
                           let page = doc.page(at: job.index),
                           self.pageFingerprint(page) == job.fingerprint {
                            let cacheKey = NSNumber(value: job.index)
                            let existing = self.thumbnailCache.object(forKey: cacheKey)
                            let shouldStore = (existing?.fingerprint != job.fingerprint) ||
                                ((existing?.pixelWidth ?? 0) < job.pixelWidth)
                            if shouldStore {
                                self.thumbnailCache.setObject(
                                    CachedThumbnail(image: rendered, pixelWidth: job.pixelWidth, fingerprint: job.fingerprint),
                                    forKey: cacheKey
                                )
                                if job.index < self.itemRects.count {
                                    self.setNeedsDisplay(self.itemRects[job.index])
                                } else {
                                    self.needsDisplay = true
                                }
                            }
                        }
                    }
                    self.pumpBGRenderQueue()
                }
            }
        }
    }

    private func pickNextBGIndex(visibleRect: NSRect) -> Int {
        var bestPos = 0
        var bestScore = Int.max
        for (pos, job) in pendingBGRenders.enumerated() {
            let isVisible = job.index < itemRects.count && itemRects[job.index].intersects(visibleRect)
            let score: Int
            if isVisible && job.isPreview {
                score = 0
            } else if isVisible {
                score = 1
            } else if job.isPreview {
                score = 2
            } else {
                score = 3
            }
            if score < bestScore {
                bestScore = score
                bestPos = pos
                if score == 0 { break }
            }
        }
        return bestPos
    }

    private static func renderCGPageThumbnail(job: BackgroundRenderJob) -> NSImage? {
        guard let cgPage = job.cgDocument.page(at: job.pageNumber) else { return nil }
        let aspect = min(5.0, max(0.2, job.effectiveSize.height / max(1, job.effectiveSize.width)))
        let w = max(1, Int(round(job.pixelWidth)))
        let h = max(1, Int(round(job.pixelWidth * aspect)))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else {
            return nil
        }

        let targetRect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(targetRect)
        ctx.clip(to: targetRect)
        ctx.interpolationQuality = job.isPreview ? .medium : .high

        let cgRot = ((Int(cgPage.rotationAngle) % 360) + 360) % 360
        let deltaRot = Int32(((job.effectiveRotation - cgRot) % 360 + 360) % 360)
        let transform = cgPage.getDrawingTransform(
            .cropBox,
            rect: targetRect,
            rotate: -deltaRot,
            preserveAspectRatio: true
        )
        ctx.concatenate(transform)
        ctx.drawPDFPage(cgPage)

        guard let cgImage = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: w, height: h))
    }

    private func scheduleMainThumbnailPump() {
        guard !isMainPumpScheduled, !pendingMainRenders.isEmpty else { return }
        isMainPumpScheduled = true
        let scheduledGen = renderGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isMainPumpScheduled = false
            guard self.renderGeneration == scheduledGen,
                  let doc = self.document,
                  !self.pendingMainRenders.isEmpty else {
                self.pendingMainRenders.removeAll()
                self.queuedMainKeys.removeAll()
                return
            }

            let visibleRect = self.enclosingScrollView?.documentVisibleRect ?? self.bounds
            if self.pendingMainRenders.count > 32 {
                let keepRect = visibleRect.insetBy(dx: 0, dy: -320)
                self.pendingMainRenders = self.pendingMainRenders.filter { job in
                    let keep = job.index < self.itemRects.count && self.itemRects[job.index].intersects(keepRect)
                    if !keep {
                        self.queuedMainKeys.remove(Self.jobKey(index: job.index, isPreview: job.isPreview, fingerprint: job.fingerprint))
                    }
                    return keep
                }
            }

            let batchSize = 4
            var rendered = 0
            while rendered < batchSize && !self.pendingMainRenders.isEmpty {
                let pickPos = self.pickNextMainIndex(visibleRect: visibleRect)
                let job = self.pendingMainRenders.remove(at: pickPos)
                self.queuedMainKeys.remove(Self.jobKey(index: job.index, isPreview: job.isPreview, fingerprint: job.fingerprint))

                guard let page = doc.page(at: job.index) else { continue }
                let currentFP = self.pageFingerprint(page)
                if currentFP != job.fingerprint { continue }

                let key = NSNumber(value: job.index)
                if let cached = self.thumbnailCache.object(forKey: key),
                   cached.fingerprint == currentFP,
                   cached.pixelWidth >= job.pixelWidth * (job.isPreview ? 0.90 : 0.78) {
                    continue
                }

                let pageSize = self.effectivePageSize(page)
                let aspect = min(5.0, max(0.2, pageSize.height / max(1, pageSize.width)))
                let thumbSize = NSSize(width: job.pixelWidth, height: round(job.pixelWidth * aspect))
                let image = page.thumbnail(of: thumbSize, for: .cropBox)
                self.thumbnailCache.setObject(
                    CachedThumbnail(image: image, pixelWidth: job.pixelWidth, fingerprint: currentFP),
                    forKey: key
                )
                if job.index < self.itemRects.count {
                    self.setNeedsDisplay(self.itemRects[job.index])
                } else {
                    self.needsDisplay = true
                }
                rendered += 1
            }

            if !self.pendingMainRenders.isEmpty {
                self.scheduleMainThumbnailPump()
            }
        }
    }

    private func pickNextMainIndex(visibleRect: NSRect) -> Int {
        var bestPos = 0
        var bestScore = Int.max
        for (pos, job) in pendingMainRenders.enumerated() {
            let isVisible = job.index < itemRects.count && itemRects[job.index].intersects(visibleRect)
            let score: Int
            if isVisible && job.isPreview {
                score = 0
            } else if isVisible {
                score = 1
            } else if job.isPreview {
                score = 2
            } else {
                score = 3
            }
            if score < bestScore {
                bestScore = score
                bestPos = pos
                if score == 0 { break }
            }
        }
        return bestPos
    }
}
