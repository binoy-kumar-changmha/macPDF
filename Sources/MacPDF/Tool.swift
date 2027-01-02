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

    var storageKey: String {
        switch self {
        case .box: return "box"
        case .circle: return "circle"
        case .arrow: return "arrow"
        }
    }

    var symbolName: String {
        switch self {
        case .box: return "rectangle"
        case .circle: return "circle"
        case .arrow: return "arrow.up.right"
        }
    }

    var defaultColor: NSColor {
        switch self {
        case .box:
            return NSColor(srgbRed: 1.0, green: 0.88, blue: 0.15, alpha: 1.0) // Yellow
        case .circle:
            return NSColor(srgbRed: 0.95, green: 0.28, blue: 0.58, alpha: 1.0) // Pink
        case .arrow:
            return NSColor(srgbRed: 1.0, green: 0.55, blue: 0.0, alpha: 1.0) // Orange
        }
    }

    var defaultSize: CGFloat {
        switch self {
        case .box: return 2
        case .circle: return 2
        case .arrow: return 3
        }
    }

    var defaultHighlightFill: Bool {
        switch self {
        case .box: return true
        case .circle: return true
        case .arrow: return false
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
    case lasso

    static let toolbarTools: [Tool] = [
        .highlight, .underline, .strike, .pen, .marker, .text, .shape, .eraser, .lasso
    ]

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
        case .lasso: return "Select Area"
        }
    }

    var shortcutKey: String? {
        switch self {
        case .select: return nil
        default: return "\(rawValue)"
        }
    }

    var singleKeyShortcuts: [String] {
        switch self {
        case .select: return []
        case .highlight: return ["h"]
        case .underline: return ["u"]
        case .strike: return ["k"]
        case .pen: return ["p"]
        case .marker: return ["m"]
        case .text: return ["t"]
        case .shape: return ["s"]
        case .eraser: return ["r", "e"]
        case .lasso: return ["a"]
        }
    }

    var hoverShortcutKeys: [String] {
        switch self {
        case .select: return []
        case .highlight: return ["H", "⌘1"]
        case .underline: return ["U", "⌘2"]
        case .strike: return ["K", "⌘3"]
        case .pen: return ["P", "⌘4"]
        case .marker: return ["M", "⌘5"]
        case .text: return ["T", "⌘6"]
        case .shape: return ["S", "⌘7"]
        case .eraser: return ["R", "E", "⌘8"]
        case .lasso: return ["A", "⌘9"]
        }
    }

    static func tool(forSingleKey key: String) -> Tool? {
        let lower = key.lowercased()
        guard !lower.isEmpty else { return nil }
        return toolbarTools.first { $0.singleKeyShortcuts.contains(lower) }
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
        case .lasso: return "lasso"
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
        case .lasso: return "rectangle.dashed"
        }
    }

    var sizeRange: ClosedRange<CGFloat>? {
        switch self {
        case .select, .highlight, .underline, .strike, .lasso:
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
        case .select, .eraser, .lasso:
            return false
        case .highlight, .underline, .strike, .pen, .marker, .text, .shape:
            return true
        }
    }

    var defaultColor: NSColor {
        switch self {
        case .select, .eraser, .lasso:
            return .clear
        case .highlight, .marker, .shape:
            return NSColor(srgbRed: 1.0, green: 0.88, blue: 0.15, alpha: 1.0)
        case .underline, .strike:
            return NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0)
        case .pen:
            return NSColor(srgbRed: 0.10, green: 0.48, blue: 0.96, alpha: 1.0)
        case .text:
            return NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
        }
    }

    var defaultSize: CGFloat {
        switch self {
        case .select, .highlight, .underline, .strike, .lasso:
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
    private var shapeColors: [ShapeKind: NSColor] = [:]
    private var shapeSizes: [ShapeKind: CGFloat] = [:]
    private var shapeHighlightFills: [ShapeKind: Bool] = [:]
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

    /// Reads/writes the highlight fill setting for the currently active `shapeKind`.
    var shapeHighlightFill: Bool {
        get { highlightFill(forShape: shapeKind) }
        set { setHighlightFill(newValue, forShape: shapeKind) }
    }

    private init() {
        let savedMode = defaults.object(forKey: "eraserMode") as? Int
        self.eraserMode = savedMode.flatMap(EraserMode.init(rawValue:)) ?? .whole

        let savedShape = defaults.object(forKey: "shapeKind") as? Int
        self.shapeKind = savedShape.flatMap(ShapeKind.init(rawValue:)) ?? .box

        for t in Tool.allCases {
            colors[t] = loadColor(forKey: "color.\(t.storageKey)") ?? t.defaultColor
            sizes[t] = loadSize(forKey: "size.\(t.storageKey)") ?? t.defaultSize
        }

        for k in ShapeKind.allCases {
            shapeColors[k] = loadColor(forKey: "color.shape.\(k.storageKey)") ?? k.defaultColor
            shapeSizes[k] = loadSize(forKey: "size.shape.\(k.storageKey)") ?? k.defaultSize
            let fillKey = "fill.shape.\(k.storageKey)"
            if defaults.object(forKey: fillKey) != nil {
                shapeHighlightFills[k] = defaults.bool(forKey: fillKey)
            } else {
                shapeHighlightFills[k] = k.defaultHighlightFill
            }
        }
    }

    // MARK: - Per-Shape Palette API

    func color(forShape kind: ShapeKind) -> NSColor {
        shapeColors[kind] ?? kind.defaultColor
    }

    func setColor(_ color: NSColor, forShape kind: ShapeKind) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        shapeColors[kind] = srgb
        saveColor(srgb, forKey: "color.shape.\(kind.storageKey)")
        notify()
    }

    func size(forShape kind: ShapeKind) -> CGFloat {
        let raw = shapeSizes[kind] ?? kind.defaultSize
        return min(max(raw, 0), 20)
    }

    func setSize(_ size: CGFloat, forShape kind: ShapeKind) {
        let clamped = min(max(size, 0), 20)
        shapeSizes[kind] = clamped
        defaults.set(Double(clamped), forKey: "size.shape.\(kind.storageKey)")
        notify()
    }

    func highlightFill(forShape kind: ShapeKind) -> Bool {
        shapeHighlightFills[kind] ?? kind.defaultHighlightFill
    }

    func setHighlightFill(_ enabled: Bool, forShape kind: ShapeKind) {
        shapeHighlightFills[kind] = enabled
        defaults.set(enabled, forKey: "fill.shape.\(kind.storageKey)")
        notify()
    }

    // MARK: - Tool Color & Size API (routes .shape to active shapeKind)

    func color(for t: Tool) -> NSColor {
        if t == .shape {
            return color(forShape: shapeKind)
        }
        return colors[t] ?? t.defaultColor
    }

    func setColor(_ color: NSColor, for t: Tool) {
        if t == .shape {
            setColor(color, forShape: shapeKind)
            return
        }
        let srgb = color.usingColorSpace(.sRGB) ?? color
        colors[t] = srgb
        saveColor(srgb, forKey: "color.\(t.storageKey)")
        notify()
    }

    func size(for t: Tool) -> CGFloat {
        if t == .shape {
            return size(forShape: shapeKind)
        }
        let raw = sizes[t] ?? t.defaultSize
        if let range = t.sizeRange {
            return min(max(raw, range.lowerBound), range.upperBound)
        }
        return raw
    }

    func setSize(_ size: CGFloat, for t: Tool) {
        if t == .shape {
            setSize(size, forShape: shapeKind)
            return
        }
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

    func stepSize(delta: CGFloat, for tool: Tool) {
        guard let range = tool.sizeRange else { return }
        let minVal: CGFloat = (tool == .shape && shapeKind == .arrow) ? 1.5 : range.lowerBound
        let next = min(max(size(for: tool) + delta, minVal), range.upperBound)
        setSize(next, for: tool)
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

    private func loadColor(forKey key: String) -> NSColor? {
        guard let arr = defaults.array(forKey: key) as? [Double], arr.count == 4 else {
            return nil
        }
        return NSColor(srgbRed: arr[0], green: arr[1], blue: arr[2], alpha: arr[3])
    }

    private func saveColor(_ color: NSColor, forKey key: String) {
        guard let c = color.usingColorSpace(.sRGB) else { return }
        let arr = [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent)]
        defaults.set(arr, forKey: key)
    }

    private func loadSize(forKey key: String) -> CGFloat? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return CGFloat(defaults.double(forKey: key))
    }
}
