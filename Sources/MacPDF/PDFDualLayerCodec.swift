import AppKit
import Compression
import Foundation
import PDFKit

// MARK: - Serializable Editable Annotation State

struct MacPDFSavedPageState: Codable {
    let version: Int
    let annotations: [MacPDFSavedAnnotation]
}

struct MacPDFSavedAnnotation: Codable {
    let type: String
    let bounds: [Double]
    let color: [Double]
    let interiorColor: [Double]?
    let lineWidth: Double?
    let tag: String?
    let quads: [[Double]]?
    let paths: [[[Double]]]?
    let contents: String?
    let fontSize: Double?
    let fontColor: [Double]?
    let alignment: Int?
}

// MARK: - Reversible Dual-Layer Vector Codec

enum PDFDualLayerCodec {
    static let managedTypes: Set<String> = [
        "Highlight", "Underline", "StrikeOut", "Ink", "Square", "Circle", "FreeText"
    ]

    static let stateKey = "/MacPDFState"
    static let overlayKey = "/MacPDFOv"
    static let overlayFlag = "/MacPDFOverlay"
    static let wrapperFlag = "/MacPDFWrapper"

    static func isManagedAnnotation(_ annotation: PDFAnnotation) -> Bool {
        guard let t = annotation.type else { return false }
        return managedTypes.contains(t)
    }

    // MARK: - Public Encode API

    /// Encodes `document` as a universal dual-layer PDF:
    /// - All managed annotations are baked as crisp non-isolated vector Form XObjects (`/MacPDFOv`)
    ///   with true `/BM /Multiply` blending inside each page's `/Contents` stream, so they are 100%
    ///   visible even in mobile file managers that ignore `/Annots` (`draw_annots=False`).
    /// - Managed annotations are removed from `/Annots` (non-managed `/Link`, `/Widget`, etc. stay intact).
    /// - When `includeEditableState == true`, a compact `/MacPDFState` JSON stream is attached to each
    ///   annotated page so reopening in MacPDF restores 100% editable, movable, resizable, erasable annotations.
    /// - Returns `(data, cleanBaseData)` so `PDFDoc` can cache `cleanBaseData` across repeated saves.
    static func encode(
        document: PDFDocument,
        cachedCleanBase: Data? = nil,
        includeEditableState: Bool = true
    ) -> (data: Data, cleanBaseData: Data)? {
        guard !document.isLocked && !document.isEncrypted else { return nil }
        guard document.pageCount > 0 else { return nil }

        PDFSavePipeline.prepareAnnotationsForSave(in: document)

        // Reuse cachedCleanBase only if it parses cleanly and has the same page count
        let cleanBase: Data
        if let cached = cachedCleanBase,
           let parsedCached = parseClassicPDF(cached),
           collectLeafPages(in: parsedCached).count == document.pageCount {
            cleanBase = cached
        } else {
            guard let built = buildCleanBasePDF(from: document) else {
                return nil
            }
            cleanBase = built
        }

        // Gather managed annotations per page
        var hasAnyManaged = false
        var managedByPage = [[PDFAnnotation]](repeating: [], count: document.pageCount)
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let anns = page.annotations.filter { isManagedAnnotation($0) }
            if !anns.isEmpty {
                hasAnyManaged = true
                managedByPage[i] = anns
            }
        }

        if !hasAnyManaged {
            return (cleanBase, cleanBase)
        }

        guard let basePDF = parseClassicPDF(cleanBase) else {
            return nil
        }

        let leafPages = collectLeafPages(in: basePDF)
        guard leafPages.count == document.pageCount else {
            return nil
        }

        // Build mutable object map starting from basePDF
        var nextObjNum = basePDF.maxObjNum + 1
        var objects = basePDF.objects
        var modifiedOrder: [Int] = []
        var modifiedSet: Set<Int> = []

        func putObject(_ objNum: Int, body: [UInt8]) {
            let gen = objects[objNum]?.gen ?? 0
            var full: [UInt8] = Array("\(objNum) \(gen) obj\n".utf8)
            full.append(contentsOf: body)
            if let last = full.last, last != 0x0A {
                full.append(0x0A)
            }
            full.append(contentsOf: "endobj\n".utf8)
            objects[objNum] = PDFObj(objNum: objNum, gen: gen, rawBytes: full)
            if !modifiedSet.contains(objNum) {
                modifiedSet.insert(objNum)
                modifiedOrder.append(objNum)
            }
        }

        func allocObjNum() -> Int {
            let n = nextObjNum
            nextObjNum += 1
            return n
        }

        // Shared wrapper streams for `q\n` before and `\nQ\nq /MacPDFOv Do Q\n` after original /Contents
        let qStartBytes = Array("q\n".utf8)
        let qStartObj = allocObjNum()
        putObject(qStartObj, body: makeStreamBody(dictEntries: "\(wrapperFlag) true /Length \(qStartBytes.count)", streamBytes: qStartBytes))

        let qEndBytes = Array("\nQ\nq \(overlayKey) Do Q\n".utf8)
        let qEndObj = allocObjNum()
        putObject(qEndObj, body: makeStreamBody(dictEntries: "\(wrapperFlag) true /Length \(qEndBytes.count)", streamBytes: qEndBytes))

        for pageIndex in 0..<document.pageCount {
            let anns = managedByPage[pageIndex]
            guard !anns.isEmpty, let page = document.page(at: pageIndex) else { continue }
            let leaf = leafPages[pageIndex]
            guard let pageObj = objects[leaf.objNum] else { continue }

            let mediaBox = page.bounds(for: .mediaBox)
            guard mediaBox.width > 0 && mediaBox.height > 0 else { continue }

            guard let overlayData = renderOverlayPDF(annotations: anns, mediaBox: mediaBox),
                  let ovPDF = parseClassicPDF(overlayData),
                  let ovPage = collectLeafPages(in: ovPDF).first,
                  let ovPageObj = ovPDF.objects[ovPage.objNum],
                  let ovPageDict = extractTopLevelDict(ovPageObj.rawBytes) else {
                continue
            }

            // Extract overlay content stream
            guard let ovContent = extractSingleStream(from: ovPDF, pageDictBytes: ovPageObj.rawBytes, entries: ovPageDict.entries) else {
                continue
            }

            // Gather overlay /Resources (inline or indirect)
            let ovResRaw: [UInt8]
            if let resEntry = ovPageDict.entries.first(where: { $0.key == "/Resources" }) {
                ovResRaw = Array(ovPageObj.rawBytes[resEntry.valStart..<resEntry.valEnd])
            } else {
                ovResRaw = Array("<< >>".utf8)
            }

            // BFS reachable objects from ovResRaw in ovPDF and renumber cleanly into output PDF
            let remap = remapReachableObjects(
                from: ovResRaw,
                in: ovPDF,
                allocObjNum: allocObjNum,
                putObject: putObject
            )
            let remappedOvRes = rewriteIndirectRefs(in: ovResRaw, remap: remap)

            // Build non-isolated vector Form XObject (/MacPDFOv) — no /Group so /BM /Multiply blends onto page!
            let bBoxStr = String(
                format: "[%.4f %.4f %.4f %.4f]",
                mediaBox.minX, mediaBox.minY, mediaBox.maxX, mediaBox.maxY
            )
            var formDict = "<< /Type /XObject /Subtype /Form /FormType 1 /BBox \(bBoxStr) /Matrix [1 0 0 1 0 0] \(overlayFlag) true"
            formDict += " /Resources "
            var formBody: [UInt8] = Array(formDict.utf8)
            formBody.append(contentsOf: remappedOvRes)
            if let filterExtra = ovContent.extraStreamDictBytes, !filterExtra.isEmpty {
                formBody.append(0x20)
                formBody.append(contentsOf: filterExtra)
            }
            formBody.append(contentsOf: " /Length \(ovContent.streamBytes.count) >>\nstream\n".utf8)
            formBody.append(contentsOf: ovContent.streamBytes)
            formBody.append(contentsOf: "\nendstream".utf8)

            let formObjNum = allocObjNum()
            putObject(formObjNum, body: formBody)

            // Emit a NEW page-local /Resources object so shared indirect /Resources dicts are NEVER mutated
            let effectiveResBytes = resolveEffectiveDictBytes(
                directOrRef: leaf.resourcesBytes ?? leaf.inheritedResourcesBytes,
                in: objects
            ) ?? Array("<< >>".utf8)

            let newResourcesBytes = mergeXObjectIntoResources(
                resourcesDictBytes: effectiveResBytes,
                key: overlayKey,
                value: "\(formObjNum) 0 R",
                in: objects
            )
            let newResObjNum = allocObjNum()
            putObject(newResObjNum, body: newResourcesBytes)

            // Build wrapped /Contents array
            guard let pageDict = extractTopLevelDict(pageObj.rawBytes) else { continue }
            var contentRefs: [String] = []
            if let cEntry = pageDict.entries.first(where: { $0.key == "/Contents" }) {
                contentRefs = extractContentRefStrings(
                    valueBytes: Array(pageObj.rawBytes[cEntry.valStart..<cEntry.valEnd]),
                    in: objects
                )
            }
            var wrappedContents = "[ \(qStartObj) 0 R "
            if !contentRefs.isEmpty {
                wrappedContents += contentRefs.joined(separator: " ") + " "
            }
            wrappedContents += "\(qEndObj) 0 R ]"

            // Optional /MacPDFState JSON stream for lossless re-editing
            var stateObjNum: Int?
            if includeEditableState {
                let savedAnns = anns.compactMap { serializeAnnotation($0) }
                if !savedAnns.isEmpty {
                    let state = MacPDFSavedPageState(version: 1, annotations: savedAnns)
                    if let jsonData = try? JSONEncoder().encode(state) {
                        let jsonBytes = [UInt8](jsonData)
                        let sNum = allocObjNum()
                        putObject(sNum, body: makeStreamBody(dictEntries: "\(stateKey) true /Length \(jsonBytes.count)", streamBytes: jsonBytes))
                        stateObjNum = sNum
                    }
                }
            }

            // Rebuild page dictionary with updated /Resources, /Contents, and optional /MacPDFState
            var newPageDict: [UInt8] = Array("<<".utf8)
            for entry in pageDict.entries {
                if entry.key == "/Resources" || entry.key == "/Contents" || entry.key == stateKey {
                    continue
                }
                newPageDict.append(0x20)
                newPageDict.append(contentsOf: pageObj.rawBytes[entry.keyStart..<entry.valEnd])
            }
            newPageDict.append(contentsOf: " /Resources \(newResObjNum) 0 R /Contents \(wrappedContents)".utf8)
            if let sNum = stateObjNum {
                newPageDict.append(contentsOf: " \(stateKey) \(sNum) 0 R".utf8)
            }
            newPageDict.append(contentsOf: " >>".utf8)
            putObject(leaf.objNum, body: newPageDict)
        }

        let totalSize = nextObjNum
        guard let output = assembleClassicPDF(
            headerBytes: basePDF.headerBytes,
            objects: objects,
            totalSize: totalSize,
            trailerBytes: basePDF.trailerBytes
        ) else {
            return nil
        }
        return (output, cleanBase)
    }

    // MARK: - Public Decode API

    /// If `data` contains MacPDF dual-layer `/MacPDFState` metadata:
    /// - Decodes every saved annotation back into live editable `PDFAnnotation` instances.
    /// - Strips `/MacPDFState`, `/MacPDFWrapper` content refs, and `/MacPDFOv` XObjects from the PDF
    ///   to produce a spotless `cleanBaseData` ready for subsequent re-saves without double-baking.
    /// - Returns `nil` for ordinary PDFs without `/MacPDFState` (fast O(n) check).
    static func decode(data: Data) -> (cleanBaseData: Data, annotationsByPage: [Int: [PDFAnnotation]])? {
        guard data.range(of: Data(stateKey.utf8)) != nil else {
            return nil
        }

        let bytes = [UInt8](data)
        guard let pdf = parseClassicPDF(bytes) else { return nil }
        let leafPages = collectLeafPages(in: pdf)
        guard !leafPages.isEmpty else { return nil }

        var objects = pdf.objects
        var annotationsByPage: [Int: [PDFAnnotation]] = [:]
        var foundAnyState = false

        for (pageIndex, leaf) in leafPages.enumerated() {
            guard let pageObj = objects[leaf.objNum],
                  let pageDict = extractTopLevelDict(pageObj.rawBytes) else {
                continue
            }

            var pageModified = false
            var decodedState: MacPDFSavedPageState?

            // 1. Read & strip /MacPDFState (abort safely if any present state fails to decode)
            if let stateEntry = pageDict.entries.first(where: { $0.key == stateKey }) {
                let stateVal = Array(pageObj.rawBytes[stateEntry.valStart..<stateEntry.valEnd])
                guard let refNum = parseIndirectRefObjNum(stateVal),
                      let stateObj = objects[refNum],
                      let rawPayload = extractDecodedStreamBytes(from: stateObj.rawBytes, in: objects),
                      let decoded = try? JSONDecoder().decode(MacPDFSavedPageState.self, from: Data(rawPayload)) else {
                    return nil
                }
                decodedState = decoded
                foundAnyState = true
                pageModified = true
            }

            if let decodedState {
                let restored = decodedState.annotations.compactMap { deserializeAnnotation($0) }
                if !restored.isEmpty {
                    annotationsByPage[pageIndex] = restored
                }
            }

            // 2. Strip /MacPDFWrapper stream refs from /Contents
            var cleanedContentsValue: [UInt8]?
            if let cEntry = pageDict.entries.first(where: { $0.key == "/Contents" }) {
                let rawContents = Array(pageObj.rawBytes[cEntry.valStart..<cEntry.valEnd])
                let refs = extractContentRefStrings(valueBytes: rawContents, in: objects)
                var kept: [String] = []
                var removedAnyWrapper = false
                for ref in refs {
                    if let rNum = parseIndirectRefObjNum(Array(ref.utf8)),
                       let rObj = objects[rNum],
                       let rDict = extractTopLevelDict(rObj.rawBytes),
                       rDict.entries.contains(where: { $0.key == wrapperFlag }) {
                        removedAnyWrapper = true
                        continue
                    }
                    kept.append(ref)
                }
                if removedAnyWrapper {
                    pageModified = true
                    if kept.isEmpty {
                        cleanedContentsValue = nil
                    } else if kept.count == 1 {
                        cleanedContentsValue = Array(kept[0].utf8)
                    } else {
                        cleanedContentsValue = Array(("[ " + kept.joined(separator: " ") + " ]").utf8)
                    }
                } else {
                    cleanedContentsValue = rawContents
                }
            }

            // 3. Strip /MacPDFOv from page /Resources/XObject using a page-local inline dict
            //    so shared indirect /Resources dicts (e.g. inherited /Pages or Form XObjects) are never mutated.
            var updatedInlineResources: [UInt8]?
            if let resEntry = pageDict.entries.first(where: { $0.key == "/Resources" }) {
                let resRaw = Array(pageObj.rawBytes[resEntry.valStart..<resEntry.valEnd])
                if let resRefNum = parseIndirectRefObjNum(resRaw),
                   let resObj = objects[resRefNum],
                   let stripped = stripOverlayFromResources(resObj.rawBytes, objects: objects),
                   stripped.didStrip {
                    pageModified = true
                    updatedInlineResources = stripped.dictBytes
                } else if let stripped = stripOverlayFromResources(resRaw, objects: objects),
                          stripped.didStrip {
                    pageModified = true
                    updatedInlineResources = stripped.dictBytes
                }
            }

            if pageModified {
                var newPageDict: [UInt8] = Array("<<".utf8)
                for entry in pageDict.entries {
                    if entry.key == stateKey { continue }
                    if entry.key == "/Contents" {
                        if let cVal = cleanedContentsValue {
                            newPageDict.append(contentsOf: " /Contents ".utf8)
                            newPageDict.append(contentsOf: cVal)
                        }
                        continue
                    }
                    if entry.key == "/Resources", let inlineRes = updatedInlineResources {
                        newPageDict.append(contentsOf: " /Resources ".utf8)
                        newPageDict.append(contentsOf: inlineRes)
                        continue
                    }
                    newPageDict.append(0x20)
                    newPageDict.append(contentsOf: pageObj.rawBytes[entry.keyStart..<entry.valEnd])
                }
                newPageDict.append(contentsOf: " >>".utf8)
                var full: [UInt8] = Array("\(leaf.objNum) \(pageObj.gen) obj\n".utf8)
                full.append(contentsOf: newPageDict)
                full.append(contentsOf: "\nendobj\n".utf8)
                objects[leaf.objNum] = PDFObj(objNum: leaf.objNum, gen: pageObj.gen, rawBytes: full)
            }
        }

        guard foundAnyState else { return nil }

        // O(N) root-reachability garbage collection: retain every object reachable from /Root
        // and the trailer dictionary (e.g. /Info), safely reclaiming orphaned /MacPDFState,
        // /MacPDFWrapper, /MacPDFOv, and overlay /Font or /ExtGState streams without dangling refs.
        let reachable = collectReachableObjects(from: pdf.rootObjNum, trailerBytes: pdf.trailerBytes, in: objects)
        objects = objects.filter { reachable.contains($0.key) }

        guard let cleanBaseData = assembleClassicPDF(
            headerBytes: pdf.headerBytes,
            objects: objects,
            totalSize: pdf.maxObjNum + 1,
            trailerBytes: pdf.trailerBytes
        ) else {
            return nil
        }
        return (cleanBaseData, annotationsByPage)
    }

    // MARK: - Clean Base Builder

    private static func buildCleanBasePDF(from document: PDFDocument) -> Data? {
        guard let rawSnapshot = document.dataRepresentation() else { return nil }
        let sanitizedSnapshot = PDFSavePipeline.sanitize(rawSnapshot)
        guard let tempDoc = PDFDocument(data: sanitizedSnapshot),
              !tempDoc.isLocked else {
            return nil
        }
        for i in 0..<tempDoc.pageCount {
            guard let page = tempDoc.page(at: i) else { continue }
            for ann in page.annotations where isManagedAnnotation(ann) {
                page.removeAnnotation(ann)
            }
        }
        guard let rawClean = tempDoc.dataRepresentation() else { return nil }
        return PDFSavePipeline.sanitize(rawClean)
    }

    // MARK: - Annotation Serialization / Deserialization

    private static func serializeAnnotation(_ ann: PDFAnnotation) -> MacPDFSavedAnnotation? {
        guard let type = ann.type else { return nil }
        let b = ann.bounds
        let boundsArr = [Double(b.minX), Double(b.minY), Double(b.width), Double(b.height)]
        let colorArr = colorToArray(ann.color)
        let interiorArr = ann.interiorColor.flatMap { c -> [Double]? in
            let s = c.usingColorSpace(.sRGB) ?? c
            return s.alphaComponent > 0.001 ? colorToArray(s) : nil
        }
        let tagStr = MacPDFAnnotationTag.tag(ann)
        let tag: String? = tagStr.isEmpty ? nil : tagStr
        let lineWidth = ann.border.map { Double($0.lineWidth) }

        var quads: [[Double]]?
        if type == "Highlight" || type == "Underline" || type == "StrikeOut" {
            quads = extractPageSpaceQuads(for: ann).map { q in
                q.flatMap { [Double($0.x), Double($0.y)] }
            }
        }

        var paths: [[[Double]]]?
        if type == "Ink", let bezierPaths = ann.paths, !bezierPaths.isEmpty {
            let origin = b.origin
            paths = bezierPaths.map { path in
                AnnotationFactory.extractPoints(from: path).map { pt in
                    [Double(pt.x + origin.x), Double(pt.y + origin.y)]
                }
            }
        }

        var contents: String?
        var fontSize: Double?
        var fontColor: [Double]?
        var alignment: Int?
        if type == "FreeText" {
            contents = ann.contents ?? ""
            fontSize = Double(ann.font?.pointSize ?? 16.0)
            fontColor = colorToArray(ann.fontColor ?? .black)
            alignment = ann.alignment.rawValue
        }

        return MacPDFSavedAnnotation(
            type: type,
            bounds: boundsArr,
            color: colorArr,
            interiorColor: interiorArr,
            lineWidth: lineWidth,
            tag: tag,
            quads: quads,
            paths: paths,
            contents: contents,
            fontSize: fontSize,
            fontColor: fontColor,
            alignment: alignment
        )
    }

    private static func deserializeAnnotation(_ s: MacPDFSavedAnnotation) -> PDFAnnotation? {
        guard s.bounds.count == 4 else { return nil }
        let bounds = CGRect(x: s.bounds[0], y: s.bounds[1], width: s.bounds[2], height: s.bounds[3])
        let color = arrayToColor(s.color) ?? .yellow
        let lw = CGFloat(s.lineWidth ?? 2.0)

        let ann: PDFAnnotation
        switch s.type {
        case "Highlight", "Underline", "StrikeOut":
            let subtype: PDFAnnotationSubtype = (s.type == "Highlight") ? .highlight : ((s.type == "Underline") ? .underline : .strikeOut)
            ann = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
            if s.type == "Highlight" {
                let op = (color.alphaComponent < 0.99) ? color.alphaComponent : AnnotationFactory.highlightOpacity(for: color)
                ann.color = color.withAlphaComponent(op)
            } else {
                ann.color = color.withAlphaComponent(1.0)
            }
            if let quads = s.quads, !quads.isEmpty {
                var values: [NSValue] = []
                for q in quads where q.count == 8 {
                    for i in stride(from: 0, to: 8, by: 2) {
                        values.append(NSValue(point: NSPoint(x: q[i] - Double(bounds.minX), y: q[i + 1] - Double(bounds.minY))))
                    }
                }
                if values.count >= 4 {
                    ann.quadrilateralPoints = values
                }
            }

        case "Square", "Circle":
            let subtype: PDFAnnotationSubtype = (s.type == "Circle") ? .circle : .square
            ann = MultiplyShapeAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
            let border = PDFBorder()
            border.lineWidth = lw
            ann.border = border
            ann.color = color
            if let icArr = s.interiorColor, let ic = arrayToColor(icArr) {
                ann.interiorColor = ic
            } else {
                ann.interiorColor = .clear
            }
            if let tag = s.tag {
                ann.setValue(tag, forAnnotationKey: MacPDFAnnotationTag.nameKey)
            }

        case "Ink":
            let useSubclass = (s.tag?.hasPrefix(MacPDFAnnotationTag.arrowPrefix) == true) ||
                              (s.tag?.hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix) == true)
            ann = useSubclass
                ? CurvedArrowAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
                : PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            let border = PDFBorder()
            border.lineWidth = lw
            ann.border = border
            ann.color = color
            if let tag = s.tag {
                ann.setValue(tag, forAnnotationKey: MacPDFAnnotationTag.nameKey)
            }
            if let savedPaths = s.paths {
                for poly in savedPaths where !poly.isEmpty {
                    let bp = NSBezierPath()
                    bp.lineCapStyle = .round
                    bp.lineJoinStyle = .round
                    bp.lineWidth = lw
                    bp.move(to: CGPoint(x: poly[0][0] - Double(bounds.minX), y: poly[0][1] - Double(bounds.minY)))
                    if poly.count == 1 {
                        bp.line(to: CGPoint(x: poly[0][0] - Double(bounds.minX) + 0.1, y: poly[0][1] - Double(bounds.minY) + 0.1))
                    } else {
                        for pt in poly.dropFirst() where pt.count >= 2 {
                            bp.line(to: CGPoint(x: pt[0] - Double(bounds.minX), y: pt[1] - Double(bounds.minY)))
                        }
                    }
                    ann.add(bp)
                }
            }

        case "FreeText":
            ann = CrispFreeTextAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            ann.contents = s.contents ?? ""
            ann.font = AnnotationFactory.freeTextFont(size: CGFloat(s.fontSize ?? 16.0))
            ann.fontColor = s.fontColor.flatMap(arrayToColor) ?? .black
            ann.color = .clear
            let border = PDFBorder()
            border.lineWidth = 0
            ann.border = border
            ann.alignment = s.alignment.flatMap(NSTextAlignment.init(rawValue:)) ?? .left

        default:
            return nil
        }

        ann.shouldDisplay = true
        ann.shouldPrint = true
        return ann
    }

    private static func extractPageSpaceQuads(for ann: PDFAnnotation) -> [[CGPoint]] {
        let b = ann.bounds
        if let pts = ann.quadrilateralPoints, pts.count >= 4 {
            var quads: [[CGPoint]] = []
            let count = (pts.count / 4) * 4
            for i in stride(from: 0, to: count, by: 4) {
                let quad = (0..<4).map { j -> CGPoint in
                    let p = pts[i + j].pointValue
                    return CGPoint(x: p.x + b.minX, y: p.y + b.minY)
                }
                quads.append(quad)
            }
            if !quads.isEmpty { return quads }
        }
        return [[
            CGPoint(x: b.minX, y: b.maxY),
            CGPoint(x: b.maxX, y: b.maxY),
            CGPoint(x: b.minX, y: b.minY),
            CGPoint(x: b.maxX, y: b.minY)
        ]]
    }

    private static func colorToArray(_ color: NSColor) -> [Double] {
        let c = color.usingColorSpace(.sRGB) ?? color
        return [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent)]
    }

    private static func arrayToColor(_ arr: [Double]) -> NSColor? {
        guard arr.count == 4 else { return nil }
        return NSColor(srgbRed: arr[0], green: arr[1], blue: arr[2], alpha: arr[3])
    }

    // MARK: - Vector Overlay PDF Renderer

    private static func renderOverlayPDF(annotations: [PDFAnnotation], mediaBox: CGRect) -> Data? {
        let data = NSMutableData()
        var box = mediaBox
        guard let consumer = CGDataConsumer(data: data),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return nil
        }

        ctx.beginPDFPage(nil)

        // Draw order: Multiply highlights/fills/markers first, then crisp opaque strokes, arrows, and text on top
        let highlights = annotations.filter { $0.type == "Highlight" }
        let multiplyShapes = annotations.filter {
            ($0.type == "Square" || $0.type == "Circle") && MacPDFAnnotationTag.isMultiplyHighlight($0)
        }
        let multiplyMarkers = annotations.filter {
            $0.type == "Ink" && MacPDFAnnotationTag.tag($0).hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix)
        }
        let others = annotations.filter { ann in
            let t = ann.type ?? ""
            if t == "Highlight" { return false }
            if (t == "Square" || t == "Circle") && MacPDFAnnotationTag.isMultiplyHighlight(ann) { return false }
            if t == "Ink" && MacPDFAnnotationTag.tag(ann).hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix) { return false }
            return true
        }

        for ann in highlights {
            drawHighlight(ann, in: ctx)
        }
        for ann in multiplyShapes {
            drawShape(ann, in: ctx)
        }
        for ann in multiplyMarkers {
            drawMarker(ann, in: ctx)
        }
        for ann in others {
            switch ann.type ?? "" {
            case "Underline":
                drawMarkupLine(ann, strikeOut: false, in: ctx)
            case "StrikeOut":
                drawMarkupLine(ann, strikeOut: true, in: ctx)
            case "Square", "Circle":
                drawShape(ann, in: ctx)
            case "Ink":
                if MacPDFAnnotationTag.isArrow(ann) {
                    drawArrow(ann, in: ctx)
                } else {
                    drawInk(ann, in: ctx)
                }
            case "FreeText":
                drawFreeText(ann, in: ctx)
            default:
                break
            }
        }

        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private static func drawHighlight(_ ann: PDFAnnotation, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        let base = ann.color.usingColorSpace(.sRGB) ?? ann.color
        let op = (base.alphaComponent < 0.99) ? base.alphaComponent : AnnotationFactory.highlightOpacity(for: base)
        ctx.setFillColor(base.withAlphaComponent(op).cgColor)

        for quad in extractPageSpaceQuads(for: ann) {
            let minX = quad.map(\.x).min() ?? 0
            let maxX = quad.map(\.x).max() ?? 0
            let minY = quad.map(\.y).min() ?? 0
            let maxY = quad.map(\.y).max() ?? 0
            let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            guard rect.width > 0.2 && rect.height > 0.2 else { continue }
            let isAxisAligned = quad.allSatisfy {
                (abs($0.x - minX) < 0.6 || abs($0.x - maxX) < 0.6) &&
                (abs($0.y - minY) < 0.6 || abs($0.y - maxY) < 0.6)
            }
            if isAxisAligned {
                let rad = min(2.5, rect.height * 0.16)
                let path = CGPath(roundedRect: rect, cornerWidth: rad, cornerHeight: rad, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
            } else {
                // Standard PDF quad order: tl, tr, bl, br -> polygon order tl, tr, br, bl
                ctx.beginPath()
                ctx.move(to: quad[0])
                ctx.addLine(to: quad[1])
                ctx.addLine(to: quad[3])
                ctx.addLine(to: quad[2])
                ctx.closePath()
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }

    private static func drawMarkupLine(_ ann: PDFAnnotation, strikeOut: Bool, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.normal)
        let base = ann.color.usingColorSpace(.sRGB) ?? ann.color
        ctx.setStrokeColor(base.withAlphaComponent(1.0).cgColor)
        ctx.setLineCap(.round)

        for quad in extractPageSpaceQuads(for: ann) {
            let minX = quad.map(\.x).min() ?? 0
            let maxX = quad.map(\.x).max() ?? 0
            let minY = quad.map(\.y).min() ?? 0
            let maxY = quad.map(\.y).max() ?? 0
            let h = maxY - minY
            guard maxX - minX > 0.5 else { continue }
            let lw = max(1.0, min(3.0, h * 0.08))
            let y = strikeOut ? (minY + h * 0.48) : (minY + max(0.8, lw * 0.6))
            ctx.setLineWidth(lw)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: minX, y: y))
            ctx.addLine(to: CGPoint(x: maxX, y: y))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawShape(_ ann: PDFAnnotation, in ctx: CGContext) {
        ctx.saveGState()
        let lw = max(0, ann.border?.lineWidth ?? 0)
        let inset = max(1.0, lw / 2.0 + 1.0)
        let r = ann.bounds.insetBy(dx: inset, dy: inset)
        guard r.width > 0.5 && r.height > 0.5 else {
            ctx.restoreGState()
            return
        }

        let isCircle = (ann.type == "Circle")
        let isHighlightFill = MacPDFAnnotationTag.isMultiplyHighlight(ann)

        if isHighlightFill {
            ctx.setBlendMode(.multiply)
            let baseFill = (ann.interiorColor ?? ann.color).usingColorSpace(.sRGB) ?? ann.color
            let op = (baseFill.alphaComponent < 0.99) ? baseFill.alphaComponent : AnnotationFactory.shapeHighlightOpacity(for: baseFill)
            ctx.setFillColor(baseFill.withAlphaComponent(op).cgColor)
            if isCircle {
                ctx.fillEllipse(in: r)
            } else {
                ctx.fill(r)
            }
        }

        if lw > 0 {
            let strokeColor = ann.color.usingColorSpace(.sRGB) ?? ann.color
            ctx.setBlendMode(isHighlightFill ? .multiply : .normal)
            ctx.setStrokeColor(strokeColor.withAlphaComponent(isHighlightFill ? 0.78 : 1.0).cgColor)
            ctx.setLineWidth(lw)
            if isCircle {
                ctx.strokeEllipse(in: r)
            } else {
                ctx.stroke(r)
            }
        }
        ctx.restoreGState()
    }

    private static func drawMarker(_ ann: PDFAnnotation, in ctx: CGContext) {
        guard let paths = ann.paths, !paths.isEmpty else { return }
        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        let base = ann.color.usingColorSpace(.sRGB) ?? ann.color
        let op = (base.alphaComponent < 0.99) ? base.alphaComponent : AnnotationFactory.markerOpacity(for: base)
        ctx.setStrokeColor(base.withAlphaComponent(op).cgColor)
        ctx.setLineWidth(max(1.0, ann.border?.lineWidth ?? 16.0))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        strokePaths(paths, origin: ann.bounds.origin, in: ctx)
        ctx.restoreGState()
    }

    private static func drawInk(_ ann: PDFAnnotation, in ctx: CGContext) {
        guard let paths = ann.paths, !paths.isEmpty else { return }
        ctx.saveGState()
        ctx.setBlendMode(.normal)
        let base = ann.color.usingColorSpace(.sRGB) ?? ann.color
        ctx.setStrokeColor(base.cgColor)
        ctx.setLineWidth(max(0.5, ann.border?.lineWidth ?? 2.0))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        strokePaths(paths, origin: ann.bounds.origin, in: ctx)
        ctx.restoreGState()
    }

    private static func strokePaths(_ paths: [NSBezierPath], origin: CGPoint, in ctx: CGContext) {
        for bezier in paths {
            let pts = AnnotationFactory.extractPoints(from: bezier)
            guard !pts.isEmpty else { continue }
            ctx.beginPath()
            ctx.move(to: CGPoint(x: pts[0].x + origin.x, y: pts[0].y + origin.y))
            if pts.count == 1 {
                ctx.addLine(to: CGPoint(x: pts[0].x + origin.x + 0.1, y: pts[0].y + origin.y + 0.1))
            } else {
                for pt in pts.dropFirst() {
                    ctx.addLine(to: CGPoint(x: pt.x + origin.x, y: pt.y + origin.y))
                }
            }
            ctx.strokePath()
        }
    }

    private static func drawArrow(_ ann: PDFAnnotation, in ctx: CGContext) {
        guard let paths = ann.paths, paths.count >= 2 else { return }
        ctx.saveGState()
        ctx.setBlendMode(.normal)
        let origin = ann.bounds.origin
        let lw = max(1.5, ann.border?.lineWidth ?? 2.5)
        let color = (ann.color.usingColorSpace(.sRGB) ?? ann.color).cgColor

        let shaftPts = AnnotationFactory.extractPoints(from: paths[0]).map {
            CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
        }
        let headPts = AnnotationFactory.extractPoints(from: paths[1]).map {
            CGPoint(x: $0.x + origin.x, y: $0.y + origin.y)
        }

        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lw)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if shaftPts.count >= 2 {
            ctx.beginPath()
            ctx.move(to: shaftPts[0])
            for pt in shaftPts.dropFirst() {
                ctx.addLine(to: pt)
            }
            ctx.strokePath()
        }
        if headPts.count >= 3 {
            ctx.beginPath()
            ctx.move(to: headPts[0])
            ctx.addLine(to: headPts[1])
            ctx.addLine(to: headPts[2])
            ctx.closePath()
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private static func drawFreeText(_ ann: PDFAnnotation, in ctx: CGContext) {
        let text = ann.contents ?? ""
        guard !text.isEmpty, ann.bounds.width > 1, ann.bounds.height > 1 else { return }
        AnnotationFactory.drawFreeTextContent(
            text: text,
            in: ann.bounds,
            fontSize: ann.font?.pointSize ?? 16.0,
            color: ann.fontColor ?? .black,
            alignment: ann.alignment,
            scale: 1.0,
            context: ctx
        )
    }

    // MARK: - Classic XRef PDF Representation

    private struct PDFObj {
        let objNum: Int
        let gen: Int
        let rawBytes: [UInt8]
    }

    private struct ParsedPDF {
        let headerBytes: [UInt8]
        let objects: [Int: PDFObj]
        let trailerBytes: [UInt8]
        let rootObjNum: Int
        let maxObjNum: Int
    }

    private struct LeafPage {
        let objNum: Int
        let resourcesBytes: [UInt8]?
        let inheritedResourcesBytes: [UInt8]?
    }

    private struct DictEntry {
        let key: String
        let keyStart: Int
        let valStart: Int
        let valEnd: Int
    }

    private static func parseClassicPDF(_ data: Data) -> ParsedPDF? {
        parseClassicPDF([UInt8](data))
    }

    private static func parseClassicPDF(_ bytes: [UInt8]) -> ParsedPDF? {
        guard bytes.count >= 32,
              bytes[0] == 0x25, bytes[1] == 0x50, bytes[2] == 0x44, bytes[3] == 0x46, bytes[4] == 0x2D else {
            return nil
        }

        guard let startXrefOffset = findLastToken(bytes, token: Array("startxref".utf8), fromEndLimit: 1024),
              let xrefOffset = readInt(bytes, from: startXrefOffset + 9, end: bytes.count)?.0 else {
            return nil
        }
        guard xrefOffset >= 0 && xrefOffset + 4 <= bytes.count,
              matchBytes(bytes, at: xrefOffset, token: Array("xref".utf8)),
              isPDFDelimiterOrWhitespace(bytes[xrefOffset + 4]) else {
            return nil
        }
        guard let trailerIdx = findToken(bytes, token: Array("trailer".utf8), start: xrefOffset, end: startXrefOffset) else {
            return nil
        }

        let trailerBytes = Array(bytes[trailerIdx..<startXrefOffset])
        guard let tDictStart = findToken(trailerBytes, token: Array("<<".utf8), start: 0, end: trailerBytes.count),
              let tDictEnd = findMatchingDictEnd(trailerBytes, start: tDictStart, end: trailerBytes.count) else {
            return nil
        }
        let tEntries = parseTopLevelDictEntries(trailerBytes, dictStart: tDictStart, dictEnd: tDictEnd)
        if tEntries.contains(where: { $0.key == "/Encrypt" || $0.key == "/Prev" || $0.key == "/XRefStm" }) {
            return nil
        }
        guard let rootEntry = tEntries.first(where: { $0.key == "/Root" }),
              let rootObjNum = parseIndirectRefObjNum(Array(trailerBytes[rootEntry.valStart..<rootEntry.valEnd])) else {
            return nil
        }

        guard let parsedXref = parseXrefTable(bytes, start: xrefOffset + 4, end: trailerIdx) else {
            return nil
        }
        let inUse = parsedXref.entries.sorted { $0.offset < $1.offset }
        guard !inUse.isEmpty else { return nil }

        let firstOffset = inUse[0].offset
        guard firstOffset > 0 && firstOffset < xrefOffset else { return nil }
        let headerBytes = Array(bytes[0..<firstOffset])

        var objects: [Int: PDFObj] = [:]
        objects.reserveCapacity(inUse.count)
        var maxObjNum = parsedXref.maxObjNum

        for i in 0..<inUse.count {
            let entry = inUse[i]
            let start = entry.offset
            let rawEnd = (i + 1 < inUse.count) ? inUse[i + 1].offset : xrefOffset
            guard start >= 0 && start < rawEnd && rawEnd <= bytes.count else {
                return nil
            }
            let objBytes = trimObjectSlice(bytes, start: start, end: rawEnd)
            objects[entry.objNum] = PDFObj(objNum: entry.objNum, gen: entry.gen, rawBytes: objBytes)
            if entry.objNum > maxObjNum { maxObjNum = entry.objNum }
        }

        return ParsedPDF(
            headerBytes: headerBytes,
            objects: objects,
            trailerBytes: trailerBytes,
            rootObjNum: rootObjNum,
            maxObjNum: maxObjNum
        )
    }

    private static func assembleClassicPDF(
        headerBytes: [UInt8],
        objects: [Int: PDFObj],
        totalSize: Int,
        trailerBytes: [UInt8]
    ) -> Data? {
        var out = Data()
        out.append(contentsOf: headerBytes)

        var offsets = [(inUse: Bool, offset: Int, gen: Int)](repeating: (false, 0, 65535), count: totalSize)
        var freeList: [Int] = []
        for objNum in 0..<totalSize {
            if let obj = objects[objNum] {
                let offset = out.count
                offsets[objNum] = (true, offset, obj.gen)
                out.append(contentsOf: obj.rawBytes)
                if let last = obj.rawBytes.last, last != 0x0A {
                    out.append(0x0A)
                }
            } else {
                freeList.append(objNum)
            }
        }

        // ISO 32000-1 §7.5.4 singly-linked free list starting at object 0
        var nextFree: [Int: Int] = [:]
        if !freeList.isEmpty {
            for idx in 0..<freeList.count {
                let cur = freeList[idx]
                let nxt = (idx + 1 < freeList.count) ? freeList[idx + 1] : 0
                nextFree[cur] = nxt
            }
        }

        let xrefOffset = out.count
        out.append(contentsOf: "xref\n0 \(totalSize)\n".utf8)
        for objNum in 0..<totalSize {
            let entry = offsets[objNum]
            let line: String
            if entry.inUse {
                line = String(format: "%010d %05d n \n", entry.offset, entry.gen)
            } else {
                let gen = (objNum == 0) ? 65535 : 0
                let nxt = nextFree[objNum] ?? 0
                line = String(format: "%010d %05d f \n", nxt, gen)
            }
            out.append(contentsOf: line.utf8)
        }

        let updatedTrailer = updateTrailerSize(trailerBytes, newSize: totalSize) ?? trailerBytes
        out.append(contentsOf: updatedTrailer)
        if let last = updatedTrailer.last, last != 0x0A {
            out.append(0x0A)
        }
        out.append(contentsOf: "startxref\n\(xrefOffset)\n%%EOF\n".utf8)
        return out
    }

    // MARK: - Page Tree Traversal

    private static func collectLeafPages(in pdf: ParsedPDF) -> [LeafPage] {
        guard let rootObj = pdf.objects[pdf.rootObjNum],
              let rootDict = extractTopLevelDict(rootObj.rawBytes),
              let pagesEntry = rootDict.entries.first(where: { $0.key == "/Pages" }),
              let pagesObjNum = parseIndirectRefObjNum(Array(rootObj.rawBytes[pagesEntry.valStart..<pagesEntry.valEnd])) else {
            return []
        }
        var leaves: [LeafPage] = []
        var visited: Set<Int> = []
        walkPageTree(nodeNum: pagesObjNum, inheritedResources: nil, objects: pdf.objects, visited: &visited, leaves: &leaves)
        return leaves
    }

    private static func walkPageTree(
        nodeNum: Int,
        inheritedResources: [UInt8]?,
        objects: [Int: PDFObj],
        visited: inout Set<Int>,
        leaves: inout [LeafPage]
    ) {
        guard !visited.contains(nodeNum),
              let obj = objects[nodeNum],
              let dict = extractTopLevelDict(obj.rawBytes) else {
            return
        }
        visited.insert(nodeNum)

        let ownRes: [UInt8]? = dict.entries.first(where: { $0.key == "/Resources" }).map {
            Array(obj.rawBytes[$0.valStart..<$0.valEnd])
        }
        let effectiveInherited = ownRes ?? inheritedResources

        if let kidsEntry = dict.entries.first(where: { $0.key == "/Kids" }) {
            let kidsVal = Array(obj.rawBytes[kidsEntry.valStart..<kidsEntry.valEnd])
            let resolvedKids: [UInt8]
            if let refNum = parseIndirectRefObjNum(kidsVal), let arrObj = objects[refNum] {
                resolvedKids = bodyAfterObjHeader(arrObj.rawBytes)
            } else {
                resolvedKids = kidsVal
            }
            for childNum in extractAllIndirectRefObjNums(in: resolvedKids) {
                walkPageTree(
                    nodeNum: childNum,
                    inheritedResources: effectiveInherited,
                    objects: objects,
                    visited: &visited,
                    leaves: &leaves
                )
            }
        } else {
            leaves.append(LeafPage(
                objNum: nodeNum,
                resourcesBytes: ownRes,
                inheritedResourcesBytes: inheritedResources
            ))
        }
    }

    // MARK: - Overlay Stream & Resource Renumbering

    private static func extractSingleStream(
        from ovPDF: ParsedPDF,
        pageDictBytes: [UInt8],
        entries: [DictEntry]
    ) -> (streamBytes: [UInt8], extraStreamDictBytes: [UInt8]?)? {
        guard let cEntry = entries.first(where: { $0.key == "/Contents" }) else { return nil }
        let cVal = Array(pageDictBytes[cEntry.valStart..<cEntry.valEnd])
        let refs = extractContentRefStrings(valueBytes: cVal, in: ovPDF.objects)
        guard let firstRef = refs.first,
              let refNum = parseIndirectRefObjNum(Array(firstRef.utf8)),
              let streamObj = ovPDF.objects[refNum],
              let parsed = parseRawStream(streamObj.rawBytes, in: ovPDF.objects) else {
            return nil
        }

        // Single stream fast-path: preserve direct /Filter and /DecodeParms (skip indirect refs)
        if refs.count == 1 {
            var extra: [UInt8] = []
            if let d = extractTopLevelDict(streamObj.rawBytes) {
                var allDirect = true
                for e in d.entries where e.key == "/Filter" || e.key == "/DecodeParms" {
                    let valSlice = Array(streamObj.rawBytes[e.valStart..<e.valEnd])
                    if !extractAllIndirectRefObjNums(in: valSlice).isEmpty {
                        allDirect = false
                        break
                    }
                    if !extra.isEmpty { extra.append(0x20) }
                    extra.append(contentsOf: streamObj.rawBytes[e.keyStart..<e.valEnd])
                }
                if allDirect {
                    return (parsed.rawBytes, extra.isEmpty ? nil : extra)
                }
            }
        }

        // Multiple overlay content streams (or indirect /Filter): decode and concatenate uncompressed
        var combined: [UInt8] = []
        for ref in refs {
            guard let rNum = parseIndirectRefObjNum(Array(ref.utf8)),
                  let sObj = ovPDF.objects[rNum],
                  let decoded = extractDecodedStreamBytes(from: sObj.rawBytes, in: ovPDF.objects) else {
                return nil
            }
            combined.append(contentsOf: decoded)
            combined.append(0x0A)
        }
        return (combined, nil)
    }

    private static func remapReachableObjects(
        from seedBytes: [UInt8],
        in ovPDF: ParsedPDF,
        allocObjNum: () -> Int,
        putObject: (Int, [UInt8]) -> Void
    ) -> [Int: Int] {
        var remap: [Int: Int] = [:]
        var queue: [Int] = []

        for refNum in extractAllIndirectRefObjNums(in: seedBytes) {
            if remap[refNum] == nil, ovPDF.objects[refNum] != nil {
                remap[refNum] = allocObjNum()
                queue.append(refNum)
            }
        }

        var head = 0
        while head < queue.count {
            let oldNum = queue[head]
            head += 1
            guard let obj = ovPDF.objects[oldNum] else { continue }
            let headerEnd = findObjBodyStart(obj.rawBytes)
            let scanEnd = findStreamKeywordOffset(obj.rawBytes, start: headerEnd) ?? findLastEndObj(obj.rawBytes, start: headerEnd) ?? obj.rawBytes.count
            let nonStreamSlice = Array(obj.rawBytes[headerEnd..<scanEnd])
            for dep in extractAllIndirectRefObjNums(in: nonStreamSlice) {
                if remap[dep] == nil, ovPDF.objects[dep] != nil {
                    remap[dep] = allocObjNum()
                    queue.append(dep)
                }
            }
        }

        for (oldNum, newNum) in remap {
            guard let obj = ovPDF.objects[oldNum] else { continue }
            let headerEnd = findObjBodyStart(obj.rawBytes)
            let tailStart = findStreamKeywordOffset(obj.rawBytes, start: headerEnd)
            if let streamStart = tailStart {
                // Rewrite only the dictionary header before `stream`, keeping stream bytes untouched!
                let dictSlice = Array(obj.rawBytes[headerEnd..<streamStart])
                let rewrittenDict = rewriteIndirectRefs(in: dictSlice, remap: remap)
                let endObjEnd = findLastEndObj(obj.rawBytes, start: streamStart) ?? obj.rawBytes.count
                var body: [UInt8] = rewrittenDict
                body.append(contentsOf: obj.rawBytes[streamStart..<endObjEnd])
                putObject(newNum, body)
            } else {
                let endObjEnd = findLastEndObj(obj.rawBytes, start: headerEnd) ?? obj.rawBytes.count
                let bodySlice = Array(obj.rawBytes[headerEnd..<endObjEnd])
                putObject(newNum, rewriteIndirectRefs(in: bodySlice, remap: remap))
            }
        }
        return remap
    }

    // MARK: - Resource & Content Helpers

    private static func resolveEffectiveDictBytes(directOrRef: [UInt8]?, in objects: [Int: PDFObj]) -> [UInt8]? {
        guard let bytes = directOrRef else { return nil }
        if let refNum = parseIndirectRefObjNum(bytes), let obj = objects[refNum] {
            let body = bodyAfterObjHeader(obj.rawBytes)
            let end = findLastEndObj(body, start: 0) ?? body.count
            return Array(body[0..<end])
        }
        return bytes
    }

    private static func mergeXObjectIntoResources(
        resourcesDictBytes: [UInt8],
        key: String,
        value: String,
        in objects: [Int: PDFObj]
    ) -> [UInt8] {
        guard let dStart = findToken(resourcesDictBytes, token: Array("<<".utf8), start: 0, end: resourcesDictBytes.count),
              let dEnd = findMatchingDictEnd(resourcesDictBytes, start: dStart, end: resourcesDictBytes.count) else {
            return Array("<< /XObject << \(key) \(value) >> >>".utf8)
        }
        let entries = parseTopLevelDictEntries(resourcesDictBytes, dictStart: dStart, dictEnd: dEnd)

        var xObjBytes: [UInt8] = Array("<<".utf8)
        var existingXObjEntries: [DictEntry] = []
        var sourceXObjBuffer: [UInt8] = []

        if let xoEntry = entries.first(where: { $0.key == "/XObject" }) {
            let rawXO = Array(resourcesDictBytes[xoEntry.valStart..<xoEntry.valEnd])
            if let resolved = resolveEffectiveDictBytes(directOrRef: rawXO, in: objects),
               let xs = findToken(resolved, token: Array("<<".utf8), start: 0, end: resolved.count),
               let xe = findMatchingDictEnd(resolved, start: xs, end: resolved.count) {
                sourceXObjBuffer = resolved
                existingXObjEntries = parseTopLevelDictEntries(resolved, dictStart: xs, dictEnd: xe)
            }
        }
        for e in existingXObjEntries where e.key != key {
            xObjBytes.append(0x20)
            xObjBytes.append(contentsOf: sourceXObjBuffer[e.keyStart..<e.valEnd])
        }
        xObjBytes.append(contentsOf: " \(key) \(value) >>".utf8)

        var out: [UInt8] = Array("<<".utf8)
        for e in entries where e.key != "/XObject" {
            out.append(0x20)
            out.append(contentsOf: resourcesDictBytes[e.keyStart..<e.valEnd])
        }
        out.append(contentsOf: " /XObject ".utf8)
        out.append(contentsOf: xObjBytes)
        out.append(contentsOf: " >>".utf8)
        return out
    }

    private static func stripOverlayFromResources(
        _ rawBytes: [UInt8],
        objects: [Int: PDFObj]
    ) -> (didStrip: Bool, dictBytes: [UInt8])? {
        guard let d = extractTopLevelDict(rawBytes) else { return nil }
        guard let xoEntry = d.entries.first(where: { $0.key == "/XObject" }) else {
            return (false, Array(rawBytes[d.start..<d.end]))
        }
        let rawXO = Array(rawBytes[xoEntry.valStart..<xoEntry.valEnd])
        guard let resolvedXO = resolveEffectiveDictBytes(directOrRef: rawXO, in: objects),
              let xs = findToken(resolvedXO, token: Array("<<".utf8), start: 0, end: resolvedXO.count),
              let xe = findMatchingDictEnd(resolvedXO, start: xs, end: resolvedXO.count) else {
            return (false, Array(rawBytes[d.start..<d.end]))
        }
        let xoEntries = parseTopLevelDictEntries(resolvedXO, dictStart: xs, dictEnd: xe)
        guard xoEntries.contains(where: { $0.key == overlayKey }) else {
            return (false, Array(rawBytes[d.start..<d.end]))
        }
        let remainingXO = xoEntries.filter { $0.key != overlayKey }

        var out: [UInt8] = Array("<<".utf8)
        for e in d.entries where e.key != "/XObject" {
            out.append(0x20)
            out.append(contentsOf: rawBytes[e.keyStart..<e.valEnd])
        }
        if !remainingXO.isEmpty {
            out.append(contentsOf: " /XObject <<".utf8)
            for e in remainingXO {
                out.append(0x20)
                out.append(contentsOf: resolvedXO[e.keyStart..<e.valEnd])
            }
            out.append(contentsOf: " >>".utf8)
        }
        out.append(contentsOf: " >>".utf8)
        return (true, out)
    }

    private static func extractContentRefStrings(valueBytes: [UInt8], in objects: [Int: PDFObj]) -> [String] {
        let trimmedStart = skipWhitespaceAndComments(valueBytes, from: 0, end: valueBytes.count)
        guard trimmedStart < valueBytes.count else { return [] }
        if valueBytes[trimmedStart] == 0x5B { // '[' array
            return extractAllIndirectRefs(in: valueBytes).map { "\($0.objNum) \($0.gen) R" }
        }
        if let ref = matchIndirectRef(valueBytes, at: trimmedStart, end: valueBytes.count),
           skipWhitespaceAndComments(valueBytes, from: ref.endIndex, end: valueBytes.count) == valueBytes.count,
           let obj = objects[ref.objNum] {
            let body = bodyAfterObjHeader(obj.rawBytes)
            let bStart = skipWhitespaceAndComments(body, from: 0, end: body.count)
            if bStart < body.count && body[bStart] == 0x5B {
                return extractAllIndirectRefs(in: body).map { "\($0.objNum) \($0.gen) R" }
            }
            return ["\(ref.objNum) \(ref.gen) R"]
        }
        return []
    }

    private static func makeStreamBody(dictEntries: String, streamBytes: [UInt8]) -> [UInt8] {
        var body: [UInt8] = Array("<< \(dictEntries) >>\nstream\n".utf8)
        body.append(contentsOf: streamBytes)
        body.append(contentsOf: "\nendstream".utf8)
        return body
    }

    private static func parseRawStream(_ objBytes: [UInt8], in objects: [Int: PDFObj]) -> (dictBytes: [UInt8], rawBytes: [UInt8])? {
        guard let d = extractTopLevelDict(objBytes) else { return nil }
        let afterDict = skipWhitespaceAndComments(objBytes, from: d.end, end: objBytes.count)
        guard afterDict + 6 < objBytes.count,
              matchBytes(objBytes, at: afterDict, token: Array("stream".utf8)),
              (objBytes[afterDict + 6] == 0x0A || objBytes[afterDict + 6] == 0x0D) else {
            return nil
        }
        var dataStart = afterDict + 6
        if objBytes[dataStart] == 0x0D {
            dataStart += 1
            if dataStart < objBytes.count && objBytes[dataStart] == 0x0A { dataStart += 1 }
        } else if objBytes[dataStart] == 0x0A {
            dataStart += 1
        }

        // Resolve direct or indirect /Length so binary streams containing "endstream" are safe
        if let lenEntry = d.entries.first(where: { $0.key == "/Length" }) {
            let lenVal = Array(objBytes[lenEntry.valStart..<lenEntry.valEnd])
            let resolvedLenBytes: [UInt8]
            if let refNum = parseIndirectRefObjNum(lenVal), let lObj = objects[refNum] {
                resolvedLenBytes = bodyAfterObjHeader(lObj.rawBytes)
            } else {
                resolvedLenBytes = lenVal
            }
            if let (declLen, afterLen) = readInt(resolvedLenBytes, from: 0, end: resolvedLenBytes.count),
               skipWhitespaceAndComments(resolvedLenBytes, from: afterLen, end: resolvedLenBytes.count) == resolvedLenBytes.count,
               declLen >= 0,
               dataStart + declLen <= objBytes.count {
                return (Array(objBytes[d.start..<d.end]), Array(objBytes[dataStart..<(dataStart + declLen)]))
            }
        }

        guard let endIdx = findLastToken(objBytes, token: Array("endstream".utf8), start: dataStart, end: objBytes.count) else {
            return nil
        }
        var dataEnd = endIdx
        if dataEnd >= dataStart + 2 && objBytes[dataEnd - 2] == 0x0D && objBytes[dataEnd - 1] == 0x0A {
            dataEnd -= 2
        } else if dataEnd >= dataStart + 1 && (objBytes[dataEnd - 1] == 0x0A || objBytes[dataEnd - 1] == 0x0D) {
            dataEnd -= 1
        }
        return (Array(objBytes[d.start..<d.end]), Array(objBytes[dataStart..<dataEnd]))
    }

    private static func extractDecodedStreamBytes(from objBytes: [UInt8], in objects: [Int: PDFObj]) -> [UInt8]? {
        guard let parsed = parseRawStream(objBytes, in: objects) else { return nil }
        guard let d = extractTopLevelDict(parsed.dictBytes) else { return parsed.rawBytes }
        if d.entries.contains(where: { $0.key == "/DecodeParms" }) {
            return nil
        }
        guard let filterEntry = d.entries.first(where: { $0.key == "/Filter" }) else {
            return parsed.rawBytes
        }
        let rawFilter = Array(parsed.dictBytes[filterEntry.valStart..<filterEntry.valEnd])
        let resolvedFilter: [UInt8]
        if let refNum = parseIndirectRefObjNum(rawFilter), let fObj = objects[refNum] {
            resolvedFilter = bodyAfterObjHeader(fObj.rawBytes)
        } else {
            resolvedFilter = rawFilter
        }
        let normalized = asciiString(resolvedFilter[...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized == "/FlateDecode" {
            return decompressZlib(parsed.rawBytes)
        }
        if normalized.hasPrefix("[") && normalized.hasSuffix("]") {
            let inner = normalized.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
            if inner == "/FlateDecode" {
                return decompressZlib(parsed.rawBytes)
            }
        }
        return nil
    }

    private static func decompressZlib(_ input: [UInt8]) -> [UInt8]? {
        // Validate RFC 1950 zlib header (no preset FDICT) before stripping 2-byte header & 4-byte Adler-32
        let payload: [UInt8]
        if input.count >= 6 {
            let cmf = input[0]
            let flg = input[1]
            let isValidZlibHeader = (cmf & 0x0F) == 8 &&
                                    (cmf >> 4) <= 7 &&
                                    ((Int(cmf) * 256 + Int(flg)) % 31) == 0 &&
                                    (flg & 0x20) == 0
            if isValidZlibHeader {
                payload = Array(input[2..<(input.count - 4)])
            } else {
                payload = input
            }
        } else {
            payload = input
        }
        guard !payload.isEmpty else { return [] }

        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }

        var output: [UInt8] = []
        let chunkSize = 16384
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        let ok = payload.withUnsafeBufferPointer { srcBuf -> Bool in
            stream.src_ptr = srcBuf.baseAddress!
            stream.src_size = srcBuf.count
            while true {
                let status: compression_status = chunk.withUnsafeMutableBufferPointer { dstBuf in
                    stream.dst_ptr = dstBuf.baseAddress!
                    stream.dst_size = chunkSize
                    return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(contentsOf: chunk[0..<produced])
                }
                switch status {
                case COMPRESSION_STATUS_END:
                    return true
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.src_size == 0 {
                        return false
                    }
                    continue
                default:
                    return false
                }
            }
        }
        return ok ? output : nil
    }

    private static func collectReachableObjects(
        from rootObjNum: Int,
        trailerBytes: [UInt8],
        in objects: [Int: PDFObj]
    ) -> Set<Int> {
        var reachable: Set<Int> = []
        var queue: [Int] = []

        func enqueue(_ n: Int) {
            if !reachable.contains(n), objects[n] != nil {
                reachable.insert(n)
                queue.append(n)
            }
        }

        enqueue(rootObjNum)
        if let dStart = findToken(trailerBytes, token: Array("<<".utf8), start: 0, end: trailerBytes.count),
           let dEnd = findMatchingDictEnd(trailerBytes, start: dStart, end: trailerBytes.count) {
            for ref in extractAllIndirectRefObjNums(in: Array(trailerBytes[dStart..<dEnd])) {
                enqueue(ref)
            }
        }

        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            guard let obj = objects[cur] else { continue }
            let headerEnd = findObjBodyStart(obj.rawBytes)
            let scanEnd = findStreamKeywordOffset(obj.rawBytes, start: headerEnd)
                ?? findLastEndObj(obj.rawBytes, start: headerEnd)
                ?? obj.rawBytes.count
            for dep in extractAllIndirectRefObjNums(in: Array(obj.rawBytes[headerEnd..<scanEnd])) {
                enqueue(dep)
            }
        }
        return reachable
    }

    // MARK: - Indirect Reference Scanning & Rewriting

    private static func extractAllIndirectRefObjNums(in bytes: [UInt8]) -> [Int] {
        extractAllIndirectRefs(in: bytes).map(\.objNum)
    }

    private static func extractAllIndirectRefs(in bytes: [UInt8]) -> [(objNum: Int, gen: Int)] {
        var result: [(objNum: Int, gen: Int)] = []
        var i = 0
        let end = bytes.count
        while i < end {
            let b = bytes[i]
            if b == 0x25 { // '%' comment
                while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                continue
            }
            if b == 0x28 { // '(' literal string
                i = scanLiteralStringEnd(bytes, start: i, end: end)
                continue
            }
            if b == 0x3C && i + 1 < end && bytes[i + 1] == 0x3C {
                i += 2
                continue
            }
            if b == 0x3C { // hex string
                i = scanHexStringEnd(bytes, start: i, end: end)
                continue
            }
            if b == 0x2F { // '/' name
                i = scanNameEnd(bytes, start: i, end: end)
                continue
            }
            if b >= 0x30 && b <= 0x39 && (i == 0 || isPDFDelimiterOrWhitespace(bytes[i - 1])) {
                if let ref = matchIndirectRef(bytes, at: i, end: end) {
                    result.append((ref.objNum, ref.gen))
                    i = ref.endIndex
                    continue
                }
            }
            i += 1
        }
        return result
    }

    static func rewriteOverlayResourcesWithEmptyRemapForTest(pdfData: Data) -> String? {
        guard let ovPDF = parseClassicPDF(pdfData),
              let ovPage = collectLeafPages(in: ovPDF).first,
              let ovPageObj = ovPDF.objects[ovPage.objNum],
              let ovPageDict = extractTopLevelDict(ovPageObj.rawBytes),
              let resEntry = ovPageDict.entries.first(where: { $0.key == "/Resources" }) else {
            return nil
        }
        let ovResRaw = Array(ovPageObj.rawBytes[resEntry.valStart..<resEntry.valEnd])
        var nextObj = 100
        let remap = remapReachableObjects(
            from: ovResRaw,
            in: ovPDF,
            allocObjNum: { defer { nextObj += 1 }; return nextObj },
            putObject: { _, _ in }
        )
        guard remap.isEmpty else { return nil }
        let rewritten = rewriteIndirectRefs(in: ovResRaw, remap: remap)
        return String(bytes: rewritten, encoding: .isoLatin1)
    }

    private static func rewriteIndirectRefs(in bytes: [UInt8], remap: [Int: Int]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 64)
        var i = 0
        let end = bytes.count
        while i < end {
            let b = bytes[i]
            if b == 0x25 { // '%' comment
                let start = i
                while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                out.append(contentsOf: bytes[start..<i])
                continue
            }
            if b == 0x28 { // '(' literal string
                let next = scanLiteralStringEnd(bytes, start: i, end: end)
                out.append(contentsOf: bytes[i..<next])
                i = next
                continue
            }
            if b == 0x3C && i + 1 < end && bytes[i + 1] == 0x3C {
                out.append(0x3C); out.append(0x3C)
                i += 2
                continue
            }
            if b == 0x3C { // hex string
                let next = scanHexStringEnd(bytes, start: i, end: end)
                out.append(contentsOf: bytes[i..<next])
                i = next
                continue
            }
            if b == 0x2F { // '/' name
                let next = scanNameEnd(bytes, start: i, end: end)
                out.append(contentsOf: bytes[i..<next])
                i = next
                continue
            }
            if b >= 0x30 && b <= 0x39 && (i == 0 || isPDFDelimiterOrWhitespace(bytes[i - 1])) {
                if let ref = matchIndirectRef(bytes, at: i, end: end) {
                    if let mapped = remap[ref.objNum] {
                        out.append(contentsOf: "\(mapped) 0 R".utf8)
                    } else {
                        out.append(contentsOf: "null".utf8)
                    }
                    i = ref.endIndex
                    continue
                }
            }
            out.append(b)
            i += 1
        }
        return out
    }

    private static func matchIndirectRef(_ bytes: [UInt8], at start: Int, end: Int) -> (objNum: Int, gen: Int, endIndex: Int)? {
        guard let (n, after1) = readInt(bytes, from: start, end: end),
              n >= 0,
              (after1 < end && isPDFWhitespace(bytes[after1])) else {
            return nil
        }
        let ws1 = skipWhitespaceAndComments(bytes, from: after1, end: end)
        guard let (g, after2) = readInt(bytes, from: ws1, end: end),
              g >= 0,
              (after2 < end && isPDFWhitespace(bytes[after2])) else {
            return nil
        }
        let ws2 = skipWhitespaceAndComments(bytes, from: after2, end: end)
        guard ws2 < end && bytes[ws2] == 0x52, // 'R'
              (ws2 + 1 == end || isPDFDelimiterOrWhitespace(bytes[ws2 + 1])) else {
            return nil
        }
        return (n, g, ws2 + 1)
    }

    private static func parseIndirectRefObjNum(_ bytes: [UInt8]) -> Int? {
        let s = skipWhitespaceAndComments(bytes, from: 0, end: bytes.count)
        guard let ref = matchIndirectRef(bytes, at: s, end: bytes.count) else { return nil }
        let trailing = skipWhitespaceAndComments(bytes, from: ref.endIndex, end: bytes.count)
        return trailing == bytes.count ? ref.objNum : nil
    }

    // MARK: - Low-Level PDF Lexical Helpers

    private struct XRefEntry {
        let objNum: Int
        let gen: Int
        let offset: Int
    }

    private static func parseXrefTable(_ bytes: [UInt8], start: Int, end: Int) -> (entries: [XRefEntry], maxObjNum: Int)? {
        var pos = skipWhitespaceAndComments(bytes, from: start, end: end)
        var entries: [XRefEntry] = []
        var maxObjNum = 0

        while pos < end {
            guard let (firstObj, afterFirst) = readInt(bytes, from: pos, end: end),
                  let (count, afterCount) = readInt(bytes, from: afterFirst, end: end) else {
                break
            }
            guard firstObj >= 0, count >= 0, firstObj <= Int.max - count else {
                return nil
            }
            pos = skipWhitespaceAndComments(bytes, from: afterCount, end: end)
            for i in 0..<count {
                guard let (offset, afterOff) = readInt(bytes, from: pos, end: end),
                      let (gen, afterGen) = readInt(bytes, from: afterOff, end: end) else {
                    return nil
                }
                let flagPos = skipWhitespaceAndComments(bytes, from: afterGen, end: end)
                guard flagPos < end else { return nil }
                let flag = bytes[flagPos]
                pos = skipWhitespaceAndComments(bytes, from: flagPos + 1, end: end)
                let objNum = firstObj + i
                if objNum > maxObjNum { maxObjNum = objNum }
                if flag == 0x6E && offset > 0 { // 'n' (treat offset <= 0 as unallocated/free)
                    entries.append(XRefEntry(objNum: objNum, gen: gen, offset: offset))
                }
            }
        }
        return entries.isEmpty ? nil : (entries, maxObjNum)
    }

    private static func extractTopLevelDict(_ bytes: [UInt8]) -> (start: Int, end: Int, entries: [DictEntry])? {
        let bodyStart = findObjBodyStart(bytes)
        let pos = skipWhitespaceAndComments(bytes, from: bodyStart, end: bytes.count)
        guard pos + 1 < bytes.count, bytes[pos] == 0x3C, bytes[pos + 1] == 0x3C,
              let dEnd = findMatchingDictEnd(bytes, start: pos, end: bytes.count) else {
            return nil
        }
        return (pos, dEnd, parseTopLevelDictEntries(bytes, dictStart: pos, dictEnd: dEnd))
    }

    private static func bodyAfterObjHeader(_ objBytes: [UInt8]) -> [UInt8] {
        let start = findObjBodyStart(objBytes)
        let end = findLastEndObj(objBytes, start: start) ?? objBytes.count
        return Array(objBytes[start..<end])
    }

    private static func findObjBodyStart(_ bytes: [UInt8]) -> Int {
        if let idx = findToken(bytes, token: Array("obj".utf8), start: 0, end: min(bytes.count, 40)),
           (idx == 0 || isPDFWhitespace(bytes[idx - 1])),
           (idx + 3 == bytes.count || isPDFDelimiterOrWhitespace(bytes[idx + 3])) {
            return idx + 3
        }
        return 0
    }

    private static func findStreamKeywordOffset(_ bytes: [UInt8], start: Int) -> Int? {
        guard let d = extractTopLevelDict(bytes) else { return nil }
        let after = skipWhitespaceAndComments(bytes, from: d.end, end: bytes.count)
        guard after + 6 <= bytes.count,
              matchBytes(bytes, at: after, token: Array("stream".utf8)),
              (after + 6 == bytes.count || bytes[after + 6] == 0x0A || bytes[after + 6] == 0x0D) else {
            return nil
        }
        return after
    }

    private static func findLastEndObj(_ bytes: [UInt8], start: Int) -> Int? {
        findLastToken(bytes, token: Array("endobj".utf8), start: start, end: bytes.count)
    }

    private static func updateTrailerSize(_ trailer: [UInt8], newSize: Int) -> [UInt8]? {
        guard let dStart = findToken(trailer, token: Array("<<".utf8), start: 0, end: trailer.count),
              let dEnd = findMatchingDictEnd(trailer, start: dStart, end: trailer.count) else {
            return nil
        }
        let entries = parseTopLevelDictEntries(trailer, dictStart: dStart, dictEnd: dEnd)
        guard let sizeEntry = entries.first(where: { $0.key == "/Size" }) else {
            return nil
        }
        var out = Array(trailer[0..<sizeEntry.valStart])
        out.append(contentsOf: "\(newSize)".utf8)
        out.append(contentsOf: trailer[sizeEntry.valEnd..<trailer.count])
        return out
    }

    private static func parseTopLevelDictEntries(_ bytes: [UInt8], dictStart: Int, dictEnd: Int) -> [DictEntry] {
        var entries: [DictEntry] = []
        var pos = dictStart + 2
        let limit = dictEnd - 2
        while pos < limit {
            pos = skipWhitespaceAndComments(bytes, from: pos, end: limit)
            guard pos < limit, bytes[pos] == 0x2F else { break }
            let keyStart = pos
            let keyEnd = scanNameEnd(bytes, start: pos, end: limit)
            let key = asciiString(bytes[keyStart..<keyEnd])
            let valStart = skipWhitespaceAndComments(bytes, from: keyEnd, end: limit)
            guard valStart < limit else { break }
            let valEnd = scanPDFValueEnd(bytes, start: valStart, end: limit)
            entries.append(DictEntry(key: key, keyStart: keyStart, valStart: valStart, valEnd: valEnd))
            pos = valEnd
        }
        return entries
    }

    private static func findMatchingDictEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int? {
        guard start + 1 < end, bytes[start] == 0x3C, bytes[start + 1] == 0x3C else { return nil }
        var depth = 0
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x25 {
                while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                continue
            }
            if b == 0x28 {
                i = scanLiteralStringEnd(bytes, start: i, end: end)
                continue
            }
            if b == 0x3C && i + 1 < end && bytes[i + 1] == 0x3C {
                depth += 1
                i += 2
                continue
            }
            if b == 0x3E && i + 1 < end && bytes[i + 1] == 0x3E {
                depth -= 1
                i += 2
                if depth == 0 { return i }
                continue
            }
            if b == 0x3C {
                i = scanHexStringEnd(bytes, start: i, end: end)
                continue
            }
            i += 1
        }
        return nil
    }

    private static func scanPDFValueEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        guard start < end else { return end }
        let b = bytes[start]
        if b == 0x3C && start + 1 < end && bytes[start + 1] == 0x3C {
            return findMatchingDictEnd(bytes, start: start, end: end) ?? end
        }
        if b == 0x3C { return scanHexStringEnd(bytes, start: start, end: end) }
        if b == 0x28 { return scanLiteralStringEnd(bytes, start: start, end: end) }
        if b == 0x5B {
            var depth = 0
            var i = start
            while i < end {
                let c = bytes[i]
                if c == 0x25 {
                    while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                    continue
                } else if c == 0x28 {
                    i = scanLiteralStringEnd(bytes, start: i, end: end)
                    continue
                } else if c == 0x3C && i + 1 < end && bytes[i + 1] == 0x3C {
                    i = findMatchingDictEnd(bytes, start: i, end: end) ?? end
                    continue
                } else if c == 0x3C {
                    i = scanHexStringEnd(bytes, start: i, end: end)
                    continue
                } else if c == 0x5B {
                    depth += 1
                } else if c == 0x5D {
                    depth -= 1
                    if depth == 0 { return i + 1 }
                }
                i += 1
            }
            return end
        }
        if b == 0x2F { return scanNameEnd(bytes, start: start, end: end) }
        if let ref = matchIndirectRef(bytes, at: start, end: end) {
            return ref.endIndex
        }
        var i = start
        while i < end && !isPDFDelimiterOrWhitespace(bytes[i]) { i += 1 }
        return i
    }

    private static func scanLiteralStringEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        var depth = 0
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x5C { i += 2; continue }
            if b == 0x28 { depth += 1 }
            else if b == 0x29 {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return end
    }

    private static func scanHexStringEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        var i = start + 1
        while i < end {
            if bytes[i] == 0x3E { return i + 1 }
            i += 1
        }
        return end
    }

    private static func scanNameEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        var i = start + 1
        while i < end && !isPDFDelimiterOrWhitespace(bytes[i]) { i += 1 }
        return i
    }

    private static func trimObjectSlice(_ bytes: [UInt8], start: Int, end: Int) -> [UInt8] {
        var sliceEnd = end
        if let endObjIdx = findLastToken(bytes, token: Array("endobj".utf8), start: start, end: end) {
            let absEnd = endObjIdx + 6
            if absEnd <= end { sliceEnd = absEnd }
        }
        return Array(bytes[start..<sliceEnd])
    }

    private static func skipWhitespaceAndComments(_ bytes: [UInt8], from start: Int, end: Int) -> Int {
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x25 {
                while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
            } else if isPDFWhitespace(b) {
                i += 1
            } else {
                break
            }
        }
        return i
    }

    private static func isPDFWhitespace(_ b: UInt8) -> Bool {
        b == 0x00 || b == 0x09 || b == 0x0A || b == 0x0C || b == 0x0D || b == 0x20
    }

    private static func isPDFDelimiter(_ b: UInt8) -> Bool {
        b == 0x28 || b == 0x29 || b == 0x3C || b == 0x3E ||
        b == 0x5B || b == 0x5D || b == 0x7B || b == 0x7D ||
        b == 0x2F || b == 0x25
    }

    private static func isPDFDelimiterOrWhitespace(_ b: UInt8) -> Bool {
        isPDFWhitespace(b) || isPDFDelimiter(b)
    }

    private static func readInt(_ bytes: [UInt8], from start: Int, end: Int) -> (Int, Int)? {
        var i = skipWhitespaceAndComments(bytes, from: start, end: end)
        guard i < end else { return nil }
        var neg = false
        if bytes[i] == 0x2D { neg = true; i += 1 }
        else if bytes[i] == 0x2B { i += 1 }
        let digitStart = i
        var val = 0
        while i < end && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
            let digit = Int(bytes[i] - 0x30)
            if val > (Int.max - digit) / 10 { return nil }
            val = val * 10 + digit
            i += 1
        }
        guard i > digitStart else { return nil }
        return (neg ? -val : val, i)
    }

    private static func matchBytes(_ bytes: [UInt8], at idx: Int, token: [UInt8]) -> Bool {
        guard idx >= 0 && idx + token.count <= bytes.count else { return false }
        for j in 0..<token.count where bytes[idx + j] != token[j] {
            return false
        }
        return true
    }

    private static func findToken(_ bytes: [UInt8], token: [UInt8], start: Int, end: Int) -> Int? {
        guard token.count > 0, end - start >= token.count else { return nil }
        let limit = end - token.count
        var i = start
        while i <= limit {
            if matchBytes(bytes, at: i, token: token) { return i }
            i += 1
        }
        return nil
    }

    private static func findLastToken(_ bytes: [UInt8], token: [UInt8], start: Int, end: Int) -> Int? {
        guard token.count > 0, end - start >= token.count else { return nil }
        var i = end - token.count
        while i >= start {
            if matchBytes(bytes, at: i, token: token) { return i }
            i -= 1
        }
        return nil
    }

    private static func findLastToken(_ bytes: [UInt8], token: [UInt8], fromEndLimit: Int) -> Int? {
        guard token.count > 0, bytes.count >= token.count else { return nil }
        let minStart = max(0, bytes.count - fromEndLimit)
        var i = bytes.count - token.count
        while i >= minStart {
            if matchBytes(bytes, at: i, token: token) { return i }
            i -= 1
        }
        return nil
    }

    private static func containsToken(_ bytes: [UInt8], token: [UInt8]) -> Bool {
        findToken(bytes, token: token, start: 0, end: bytes.count) != nil
    }

    private static func asciiString(_ slice: ArraySlice<UInt8>) -> String {
        String(bytes: slice, encoding: .isoLatin1) ?? ""
    }
}
