import AppKit
import Foundation
import PDFKit

enum PDFSavePipeline {
    private static let sanitizedAnnotationSubtypes: Set<String> = [
        "Ink", "FreeText", "Square", "Circle", "Highlight", "Underline", "StrikeOut", "Text"
    ]

    /// Normalizes all annotations to standard, cross-viewer-safe sRGB colors, fonts, and flags.
    static func prepareAnnotationsForSave(in document: PDFDocument) {
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations {
                let type = annotation.type ?? ""
                guard sanitizedAnnotationSubtypes.contains(type) else { continue }
                annotation.shouldDisplay = true
                annotation.shouldPrint = true

                if let srgbColor = annotation.color.usingColorSpace(.sRGB) {
                    annotation.color = srgbColor
                }
                if let interior = annotation.interiorColor,
                   let srgbInterior = interior.usingColorSpace(.sRGB),
                   srgbInterior.alphaComponent > 0.001 {
                    annotation.interiorColor = srgbInterior
                }
                if let fc = annotation.fontColor,
                   let srgbFontColor = fc.usingColorSpace(.sRGB) {
                    annotation.fontColor = srgbFontColor
                }

                if type == "FreeText" {
                    let sz = annotation.font?.pointSize ?? 16.0
                    let targetFont = AnnotationFactory.freeTextFont(size: sz)
                    if annotation.font?.fontName != targetFont.fontName {
                        annotation.font = targetFont
                    }
                    annotation.color = .clear
                } else if type == "Highlight" {
                    let base = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
                    let op = AnnotationFactory.highlightOpacity(for: base)
                    // Preserve explicit alpha if already calibrated below 0.99; otherwise apply medium opacity
                    let targetAlpha = (base.alphaComponent < 0.99) ? base.alphaComponent : op
                    annotation.color = base.withAlphaComponent(targetAlpha)
                } else if type == "Square" || type == "Circle", MacPDFAnnotationTag.isMultiplyHighlight(annotation) {
                    let base = (annotation.interiorColor ?? annotation.color).usingColorSpace(.sRGB) ?? annotation.color
                    let op = (base.alphaComponent < 0.99) ? base.alphaComponent : AnnotationFactory.shapeHighlightOpacity(for: base)
                    annotation.interiorColor = base.withAlphaComponent(op)
                } else if type == "Ink", MacPDFAnnotationTag.tag(annotation).hasPrefix(MacPDFAnnotationTag.highlightMarkerPrefix) {
                    let base = annotation.color.usingColorSpace(.sRGB) ?? annotation.color
                    let op = (base.alphaComponent < 0.99) ? base.alphaComponent : AnnotationFactory.markerOpacity(for: base)
                    annotation.color = base.withAlphaComponent(op)
                }
            }
        }
    }

    /// Serializes a PDF document with universal cross-viewer compatibility.
    static func serialize(_ document: PDFDocument, flattened: Bool = false) -> Data? {
        prepareAnnotationsForSave(in: document)
        let rawData: Data?
        if flattened {
            if #available(macOS 13.0, *) {
                rawData = document.dataRepresentation(options: [PDFDocumentWriteOption.burnInAnnotationsOption: true])
            } else {
                rawData = document.dataRepresentation()
            }
        } else {
            rawData = document.dataRepresentation()
        }
        guard let rawData else { return nil }
        return sanitize(rawData)
    }

    /// Pure-Swift, xref-guided PDF post-processor that:
    /// 1. Strips `/AAPL:AKExtras` from annotation dictionaries (fixes missing/blank Ink, Arrow, FreeText, Shapes in other viewers).
    /// 2. Converts malformed PDFKit `/DA` NameObjects into proper ISO 32000-1 PDF strings using `/Helv`.
    /// 3. Ensures `/F` has bit 4 (`Print`) set on annotations.
    /// 4. Repairs missing `/Length` entries on stream objects (fixes PDFKit font subset stream bug).
    /// Rebuilds a fresh classic `xref` table so every byte offset is exact.
    static func sanitize(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 32,
              bytes[0] == 0x25, bytes[1] == 0x50, bytes[2] == 0x44, bytes[3] == 0x46, bytes[4] == 0x2D else {
            return data
        }

        guard let startXrefOffset = findLastToken(bytes, token: Array("startxref".utf8), fromEndLimit: 1024),
              let xrefOffset = parseIntAfter(bytes, index: startXrefOffset + 9) else {
            return data
        }

        guard xrefOffset >= 0 && xrefOffset + 4 <= bytes.count,
              matchBytes(bytes, at: xrefOffset, token: Array("xref".utf8)),
              isPDFDelimiterOrWhitespace(bytes[xrefOffset + 4]) else {
            return data
        }

        guard let trailerIdx = findToken(bytes, token: Array("trailer".utf8), start: xrefOffset, end: startXrefOffset) else {
            return data
        }

        let trailerSlice = bytes[trailerIdx..<startXrefOffset]
        if containsToken(trailerSlice, token: Array("/Encrypt".utf8)) ||
           containsToken(trailerSlice, token: Array("/Prev".utf8)) {
            return data
        }

        guard let parsedXref = parseXrefTable(bytes, start: xrefOffset + 4, end: trailerIdx) else {
            return data
        }

        let inUse = parsedXref.entries.sorted { $0.offset < $1.offset }
        guard !inUse.isEmpty else { return data }

        var maxObjNum = parsedXref.maxObjNum
        for entry in inUse where entry.objNum > maxObjNum {
            maxObjNum = entry.objNum
        }

        let firstOffset = inUse[0].offset
        guard firstOffset > 0 && firstOffset < xrefOffset else { return data }

        let headerBytes = Array(bytes[0..<firstOffset])
        var rebuiltObjects: [(objNum: Int, gen: Int, data: [UInt8])] = []
        rebuiltObjects.reserveCapacity(inUse.count)
        var didModifyAny = false

        for i in 0..<inUse.count {
            let entry = inUse[i]
            let start = entry.offset
            let rawEnd = (i + 1 < inUse.count) ? inUse[i + 1].offset : xrefOffset
            guard start >= 0 && start < rawEnd && rawEnd <= bytes.count else {
                return data
            }

            let objBytes = trimObjectSlice(bytes, start: start, end: rawEnd)
            let sanitized = sanitizeObject(objBytes, changed: &didModifyAny)
            rebuiltObjects.append((objNum: entry.objNum, gen: entry.gen, data: sanitized))
        }

        guard didModifyAny else { return data }

        // Assemble output with exact rebuilt classic xref table
        var out = Data()
        out.reserveCapacity(bytes.count + 2048)
        out.append(contentsOf: headerBytes)

        let totalSize = maxObjNum + 1
        var offsets = [(inUse: Bool, offset: Int, gen: Int)](repeating: (false, 0, 65535), count: totalSize)
        var objMap = [Int: (gen: Int, data: [UInt8])]()
        objMap.reserveCapacity(rebuiltObjects.count)
        for item in rebuiltObjects {
            if item.objNum >= 0 && item.objNum < totalSize {
                objMap[item.objNum] = (item.gen, item.data)
            }
        }

        for objNum in 0..<totalSize {
            if let entry = objMap[objNum] {
                let offset = out.count
                offsets[objNum] = (true, offset, entry.gen)
                out.append(contentsOf: entry.data)
                if let last = entry.data.last, last != 0x0A {
                    out.append(0x0A)
                }
            }
        }

        let newXrefOffset = out.count
        out.append(contentsOf: "xref\n0 \(totalSize)\n".utf8)
        for objNum in 0..<totalSize {
            let entry = offsets[objNum]
            let line: String
            if entry.inUse {
                line = String(format: "%010d %05d n \n", entry.offset, entry.gen)
            } else {
                line = (objNum == 0) ? "0000000000 65535 f \n" : "0000000000 00000 f \n"
            }
            out.append(contentsOf: line.utf8)
        }

        var trailerBytes = Array(trailerSlice)
        // Update /Size in trailer dict if needed
        if let updatedTrailer = updateTrailerSize(trailerBytes, newSize: totalSize) {
            trailerBytes = updatedTrailer
        }
        out.append(contentsOf: trailerBytes)
        if let last = trailerBytes.last, last != 0x0A {
            out.append(0x0A)
        }
        out.append(contentsOf: "startxref\n\(newXrefOffset)\n%%EOF\n".utf8)

        guard out.count >= 5,
              out[0] == 0x25, out[1] == 0x50, out[2] == 0x44, out[3] == 0x46, out[4] == 0x2D else {
            return data
        }
        return out
    }

    // MARK: - Object Sanitizer

    private static func sanitizeObject(_ objBytes: [UInt8], changed: inout Bool) -> [UInt8] {
        guard let objTokenEnd = findToken(objBytes, token: Array("obj".utf8), start: 0, end: min(objBytes.count, 40)).map({ $0 + 3 }) else {
            return objBytes
        }

        let pos = skipWhitespaceAndComments(objBytes, from: objTokenEnd, end: objBytes.count)
        guard pos + 1 < objBytes.count, objBytes[pos] == 0x3C, objBytes[pos + 1] == 0x3C else {
            return objBytes
        }

        guard let dictEnd = findMatchingDictEnd(objBytes, start: pos, end: objBytes.count) else {
            return objBytes
        }

        let entries = parseTopLevelDictEntries(objBytes, dictStart: pos, dictEnd: dictEnd)

        // Check if this is a stream object right after dictEnd
        let afterDict = skipWhitespaceAndComments(objBytes, from: dictEnd, end: objBytes.count)
        if afterDict + 6 <= objBytes.count,
           matchBytes(objBytes, at: afterDict, token: Array("stream".utf8)),
           (afterDict + 6 == objBytes.count || objBytes[afterDict + 6] == 0x0A || objBytes[afterDict + 6] == 0x0D) {
            let hasLength = entries.contains { $0.key == "/Length" }
            if !hasLength {
                var streamDataStart = afterDict + 6
                if streamDataStart < objBytes.count && objBytes[streamDataStart] == 0x0D {
                    streamDataStart += 1
                    if streamDataStart < objBytes.count && objBytes[streamDataStart] == 0x0A {
                        streamDataStart += 1
                    }
                } else if streamDataStart < objBytes.count && objBytes[streamDataStart] == 0x0A {
                    streamDataStart += 1
                }

                if let endStreamIdx = findLastToken(objBytes, token: Array("endstream".utf8), fromEndLimit: objBytes.count - streamDataStart) {
                    var streamDataEnd = endStreamIdx
                    if streamDataEnd >= streamDataStart + 2 && objBytes[streamDataEnd - 2] == 0x0D && objBytes[streamDataEnd - 1] == 0x0A {
                        streamDataEnd -= 2
                    } else if streamDataEnd >= streamDataStart + 1 && (objBytes[streamDataEnd - 1] == 0x0A || objBytes[streamDataEnd - 1] == 0x0D) {
                        streamDataEnd -= 1
                    }
                    let exactLen = max(0, streamDataEnd - streamDataStart)
                    let insertPos = dictEnd - 2
                    var patched = Array(objBytes[0..<insertPos])
                    patched.append(contentsOf: " /Length \(exactLen) ".utf8)
                    patched.append(contentsOf: objBytes[insertPos..<objBytes.count])
                    changed = true
                    return patched
                }
            }
            return objBytes
        }

        // Check if this is a target annotation dictionary
        guard let subtypeEntry = entries.first(where: { $0.key == "/Subtype" }) else {
            return objBytes
        }
        let subtypeStr = asciiString(objBytes[subtypeEntry.valStart..<subtypeEntry.valEnd])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard subtypeStr.hasPrefix("/") else { return objBytes }
        let subtypeName = String(subtypeStr.dropFirst())
        guard sanitizedAnnotationSubtypes.contains(subtypeName) else {
            return objBytes
        }

        var hasAKExtras = false
        var daNeedsFix = false
        var hasF = false
        var fIsDirectInt = false
        var fValue = 0

        for entry in entries {
            if entry.key == "/AAPL:AKExtras" {
                hasAKExtras = true
            } else if entry.key == "/DA" {
                let valTrimmed = skipWhitespaceAndComments(objBytes, from: entry.valStart, end: entry.valEnd)
                if valTrimmed < entry.valEnd && objBytes[valTrimmed] == 0x2F { // starts with '/' (NameObject!)
                    daNeedsFix = true
                }
            } else if entry.key == "/F" {
                hasF = true
                if let (v, after) = readInt(objBytes, from: entry.valStart, end: entry.valEnd),
                   skipWhitespaceAndComments(objBytes, from: after, end: entry.valEnd) == entry.valEnd {
                    fIsDirectInt = true
                    fValue = v
                }
            }
        }

        let needsFUpdate = !hasF || (fIsDirectInt && (fValue & 4) == 0)
        guard hasAKExtras || daNeedsFix || needsFUpdate else {
            return objBytes
        }

        var rebuiltDict: [UInt8] = Array("<<".utf8)
        for entry in entries {
            if entry.key == "/AAPL:AKExtras" {
                continue
            }
            if entry.key == "/DA" && daNeedsFix {
                let rawName = asciiString(objBytes[entry.valStart..<entry.valEnd])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let fixedDA = convertDANameToPDFString(rawName)
                rebuiltDict.append(0x20)
                rebuiltDict.append(contentsOf: "/DA ".utf8)
                rebuiltDict.append(contentsOf: fixedDA.utf8)
                continue
            }
            if entry.key == "/F" && fIsDirectInt {
                let fixedF = fValue | 4
                rebuiltDict.append(0x20)
                rebuiltDict.append(contentsOf: "/F \(fixedF)".utf8)
                continue
            }
            rebuiltDict.append(0x20)
            rebuiltDict.append(contentsOf: objBytes[entry.keyStart..<entry.valEnd])
        }
        if !hasF {
            rebuiltDict.append(contentsOf: " /F 4".utf8)
        }
        rebuiltDict.append(contentsOf: " >>".utf8)

        var patched = Array(objBytes[0..<pos])
        patched.append(contentsOf: rebuiltDict)
        patched.append(contentsOf: objBytes[dictEnd..<objBytes.count])
        changed = true
        return patched
    }

    private static func convertDANameToPDFString(_ rawName: String) -> String {
        var s = rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName
        // Decode up to 2 passes so double-encoded PDFKit escapes (#2320 -> #20 -> ' ') fully unwrap
        for _ in 0..<2 {
            let decoded = decodePDFHexEscapes(s)
            if decoded == s { break }
            s = decoded
        }
        // Locate the font token right before "Tf" (never corrupt leading color operators like "0 g")
        var tokens = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if !tokens.isEmpty {
            if let tfIdx = tokens.firstIndex(of: "Tf"), tfIdx >= 2 {
                let fontToken = tokens[tfIdx - 2]
                if fontToken.contains("AppleSystemUIFont") ||
                   fontToken.contains("SFNS") ||
                   fontToken.hasPrefix(".SF") ||
                   fontToken.hasPrefix("/.SF") ||
                   fontToken == "Helvetica" ||
                   fontToken == "/Helvetica" {
                    tokens[tfIdx - 2] = "/Helv"
                } else if !fontToken.hasPrefix("/") {
                    tokens[tfIdx - 2] = "/" + fontToken
                }
            }
            s = tokens.joined(separator: " ")
        } else {
            s = "/Helv 16 Tf 0 0 0 rg"
        }
        let escaped = s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
        return "(\(escaped))"
    }

    private static func decodePDFHexEscapes(_ input: String) -> String {
        let chars = Array(input)
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            if chars[i] == "#", i + 2 < chars.count,
               let byte = UInt8(String(chars[(i + 1)...(i + 2)]), radix: 16) {
                out.append(Character(UnicodeScalar(byte)))
                i += 3
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    // MARK: - XRef & Lexical Scanning Helpers

    private struct XRefEntry {
        let objNum: Int
        let gen: Int
        let offset: Int
    }

    private struct DictEntry {
        let key: String
        let keyStart: Int
        let valStart: Int
        let valEnd: Int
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
            guard pos < limit, bytes[pos] == 0x2F else { break } // '/'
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
            if b == 0x25 { // '%' comment
                while i < end && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                continue
            }
            if b == 0x28 { // '(' literal string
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
            if b == 0x3C { // hex string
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
        if b == 0x3C {
            return scanHexStringEnd(bytes, start: start, end: end)
        }
        if b == 0x28 {
            return scanLiteralStringEnd(bytes, start: start, end: end)
        }
        if b == 0x5B { // '[' array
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
        if b == 0x2F {
            return scanNameEnd(bytes, start: start, end: end)
        }
        // Check for indirect reference: "<int> <int> R" — guard delimiters so floats like 0.82 are never truncated!
        if let (_, after1) = readInt(bytes, from: start, end: end),
           (after1 == end || isPDFDelimiterOrWhitespace(bytes[after1])) {
            let ws1 = skipWhitespaceAndComments(bytes, from: after1, end: end)
            if let (_, after2) = readInt(bytes, from: ws1, end: end),
               (after2 == end || isPDFDelimiterOrWhitespace(bytes[after2])) {
                let ws2 = skipWhitespaceAndComments(bytes, from: after2, end: end)
                if ws2 < end && bytes[ws2] == 0x52 && (ws2 + 1 == end || isPDFDelimiterOrWhitespace(bytes[ws2 + 1])) {
                    return ws2 + 1
                }
            }
            return after1
        }
        var i = start
        while i < end && !isPDFDelimiterOrWhitespace(bytes[i]) {
            i += 1
        }
        return i
    }

    private static func scanLiteralStringEnd(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        var depth = 0
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x5C { // backslash escape
                i += 2
                continue
            }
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
        while i < end && !isPDFDelimiterOrWhitespace(bytes[i]) {
            i += 1
        }
        return i
    }

    private static func trimObjectSlice(_ bytes: [UInt8], start: Int, end: Int) -> [UInt8] {
        var sliceEnd = end
        if let endObjIdx = findLastToken(bytes, token: Array("endobj".utf8), start: start, end: end) {
            let absEnd = endObjIdx + 6
            if absEnd <= end {
                sliceEnd = absEnd
            }
        }
        return Array(bytes[start..<sliceEnd])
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

    private static func skipWhitespaceAndComments(_ bytes: [UInt8], from start: Int, end: Int) -> Int {
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x25 { // '%'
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

    private static func parseIntAfter(_ bytes: [UInt8], index: Int) -> Int? {
        readInt(bytes, from: index, end: bytes.count)?.0
    }

    private static func parseIntFromSlice(_ bytes: [UInt8], start: Int, end: Int) -> Int? {
        readInt(bytes, from: start, end: end)?.0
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

    private static func containsToken(_ slice: ArraySlice<UInt8>, token: [UInt8]) -> Bool {
        let arr = Array(slice)
        return findToken(arr, token: token, start: 0, end: arr.count) != nil
    }

    private static func asciiString(_ slice: ArraySlice<UInt8>) -> String {
        String(bytes: slice, encoding: .isoLatin1) ?? ""
    }
}
