import AppKit
import PDFKit

enum AnnotationFactory {
    static let opacityKey = PDFAnnotationKey(rawValue: "CA")

    static let erasableTypes: Set<String> = [
        "Ink",
        "Highlight",
        "Underline",
        "StrikeOut",
        "FreeText",
        "Text",
        "Square",
        "Circle"
    ]

    static let areaSelectableTypes: Set<String> = [
        "Ink",
        "FreeText",
        "Square",
        "Circle"
    ]

    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let c = color.usingColorSpace(.sRGB) ?? color
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }

    static let freeTextInsetX: CGFloat = 4.0
    static let freeTextInsetY: CGFloat = 2.0
    static let freeTextMaxWidth: CGFloat = 400.0

    static func highlightOpacity(for color: NSColor) -> CGFloat {
        let l = relativeLuminance(color)
        if l >= 0.65 { return 0.58 }
        if l >= 0.42 { return 0.46 }
        if l >= 0.22 { return 0.38 }
        return 0.30
    }

    static func markerOpacity(for color: NSColor) -> CGFloat {
        let l = relativeLuminance(color)
        if l >= 0.65 { return 0.50 }
        if l >= 0.42 { return 0.42 }
        if l >= 0.22 { return 0.34 }
        return 0.26
    }

    static func shapeHighlightOpacity(for color: NSColor) -> CGFloat {
        let l = relativeLuminance(color)
        if l >= 0.65 { return 0.54 }
        if l >= 0.42 { return 0.42 }
        if l >= 0.22 { return 0.34 }
        return 0.26
    }

    static func freeTextFont(size: CGFloat) -> NSFont {
        NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
    }

    static func isAreaSelectable(_ annotation: PDFAnnotation) -> Bool {
        guard let t = annotation.type else { return false }
        return areaSelectableTypes.contains(t)
    }

    /// Moves an annotation cleanly by `delta` in page space while keeping `/InkList` and `paths` synchronized
    /// and clearing stale `/AP` streams so PDFKit regenerates crisp vector appearances everywhere.
    static func moveAnnotation(_ annotation: PDFAnnotation, by delta: CGPoint) {
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        if annotation.type == "Ink", let existingPaths = annotation.paths, !existingPaths.isEmpty {
            let copied = existingPaths.compactMap { $0.copy() as? NSBezierPath }
            for old in existingPaths {
                annotation.remove(old)
            }
            annotation.bounds = annotation.bounds.offsetBy(dx: delta.x, dy: delta.y)
            for path in copied {
                annotation.add(path)
            }
        } else {
            annotation.bounds = annotation.bounds.offsetBy(dx: delta.x, dy: delta.y)
        }
    }

    static func intersects(_ annotation: PDFAnnotation, rect: CGRect) -> Bool {
        guard annotation.bounds.intersects(rect) else { return false }
        if annotation.type == "Ink", let paths = annotation.paths, !paths.isEmpty {
            let origin = annotation.bounds.origin
            let pad = max(2.0, (annotation.border?.lineWidth ?? 1.0) * 0.5)
            let expanded = rect.insetBy(dx: -pad, dy: -pad)
            for path in paths {
                let pts = extractPoints(from: path).map {
                    CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
                }
                for pt in pts where expanded.contains(pt) {
                    return true
                }
                if pts.count >= 2 {
                    for i in 0..<(pts.count - 1) {
                        if segmentIntersectsRect(a: pts[i], b: pts[i + 1], rect: expanded) {
                            return true
                        }
                    }
                }
            }
            return false
        }
        return true
    }

    private static func segmentIntersectsRect(a: CGPoint, b: CGPoint, rect: CGRect) -> Bool {
        // Exact Liang-Barsky parametric clipping against axis-aligned rect
        let dx = b.x - a.x
        let dy = b.y - a.y
        var t0: CGFloat = 0.0
        var t1: CGFloat = 1.0

        let checks: [(p: CGFloat, q: CGFloat)] = [
            (-dx, a.x - rect.minX),
            ( dx, rect.maxX - a.x),
            (-dy, a.y - rect.minY),
            ( dy, rect.maxY - a.y)
        ]

        for (p, q) in checks {
            if p == 0 {
                if q < 0 { return false }
            } else {
                let r = q / p
                if p < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }

    static func smoothInkPoints(_ raw: [CGPoint]) -> [CGPoint] {
        guard !raw.isEmpty else { return [] }
        if raw.count == 1 {
            return [raw[0], CGPoint(x: raw[0].x + 0.1, y: raw[0].y + 0.1)]
        }

        // 1. Trim tiny mouse-lift hook at end if it reverses direction
        var pts = raw
        if pts.count >= 3 {
            let a = pts[pts.count - 3]
            let b = pts[pts.count - 2]
            let c = pts[pts.count - 1]
            let v1 = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let segLen = hypot(v2.x, v2.y)
            if segLen < 2.0 && (v1.x * v2.x + v1.y * v2.y) < 0 {
                pts.removeLast()
            }
        }

        // 2. Filter micro-jitter while preserving first & final point
        var filtered: [CGPoint] = [pts[0]]
        for i in 1..<pts.count {
            let pt = pts[i]
            let last = filtered[filtered.count - 1]
            if hypot(pt.x - last.x, pt.y - last.y) >= 1.2 || i == pts.count - 1 {
                if i == pts.count - 1 && hypot(pt.x - last.x, pt.y - last.y) < 0.25 && filtered.count >= 2 {
                    filtered[filtered.count - 1] = pt
                } else {
                    filtered.append(pt)
                }
            }
        }

        if filtered.count < 3 {
            if filtered.count == 1 {
                return [filtered[0], CGPoint(x: filtered[0].x + 0.1, y: filtered[0].y + 0.1)]
            }
            return filtered
        }

        // 3. Quadratic midpoint Bézier smoothing sampled ~every 1.2 pt
        var smooth: [CGPoint] = [filtered[0]]
        for i in 1..<(filtered.count - 1) {
            let p0 = (i == 1)
                ? filtered[0]
                : CGPoint(x: (filtered[i - 1].x + filtered[i].x) * 0.5, y: (filtered[i - 1].y + filtered[i].y) * 0.5)
            let ctrl = filtered[i]
            let p2 = (i == filtered.count - 2)
                ? filtered[filtered.count - 1]
                : CGPoint(x: (filtered[i].x + filtered[i + 1].x) * 0.5, y: (filtered[i].y + filtered[i + 1].y) * 0.5)

            let approxLen = hypot(ctrl.x - p0.x, ctrl.y - p0.y) + hypot(p2.x - ctrl.x, p2.y - ctrl.y)
            let steps = max(2, min(16, Int(ceil(approxLen / 1.2))))
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                let mt = 1.0 - t
                let x = mt * mt * p0.x + 2.0 * mt * t * ctrl.x + t * t * p2.x
                let y = mt * mt * p0.y + 2.0 * mt * t * ctrl.y + t * t * p2.y
                smooth.append(CGPoint(x: x, y: y))
            }
        }
        return smooth
    }

    static func ink(points: [CGPoint], width: CGFloat, color: NSColor, isMarker: Bool = false) -> PDFAnnotation? {
        let normalized = smoothInkPoints(points)
        let tag = isMarker ? "\(MacPDFAnnotationTag.highlightMarkerPrefix)\(UUID().uuidString)" : nil
        return inkRaw(points: normalized, width: width, color: color, tag: tag)
    }

    static func inkRaw(points: [CGPoint], width: CGFloat, color: NSColor, tag: String? = nil) -> PDFAnnotation? {
        guard !points.isEmpty else { return nil }
        let normalized: [CGPoint] = (points.count == 1)
            ? [points[0], CGPoint(x: points[0].x + 0.1, y: points[0].y + 0.1)]
            : points

        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in normalized {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }

        let pad = width / 2.0 + 3.0
        let bounds = CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2.0,
            height: (maxY - minY) + pad * 2.0
        )

        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = width

        let origin = bounds.origin
        path.move(to: CGPoint(x: normalized[0].x - origin.x, y: normalized[0].y - origin.y))
        for pt in normalized.dropFirst() {
            path.line(to: CGPoint(x: pt.x - origin.x, y: pt.y - origin.y))
        }

        let annotation: PDFAnnotation = (tag != nil)
            ? CurvedArrowAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            : PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.add(path)
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        let srgb = color.usingColorSpace(.sRGB) ?? color
        if let tag = tag {
            annotation.setValue(tag, forAnnotationKey: MacPDFAnnotationTag.nameKey)
            if tag.hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix) {
                let op = (srgb.alphaComponent < 0.99) ? srgb.alphaComponent : markerOpacity(for: srgb)
                annotation.color = srgb.withAlphaComponent(op)
            } else {
                annotation.color = srgb
            }
        } else {
            annotation.color = srgb
        }
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        return annotation
    }

    static func markup(rects: [CGRect], on page: PDFPage, type: PDFAnnotationSubtype, color: NSColor) -> [(PDFPage, PDFAnnotation)] {
        var results: [(PDFPage, PDFAnnotation)] = []
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let hlOpacity = highlightOpacity(for: srgb)
        let effectiveColor = (type == .highlight) ? srgb.withAlphaComponent(hlOpacity) : srgb.withAlphaComponent(1.0)
        for r in rects {
            guard !r.isEmpty, r.width >= 1.0, r.height >= 1.0 else { continue }
            let annotation = PDFAnnotation(bounds: r, forType: type, withProperties: nil)
            annotation.color = effectiveColor
            annotation.quadrilateralPoints = [
                NSValue(point: NSPoint(x: 0, y: r.height)),
                NSValue(point: NSPoint(x: r.width, y: r.height)),
                NSValue(point: NSPoint(x: 0, y: 0)),
                NSValue(point: NSPoint(x: r.width, y: 0))
            ]
            annotation.shouldDisplay = true
            annotation.shouldPrint = true
            results.append((page, annotation))
        }
        return results
    }

    static func markup(selection: PDFSelection, type: PDFAnnotationSubtype, color: NSColor) -> [(PDFPage, PDFAnnotation)] {
        var results: [(PDFPage, PDFAnnotation)] = []
        for sel in selection.selectionsByLine() {
            for page in sel.pages {
                let r = sel.bounds(for: page)
                results.append(contentsOf: markup(rects: [r], on: page, type: type, color: color))
            }
        }
        return results
    }

    // MARK: - Multiply-Blended Resizable Shapes & Smooth Curved Arrows

    static func shape(kind: ShapeKind, bounds: CGRect, borderWidth: CGFloat, color: NSColor, highlightFill: Bool) -> PDFAnnotation {
        let subtype: PDFAnnotationSubtype = (kind == .circle) ? .circle : .square
        let annotation = MultiplyShapeAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
        let border = PDFBorder()
        let lw = highlightFill ? max(0, borderWidth) : max(1.0, borderWidth)
        border.lineWidth = lw
        annotation.border = border

        let srgb = color.usingColorSpace(.sRGB) ?? color
        if highlightFill {
            let op = shapeHighlightOpacity(for: srgb)
            annotation.color = srgb.withAlphaComponent(0.78)
            annotation.interiorColor = srgb.withAlphaComponent(op)
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.highlightCirclePrefix : MacPDFAnnotationTag.highlightBoxPrefix
            annotation.setValue("\(prefix)\(UUID().uuidString)", forAnnotationKey: MacPDFAnnotationTag.nameKey)
        } else {
            annotation.color = srgb.withAlphaComponent(1.0)
            annotation.interiorColor = .clear
            let prefix = (kind == .circle) ? MacPDFAnnotationTag.outlineCirclePrefix : MacPDFAnnotationTag.outlineBoxPrefix
            annotation.setValue("\(prefix)\(UUID().uuidString)", forAnnotationKey: MacPDFAnnotationTag.nameKey)
        }
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        return annotation
    }

    static func smoothArrowPath(_ raw: [CGPoint]) -> [CGPoint] {
        guard raw.count >= 2 else { return raw }

        var pts = raw
        if pts.count >= 3 {
            let a = pts[pts.count - 3]
            let b = pts[pts.count - 2]
            let c = pts[pts.count - 1]
            let v1 = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            if hypot(v2.x, v2.y) < 3.0 && (v1.x * v2.x + v1.y * v2.y) < 0 {
                pts.removeLast()
            }
        }

        var totalLen: CGFloat = 0
        for i in 0..<(pts.count - 1) {
            totalLen += hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)
        }
        guard totalLen >= 1.0 else { return pts }

        // Ramer-Douglas-Peucker simplification removes hand wobble while keeping intentional curves
        let epsilon = max(3.5, min(18.0, totalLen * 0.04))
        let simplified = rdpSimplify(pts, epsilon: epsilon)

        if simplified.count <= 2 {
            let p0 = simplified[0]
            let p1 = simplified[simplified.count - 1]
            let segLen = hypot(p1.x - p0.x, p1.y - p0.y)
            let steps = max(2, min(40, Int(ceil(segLen / 4.0))))
            return (0...steps).map { i in
                let t = CGFloat(i) / CGFloat(steps)
                return CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
            }
        }

        var curved = catmullRomSpline(simplified)
        if simplified.count >= 4 {
            curved = chaikinPass(curved)
        }
        return curved
    }

    static func arrowGeometry(from rawPoints: [CGPoint], width: CGFloat) -> (shaft: [CGPoint], tip: CGPoint, wingL: CGPoint, wingR: CGPoint)? {
        let shaft = smoothArrowPath(rawPoints)
        guard shaft.count >= 2, let tip = shaft.last else { return nil }

        var totalLen: CGFloat = 0
        for i in 0..<(shaft.count - 1) {
            totalLen += hypot(shaft[i + 1].x - shaft[i].x, shaft[i + 1].y - shaft[i].y)
        }
        guard totalLen >= 4.0 else { return nil }

        let lookback = min(totalLen * 0.35, max(10.0, width * 3.5))
        var acc: CGFloat = 0
        var anchor = shaft[0]
        for i in stride(from: shaft.count - 1, through: 1, by: -1) {
            let seg = hypot(shaft[i].x - shaft[i - 1].x, shaft[i].y - shaft[i - 1].y)
            acc += seg
            if acc >= lookback {
                anchor = shaft[i - 1]
                break
            }
        }

        let dx = tip.x - anchor.x
        let dy = tip.y - anchor.y
        let dirLen = hypot(dx, dy)
        guard dirLen > 1e-4 else { return nil }
        let angle = atan2(dy, dx)

        let headLen = min(totalLen * 0.45, max(12.0, width * 3.8))
        let halfAngle: CGFloat = 0.471 // ~27 degrees
        let wingL = CGPoint(
            x: tip.x - headLen * cos(angle - halfAngle),
            y: tip.y - headLen * sin(angle - halfAngle)
        )
        let wingR = CGPoint(
            x: tip.x - headLen * cos(angle + halfAngle),
            y: tip.y - headLen * sin(angle + halfAngle)
        )

        // Shorten shaft tip slightly inside the arrowhead base so round line cap never pokes past the sharp tip
        let trimBack = min(headLen * 0.55, totalLen * 0.25)
        var trimmedShaft = shaft
        if trimmedShaft.count >= 2 {
            trimmedShaft[trimmedShaft.count - 1] = CGPoint(
                x: tip.x - trimBack * cos(angle),
                y: tip.y - trimBack * sin(angle)
            )
        }

        return (shaft: trimmedShaft, tip: tip, wingL: wingL, wingR: wingR)
    }

    static func curvedArrow(points: [CGPoint], width: CGFloat, color: NSColor) -> PDFAnnotation? {
        let lw = max(1.5, width)
        guard let geom = arrowGeometry(from: points, width: lw) else { return nil }

        let allPts = geom.shaft + [geom.wingL, geom.tip, geom.wingR]
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in allPts {
            minX = min(minX, pt.x)
            minY = min(minY, pt.y)
            maxX = max(maxX, pt.x)
            maxY = max(maxY, pt.y)
        }

        let pad = lw / 2.0 + 4.0
        let bounds = CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2.0,
            height: (maxY - minY) + pad * 2.0
        )
        let origin = bounds.origin

        let shaftPath = NSBezierPath()
        shaftPath.lineCapStyle = .round
        shaftPath.lineJoinStyle = .round
        shaftPath.lineWidth = lw
        shaftPath.move(to: CGPoint(x: geom.shaft[0].x - origin.x, y: geom.shaft[0].y - origin.y))
        for pt in geom.shaft.dropFirst() {
            shaftPath.line(to: CGPoint(x: pt.x - origin.x, y: pt.y - origin.y))
        }

        let headPath = NSBezierPath()
        headPath.lineCapStyle = .round
        headPath.lineJoinStyle = .round
        headPath.lineWidth = lw
        headPath.move(to: CGPoint(x: geom.wingL.x - origin.x, y: geom.wingL.y - origin.y))
        headPath.line(to: CGPoint(x: geom.tip.x - origin.x, y: geom.tip.y - origin.y))
        headPath.line(to: CGPoint(x: geom.wingR.x - origin.x, y: geom.wingR.y - origin.y))

        let annotation = CurvedArrowAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.add(shaftPath)
        annotation.add(headPath)
        let border = PDFBorder()
        border.lineWidth = lw
        annotation.border = border
        let srgb = color.usingColorSpace(.sRGB) ?? color
        annotation.color = srgb.withAlphaComponent(1.0)
        annotation.setValue("\(MacPDFAnnotationTag.arrowPrefix)\(UUID().uuidString)", forAnnotationKey: MacPDFAnnotationTag.nameKey)
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        return annotation
    }

    private static func rdpSimplify(_ pts: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard pts.count >= 3 else { return pts }
        let start = pts[0]
        let end = pts[pts.count - 1]
        var maxDist: CGFloat = 0
        var maxIdx = 0
        for i in 1..<(pts.count - 1) {
            let d = distanceToSegment(pts[i], a: start, b: end)
            if d > maxDist {
                maxDist = d
                maxIdx = i
            }
        }
        if maxDist > epsilon {
            let left = rdpSimplify(Array(pts[0...maxIdx]), epsilon: epsilon)
            let right = rdpSimplify(Array(pts[maxIdx..<pts.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        }
        return [start, end]
    }

    private static func catmullRomSpline(_ control: [CGPoint]) -> [CGPoint] {
        guard control.count >= 3 else { return control }
        let firstGhost = CGPoint(x: 2 * control[0].x - control[1].x, y: 2 * control[0].y - control[1].y)
        let last = control[control.count - 1]
        let prev = control[control.count - 2]
        let lastGhost = CGPoint(x: 2 * last.x - prev.x, y: 2 * last.y - prev.y)
        let padded = [firstGhost] + control + [lastGhost]

        var out: [CGPoint] = [control[0]]
        for i in 1..<(padded.count - 2) {
            let p0 = padded[i - 1]
            let p1 = padded[i]
            let p2 = padded[i + 1]
            let p3 = padded[i + 2]

            let t0: CGFloat = 0
            let t1 = t0 + pow(max(1e-3, hypot(p1.x - p0.x, p1.y - p0.y)), 0.5)
            let t2 = t1 + pow(max(1e-3, hypot(p2.x - p1.x, p2.y - p1.y)), 0.5)
            let t3 = t2 + pow(max(1e-3, hypot(p3.x - p2.x, p3.y - p2.y)), 0.5)

            let segLen = hypot(p2.x - p1.x, p2.y - p1.y)
            let steps = max(4, min(28, Int(ceil(segLen / 2.0))))
            for s in 1...steps {
                let t = t1 + (t2 - t1) * (CGFloat(s) / CGFloat(steps))
                let a1 = lerpPt(p0, p1, (t - t0) / (t1 - t0))
                let a2 = lerpPt(p1, p2, (t - t1) / (t2 - t1))
                let a3 = lerpPt(p2, p3, (t - t2) / (t3 - t2))
                let b1 = lerpPt(a1, a2, (t - t0) / (t2 - t0))
                let b2 = lerpPt(a2, a3, (t - t1) / (t3 - t1))
                let c = lerpPt(b1, b2, (t - t1) / (t2 - t1))
                out.append(c)
            }
        }
        return out
    }

    private static func chaikinPass(_ pts: [CGPoint]) -> [CGPoint] {
        guard pts.count >= 3 else { return pts }
        var res: [CGPoint] = [pts[0]]
        for i in 0..<(pts.count - 1) {
            let p0 = pts[i]
            let p1 = pts[i + 1]
            res.append(CGPoint(x: 0.75 * p0.x + 0.25 * p1.x, y: 0.75 * p0.y + 0.25 * p1.y))
            res.append(CGPoint(x: 0.25 * p0.x + 0.75 * p1.x, y: 0.25 * p0.y + 0.75 * p1.y))
        }
        res.append(pts[pts.count - 1])
        return res
    }

    private static func lerpPt(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    static func makeFreeTextLayout(
        text: String,
        fontSize: CGFloat,
        maxContentWidth: CGFloat,
        color: NSColor = .black,
        alignment: NSTextAlignment = .left
    ) -> (storage: NSTextStorage, layoutManager: NSLayoutManager, textContainer: NSTextContainer) {
        let font = freeTextFont(size: fontSize)
        let para = NSMutableParagraphStyle()
        para.alignment = alignment
        para.lineBreakMode = .byWordWrapping
        let fc = color.usingColorSpace(.sRGB) ?? color
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fc,
            .paragraphStyle: para
        ]
        let storage = NSTextStorage(string: text, attributes: attrs)
        let layoutManager = NSLayoutManager()
        layoutManager.usesFontLeading = true
        let textContainer = NSTextContainer(
            containerSize: NSSize(width: max(1.0, maxContentWidth), height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: textContainer)
        return (storage, layoutManager, textContainer)
    }

    static func measureFreeTextBounds(text: String, fontSize: CGFloat, topLeft: CGPoint) -> CGRect {
        let font = freeTextFont(size: fontSize)
        let sample = text.isEmpty ? " " : (text.hasSuffix("\n") ? text + " " : text)
        let contentMaxWidth = max(16.0, freeTextMaxWidth - freeTextInsetX * 2.0)
        let (storage, layoutManager, textContainer) = makeFreeTextLayout(
            text: sample,
            fontSize: fontSize,
            maxContentWidth: contentMaxWidth
        )
        let usedRect = withExtendedLifetime(storage) {
            layoutManager.usedRect(for: textContainer)
        }
        let singleLineHeight = ceil(font.ascender - font.descender + font.leading)
        let width = max(44.0, min(freeTextMaxWidth, ceil(usedRect.width) + freeTextInsetX * 2.0 + 4.0))
        let height = max(singleLineHeight + freeTextInsetY * 2.0, ceil(usedRect.height) + freeTextInsetY * 2.0)
        return CGRect(
            x: topLeft.x,
            y: topLeft.y - height,
            width: width,
            height: height
        )
    }

    static func drawFreeTextContent(
        text: String,
        in bounds: CGRect,
        fontSize: CGFloat,
        color: NSColor,
        alignment: NSTextAlignment,
        scale: CGFloat = 1.0,
        context ctx: CGContext
    ) {
        guard !text.isEmpty, bounds.width > 0.5, bounds.height > 0.5 else { return }
        let safeScale = max(0.01, scale)
        let pdfWidth = bounds.width / safeScale
        let contentWidth = max(1.0, pdfWidth - freeTextInsetX * 2.0)
        let (storage, layoutManager, textContainer) = makeFreeTextLayout(
            text: text,
            fontSize: fontSize,
            maxContentWidth: contentWidth,
            color: color,
            alignment: alignment
        )

        ctx.saveGState()
        ctx.setBlendMode(.normal)
        // Map local (0, 0) to top-left of bounds with +Y downward, in 1x PDF point units
        ctx.translateBy(x: bounds.minX, y: bounds.maxY)
        ctx.scaleBy(x: safeScale, y: -safeScale)

        NSGraphicsContext.saveGraphicsState()
        let nsGC = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsGC
        withExtendedLifetime(storage) {
            let glyphRange = layoutManager.glyphRange(for: textContainer)
            if glyphRange.length > 0 {
                layoutManager.drawGlyphs(
                    forGlyphRange: glyphRange,
                    at: NSPoint(x: freeTextInsetX, y: freeTextInsetY)
                )
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    static func freeText(_ text: String, at topLeft: CGPoint, fontSize: CGFloat, color: NSColor) -> PDFAnnotation {
        let bounds = measureFreeTextBounds(text: text, fontSize: fontSize, topLeft: topLeft)
        let annotation = CrispFreeTextAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = freeTextFont(size: fontSize)
        annotation.fontColor = color.usingColorSpace(.sRGB) ?? color
        annotation.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        annotation.alignment = .left
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        return annotation
    }

    static func resizeFreeText(_ annotation: PDFAnnotation, text: String) {
        let fontSize = annotation.font?.pointSize ?? 16.0
        let oldTopLeft = CGPoint(x: annotation.bounds.minX, y: annotation.bounds.maxY)
        annotation.contents = text
        annotation.bounds = measureFreeTextBounds(text: text, fontSize: fontSize, topLeft: oldTopLeft)
    }

    static func isErasable(_ annotation: PDFAnnotation) -> Bool {
        guard let t = annotation.type else { return false }
        return erasableTypes.contains(t)
    }

    static func hit(_ annotation: PDFAnnotation, at point: CGPoint, radius: CGFloat) -> Bool {
        guard isErasable(annotation) else { return false }
        let type = annotation.type ?? ""
        if type == "Ink", let paths = annotation.paths, !paths.isEmpty {
            let strokeRadius = radius + (annotation.border?.lineWidth ?? 1.0) / 2.0
            let origin = annotation.bounds.origin
            for path in paths {
                let pts = extractPoints(from: path).map {
                    CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
                }
                if pts.count == 1 {
                    if hypot(point.x - pts[0].x, point.y - pts[0].y) <= strokeRadius {
                        return true
                    }
                } else if pts.count >= 2 {
                    for i in 0..<(pts.count - 1) {
                        if distanceToSegment(point, a: pts[i], b: pts[i + 1]) <= strokeRadius {
                            return true
                        }
                    }
                }
            }
            return false
        }
        return annotation.bounds.insetBy(dx: -radius, dy: -radius).contains(point)
    }

    static func extractPoints(from path: NSBezierPath) -> [CGPoint] {
        var result: [CGPoint] = []
        var pts = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<path.elementCount {
            let type = path.element(at: i, associatedPoints: &pts)
            switch type {
            case .moveTo, .lineTo:
                result.append(pts[0])
            case .curveTo:
                result.append(pts[2])
            case .cubicCurveTo:
                result.append(pts[2])
            case .quadraticCurveTo:
                result.append(pts[1])
            case .closePath:
                if let first = result.first {
                    result.append(first)
                }
            @unknown default:
                break
            }
        }
        return result
    }

    static func partialEraseInk(_ annotation: PDFAnnotation, center: CGPoint, radius: CGFloat) -> (changed: Bool, replacements: [PDFAnnotation]) {
        guard annotation.type == "Ink", let paths = annotation.paths, !paths.isEmpty else {
            return (false, [])
        }
        let lineWidth = annotation.border?.lineWidth ?? 2.0
        let effectiveR = max(1.0, radius + min(2.0, lineWidth * 0.15))
        guard annotation.bounds.insetBy(dx: -effectiveR, dy: -effectiveR).contains(center) else {
            return (false, [])
        }

        let origin = annotation.bounds.origin
        let rSq = effectiveR * effectiveR
        var didCut = false
        var survivingPolylines: [[CGPoint]] = []

        func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        func polylineLength(_ poly: [CGPoint]) -> CGFloat {
            guard poly.count >= 2 else { return 0 }
            var total: CGFloat = 0
            for i in 0..<(poly.count - 1) {
                total += hypot(poly[i + 1].x - poly[i].x, poly[i + 1].y - poly[i].y)
            }
            return total
        }

        for path in paths {
            let pts = extractPoints(from: path).map {
                CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
            }
            if pts.isEmpty { continue }
            if pts.count == 1 {
                let d = hypot(pts[0].x - center.x, pts[0].y - center.y)
                if d <= effectiveR {
                    didCut = true
                } else {
                    survivingPolylines.append(pts)
                }
                continue
            }

            var current: [CGPoint] = []
            func flushCurrent() {
                if current.count >= 2 && polylineLength(current) >= 1.0 {
                    survivingPolylines.append(current)
                }
                current = []
            }

            for i in 0..<(pts.count - 1) {
                let a = pts[i]
                let b = pts[i + 1]
                let fx = a.x - center.x
                let fy = a.y - center.y
                let bx = b.x - center.x
                let by = b.y - center.y
                let aInside = (fx * fx + fy * fy) <= rSq
                let bInside = (bx * bx + by * by) <= rSq

                let dx = b.x - a.x
                let dy = b.y - a.y
                let qa = dx * dx + dy * dy
                let qb = 2.0 * (fx * dx + fy * dy)
                let qc = fx * fx + fy * fy - rSq

                if aInside && bInside {
                    didCut = true
                    flushCurrent()
                } else if aInside && !bInside {
                    didCut = true
                    flushCurrent()
                    if qa > 1e-8 {
                        let disc = max(0, qb * qb - 4.0 * qa * qc)
                        let tExit = max(0.0, min(1.0, (-qb + sqrt(disc)) / (2.0 * qa)))
                        current = [lerp(a, b, tExit), b]
                    } else {
                        current = [b]
                    }
                } else if !aInside && bInside {
                    didCut = true
                    if qa > 1e-8 {
                        let disc = max(0, qb * qb - 4.0 * qa * qc)
                        let tEntry = max(0.0, min(1.0, (-qb - sqrt(disc)) / (2.0 * qa)))
                        if current.isEmpty { current.append(a) }
                        current.append(lerp(a, b, tEntry))
                    }
                    flushCurrent()
                } else {
                    var split = false
                    if qa > 1e-8 {
                        let disc = qb * qb - 4.0 * qa * qc
                        if disc > 0 {
                            let sq = sqrt(disc)
                            let t1 = (-qb - sq) / (2.0 * qa)
                            let t2 = (-qb + sq) / (2.0 * qa)
                            if t1 > 0.0 && t2 < 1.0 && (t2 - t1) > 1e-4 {
                                didCut = true
                                split = true
                                if current.isEmpty { current.append(a) }
                                current.append(lerp(a, b, t1))
                                flushCurrent()
                                current = [lerp(a, b, t2), b]
                            }
                        }
                    }
                    if !split {
                        if current.isEmpty { current.append(a) }
                        current.append(b)
                    }
                }
            }
            flushCurrent()
        }

        guard didCut else {
            return (false, [])
        }
        let existingTag = MacPDFAnnotationTag.tag(annotation)
        let markerTag: String? = existingTag.hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix)
            ? "\(MacPDFAnnotationTag.highlightMarkerPrefix)\(UUID().uuidString)"
            : nil
        let replacements = survivingPolylines.compactMap {
            inkRaw(points: $0, width: lineWidth, color: annotation.color, tag: markerTag)
        }
        return (true, replacements)
    }

    private static func distanceToSegment(_ p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq == 0 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}
