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
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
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
        NSSize(width: 18, height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circleRect = bounds.insetBy(dx: 2, dy: 2)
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
            let ringRect = bounds.insetBy(dx: 0.8, dy: 0.8)
            let ring = NSBezierPath(ovalIn: ringRect)
            NSColor.controlAccentColor.setStroke()
            ring.lineWidth = 2.0
            ring.stroke()
        }
    }
}

final class ToolBarView: NSVisualEffectView {
    var onSidebar: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onFit: (() -> Void)?

    private let toolState = ToolState.shared
    private var observerId: UUID?

    private let sidebarButton = NSButton()
    private let toolSegment = NSSegmentedControl()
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

    private func setup() {
        material = .titlebar
        blendingMode = .withinWindow
        state = .active

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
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

        // 1. Sidebar toggle
        sidebarButton.bezelStyle = .texturedRounded
        sidebarButton.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar")
        if sidebarButton.image == nil {
            sidebarButton.title = "Sidebar"
        }
        sidebarButton.toolTip = "Toggle Sidebar (⌥⌘S)"
        sidebarButton.target = self
        sidebarButton.action = #selector(sidebarTapped)
        stack.addArrangedSubview(sidebarButton)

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
            toolSegment.setWidth(28, forSegment: idx)
            toolSegment.setToolTip("\(tool.title) (⌘\(tool.rawValue)) — Click again or press Esc for Mouse mode", forSegment: idx)
        }
        toolSegment.target = self
        toolSegment.action = #selector(toolSegmentChanged)
        stack.addArrangedSubview(toolSegment)

        // 3. Separator
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep.heightAnchor.constraint(equalToConstant: 24).isActive = true
        stack.addArrangedSubview(sep)

        // 4. 12 Color Swatches
        swatchStack.orientation = .horizontal
        swatchStack.alignment = .centerY
        swatchStack.spacing = 2
        for (idx, item) in ToolState.swatches.enumerated() {
            let btn = ColorSwatchButton(color: item.color, name: item.name)
            btn.tag = idx
            btn.target = self
            btn.action = #selector(swatchTapped(_:))
            swatchButtons.append(btn)
            swatchStack.addArrangedSubview(btn)
        }
        stack.addArrangedSubview(swatchStack)

        // 5. ColorWell
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 28).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 22).isActive = true
        colorWell.toolTip = "Custom Color"
        colorWell.target = self
        colorWell.action = #selector(colorWellChanged(_:))
        stack.addArrangedSubview(colorWell)

        // 5b. Eraser mode toggle (shown instead of color controls when Eraser is active)
        eraserModeSegment.segmentStyle = .texturedRounded
        eraserModeSegment.font = NSFont.systemFont(ofSize: 11)
        eraserModeSegment.setToolTip("Whole — Touch any mark, highlight, or note to erase it", forSegment: 0)
        eraserModeSegment.setToolTip("Partial — Erase parts of pen & marker strokes", forSegment: 1)
        eraserModeSegment.target = self
        eraserModeSegment.action = #selector(eraserModeChanged)
        eraserModeSegment.isHidden = true
        stack.addArrangedSubview(eraserModeSegment)

        // 6. Size Slider
        sizeCaption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        sizeCaption.textColor = .secondaryLabelColor
        stack.addArrangedSubview(sizeCaption)

        sizeSlider.translatesAutoresizingMaskIntoConstraints = false
        let sliderWidth = sizeSlider.widthAnchor.constraint(equalToConstant: 90)
        sliderWidth.priority = .defaultHigh
        sliderWidth.isActive = true
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeSliderChanged(_:))
        stack.addArrangedSubview(sizeSlider)

        sizeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sizeValueLabel.textColor = .secondaryLabelColor
        sizeValueLabel.alignment = .right
        sizeValueLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeValueLabel.widthAnchor.constraint(equalToConstant: 36).isActive = true
        stack.addArrangedSubview(sizeValueLabel)

        // 7. Flexible Spacer
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(spacer)

        // 8. Page label
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(pageLabel)

        // 9. Zoom controls
        zoomOutButton.bezelStyle = .texturedRounded
        zoomOutButton.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Zoom Out")
        if zoomOutButton.image == nil { zoomOutButton.title = "−" }
        zoomOutButton.toolTip = "Zoom Out (⌘-)"
        zoomOutButton.target = self
        zoomOutButton.action = #selector(zoomOutTapped)
        stack.addArrangedSubview(zoomOutButton)

        zoomInButton.bezelStyle = .texturedRounded
        zoomInButton.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Zoom In")
        if zoomInButton.image == nil { zoomInButton.title = "+" }
        zoomInButton.toolTip = "Zoom In (⌘=)"
        zoomInButton.target = self
        zoomInButton.action = #selector(zoomInTapped)
        stack.addArrangedSubview(zoomInButton)

        fitButton.bezelStyle = .texturedRounded
        fitButton.title = "Fit"
        fitButton.font = NSFont.systemFont(ofSize: 12)
        fitButton.toolTip = "Zoom to Fit (⌘0)"
        fitButton.target = self
        fitButton.action = #selector(fitTapped)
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
            sizeSlider.minValue = Double(range.lowerBound)
            sizeSlider.maxValue = Double(range.upperBound)
            let sz = toolState.size(for: tool)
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
