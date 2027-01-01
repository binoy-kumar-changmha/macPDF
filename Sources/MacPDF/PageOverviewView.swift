import AppKit
import PDFKit

final class PageOverviewView: NSView, NSMenuItemValidation {
    var onExtract: (([Int]) -> Void)?
    var onOpenPage: ((Int) -> Void)?
    var onClose: (() -> Void)?

    private let headerBar = NSVisualEffectView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "Click to select • Shift-click range • Drag marquee • Double-click to open")
    private let selectAllButton = NSButton(title: "Select All", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private let zoomOutIcon = NSButton()
    private let zoomSlider = NSSlider(value: 160, minValue: 100, maxValue: 280, target: nil, action: nil)
    private let zoomInIcon = NSButton()
    private let extractButton = NSButton(title: "Extract Pages…", target: nil, action: nil)
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    private let headerDivider = NSBox()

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

        headerBar.material = .titlebar
        headerBar.blendingMode = .withinWindow
        headerBar.state = .followsWindowActiveState
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        headerDivider.boxType = .separator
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
        zoomOutIcon.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Smaller Thumbnails")
        zoomOutIcon.target = self
        zoomOutIcon.action = #selector(zoomOutTapped)

        zoomSlider.controlSize = .small
        zoomSlider.isContinuous = true
        zoomSlider.target = self
        zoomSlider.action = #selector(zoomSliderChanged(_:))
        zoomSlider.toolTip = "Thumbnail Zoom (Pinch or ⌘-Scroll)"
        zoomSlider.widthAnchor.constraint(equalToConstant: 110).isActive = true

        zoomInIcon.bezelStyle = .texturedRounded
        zoomInIcon.controlSize = .small
        zoomInIcon.isBordered = false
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
        scrollView.backgroundColor = NSColor.underPageBackgroundColor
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
            headerBar.heightAnchor.constraint(equalToConstant: 44),

            mainStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),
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

        updateControls()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configure(document: PDFDocument?, preserveSelection: Bool = false) {
        self.document = document
        gridView.setDocument(document, preserveSelection: preserveSelection)
        zoomSlider.doubleValue = Double(gridView.cardWidth)
        relayoutGrid()
        updateControls()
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
            summaryLabel.stringValue = "\(total) Pages"
        } else if count == 1, let first = gridView.selectedPages.first {
            summaryLabel.stringValue = "Page \(first + 1) selected"
        } else {
            summaryLabel.stringValue = "\(count) of \(total) selected"
        }

        selectAllButton.isEnabled = total > 0 && count < total
        clearButton.isEnabled = count > 0
        extractButton.isEnabled = count > 0
        extractButton.bezelColor = count > 0 ? .controlAccentColor : nil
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

    init(image: NSImage, pixelWidth: CGFloat) {
        self.image = image
        self.pixelWidth = pixelWidth
    }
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

    private var itemRects: [NSRect] = []
    private var lastLayoutWidth: CGFloat = 0

    private let padding: CGFloat = 20
    private let spacing: CGFloat = 16
    private let labelHeight: CGFloat = 24

    // Bounded main-thread Retina thumbnail cache (PDFKit-safe + memory-capped)
    private var renderGeneration: Int = 0
    private let thumbnailCache: NSCache<NSNumber, CachedThumbnail> = {
        let cache = NSCache<NSNumber, CachedThumbnail>()
        cache.countLimit = 80
        return cache
    }()
    private var pendingThumbnailIndices: [Int] = []
    private var pendingThumbnailSet: Set<Int> = []
    private var isThumbnailPumpScheduled = false

    // Drag marquee state
    private var dragOrigin: NSPoint?
    private var dragMovedEnough = false
    private var marqueeRect: NSRect?
    private var preDragSelection: Set<Int> = []
    private var dragClickedIndex: Int?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func cancelMarqueeDrag() {
        guard dragOrigin != nil || marqueeRect != nil || dragMovedEnough || dragClickedIndex != nil else { return }
        dragOrigin = nil
        dragMovedEnough = false
        marqueeRect = nil
        preDragSelection.removeAll()
        dragClickedIndex = nil
        needsDisplay = true
    }

    func setDocument(_ doc: PDFDocument?, preserveSelection: Bool) {
        renderGeneration += 1
        pendingThumbnailIndices.removeAll()
        pendingThumbnailSet.removeAll()
        cancelMarqueeDrag()
        thumbnailCache.removeAllObjects()
        if !preserveSelection || doc !== document {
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
        let itemHeight = thumbAreaHeight + labelHeight + 8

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

        for (index, itemRect) in itemRects.enumerated() {
            guard itemRect.intersects(dirtyRect) else { continue }
            guard let page = doc.page(at: index) else { continue }

            let isSelected = selectedPages.contains(index)
            let thumbAreaRect = NSRect(
                x: itemRect.minX + 4,
                y: itemRect.minY + 4,
                width: itemRect.width - 8,
                height: itemRect.height - labelHeight - 8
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

            // Shadow + paper background
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = isSelected ? 8 : 4
            shadow.shadowOffset = NSSize(width: 0, height: -1.5)
            shadow.shadowColor = NSColor.black.withAlphaComponent(isSelected ? 0.25 : 0.14)
            shadow.set()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: paperRect, xRadius: 3, yRadius: 3).fill()
            NSGraphicsContext.restoreGraphicsState()

            // Rendered page thumbnail (bounded main-thread 2x Retina cache)
            let key = NSNumber(value: index)
            let cached = thumbnailCache.object(forKey: key)
            if let img = cached?.image {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: paperRect, xRadius: 3, yRadius: 3).addClip()
                img.draw(in: paperRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }

            let cachedW = cached?.pixelWidth ?? 0
            if cached == nil || cachedW < targetPixelWidth * 0.78 {
                enqueueThumbnailRender(index: index)
            }

            // Border & selection overlay
            if isSelected {
                NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
                NSBezierPath(roundedRect: paperRect, xRadius: 3, yRadius: 3).fill()

                let ring = NSBezierPath(roundedRect: paperRect.insetBy(dx: -1.5, dy: -1.5), xRadius: 5, yRadius: 5)
                ring.lineWidth = 3.0
                NSColor.controlAccentColor.setStroke()
                ring.stroke()
            } else {
                let border = NSBezierPath(roundedRect: paperRect, xRadius: 3, yRadius: 3)
                border.lineWidth = 0.75
                NSColor.separatorColor.setStroke()
                border.stroke()
            }

            // Corner checkmark badge
            drawBadge(selected: isSelected, in: paperRect)

            // Page number pill / label
            let labelRect = NSRect(
                x: itemRect.minX,
                y: itemRect.maxY - labelHeight,
                width: itemRect.width,
                height: labelHeight - 2
            )
            drawPageLabel("Page \(index + 1)", selected: isSelected, in: labelRect)
        }

        // Marquee rectangle overlay
        if let marquee = marqueeRect {
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(rect: marquee).fill()
            let stroke = NSBezierPath(rect: marquee)
            stroke.lineWidth = 1.25
            NSColor.controlAccentColor.setStroke()
            stroke.stroke()
        }
    }

    private func drawBadge(selected: Bool, in paperRect: NSRect) {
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

            NSColor.controlAccentColor.setFill()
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
        } else if paperRect.width >= 90 {
            NSColor.black.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: badgeRect).fill()
            let ring = NSBezierPath(ovalIn: badgeRect.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 1.25
            NSColor.white.withAlphaComponent(0.85).setStroke()
            ring.stroke()
        }
    }

    private func drawPageLabel(_ text: String, selected: Bool, in rect: NSRect) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: selected ? .semibold : .regular)
        let textColor: NSColor = selected ? .white : .secondaryLabelColor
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
            NSColor.controlAccentColor.setFill()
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

    private func enqueueThumbnailRender(index: Int) {
        guard !pendingThumbnailSet.contains(index) else { return }
        pendingThumbnailSet.insert(index)
        pendingThumbnailIndices.append(index)
        scheduleThumbnailPump()
    }

    private func scheduleThumbnailPump() {
        guard !isThumbnailPumpScheduled, !pendingThumbnailIndices.isEmpty else { return }
        isThumbnailPumpScheduled = true
        let scheduledGen = renderGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isThumbnailPumpScheduled = false
            guard self.renderGeneration == scheduledGen,
                  let doc = self.document,
                  !self.pendingThumbnailIndices.isEmpty else {
                self.pendingThumbnailIndices.removeAll()
                self.pendingThumbnailSet.removeAll()
                return
            }

            // Prioritize currently visible thumbnails and drop excessive offscreen queue entries
            let visibleRect = self.enclosingScrollView?.documentVisibleRect ?? self.bounds
            if self.pendingThumbnailIndices.count > 24 {
                let kept = self.pendingThumbnailIndices.filter { idx in
                    idx < self.itemRects.count && self.itemRects[idx].intersects(visibleRect.insetBy(dx: 0, dy: -240))
                }
                if !kept.isEmpty {
                    self.pendingThumbnailIndices = kept
                    self.pendingThumbnailSet = Set(kept)
                }
            }

            let batchSize = 2
            var rendered = 0
            while rendered < batchSize && !self.pendingThumbnailIndices.isEmpty {
                let pickPos = self.pendingThumbnailIndices.firstIndex { idx in
                    idx < self.itemRects.count && self.itemRects[idx].intersects(visibleRect)
                } ?? 0
                let index = self.pendingThumbnailIndices.remove(at: pickPos)
                self.pendingThumbnailSet.remove(index)

                if let page = doc.page(at: index) {
                    let targetPixelWidth = round(self.cardWidth * 2.0)
                    let key = NSNumber(value: index)
                    let cachedW = self.thumbnailCache.object(forKey: key)?.pixelWidth ?? 0
                    if cachedW < targetPixelWidth * 0.78 {
                        let pageSize = self.effectivePageSize(page)
                        let aspect = min(5.0, max(0.2, pageSize.height / max(1, pageSize.width)))
                        let thumbSize = NSSize(width: targetPixelWidth, height: round(targetPixelWidth * aspect))
                        let image = page.thumbnail(of: thumbSize, for: .cropBox)
                        self.thumbnailCache.setObject(
                            CachedThumbnail(image: image, pixelWidth: targetPixelWidth),
                            forKey: key
                        )
                        if index < self.itemRects.count {
                            self.setNeedsDisplay(self.itemRects[index])
                        } else {
                            self.needsDisplay = true
                        }
                        rendered += 1
                    }
                }
            }

            if !self.pendingThumbnailIndices.isEmpty {
                self.scheduleThumbnailPump()
            }
        }
    }
}
