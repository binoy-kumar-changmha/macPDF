import AppKit
import PDFKit

enum MacPDFAnnotationTag {
    static let nameKey = PDFAnnotationKey(rawValue: "NM")
    static let highlightPrefix = "MacPDF-HL-"
    static let highlightBoxPrefix = "MacPDF-HL-Box-"
    static let highlightCirclePrefix = "MacPDF-HL-Circle-"
    static let outlineBoxPrefix = "MacPDF-Outline-Box-"
    static let outlineCirclePrefix = "MacPDF-Outline-Circle-"
    static let arrowPrefix = "MacPDF-Arrow-"
    static let highlightMarkerPrefix = "MacPDF-HL-Marker-"

    static func tag(_ annotation: PDFAnnotation) -> String {
        (annotation.value(forAnnotationKey: nameKey) as? String) ?? ""
    }

    static func isMultiplyHighlight(_ annotation: PDFAnnotation) -> Bool {
        tag(annotation).hasPrefix(highlightPrefix)
    }

    static func isArrow(_ annotation: PDFAnnotation) -> Bool {
        tag(annotation).hasPrefix(arrowPrefix)
    }

    static func isResizableBoxOrCircle(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == "Square" || annotation.type == "Circle"
    }

    static func isMacPDFShape(_ annotation: PDFAnnotation) -> Bool {
        let nm = tag(annotation)
        if nm.hasPrefix(highlightBoxPrefix) ||
           nm.hasPrefix(highlightCirclePrefix) ||
           nm.hasPrefix(outlineBoxPrefix) ||
           nm.hasPrefix(outlineCirclePrefix) ||
           nm.hasPrefix(arrowPrefix) {
            return true
        }
        return annotation.type == "Square" || annotation.type == "Circle"
    }
}

final class MultiplyShapeAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let nm = MacPDFAnnotationTag.tag(self)
        guard nm.hasPrefix("MacPDF-") else {
            super.draw(with: box, in: context)
            return
        }

        context.saveGState()
        let lw = max(0, border?.lineWidth ?? 0)
        let inset = max(1.0, lw / 2.0 + 1.0)
        let r = bounds.insetBy(dx: inset, dy: inset)
        guard r.width > 0.5 && r.height > 0.5 else {
            context.restoreGState()
            return
        }

        let isCircle = (type == "Circle")
        let isHighlightFill = MacPDFAnnotationTag.isMultiplyHighlight(self)

        if isHighlightFill {
            context.setBlendMode(.multiply)
            let fillColor = interiorColor ?? color.withAlphaComponent(0.55)
            context.setFillColor(fillColor.cgColor)
            if isCircle {
                context.fillEllipse(in: r)
            } else {
                context.fill(r)
            }
        }

        if lw > 0 {
            context.setBlendMode(isHighlightFill ? .multiply : .normal)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(lw)
            if isCircle {
                context.strokeEllipse(in: r)
            } else {
                context.stroke(r)
            }
        }
        context.restoreGState()
    }
}

final class CurvedArrowAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let nm = MacPDFAnnotationTag.tag(self)
        if nm.hasPrefix(MacPDFAnnotationTag.arrowPrefix),
           let paths = self.paths,
           paths.count >= 2 {
            drawArrow(paths: paths, in: context)
            return
        }

        if nm.hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix),
           let paths = self.paths,
           !paths.isEmpty {
            drawMultiplyMarker(paths: paths, in: context)
            return
        }

        super.draw(with: box, in: context)
    }

    private func drawMultiplyMarker(paths: [NSBezierPath], in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.multiply)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(max(1.0, border?.lineWidth ?? 16.0))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let origin = bounds.origin
        for bezier in paths {
            let pts = AnnotationFactory.extractPoints(from: bezier)
            guard !pts.isEmpty else { continue }
            context.beginPath()
            context.move(to: CGPoint(x: pts[0].x + origin.x, y: pts[0].y + origin.y))
            if pts.count == 1 {
                context.addLine(to: CGPoint(x: pts[0].x + origin.x + 0.1, y: pts[0].y + origin.y + 0.1))
            } else {
                for pt in pts.dropFirst() {
                    context.addLine(to: CGPoint(x: pt.x + origin.x, y: pt.y + origin.y))
                }
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    private func drawArrow(paths: [NSBezierPath], in context: CGContext) {
        context.saveGState()
        let origin = bounds.origin
        let lw = max(1.5, border?.lineWidth ?? 2.5)

        let shaftPts = AnnotationFactory.extractPoints(from: paths[0]).map {
            CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
        }
        let headPts = AnnotationFactory.extractPoints(from: paths[1]).map {
            CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
        }

        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(lw)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if shaftPts.count >= 2 {
            context.beginPath()
            context.move(to: shaftPts[0])
            for pt in shaftPts.dropFirst() {
                context.addLine(to: pt)
            }
            context.strokePath()
        }

        if headPts.count >= 3 {
            // Filled crisp triangular arrowhead with subtle rounded join look
            context.beginPath()
            context.move(to: headPts[0])
            context.addLine(to: headPts[1])
            context.addLine(to: headPts[2])
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()
    }
}

final class PDFDocAnnotationDelegate: NSObject, PDFDocumentDelegate {
    static let shared = PDFDocAnnotationDelegate()

    func `class`(forAnnotationType annotationType: String) -> AnyClass {
        switch annotationType {
        case "Square", "Circle":
            return MultiplyShapeAnnotation.self
        case "Ink":
            return CurvedArrowAnnotation.self
        default:
            return PDFAnnotation.self
        }
    }
}
