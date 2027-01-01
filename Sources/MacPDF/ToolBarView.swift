import AppKit

private final class ColorSwatchButton: NSButton {
    var swatchColor: NSColor {
        didSet { needsDisplay = true }
    }
    var isSelectedSwatch: Bool = false {
        didSet { needsDisplay = true }
    }

    init(color: NSColor, name: String) {
        self.swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        title = ""
        isBordered = false
        toolTip = name
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        self.swatchColor = .black
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 16, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circleRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let circle = NSBezierPath(ovalIn: circleRect)
        let alpha: CGFloat = isEnabled ? 1.0 : 0.35
        swatchColor.withAlphaComponent(alpha).setFill()
        circle.fill()

        let srgb = swatchColor.usingColorSpace(.sRGB) ?? swatchColor
        if srgb.redComponent > 0.9 && srgb.greenComponent > 0.9 && srgb.blueComponent > 0.9 {
            NSColor.gray.withAlphaComponent(0.55 * alpha).setStroke()
            circle.lineWidth = 1.0
            circle.stroke()
        }

        if isSelectedSwatch && isEnabled {
            let ringRect = bounds.insetBy(dx: 0.7, dy: 0.7)
            let ring = NSBezierPath(ovalIn: ringRect)
            NSColor.controlAccentColor.setStroke()
            ring.lineWidth = 1.8
            ring.stroke()
        }
    }
}

final class ToolBarView: NSVisualEffectView {
    var onSidebar: (() -> Void)?
    var onPageOverview: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onFit: (() -> Void)?

    private let toolState = ToolState.shared
    private var observerId: UUID?

    private let sidebarButton = NSButton()
    private let pageOverviewButton = NSButton()
    private let toolSegment = NSSegmentedControl()

    private let shapeControlsStack = NSStackView()
    private let shapeKindSegment = NSSegmentedControl()
    private let shapeFillButton = NSButton()

    private let swatchStack = NSStackView()
    private var swatchButtons: [ColorSwatchButton] = []
    private let colorWell = NSColorWell()
    private let eraserModeSegment = NSSegmentedControl(
        labels: EraserMode.allCases.map(\.title),
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let sizeCaption = NSTextField(labelWithString: "Size")
    private let sizeSlider = NSSlider()
    private let sizeValueLabel = NSTextField(labelWithString: "16 pt")
    private let saveStatusLabel = NSTextField(labelWithString: "")
    private let pageLabel = NSTextField(labelWithString: "Page 1 of 1")
    private let zoomOutButton = NSButton()
    private let zoomInButton = NSButton()
    private let fitButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        if let id = observerId {
            toolState.removeObserver(id)
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 44)
    }

    func setPageText(_ text: String) {
        pageLabel.stringValue = text
    }

    func setSaveStatus(_ status: PDFDoc.SaveStatus) {
        switch status {
        case .idle:
            saveStatusLabel.stringValue = ""
            saveStatusLabel.isHidden = true
        case .saving:
            saveStatusLabel.stringValue = "Saving…"
            saveStatusLabel.textColor = .secondaryLabelColor
            saveStatusLabel.isHidden = false
        case .saved:
            saveStatusLabel.stringValue = "Saved"
            saveStatusLabel.textColor = .tertiaryLabelColor
            saveStatusLabel.isHidden = false
        }
    }

    func setPageOverviewActive(_ active: Bool) {
        pageOverviewButton.state = active ? .on : .off
        pageOverviewButton.contentTintColor = active ? .controlAccentColor : nil
    }

    private func setup() {
        material = .titlebar
        blendingMode = .withinWindow
        state = .active

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 44)
        ])

        // 1. Sidebar toggle & Page Grid Overview toggle
        sidebarButton.bezelStyle = .texturedRounded
        sidebarButton.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar")
        if sidebarButton.image == nil {
            sidebarButton.title = "Sidebar"
        }
        sidebarButton.toolTip = "Toggle Sidebar (⌥⌘S)"
        sidebarButton.target = self
        sidebarButton.action = #selector(sidebarTapped)
        stack.addArrangedSubview(sidebarButton)

        pageOverviewButton.bezelStyle = .texturedRounded
        pageOverviewButton.setButtonType(.toggle)
        pageOverviewButton.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Page Grid & Extract")
        if pageOverviewButton.image == nil {
            pageOverviewButton.title = "Pages"
        }
        pageOverviewButton.toolTip = "Page Grid & Extract Pages (⌥⌘G)"
        pageOverviewButton.target = self
        pageOverviewButton.action = #selector(pageOverviewTapped)
        stack.addArrangedSubview(pageOverviewButton)

        // 2. Segmented annotation tools (Mouse mode is default when none selected)
        let tools = Tool.toolbarTools
        toolSegment.segmentStyle = .texturedRounded
        toolSegment.trackingMode = .selectAny
        toolSegment.segmentCount = tools.count
        for (idx, tool) in tools.enumerated() {
            if let img = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title) {
                toolSegment.setImage(img, forSegment: idx)
            } else {
                toolSegment.setLabel(tool.title, forSegment: idx)
            }
            toolSegment.setWidth(25, forSegment: idx)
            toolSegment.setToolTip("\(tool.title) (⌘\(tool.rawValue)) — Click again or press Esc for Mouse mode", forSegment: idx)
        }
        toolSegment.target = self
        toolSegment.action = #selector(toolSegmentChanged)
        toolSegment.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(toolSegment)

        // 3. Separator
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep.heightAnchor.constraint(equalToConstant: 24).isActive = true
        stack.addArrangedSubview(sep)

        // 3b. Shape controls (visible only when Shape is active)
        shapeControlsStack.orientation = .horizontal
        shapeControlsStack.alignment = .centerY
        shapeControlsStack.spacing = 4

        shapeKindSegment.segmentStyle = .texturedRounded
        shapeKindSegment.trackingMode = .selectOne
        shapeKindSegment.segmentCount = ShapeKind.allCases.count
        for (idx, kind) in ShapeKind.allCases.enumerated() {
            if let img = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: kind.title) {
                shapeKindSegment.setImage(img, forSegment: idx)
            } else {
                shapeKindSegment.setLabel(kind.title, forSegment: idx)
            }
            shapeKindSegment.setWidth(25, forSegment: idx)
            shapeKindSegment.setToolTip(kind.title, forSegment: idx)
        }
        shapeKindSegment.target = self
        shapeKindSegment.action = #selector(shapeKindChanged)
        shapeControlsStack.addArrangedSubview(shapeKindSegment)

        shapeFillButton.bezelStyle = .texturedRounded
        shapeFillButton.setButtonType(.pushOnPushOff)
        shapeFillButton.image = NSImage(systemSymbolName: "drop.fill", accessibilityDescription: "Highlight Fill")
        if shapeFillButton.image == nil {
            shapeFillButton.title = "HL"
        }
        shapeFillButton.toolTip = "Highlight Fill — tints background without covering text"
        shapeFillButton.target = self
        shapeFillButton.action = #selector(shapeFillToggled)
        shapeControlsStack.addArrangedSubview(shapeFillButton)
        shapeControlsStack.isHidden = true
        shapeControlsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(shapeControlsStack)

        // 4. 12 Color Swatches
        swatchStack.orientation = .horizontal
        swatchStack.alignment = .centerY
        swatchStack.spacing = 1.5
        for (idx, item) in ToolState.swatches.enumerated() {
            let btn = ColorSwatchButton(color: item.color, name: item.name)
            btn.tag = idx
            btn.target = self
            btn.action = #selector(swatchTapped(_:))
            swatchButtons.append(btn)
            swatchStack.addArrangedSubview(btn)
        }
        swatchStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(swatchStack)

        // 5. ColorWell
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 26).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 22).isActive = true
        colorWell.toolTip = "Custom Color"
        colorWell.target = self
        colorWell.action = #selector(colorWellChanged(_:))
        stack.addArrangedSubview(colorWell)

        // 5b. Eraser mode toggle (shown instead of color controls when Eraser is active)
        eraserModeSegment.segmentStyle = .texturedRounded
        eraserModeSegment.font = NSFont.systemFont(ofSize: 11)
        eraserModeSegment.setToolTip("Whole — Touch any mark, highlight, shape, or note to erase it", forSegment: 0)
        eraserModeSegment.setToolTip("Partial — Erase parts of pen & marker strokes", forSegment: 1)
        eraserModeSegment.target = self
        eraserModeSegment.action = #selector(eraserModeChanged)
        eraserModeSegment.isHidden = true
        stack.addArrangedSubview(eraserModeSegment)

        // 6. Size Slider
        sizeCaption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        sizeCaption.textColor = .secondaryLabelColor
        sizeCaption.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(sizeCaption)

        sizeSlider.translatesAutoresizingMaskIntoConstraints = false
        let sliderWidth = sizeSlider.widthAnchor.constraint(equalToConstant: 68)
        sliderWidth.priority = NSLayoutConstraint.Priority(400)
        sliderWidth.isActive = true
        sizeSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeSliderChanged(_:))
        stack.addArrangedSubview(sizeSlider)

        sizeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sizeValueLabel.textColor = .secondaryLabelColor
        sizeValueLabel.alignment = .right
        sizeValueLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeValueLabel.widthAnchor.constraint(equalToConstant: 34).isActive = true
        stack.addArrangedSubview(sizeValueLabel)

        // 7. Flexible Spacer
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(spacer)

        // 7b. Autosave status pill
        saveStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        saveStatusLabel.textColor = .tertiaryLabelColor
        saveStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        saveStatusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        saveStatusLabel.isHidden = true
        stack.addArrangedSubview(saveStatusLabel)

        // 8. Page label
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        pageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(pageLabel)

        // 9. Zoom controls
        zoomOutButton.bezelStyle = .texturedRounded
        zoomOutButton.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Zoom Out")
        if zoomOutButton.image == nil { zoomOutButton.title = "−" }
        zoomOutButton.toolTip = "Zoom Out (⌘-)"
        zoomOutButton.target = self
        zoomOutButton.action = #selector(zoomOutTapped)
        zoomOutButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(zoomOutButton)

        zoomInButton.bezelStyle = .texturedRounded
        zoomInButton.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Zoom In")
        if zoomInButton.image == nil { zoomInButton.title = "+" }
        zoomInButton.toolTip = "Zoom In (⌘=)"
        zoomInButton.target = self
        zoomInButton.action = #selector(zoomInTapped)
        zoomInButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(zoomInButton)

        fitButton.bezelStyle = .texturedRounded
        fitButton.title = "Fit"
        fitButton.font = NSFont.systemFont(ofSize: 12)
        fitButton.toolTip = "Zoom to Fit (⌘0)"
        fitButton.target = self
        fitButton.action = #selector(fitTapped)
        fitButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(fitButton)

        observerId = toolState.addObserver { [weak self] in
            self?.syncFromState()
        }
        syncFromState()
    }

    private func syncFromState() {
        let tool = toolState.tool
        for (idx, t) in Tool.toolbarTools.enumerated() {
            toolSegment.setSelected(t == tool, forSegment: idx)
        }

        let isShape = (tool == .shape)
        shapeControlsStack.isHidden = !isShape
        if isShape {
            shapeKindSegment.selectedSegment = toolState.shapeKind.rawValue
            let allowsFill = (toolState.shapeKind != .arrow)
            shapeFillButton.isHidden = !allowsFill
            shapeFillButton.state = toolState.shapeHighlightFill ? .on : .off
        }

        let isEraser = (tool == .eraser)
        swatchStack.isHidden = isEraser
        colorWell.isHidden = isEraser
        eraserModeSegment.isHidden = !isEraser

        if isEraser {
            if colorWell.isActive {
                colorWell.deactivate()
            }
            eraserModeSegment.selectedSegment = toolState.eraserMode.rawValue
        } else {
            let usesColor = tool.usesColor
            let currentColor = toolState.color(for: tool).usingColorSpace(.sRGB) ?? toolState.color(for: tool)
            colorWell.isEnabled = usesColor
            if usesColor {
                colorWell.color = currentColor
            } else if colorWell.isActive {
                colorWell.deactivate()
            }

            for btn in swatchButtons {
                btn.isEnabled = usesColor
                if usesColor {
                    let sc = btn.swatchColor.usingColorSpace(.sRGB) ?? btn.swatchColor
                    btn.isSelectedSwatch = colorsApproximatelyEqual(sc, currentColor)
                } else {
                    btn.isSelectedSwatch = false
                }
            }
        }

        if let range = tool.sizeRange {
            sizeSlider.isEnabled = true
            let minVal: Double = (tool == .shape && toolState.shapeKind == .arrow) ? 1.5 : Double(range.lowerBound)
            sizeSlider.minValue = minVal
            sizeSlider.maxValue = Double(range.upperBound)
            let sz = max(CGFloat(minVal), toolState.size(for: tool))
            sizeSlider.doubleValue = Double(sz)
            sizeValueLabel.stringValue = "\(Int(round(sz))) pt"
            sizeCaption.textColor = .secondaryLabelColor
            sizeValueLabel.textColor = .secondaryLabelColor
        } else {
            sizeSlider.isEnabled = false
            sizeSlider.minValue = 1
            sizeSlider.maxValue = 30
            sizeSlider.doubleValue = 1
            sizeValueLabel.stringValue = "—"
            sizeCaption.textColor = .tertiaryLabelColor
            sizeValueLabel.textColor = .tertiaryLabelColor
        }
    }

    private func colorsApproximatelyEqual(_ a: NSColor, _ b: NSColor) -> Bool {
        abs(a.redComponent - b.redComponent) < 0.03 &&
        abs(a.greenComponent - b.greenComponent) < 0.03 &&
        abs(a.blueComponent - b.blueComponent) < 0.03
    }

    @objc private func sidebarTapped() { onSidebar?() }
    @objc private func pageOverviewTapped() { onPageOverview?() }
    @objc private func zoomOutTapped() { onZoomOut?() }
    @objc private func zoomInTapped() { onZoomIn?() }
    @objc private func fitTapped() { onFit?() }

    @objc private func toolSegmentChanged() {
        let idx = toolSegment.selectedSegment
        let tools = Tool.toolbarTools
        if idx >= 0 && idx < tools.count {
            let tapped = tools[idx]
            if tapped == toolState.tool {
                toolState.tool = .select
            } else {
                toolState.tool = tapped
            }
        } else {
            toolState.tool = .select
        }
    }

    @objc private func shapeKindChanged() {
        if let kind = ShapeKind(rawValue: shapeKindSegment.selectedSegment) {
            toolState.shapeKind = kind
        }
    }

    @objc private func shapeFillToggled() {
        toolState.shapeHighlightFill = (shapeFillButton.state == .on)
    }

    @objc private func eraserModeChanged() {
        if let mode = EraserMode(rawValue: eraserModeSegment.selectedSegment) {
            toolState.eraserMode = mode
        }
    }

    func simulateToolSegmentTap(_ tool: Tool) {
        if let idx = Tool.toolbarTools.firstIndex(of: tool) {
            toolSegment.selectedSegment = idx
            toolSegmentChanged()
        } else if tool == .select {
            toolState.tool = .select
        }
    }

    func simulateShapeKindTap(_ kind: ShapeKind) {
        toolState.shapeKind = kind
    }

    @objc private func swatchTapped(_ sender: ColorSwatchButton) {
        guard toolState.tool.usesColor else { return }
        toolState.setColor(sender.swatchColor, for: toolState.tool)
    }

    @objc private func colorWellChanged(_ sender: NSColorWell) {
        guard toolState.tool.usesColor else { return }
        toolState.setColor(sender.color, for: toolState.tool)
    }

    @objc private func sizeSliderChanged(_ sender: NSSlider) {
        guard toolState.tool.sizeRange != nil else { return }
        toolState.setSize(CGFloat(sender.doubleValue), for: toolState.tool)
    }
}
