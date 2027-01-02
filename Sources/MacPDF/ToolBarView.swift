import AppKit

// MARK: - Frosted Capsule Container

private final class ToolbarCapsuleView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    override var allowsVibrancy: Bool { false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        guard onHoverChanged != nil else {
            tracking = nil
            return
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
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = GoldenGateTheme.isDark(effectiveAppearance)
            let radius = min(bounds.height * 0.5, GoldenGateTheme.capsuleCornerRadius)
            let outerRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: outerRect, xRadius: radius - 0.5, yRadius: radius - 0.5)

            GoldenGateTheme.capsuleFill.setFill()
            path.fill()

            // Subtle inner specular rim for elevated frosted-glass depth.
            let innerRect = bounds.insetBy(dx: 1.25, dy: 1.25)
            let innerPath = NSBezierPath(
                roundedRect: innerRect,
                xRadius: max(0, radius - 1.25),
                yRadius: max(0, radius - 1.25)
            )
            GoldenGateTheme.capsuleHighlight.withAlphaComponent(isDark ? 0.08 : 0.65).setStroke()
            innerPath.lineWidth = 0.75
            innerPath.stroke()

            GoldenGateTheme.capsuleBorder.setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }
    }
}

// MARK: - Hairline Divider

private final class CapsuleDividerView: NSView {
    private let dividerHeight: CGFloat

    init(height: CGFloat = 16) {
        self.dividerHeight = height
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: height))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 1),
            heightAnchor.constraint(equalToConstant: height)
        ])
    }

    required init?(coder: NSCoder) {
        self.dividerHeight = 16
        super.init(coder: coder)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            GoldenGateTheme.hairline.setFill()
            bounds.fill()
        }
    }
}

// MARK: - Sleek Pill Icon / Label Button

private final class ToolbarPillButton: NSButton {
    var isActiveState: Bool = false {
        didSet {
            if isActiveState != oldValue {
                needsDisplay = true
            }
        }
    }
    var onHoverChanged: ((Bool) -> Void)?

    private var isHovering = false
    private var isPressing = false
    private var tracking: NSTrackingArea?
    private let fixedWidth: CGFloat?
    private let fixedHeight: CGFloat
    private let symbolName: String?
    private let symbolPointSize: CGFloat
    private let fallbackTitle: String?
    private let displayTitle: String?
    private let titleFont: NSFont

    init(
        symbol: String,
        accessibilityDescription: String,
        fallbackTitle: String,
        width: CGFloat = 24,
        height: CGFloat = 24,
        pointSize: CGFloat = 12.0
    ) {
        self.fixedWidth = width
        self.fixedHeight = height
        self.symbolName = symbol
        self.symbolPointSize = pointSize
        self.fallbackTitle = fallbackTitle
        self.displayTitle = nil
        self.titleFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        isBordered = false
        title = ""
        self.setAccessibilityLabel(accessibilityDescription)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height)
        ])
    }

    init(
        label: String,
        minWidth: CGFloat = 30,
        height: CGFloat = 24,
        font: NSFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    ) {
        self.fixedWidth = nil
        self.fixedHeight = height
        self.symbolName = nil
        self.symbolPointSize = 12
        self.fallbackTitle = nil
        self.displayTitle = label
        self.titleFont = font
        super.init(frame: NSRect(x: 0, y: 0, width: minWidth, height: height))
        isBordered = false
        title = label
        translatesAutoresizingMaskIntoConstraints = false
        let measured = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 12
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(minWidth, measured)),
            heightAnchor.constraint(equalToConstant: height)
        ])
    }

    required init?(coder: NSCoder) {
        self.fixedWidth = 25
        self.fixedHeight = 25
        self.symbolName = nil
        self.symbolPointSize = 12.5
        self.fallbackTitle = nil
        self.displayTitle = nil
        self.titleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        if let fixedWidth {
            return NSSize(width: fixedWidth, height: fixedHeight)
        }
        if let displayTitle {
            let measured = ceil((displayTitle as NSString).size(withAttributes: [.font: titleFont]).width) + 12
            return NSSize(width: max(30, measured), height: fixedHeight)
        }
        return super.intrinsicContentSize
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
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onHoverChanged?(false)
        isPressing = true
        needsDisplay = true
        super.mouseDown(with: event)
        isPressing = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let radius = min(bounds.height * 0.5, GoldenGateTheme.buttonCornerRadius)
            let pillRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: radius - 0.5, yRadius: radius - 0.5)

            if isActiveState && isEnabled {
                let fillColor = (isHovering || isPressing) ? GoldenGateTheme.accentHoverFill : GoldenGateTheme.accentSoftFill
                fillColor.setFill()
                pillPath.fill()

                GoldenGateTheme.accentSoftBorder.setStroke()
                pillPath.lineWidth = 0.75
                pillPath.stroke()
            } else if isEnabled && isPressing {
                GoldenGateTheme.pressedFill.setFill()
                pillPath.fill()
            } else if isEnabled && isHovering {
                GoldenGateTheme.hoverFill.setFill()
                pillPath.fill()
            }

            let alpha: CGFloat = isEnabled ? 1.0 : 0.36
            let tint: NSColor
            if isActiveState && isEnabled {
                tint = GoldenGateTheme.accent
            } else if isHovering && isEnabled {
                tint = GoldenGateTheme.labelPrimary
            } else {
                tint = GoldenGateTheme.labelSecondary.withAlphaComponent(alpha)
            }

            if let symbolName {
                let weight: NSFont.Weight = isActiveState ? .semibold : .regular
                let config = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: weight)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
                if let symbolImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel())?
                    .withSymbolConfiguration(config) {
                    let imgSize = symbolImage.size
                    let drawRect = NSRect(
                        x: round((bounds.width - imgSize.width) * 0.5),
                        y: round((bounds.height - imgSize.height) * 0.5),
                        width: imgSize.width,
                        height: imgSize.height
                    )
                    symbolImage.draw(
                        in: drawRect,
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0,
                        respectFlipped: true,
                        hints: nil
                    )
                    return
                }
                if let fallbackTitle {
                    drawCenteredText(fallbackTitle, color: tint)
                }
            } else if let displayTitle {
                drawCenteredText(displayTitle, color: tint)
            }
        }
    }

    private func drawCenteredText(_ text: String, color: NSColor) {
        let font = isActiveState
            ? NSFont.systemFont(ofSize: titleFont.pointSize, weight: .semibold)
            : titleFont
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let origin = NSPoint(
            x: (bounds.width - size.width) * 0.5,
            y: (bounds.height - size.height) * 0.5 - 0.5
        )
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }
}

// MARK: - Self-Harmonized Color Swatch Button

private final class ColorSwatchButton: NSButton {
    var swatchColor: NSColor {
        didSet { needsDisplay = true }
    }
    var isSelectedSwatch: Bool = false {
        didSet {
            if isSelectedSwatch != oldValue {
                needsDisplay = true
            }
        }
    }

    private var isHovering = false
    private var tracking: NSTrackingArea?

    init(color: NSColor, name: String) {
        self.swatchColor = color
        let size = GoldenGateTheme.swatchFrameSize
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        title = ""
        isBordered = false
        toolTip = name
        setAccessibilityLabel(name)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    required init?(coder: NSCoder) {
        self.swatchColor = .black
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        let size = GoldenGateTheme.swatchFrameSize
        return NSSize(width: size, height: size)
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
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = GoldenGateTheme.isDark(effectiveAppearance)
            let alpha: CGFloat = isEnabled ? 1.0 : 0.34
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let maxRadius = min(bounds.width, bounds.height) * 0.5
            let srgb = swatchColor.usingColorSpace(.sRGB) ?? swatchColor

            if isSelectedSwatch && isEnabled {
                // 1. Self-harmonized outer ring (zero system blue!).
                let strokeWidth = GoldenGateTheme.swatchSelectedOuterStroke
                let ringRadius = maxRadius - strokeWidth * 0.5 - 0.35
                let ringRect = NSRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )
                let ringPath = NSBezierPath(ovalIn: ringRect)
                GoldenGateTheme.swatchOuterRingColor(for: srgb, isDark: isDark).setStroke()
                ringPath.lineWidth = strokeWidth
                ringPath.stroke()

                // 2. Clean transparent/surface gap (2pt) separating ring from inner swatch circle.
                let innerRadius = max(3.5, ringRadius - strokeWidth * 0.5 - GoldenGateTheme.swatchSelectedGap)
                let innerRect = NSRect(
                    x: center.x - innerRadius,
                    y: center.y - innerRadius,
                    width: innerRadius * 2,
                    height: innerRadius * 2
                )
                let innerPath = NSBezierPath(ovalIn: innerRect)
                srgb.setFill()
                innerPath.fill()

                // Subtle edge border on White / ultra-dark swatches so the inner fill never dissolves.
                if let border = GoldenGateTheme.swatchEdgeBorderColor(for: srgb, isDark: isDark) {
                    border.setStroke()
                    innerPath.lineWidth = 0.75
                    innerPath.stroke()
                }

                // 3. Subtle top sheen on filled circle for tactile depth.
                drawInnerSheen(in: innerRect, opacity: isDark ? 0.14 : 0.22)
            } else {
                // Unselected swatch circle with subtle hover lift.
                let baseDiameter = GoldenGateTheme.swatchUnselectedDiameter + (isHovering && isEnabled ? 1.5 : 0.0)
                let radius = min(maxRadius - 1.2, baseDiameter * 0.5)
                let circleRect = NSRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                let circle = NSBezierPath(ovalIn: circleRect)
                srgb.withAlphaComponent(alpha).setFill()
                circle.fill()

                if isEnabled {
                    drawInnerSheen(in: circleRect, opacity: isDark ? 0.14 : 0.22)
                }

                if let border = GoldenGateTheme.swatchEdgeBorderColor(for: srgb, isDark: isDark) {
                    border.withAlphaComponent(border.alphaComponent * alpha).setStroke()
                    circle.lineWidth = 0.85
                    circle.stroke()
                }

                if isHovering && isEnabled {
                    let hoverRingRadius = radius + 1.5
                    let hoverRect = NSRect(
                        x: center.x - hoverRingRadius,
                        y: center.y - hoverRingRadius,
                        width: hoverRingRadius * 2,
                        height: hoverRingRadius * 2
                    )
                    let hoverRing = NSBezierPath(ovalIn: hoverRect)
                    GoldenGateTheme.swatchOuterRingColor(for: srgb, isDark: isDark)
                        .withAlphaComponent(0.42)
                        .setStroke()
                    hoverRing.lineWidth = 1.2
                    hoverRing.stroke()
                }
            }
        }
    }

    private func drawInnerSheen(in rect: NSRect, opacity: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: rect).addClip()
        let sheenRect = NSRect(
            x: rect.minX + rect.width * 0.12,
            y: rect.midY - rect.height * 0.05,
            width: rect.width * 0.76,
            height: rect.height * 0.52
        )
        if let gradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(opacity),
            NSColor.white.withAlphaComponent(0.0)
        ]) {
            gradient.draw(in: NSBezierPath(ovalIn: sheenRect), angle: 90)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Circular Rainbow Custom Color Wheel Button

private final class RainbowColorButton: NSButton {
    var activeCustomColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var isPanelVisible: Bool = false {
        didSet { needsDisplay = true }
    }

    private var isHovering = false
    private var tracking: NSTrackingArea?

    private static let wheelImage: NSImage = makeConicWheelImage(pixelSize: 96)

    init() {
        let size = GoldenGateTheme.swatchFrameSize
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        title = ""
        isBordered = false
        toolTip = "Custom Color…"
        setAccessibilityLabel("Custom Color")
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        let size = GoldenGateTheme.swatchFrameSize
        return NSSize(width: size, height: size)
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
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = GoldenGateTheme.isDark(effectiveAppearance)
            let alpha: CGFloat = isEnabled ? 1.0 : 0.34
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let maxRadius = min(bounds.width, bounds.height) * 0.5

            if let custom = activeCustomColor, isEnabled {
                let srgb = custom.usingColorSpace(.sRGB) ?? custom
                // Outer crisp rainbow halo ring + clean 2pt gap + active custom color fill (no center dot).
                let ringWidth: CGFloat = 2.0
                let outerRadius = maxRadius - 0.35
                let outerRect = NSRect(
                    x: center.x - outerRadius,
                    y: center.y - outerRadius,
                    width: outerRadius * 2,
                    height: outerRadius * 2
                )
                let ringInnerRadius = outerRadius - ringWidth
                let ringPath = NSBezierPath(ovalIn: outerRect)
                ringPath.append(NSBezierPath(ovalIn: NSRect(
                    x: center.x - ringInnerRadius,
                    y: center.y - ringInnerRadius,
                    width: ringInnerRadius * 2,
                    height: ringInnerRadius * 2
                )))
                ringPath.windingRule = .evenOdd

                NSGraphicsContext.saveGraphicsState()
                ringPath.addClip()
                Self.wheelImage.draw(in: outerRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                NSGraphicsContext.restoreGraphicsState()

                let innerRadius = max(3.5, ringInnerRadius - GoldenGateTheme.swatchSelectedGap)
                let innerRect = NSRect(
                    x: center.x - innerRadius,
                    y: center.y - innerRadius,
                    width: innerRadius * 2,
                    height: innerRadius * 2
                )
                let innerPath = NSBezierPath(ovalIn: innerRect)
                srgb.setFill()
                innerPath.fill()

                if let border = GoldenGateTheme.swatchEdgeBorderColor(for: srgb, isDark: isDark) {
                    border.setStroke()
                    innerPath.lineWidth = 0.75
                    innerPath.stroke()
                }
            } else {
                let diameter = GoldenGateTheme.swatchUnselectedDiameter + ((isHovering || isPanelVisible) && isEnabled ? 1.5 : 0.0)
                let radius = min(maxRadius - 1.2, diameter * 0.5)
                let wheelRect = NSRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                let wheelPath = NSBezierPath(ovalIn: wheelRect)
                NSGraphicsContext.saveGraphicsState()
                wheelPath.addClip()
                Self.wheelImage.draw(in: wheelRect, from: .zero, operation: .sourceOver, fraction: alpha)
                NSGraphicsContext.restoreGraphicsState()

                GoldenGateTheme.capsuleBorder.withAlphaComponent(isDark ? 0.35 : 0.22).setStroke()
                wheelPath.lineWidth = 0.75
                wheelPath.stroke()

                if isPanelVisible && isEnabled {
                    let haloRadius = radius + 1.6
                    let haloRect = NSRect(
                        x: center.x - haloRadius,
                        y: center.y - haloRadius,
                        width: haloRadius * 2,
                        height: haloRadius * 2
                    )
                    let halo = NSBezierPath(ovalIn: haloRect)
                    GoldenGateTheme.accent.withAlphaComponent(0.75).setStroke()
                    halo.lineWidth = 1.4
                    halo.stroke()
                }
            }
        }
    }

    private static func makeConicWheelImage(pixelSize: Int) -> NSImage {
        let size = pixelSize
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * size)
        let center = Double(size - 1) * 0.5
        let maxR = Double(size) * 0.5

        for y in 0..<size {
            for x in 0..<size {
                let dx = Double(x) - center
                let dy = Double(y) - center
                let dist = sqrt(dx * dx + dy * dy)
                let normR = min(1.0, dist / maxR)
                var angle = atan2(dy, dx) / (2.0 * .pi)
                if angle < 0 { angle += 1.0 }
                // Vibrant Apple-style spectrum with soft bright core.
                let saturation = CGFloat(0.28 + 0.72 * pow(normR, 0.75))
                let brightness = CGFloat(1.0)
                let color = NSColor(
                    calibratedHue: CGFloat(angle),
                    saturation: saturation,
                    brightness: brightness,
                    alpha: 1.0
                ).usingColorSpace(.sRGB) ?? .white

                let offset = y * bytesPerRow + x * 4
                pixels[offset] = UInt8(max(0, min(255, Int(round(color.redComponent * 255)))))
                pixels[offset + 1] = UInt8(max(0, min(255, Int(round(color.greenComponent * 255)))))
                pixels[offset + 2] = UInt8(max(0, min(255, Int(round(color.blueComponent * 255)))))
                pixels[offset + 3] = 255
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: size,
                height: size,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return NSImage(size: NSSize(width: 22, height: 22))
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}

// MARK: - Golden Gate Minimal Slider

private final class GoldenGateSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let trackHeight: CGFloat = 3.5
        let trackRect = NSRect(
            x: rect.minX,
            y: rect.midY - trackHeight * 0.5,
            width: rect.width,
            height: trackHeight
        )
        let trackPath = NSBezierPath(
            roundedRect: trackRect,
            xRadius: trackHeight * 0.5,
            yRadius: trackHeight * 0.5
        )
        GoldenGateTheme.sliderTrack.setFill()
        trackPath.fill()

        guard isEnabled, maxValue > minValue else { return }
        let fraction = max(0, min(1, (doubleValue - minValue) / (maxValue - minValue)))
        let fillWidth = max(trackHeight, trackRect.width * CGFloat(fraction))
        let fillRect = NSRect(
            x: trackRect.minX,
            y: trackRect.minY,
            width: fillWidth,
            height: trackRect.height
        )
        let fillPath = NSBezierPath(
            roundedRect: fillRect,
            xRadius: trackHeight * 0.5,
            yRadius: trackHeight * 0.5
        )
        GoldenGateTheme.accent.setFill()
        fillPath.fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        let diameter: CGFloat = 13.0
        let rect = NSRect(
            x: knobRect.midX - diameter * 0.5,
            y: knobRect.midY - diameter * 0.5,
            width: diameter,
            height: diameter
        )
        let path = NSBezierPath(ovalIn: rect)
        let alpha: CGFloat = isEnabled ? 1.0 : 0.45

        NSGraphicsContext.saveGraphicsState()
        if isEnabled {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowOffset = NSSize(width: 0, height: -0.75)
            shadow.shadowBlurRadius = 2.0
            shadow.set()
        }
        NSColor(srgbRed: 1.0, green: 0.996, blue: 0.990, alpha: alpha).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        GoldenGateTheme.capsuleBorder.withAlphaComponent(isEnabled ? 0.28 : 0.14).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }
}

// MARK: - ToolBarView

final class ToolBarView: NSVisualEffectView {
    var onSidebar: (() -> Void)?
    var onPageOverview: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onFit: (() -> Void)?
    var onToggleToolbar: (() -> Void)?
    var onShortcutHover: ((_ title: String, _ keys: [String], _ anchorView: NSView, _ hovering: Bool) -> Void)?

    var swatchButtonsForTest: [NSView] { swatchButtons }
    var rainbowButtonForTest: NSView { rainbowButton }
    var collapseToolbarButtonForTest: NSButton { collapseToolbarButton }
    var sizeCapsuleForTest: NSView { sizeCapsule }
    var isColorSwatchSelectedForTest: Int? { swatchButtons.firstIndex(where: { $0.isSelectedSwatch }) }
    var swatchFrameCountForTest: Int { swatchButtons.count }

    private let toolState = ToolState.shared
    private var observerId: UUID?
    private var colorPanelCloseObserver: NSObjectProtocol?
    private static weak var activeColorPanelOwner: ToolBarView?

    private var currentSaveStatus: PDFDoc.SaveStatus = .idle
    private var isExtracting = false

    private let navCapsule = ToolbarCapsuleView()
    private let sidebarButton = ToolbarPillButton(
        symbol: "sidebar.left",
        accessibilityDescription: "Toggle Sidebar",
        fallbackTitle: "SB",
        width: 24,
        height: 24,
        pointSize: 12.0
    )
    private let pageOverviewButton = ToolbarPillButton(
        symbol: "square.grid.2x2",
        accessibilityDescription: "Page Grid & Extract",
        fallbackTitle: "Pg",
        width: 24,
        height: 24,
        pointSize: 12.0
    )

    private let toolsCapsule = ToolbarCapsuleView()
    private var toolButtons: [ToolbarPillButton] = []

    private let shapeCapsule = ToolbarCapsuleView()
    private var shapeKindButtons: [ToolbarPillButton] = []
    private let shapeFillDivider = CapsuleDividerView(height: 15)
    private let shapeFillButton = ToolbarPillButton(
        symbol: "drop.fill",
        accessibilityDescription: "Highlight Fill",
        fallbackTitle: "HL",
        width: 24,
        height: 24,
        pointSize: 11.5
    )

    private let colorCapsule = ToolbarCapsuleView()
    private var swatchButtons: [ColorSwatchButton] = []
    private let rainbowButton = RainbowColorButton()

    private let eraserCapsule = ToolbarCapsuleView()
    private var eraserModeButtons: [ToolbarPillButton] = []

    private let sizeCapsule = ToolbarCapsuleView()
    private let sizeIconView = NSImageView()
    private let sizeSlider = NSSlider()
    private let sizeValueLabel = NSTextField(labelWithString: "16 pt")

    private let statusZoomCapsule = ToolbarCapsuleView()
    private let statusStack = NSStackView()
    private let saveDotView = NSView()
    private let saveStatusLabel = NSTextField(labelWithString: "")
    private let statusDivider = CapsuleDividerView(height: 14)
    private let pageLabel = NSTextField(labelWithString: "Page 1 of 1")
    private let zoomDivider = CapsuleDividerView(height: 14)
    private let zoomOutButton = ToolbarPillButton(
        symbol: "minus.magnifyingglass",
        accessibilityDescription: "Zoom Out",
        fallbackTitle: "−",
        width: 22,
        height: 24,
        pointSize: 11.5
    )
    private let zoomInButton = ToolbarPillButton(
        symbol: "plus.magnifyingglass",
        accessibilityDescription: "Zoom In",
        fallbackTitle: "+",
        width: 22,
        height: 24,
        pointSize: 11.5
    )
    private let fitButton = ToolbarPillButton(
        label: "Fit",
        minWidth: 28,
        height: 24,
        font: NSFont.systemFont(ofSize: 11.0, weight: .medium)
    )
    private let collapseDivider = CapsuleDividerView(height: 14)
    private let collapseToolbarButton = ToolbarPillButton(
        symbol: "chevron.up",
        accessibilityDescription: "Hide Toolbar",
        fallbackTitle: "▲",
        width: 20,
        height: 24,
        pointSize: 10.5
    )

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
        if let obs = colorPanelCloseObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if Self.activeColorPanelOwner === self {
            Self.activeColorPanelOwner = nil
            if Thread.isMainThread {
                let panel = NSColorPanel.shared
                panel.setTarget(nil)
                panel.setAction(nil)
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            detachColorPanelIfOwned()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func prepareForCollapse() {
        if Self.activeColorPanelOwner === self && NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
        detachColorPanelIfOwned()
    }

    private func detachColorPanelIfOwned() {
        guard Self.activeColorPanelOwner === self else { return }
        Self.activeColorPanelOwner = nil
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        rainbowButton.isPanelVisible = false
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: GoldenGateTheme.toolbarHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        updateDynamicColors()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            GoldenGateTheme.toolbarGlassTint.setFill()
            bounds.fill()

            let hairlineRect = NSRect(x: 0, y: 0, width: bounds.width, height: 1.0)
            GoldenGateTheme.hairline.setFill()
            hairlineRect.fill()
        }
    }

    // MARK: - Public API (preserved for DocumentWindowController & SelfTest)

    func setPageText(_ text: String) {
        pageLabel.stringValue = text
    }

    func setSaveStatus(_ status: PDFDoc.SaveStatus) {
        currentSaveStatus = status
        refreshStatusDisplay()
    }

    func setExtractInProgress(_ active: Bool) {
        isExtracting = active
        refreshStatusDisplay()
    }

    func setPageOverviewActive(_ active: Bool) {
        pageOverviewButton.isActiveState = active
    }

    func simulateToolSegmentTap(_ tool: Tool) {
        if tool == .select {
            toolState.tool = .select
        } else if tool == toolState.tool {
            toolState.tool = .select
        } else {
            toolState.tool = tool
        }
    }

    func simulateShapeKindTap(_ kind: ShapeKind) {
        toolState.shapeKind = kind
    }

    // MARK: - Setup

    private func setup() {
        material = .titlebar
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay

        let rootStack = NSStackView()
        rootStack.orientation = .horizontal
        rootStack.alignment = .centerY
        rootStack.spacing = 4
        rootStack.edgeInsets = NSEdgeInsets(top: 6, left: 5, bottom: 6, right: 5)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            rootStack.heightAnchor.constraint(equalToConstant: GoldenGateTheme.toolbarHeight)
        ])

        // 1. Navigation Capsule
        sidebarButton.toolTip = nil
        sidebarButton.setAccessibilityHelp("Toggle Sidebar (B or ⌥⌘S)")
        sidebarButton.onHoverChanged = { [weak self, weak sidebarButton] hovering in
            guard let self, let btn = sidebarButton else { return }
            self.onShortcutHover?("Sidebar", ["B", "⌥⌘S"], btn, hovering)
        }
        sidebarButton.target = self
        sidebarButton.action = #selector(sidebarTapped)

        pageOverviewButton.toolTip = nil
        pageOverviewButton.setAccessibilityHelp("Page Grid & Extract Pages (G or ⌥⌘G)")
        pageOverviewButton.onHoverChanged = { [weak self, weak pageOverviewButton] hovering in
            guard let self, let btn = pageOverviewButton else { return }
            self.onShortcutHover?("Page Grid", ["G", "⌥⌘G"], btn, hovering)
        }
        pageOverviewButton.target = self
        pageOverviewButton.action = #selector(pageOverviewTapped)

        embedInCapsule(navCapsule, views: [sidebarButton, pageOverviewButton], spacing: 2, insetX: 4)
        rootStack.addArrangedSubview(navCapsule)

        // 2. Tools Capsule
        for (idx, tool) in Tool.toolbarTools.enumerated() {
            let btn = ToolbarPillButton(
                symbol: tool.symbolName,
                accessibilityDescription: tool.title,
                fallbackTitle: String(tool.title.prefix(2)),
                width: 24,
                height: 24,
                pointSize: 12.0
            )
            btn.tag = idx
            btn.toolTip = nil
            let hintKeys = tool.hoverShortcutKeys
            let hintTitle = tool.title
            btn.setAccessibilityHelp("\(hintTitle) (\(hintKeys.joined(separator: " / "))) — Click again or press Esc for Mouse mode")
            btn.onHoverChanged = { [weak self, weak btn] hovering in
                guard let self, let btn else { return }
                self.onShortcutHover?(hintTitle, hintKeys, btn, hovering)
            }
            btn.target = self
            btn.action = #selector(toolButtonTapped(_:))
            toolButtons.append(btn)
        }
        embedInCapsule(toolsCapsule, views: toolButtons, spacing: 1, insetX: 4)
        rootStack.addArrangedSubview(toolsCapsule)

        // 3. Shape Context Capsule (only visible when Shape tool is active)
        for (idx, kind) in ShapeKind.allCases.enumerated() {
            let btn = ToolbarPillButton(
                symbol: kind.symbolName,
                accessibilityDescription: kind.title,
                fallbackTitle: String(kind.title.prefix(2)),
                width: 24,
                height: 24,
                pointSize: 12.0
            )
            btn.tag = idx
            btn.toolTip = nil
            let kTitle = kind.title
            btn.setAccessibilityHelp(kTitle)
            btn.onHoverChanged = { [weak self, weak btn] hovering in
                guard let self, let btn else { return }
                self.onShortcutHover?(kTitle, [], btn, hovering)
            }
            btn.target = self
            btn.action = #selector(shapeKindButtonTapped(_:))
            shapeKindButtons.append(btn)
        }
        shapeFillButton.toolTip = nil
        shapeFillButton.setAccessibilityHelp("Highlight Fill — tints background without covering text")
        shapeFillButton.onHoverChanged = { [weak self, weak shapeFillButton] hovering in
            guard let self, let btn = shapeFillButton else { return }
            self.onShortcutHover?("Highlight Fill", [], btn, hovering)
        }
        shapeFillButton.target = self
        shapeFillButton.action = #selector(shapeFillToggled)

        var shapeViews: [NSView] = shapeKindButtons
        shapeViews.append(shapeFillDivider)
        shapeViews.append(shapeFillButton)
        embedInCapsule(shapeCapsule, views: shapeViews, spacing: 1.5, insetX: 4)
        shapeCapsule.isHidden = true
        rootStack.addArrangedSubview(shapeCapsule)

        // 4. Color Swatches + Rainbow Custom Wheel Capsule
        var colorViews: [NSView] = []
        for (idx, item) in ToolState.swatches.enumerated() {
            let btn = ColorSwatchButton(color: item.color, name: item.name)
            btn.tag = idx
            btn.target = self
            btn.action = #selector(swatchTapped(_:))
            swatchButtons.append(btn)
            colorViews.append(btn)
        }
        colorViews.append(CapsuleDividerView(height: 15))
        rainbowButton.target = self
        rainbowButton.action = #selector(rainbowColorTapped(_:))
        colorViews.append(rainbowButton)
        embedInCapsule(colorCapsule, views: colorViews, spacing: 1.0, insetX: 5)
        rootStack.addArrangedSubview(colorCapsule)

        // 4b. Eraser Mode Capsule (replaces Color capsule when Eraser is active)
        for mode in EraserMode.allCases {
            let btn = ToolbarPillButton(
                label: mode.title,
                minWidth: 48,
                height: 24,
                font: NSFont.systemFont(ofSize: 11.5, weight: .medium)
            )
            btn.tag = mode.rawValue
            btn.toolTip = mode == .whole
                ? "Whole — Touch any mark, highlight, shape, or note to erase it"
                : "Partial — Erase parts of pen & marker strokes"
            btn.target = self
            btn.action = #selector(eraserModeButtonTapped(_:))
            eraserModeButtons.append(btn)
        }
        embedInCapsule(eraserCapsule, views: eraserModeButtons, spacing: 2, insetX: 5)
        eraserCapsule.isHidden = true
        rootStack.addArrangedSubview(eraserCapsule)

        // 5. Size Capsule
        sizeIconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sizeIconView.widthAnchor.constraint(equalToConstant: 13),
            sizeIconView.heightAnchor.constraint(equalToConstant: 13)
        ])
        sizeIconView.imageScaling = .scaleProportionallyUpOrDown
        sizeIconView.toolTip = nil
        sizeIconView.setAccessibilityHelp("Stroke / Text Size ([ / ])")

        sizeSlider.cell = GoldenGateSliderCell()
        sizeSlider.translatesAutoresizingMaskIntoConstraints = false
        let sliderWidth = sizeSlider.widthAnchor.constraint(equalToConstant: 44)
        sliderWidth.priority = NSLayoutConstraint.Priority(400)
        sliderWidth.isActive = true
        sizeSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeSliderChanged(_:))
        sizeSlider.toolTip = nil
        sizeSlider.setAccessibilityHelp("Adjust Tool Size ([ smaller, ] larger)")

        sizeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        sizeValueLabel.alignment = .right
        sizeValueLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeValueLabel.widthAnchor.constraint(equalToConstant: 29).isActive = true

        sizeCapsule.onHoverChanged = { [weak self, weak sizeCapsule] hovering in
            guard let self, let cap = sizeCapsule else { return }
            self.onShortcutHover?("Size Slider", ["[", "]"], cap, hovering)
        }
        embedInCapsule(sizeCapsule, views: [sizeIconView, sizeSlider, sizeValueLabel], spacing: 3.5, insetX: 5)
        rootStack.addArrangedSubview(sizeCapsule)

        // 6. Flexible Spacer
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rootStack.addArrangedSubview(spacer)

        // 7. Status & Zoom Capsule
        saveDotView.wantsLayer = true
        saveDotView.layer?.cornerRadius = 3.0
        saveDotView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            saveDotView.widthAnchor.constraint(equalToConstant: 6),
            saveDotView.heightAnchor.constraint(equalToConstant: 6)
        ])

        saveStatusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        saveStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        saveStatusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusStack.orientation = .horizontal
        statusStack.alignment = .centerY
        statusStack.spacing = 4
        statusStack.addArrangedSubview(saveDotView)
        statusStack.addArrangedSubview(saveStatusLabel)
        statusStack.isHidden = true
        statusDivider.isHidden = true

        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        pageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        zoomOutButton.toolTip = nil
        zoomOutButton.setAccessibilityHelp("Zoom Out (⌘-)")
        zoomOutButton.onHoverChanged = { [weak self, weak zoomOutButton] hovering in
            guard let self, let btn = zoomOutButton else { return }
            self.onShortcutHover?("Zoom Out", ["⌘-"], btn, hovering)
        }
        zoomOutButton.target = self
        zoomOutButton.action = #selector(zoomOutTapped)

        zoomInButton.toolTip = nil
        zoomInButton.setAccessibilityHelp("Zoom In (⌘=)")
        zoomInButton.onHoverChanged = { [weak self, weak zoomInButton] hovering in
            guard let self, let btn = zoomInButton else { return }
            self.onShortcutHover?("Zoom In", ["⌘="], btn, hovering)
        }
        zoomInButton.target = self
        zoomInButton.action = #selector(zoomInTapped)

        fitButton.toolTip = nil
        fitButton.setAccessibilityHelp("Zoom to Fit (⌘0)")
        fitButton.onHoverChanged = { [weak self, weak fitButton] hovering in
            guard let self, let btn = fitButton else { return }
            self.onShortcutHover?("Zoom Fit", ["⌘0"], btn, hovering)
        }
        fitButton.target = self
        fitButton.action = #selector(fitTapped)

        collapseToolbarButton.toolTip = nil
        collapseToolbarButton.setAccessibilityHelp("Hide Toolbar (⌥⌘T)")
        collapseToolbarButton.onHoverChanged = { [weak self, weak collapseToolbarButton] hovering in
            guard let self, let btn = collapseToolbarButton else { return }
            self.onShortcutHover?("Hide Toolbar", ["⌥⌘T"], btn, hovering)
        }
        collapseToolbarButton.target = self
        collapseToolbarButton.action = #selector(collapseToolbarTapped)

        embedInCapsule(
            statusZoomCapsule,
            views: [statusStack, statusDivider, pageLabel, zoomDivider, zoomOutButton, zoomInButton, fitButton, collapseDivider, collapseToolbarButton],
            spacing: 2.5,
            insetX: 5
        )
        rootStack.addArrangedSubview(statusZoomCapsule)

        colorPanelCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: NSColorPanel.shared,
            queue: .main
        ) { [weak self] _ in
            self?.rainbowButton.isPanelVisible = false
        }

        observerId = toolState.addObserver { [weak self] in
            self?.syncFromState()
        }
        updateDynamicColors()
        refreshStatusDisplay()
        syncFromState()
    }

    private func embedInCapsule(_ capsule: ToolbarCapsuleView, views: [NSView], spacing: CGFloat, insetX: CGFloat) {
        let inner = NSStackView(views: views)
        inner.orientation = .horizontal
        inner.alignment = .centerY
        inner.spacing = spacing
        inner.edgeInsets = NSEdgeInsets(top: 0, left: insetX, bottom: 0, right: insetX)
        inner.translatesAutoresizingMaskIntoConstraints = false
        inner.setContentCompressionResistancePriority(.required, for: .horizontal)
        capsule.addSubview(inner)
        capsule.setContentCompressionResistancePriority(.required, for: .horizontal)
        capsule.setContentHuggingPriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            capsule.heightAnchor.constraint(equalToConstant: GoldenGateTheme.capsuleHeight),
            inner.leadingAnchor.constraint(equalTo: capsule.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: capsule.trailingAnchor),
            inner.topAnchor.constraint(equalTo: capsule.topAnchor),
            inner.bottomAnchor.constraint(equalTo: capsule.bottomAnchor)
        ])
    }

    private func updateDynamicColors() {
        pageLabel.textColor = GoldenGateTheme.labelSecondary
        refreshStatusDisplay()
        updateSizeIcon(for: toolState.tool)
    }

    private func refreshStatusDisplay() {
        if isExtracting {
            saveStatusLabel.stringValue = "Extracting…"
            saveStatusLabel.textColor = GoldenGateTheme.amber
            saveDotView.layer?.backgroundColor = GoldenGateTheme.amber.resolvedCGColor(for: effectiveAppearance)
            statusStack.isHidden = false
            statusDivider.isHidden = false
            return
        }

        switch currentSaveStatus {
        case .idle:
            saveStatusLabel.stringValue = ""
            statusStack.isHidden = true
            statusDivider.isHidden = true
        case .saving:
            saveStatusLabel.stringValue = "Saving…"
            saveStatusLabel.textColor = GoldenGateTheme.amber
            saveDotView.layer?.backgroundColor = GoldenGateTheme.amber.resolvedCGColor(for: effectiveAppearance)
            statusStack.isHidden = false
            statusDivider.isHidden = false
        case .saved:
            saveStatusLabel.stringValue = "Saved"
            saveStatusLabel.textColor = GoldenGateTheme.labelTertiary
            saveDotView.layer?.backgroundColor = GoldenGateTheme.savedDot.resolvedCGColor(for: effectiveAppearance)
            statusStack.isHidden = false
            statusDivider.isHidden = false
        }
    }

    private func updateSizeIcon(for tool: Tool) {
        let symbolName: String
        switch tool {
        case .text:
            symbolName = "textformat.size"
        case .eraser:
            symbolName = "circle.dashed"
        default:
            symbolName = "lineweight"
        }
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        sizeIconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Size")?
            .withSymbolConfiguration(config)
        sizeIconView.contentTintColor = tool.sizeRange != nil
            ? GoldenGateTheme.labelSecondary
            : GoldenGateTheme.labelTertiary.withAlphaComponent(0.55)
    }

    private func syncFromState() {
        let tool = toolState.tool
        for (idx, t) in Tool.toolbarTools.enumerated() where idx < toolButtons.count {
            toolButtons[idx].isActiveState = (t == tool)
        }

        let isShape = (tool == .shape)
        shapeCapsule.isHidden = !isShape
        if isShape {
            for (idx, kind) in ShapeKind.allCases.enumerated() where idx < shapeKindButtons.count {
                shapeKindButtons[idx].isActiveState = (kind == toolState.shapeKind)
            }
            let allowsFill = (toolState.shapeKind != .arrow)
            shapeFillDivider.isHidden = !allowsFill
            shapeFillButton.isHidden = !allowsFill
            shapeFillButton.isActiveState = toolState.shapeHighlightFill
        }

        let isEraser = (tool == .eraser)
        colorCapsule.isHidden = isEraser
        eraserCapsule.isHidden = !isEraser

        if isEraser {
            if Self.activeColorPanelOwner === self && NSColorPanel.shared.isVisible {
                rainbowButton.isPanelVisible = false
            }
            for btn in eraserModeButtons {
                btn.isActiveState = (btn.tag == toolState.eraserMode.rawValue)
            }
        } else {
            let usesColor = tool.usesColor
            let currentColor = toolState.color(for: tool).usingColorSpace(.sRGB) ?? toolState.color(for: tool)

            var matchedSwatch = false
            for btn in swatchButtons {
                btn.isEnabled = usesColor
                if usesColor {
                    let sc = btn.swatchColor.usingColorSpace(.sRGB) ?? btn.swatchColor
                    let match = colorsApproximatelyEqual(sc, currentColor)
                    btn.isSelectedSwatch = match
                    if match { matchedSwatch = true }
                } else {
                    btn.isSelectedSwatch = false
                }
            }

            rainbowButton.isEnabled = usesColor
            rainbowButton.activeCustomColor = (usesColor && !matchedSwatch) ? currentColor : nil
            rainbowButton.isPanelVisible = usesColor && Self.activeColorPanelOwner === self && NSColorPanel.shared.isVisible

            if usesColor && Self.activeColorPanelOwner === self && NSColorPanel.shared.isVisible {
                if !colorsApproximatelyEqual(NSColorPanel.shared.color.usingColorSpace(.sRGB) ?? NSColorPanel.shared.color, currentColor) {
                    NSColorPanel.shared.color = currentColor
                }
            }
        }

        updateSizeIcon(for: tool)
        if let range = tool.sizeRange {
            sizeSlider.isEnabled = true
            let minVal: Double = (tool == .shape && toolState.shapeKind == .arrow) ? 1.5 : Double(range.lowerBound)
            sizeSlider.minValue = minVal
            sizeSlider.maxValue = Double(range.upperBound)
            let sz = max(CGFloat(minVal), toolState.size(for: tool))
            sizeSlider.doubleValue = Double(sz)
            sizeValueLabel.stringValue = "\(Int(round(sz))) pt"
            sizeValueLabel.textColor = GoldenGateTheme.labelSecondary
        } else {
            sizeSlider.isEnabled = false
            sizeSlider.minValue = 1
            sizeSlider.maxValue = 30
            sizeSlider.doubleValue = 1
            sizeValueLabel.stringValue = "—"
            sizeValueLabel.textColor = GoldenGateTheme.labelTertiary.withAlphaComponent(0.6)
        }
        sizeSlider.needsDisplay = true
    }

    private func colorsApproximatelyEqual(_ a: NSColor, _ b: NSColor) -> Bool {
        abs(a.redComponent - b.redComponent) < 0.03 &&
        abs(a.greenComponent - b.greenComponent) < 0.03 &&
        abs(a.blueComponent - b.blueComponent) < 0.03
    }

    // MARK: - Actions

    @objc private func sidebarTapped() { onSidebar?() }
    @objc private func pageOverviewTapped() { onPageOverview?() }
    @objc private func zoomOutTapped() { onZoomOut?() }
    @objc private func zoomInTapped() { onZoomIn?() }
    @objc private func fitTapped() { onFit?() }
    @objc private func collapseToolbarTapped() { onToggleToolbar?() }

    @objc private func toolButtonTapped(_ sender: ToolbarPillButton) {
        let tools = Tool.toolbarTools
        guard sender.tag >= 0 && sender.tag < tools.count else {
            toolState.tool = .select
            return
        }
        let tapped = tools[sender.tag]
        toolState.tool = (tapped == toolState.tool) ? .select : tapped
    }

    @objc private func shapeKindButtonTapped(_ sender: ToolbarPillButton) {
        if let kind = ShapeKind(rawValue: sender.tag) {
            toolState.shapeKind = kind
        }
    }

    @objc private func shapeFillToggled() {
        toolState.shapeHighlightFill = !toolState.shapeHighlightFill
    }

    @objc private func eraserModeButtonTapped(_ sender: ToolbarPillButton) {
        if let mode = EraserMode(rawValue: sender.tag) {
            toolState.eraserMode = mode
        }
    }

    @objc private func swatchTapped(_ sender: ColorSwatchButton) {
        guard toolState.tool.usesColor else { return }
        toolState.setColor(sender.swatchColor, for: toolState.tool)
    }

    @objc private func rainbowColorTapped(_ sender: RainbowColorButton) {
        guard toolState.tool.usesColor else { return }
        let panel = NSColorPanel.shared
        if panel.isVisible && Self.activeColorPanelOwner === self {
            panel.orderOut(nil)
            rainbowButton.isPanelVisible = false
            return
        }
        Self.activeColorPanelOwner = self
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.setTarget(self)
        panel.setAction(#selector(customColorPanelChanged(_:)))
        panel.color = toolState.color(for: toolState.tool)
        panel.orderFront(self)
        rainbowButton.isPanelVisible = true
    }

    @objc private func customColorPanelChanged(_ sender: NSColorPanel) {
        guard Self.activeColorPanelOwner === self, toolState.tool.usesColor else { return }
        toolState.setColor(sender.color, for: toolState.tool)
    }

    @objc private func sizeSliderChanged(_ sender: NSSlider) {
        guard toolState.tool.sizeRange != nil else { return }
        toolState.setSize(CGFloat(sender.doubleValue), for: toolState.tool)
    }
}

// MARK: - Appearance-Aware CGColor Helper

private extension NSColor {
    func resolvedCGColor(for appearance: NSAppearance) -> CGColor {
        var resolved: CGColor = cgColor
        appearance.performAsCurrentDrawingAppearance {
            resolved = self.cgColor
        }
        return resolved
    }
}
