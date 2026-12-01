import AppKit

enum EraserMode: Int, CaseIterable {
    case whole = 0
    case partial = 1

    var title: String {
        switch self {
        case .whole: return "Whole"
        case .partial: return "Partial"
        }
    }
}

enum ShapeKind: Int, CaseIterable {
    case box = 0
    case circle = 1
    case arrow = 2

    var title: String {
        switch self {
        case .box: return "Box"
        case .circle: return "Circle"
        case .arrow: return "Curved Arrow"
        }
    }

    var symbolName: String {
        switch self {
        case .box: return "rectangle"
        case .circle: return "circle"
        case .arrow: return "arrow.up.right"
        }
    }
}

enum Tool: Int, CaseIterable {
    case select = 0
    case highlight = 1
    case underline
    case strike
    case pen
    case marker
    case text
    case shape
    case eraser

    static let toolbarTools: [Tool] = [.highlight, .underline, .strike, .pen, .marker, .text, .shape, .eraser]

    var title: String {
        switch self {
        case .select: return "Mouse"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strike: return "Strikethrough"
        case .pen: return "Pen"
        case .marker: return "Marker"
        case .text: return "Text"
        case .shape: return "Shape"
        case .eraser: return "Eraser"
        }
    }

    var shortcutKey: String? {
        switch self {
        case .select: return nil
        default: return "\(rawValue)"
        }
    }

    var storageKey: String {
        switch self {
        case .select: return "select"
        case .highlight: return "highlight"
        case .underline: return "underline"
        case .strike: return "strike"
        case .pen: return "pen"
        case .marker: return "marker"
        case .text: return "text"
        case .shape: return "shape"
        case .eraser: return "eraser"
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .pen: return "pencil.tip"
        case .marker: return "paintbrush.pointed"
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .eraser: return "eraser"
        }
    }

    var sizeRange: ClosedRange<CGFloat>? {
        switch self {
        case .select, .highlight, .underline, .strike:
            return nil
        case .pen:
            return 1...30
        case .marker:
            return 4...40
        case .eraser:
            return 4...60
        case .text:
            return 8...72
        case .shape:
            return 0...20
        }
    }

    var usesColor: Bool {
        switch self {
        case .select, .eraser:
            return false
        case .highlight, .underline, .strike, .pen, .marker, .text, .shape:
            return true
        }
    }

    var defaultColor: NSColor {
        switch self {
        case .select, .eraser:
            return .clear
        case .highlight, .marker, .shape:
            return .systemYellow
        case .underline, .strike:
            return .systemRed
        case .pen:
            return .systemBlue
        case .text:
            return .black
        }
    }

    var defaultSize: CGFloat {
        switch self {
        case .select, .highlight, .underline, .strike:
            return 0
        case .pen:
            return 3
        case .marker:
            return 16
        case .text:
            return 16
        case .shape:
            return 2
        case .eraser:
            return 16
        }
    }
}

final class ToolState {
    static let shared = ToolState()

    static let swatches: [(name: String, color: NSColor)] = [
        ("Yellow", NSColor(srgbRed: 1.0, green: 0.88, blue: 0.15, alpha: 1.0)),
        ("Orange", NSColor(srgbRed: 1.0, green: 0.55, blue: 0.0, alpha: 1.0)),
        ("Red", NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0)),
        ("Pink", NSColor(srgbRed: 0.95, green: 0.28, blue: 0.58, alpha: 1.0)),
        ("Purple", NSColor(srgbRed: 0.62, green: 0.28, blue: 0.85, alpha: 1.0)),
        ("Blue", NSColor(srgbRed: 0.10, green: 0.48, blue: 0.96, alpha: 1.0)),
        ("Cyan", NSColor(srgbRed: 0.12, green: 0.72, blue: 0.88, alpha: 1.0)),
        ("Green", NSColor(srgbRed: 0.18, green: 0.72, blue: 0.30, alpha: 1.0)),
        ("Brown", NSColor(srgbRed: 0.55, green: 0.35, blue: 0.20, alpha: 1.0)),
        ("Black", NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)),
        ("Gray", NSColor(srgbRed: 0.52, green: 0.52, blue: 0.55, alpha: 1.0)),
        ("White", NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
    ]

    private let defaults = UserDefaults.standard
    private var colors: [Tool: NSColor] = [:]
    private var sizes: [Tool: CGFloat] = [:]
    private var observerTokens: [(id: UUID, handler: () -> Void)] = []

    var tool: Tool = .select {
        didSet {
            if tool != oldValue {
                notify()
            }
        }
    }

    var eraserMode: EraserMode {
        didSet {
            if eraserMode != oldValue {
                defaults.set(eraserMode.rawValue, forKey: "eraserMode")
                notify()
            }
        }
    }

    var shapeKind: ShapeKind {
        didSet {
            if shapeKind != oldValue {
                defaults.set(shapeKind.rawValue, forKey: "shapeKind")
                notify()
            }
        }
    }

    var shapeHighlightFill: Bool {
        didSet {
            if shapeHighlightFill != oldValue {
                defaults.set(shapeHighlightFill, forKey: "shapeHighlightFill")
                notify()
            }
        }
    }

    private init() {
        let savedMode = defaults.object(forKey: "eraserMode") as? Int
        self.eraserMode = savedMode.flatMap(EraserMode.init(rawValue:)) ?? .whole

        let savedShape = defaults.object(forKey: "shapeKind") as? Int
        self.shapeKind = savedShape.flatMap(ShapeKind.init(rawValue:)) ?? .box

        if defaults.object(forKey: "shapeHighlightFill") != nil {
            self.shapeHighlightFill = defaults.bool(forKey: "shapeHighlightFill")
        } else {
            self.shapeHighlightFill = true
        }

        for t in Tool.allCases {
            colors[t] = loadColor(for: t) ?? t.defaultColor
            sizes[t] = loadSize(for: t) ?? t.defaultSize
        }
    }

    func color(for t: Tool) -> NSColor {
        colors[t] ?? t.defaultColor
    }

    func setColor(_ color: NSColor, for t: Tool) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        colors[t] = srgb
        saveColor(srgb, for: t)
        notify()
    }

    func size(for t: Tool) -> CGFloat {
        let raw = sizes[t] ?? t.defaultSize
        if let range = t.sizeRange {
            return min(max(raw, range.lowerBound), range.upperBound)
        }
        return raw
    }

    func setSize(_ size: CGFloat, for t: Tool) {
        let clamped: CGFloat
        if let range = t.sizeRange {
            clamped = min(max(size, range.lowerBound), range.upperBound)
        } else {
            clamped = size
        }
        sizes[t] = clamped
        defaults.set(Double(clamped), forKey: "size.\(t.storageKey)")
        notify()
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        observerTokens.append((id: id, handler: handler))
        return id
    }

    func removeObserver(_ id: UUID) {
        observerTokens.removeAll { $0.id == id }
    }

    private func notify() {
        for entry in observerTokens {
            entry.handler()
        }
    }

    private func loadColor(for t: Tool) -> NSColor? {
        guard let arr = defaults.array(forKey: "color.\(t.storageKey)") as? [Double], arr.count == 4 else {
            return nil
        }
        return NSColor(srgbRed: arr[0], green: arr[1], blue: arr[2], alpha: arr[3])
    }

    private func saveColor(_ color: NSColor, for t: Tool) {
        guard let c = color.usingColorSpace(.sRGB) else { return }
        let arr = [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent)]
        defaults.set(arr, forKey: "color.\(t.storageKey)")
    }

    private func loadSize(for t: Tool) -> CGFloat? {
        let key = "size.\(t.storageKey)"
        guard defaults.object(forKey: key) != nil else { return nil }
        return CGFloat(defaults.double(forKey: key))
    }
}
