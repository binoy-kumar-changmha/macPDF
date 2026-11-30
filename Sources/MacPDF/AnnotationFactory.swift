import AppKit
import PDFKit

enum AnnotationFactory {
    static let erasableTypes: Set<String> = [
        "Ink",
        "Highlight",
        "Underline",
        "StrikeOut",
        "FreeText",
        "Text"
    ]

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

    static func ink(points: [CGPoint], width: CGFloat, color: NSColor) -> PDFAnnotation? {
        let normalized = smoothInkPoints(points)
        return inkRaw(points: normalized, width: width, color: color)
    }

    static func inkRaw(points: [CGPoint], width: CGFloat, color: NSColor) -> PDFAnnotation? {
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

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.add(path)
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.color = color
        return annotation
    }

    static func markup(selection: PDFSelection, type: PDFAnnotationSubtype, color: NSColor) -> [(PDFPage, PDFAnnotation)] {
        var results: [(PDFPage, PDFAnnotation)] = []
        let lineSelections = selection.selectionsByLine()
        let effectiveColor = (type == .highlight) ? color.withAlphaComponent(0.5) : color.withAlphaComponent(1.0)

        for sel in lineSelections {
            for page in sel.pages {
                let r = sel.bounds(for: page)
                guard !r.isEmpty, r.width >= 1.0, r.height >= 1.0 else { continue }
                let annotation = PDFAnnotation(bounds: r, forType: type, withProperties: nil)
                annotation.color = effectiveColor
                annotation.quadrilateralPoints = [
                    NSValue(point: NSPoint(x: 0, y: r.height)),
                    NSValue(point: NSPoint(x: r.width, y: r.height)),
                    NSValue(point: NSPoint(x: 0, y: 0)),
                    NSValue(point: NSPoint(x: r.width, y: 0))
                ]
                results.append((page, annotation))
            }
        }
        return results
    }

    static func measureFreeTextBounds(text: String, fontSize: CGFloat, topLeft: CGPoint) -> CGRect {
        let font = NSFont.systemFont(ofSize: fontSize)
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let rect = attr.boundingRect(
            with: NSSize(width: 400, height: 10000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let width = max(44, ceil(rect.width) + 14.0 + fontSize * 0.35)
        let height = max(fontSize + 10.0, ceil(rect.height) + 10.0 + fontSize * 0.35)
        return CGRect(
            x: topLeft.x,
            y: topLeft.y - height,
            width: width,
            height: height
        )
    }

    static func freeText(_ text: String, at topLeft: CGPoint, fontSize: CGFloat, color: NSColor) -> PDFAnnotation {
        let bounds = measureFreeTextBounds(text: text, fontSize: fontSize, topLeft: topLeft)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = NSFont.systemFont(ofSize: fontSize)
        annotation.fontColor = color
        annotation.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        annotation.alignment = .left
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
        let replacements = survivingPolylines.compactMap {
            inkRaw(points: $0, width: lineWidth, color: annotation.color)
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
