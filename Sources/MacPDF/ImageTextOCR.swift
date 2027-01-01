import AppKit
import PDFKit
import Vision

struct OCRWord {
    let text: String
    let bounds: CGRect
    let lineIndex: Int
}

private final class OCRCacheEntry {
    let words: [OCRWord]
    init(_ words: [OCRWord]) {
        self.words = words
    }
}

final class ImageTextOCR {
    static let shared = ImageTextOCR()

    private let lock = NSLock()
    private let recognizeLock = NSLock()
    private let cache = NSMapTable<PDFPage, OCRCacheEntry>.weakToStrongObjects()
    private var inFlight: Set<ObjectIdentifier> = []
    private let queue = DispatchQueue(label: "com.binoy.macpdf.ocr", qos: .userInitiated)

    private init() {}

    func cachedWords(for page: PDFPage) -> [OCRWord]? {
        lock.lock()
        defer { lock.unlock() }
        return cache.object(forKey: page)?.words
    }

    func invalidate(page: PDFPage) {
        lock.lock()
        cache.removeObject(forKey: page)
        lock.unlock()
    }

    func warmUpAsync(page: PDFPage) {
        let key = ObjectIdentifier(page)
        lock.lock()
        let already = cache.object(forKey: page) != nil || inFlight.contains(key)
        if !already {
            inFlight.insert(key)
        }
        lock.unlock()

        if already { return }
        queue.async { [weak self, weak page] in
            guard let self = self else { return }
            defer {
                self.lock.lock()
                self.inFlight.remove(key)
                self.lock.unlock()
            }
            guard let page = page else { return }
            _ = self.words(on: page)
        }
    }

    func words(on page: PDFPage) -> [OCRWord] {
        lock.lock()
        if let hit = cache.object(forKey: page) {
            lock.unlock()
            return hit.words
        }
        lock.unlock()

        recognizeLock.lock()
        defer { recognizeLock.unlock() }

        lock.lock()
        if let hit = cache.object(forKey: page) {
            lock.unlock()
            return hit.words
        }
        lock.unlock()

        let recognized = recognize(page: page)

        lock.lock()
        cache.setObject(OCRCacheEntry(recognized), forKey: page)
        lock.unlock()
        return recognized
    }

    func highlightRects(on page: PDFPage, from startPt: CGPoint, to endPt: CGPoint) -> [CGRect] {
        let rawRect = CGRect(
            x: min(startPt.x, endPt.x),
            y: min(startPt.y, endPt.y),
            width: abs(endPt.x - startPt.x),
            height: abs(endPt.y - startPt.y)
        )
        let allWords = words(on: page)
        let matched = matchWords(allWords, in: rawRect)
        if !matched.isEmpty {
            return matched
        }
        return fallbackRects(for: rawRect)
    }

    func cachedHighlightRects(on page: PDFPage, from startPt: CGPoint, to endPt: CGPoint) -> [CGRect] {
        let rawRect = CGRect(
            x: min(startPt.x, endPt.x),
            y: min(startPt.y, endPt.y),
            width: abs(endPt.x - startPt.x),
            height: abs(endPt.y - startPt.y)
        )
        if let cached = cachedWords(for: page) {
            let matched = matchWords(cached, in: rawRect)
            if !matched.isEmpty {
                return matched
            }
        }
        return fallbackRects(for: rawRect)
    }

    func wordRect(on page: PDFPage, at point: CGPoint) -> CGRect? {
        let hitBand = CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)
        for word in words(on: page) {
            if word.bounds.insetBy(dx: -2, dy: -2).intersects(hitBand) {
                return word.bounds.insetBy(dx: -1.0, dy: -1.5)
            }
        }
        return nil
    }

    func lineRect(on page: PDFPage, at point: CGPoint) -> CGRect? {
        let all = words(on: page)
        guard let hit = all.first(where: { $0.bounds.insetBy(dx: -4, dy: -3).contains(point) }) else {
            return nil
        }
        let sameLine = all.filter { $0.lineIndex == hit.lineIndex }
        guard var unionRect = sameLine.first?.bounds else { return nil }
        for w in sameLine.dropFirst() {
            unionRect = unionRect.union(w.bounds)
        }
        return unionRect.insetBy(dx: -1.0, dy: -1.5)
    }

    // MARK: - Internals

    private func matchWords(_ allWords: [OCRWord], in rawRect: CGRect) -> [CGRect] {
        let hitRect = (rawRect.height < 18.0)
            ? CGRect(x: rawRect.minX, y: rawRect.midY - 9.0, width: max(rawRect.width, 4.0), height: 18.0)
            : rawRect

        let hits = allWords.filter { $0.bounds.intersects(hitRect) }
        guard !hits.isEmpty else { return [] }

        var byLine: [Int: CGRect] = [:]
        for w in hits {
            if let existing = byLine[w.lineIndex] {
                byLine[w.lineIndex] = existing.union(w.bounds)
            } else {
                byLine[w.lineIndex] = w.bounds
            }
        }

        return byLine.values
            .sorted { $0.maxY > $1.maxY }
            .map { $0.insetBy(dx: -1.0, dy: -1.5) }
    }

    private func fallbackRects(for rawRect: CGRect) -> [CGRect] {
        guard max(rawRect.width, rawRect.height) >= 6.0 else { return [] }
        let h = max(rawRect.height, 14.0)
        let w = max(rawRect.width, 8.0)
        return [CGRect(x: rawRect.minX, y: rawRect.midY - h * 0.5, width: w, height: h)]
    }

    private func recognize(page: PDFPage) -> [OCRWord] {
        let displayBox: PDFDisplayBox = .cropBox
        let tx = page.transform(for: displayBox)
        let invTx = tx.inverted()
        let displayBounds = page.bounds(for: displayBox).applying(tx)
        guard displayBounds.width > 1, displayBounds.height > 1 else { return [] }

        let maxDim = max(displayBounds.width, displayBounds.height)
        let scale = min(1800.0 / maxDim, max(1.8, 1200.0 / maxDim))
        let pxW = max(1, Int(round(displayBounds.width * scale)))
        let pxH = max(1, Int(round(displayBounds.height * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return []
        }

        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: displayBox, to: ctx)

        guard let cgImage = ctx.makeImage() else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results else { return [] }

        var results: [OCRWord] = []
        for (lineIdx, obs) in observations.enumerated() {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let fullString = candidate.string
            var foundWordRanges = false

            fullString.enumerateSubstrings(in: fullString.startIndex..<fullString.endIndex, options: .byWords) { substr, range, _, _ in
                guard let word = substr, !word.isEmpty else { return }
                foundWordRanges = true
                if let wordBox = try? candidate.boundingBox(for: range)?.boundingBox {
                    let displayRect = CGRect(
                        x: displayBounds.minX + wordBox.minX * displayBounds.width,
                        y: displayBounds.minY + wordBox.minY * displayBounds.height,
                        width: wordBox.width * displayBounds.width,
                        height: wordBox.height * displayBounds.height
                    )
                    let pdfRect = displayRect.applying(invTx).standardized
                    results.append(OCRWord(text: word, bounds: pdfRect, lineIndex: lineIdx))
                }
            }

            if !foundWordRanges && !fullString.isEmpty {
                let nb = obs.boundingBox
                let displayRect = CGRect(
                    x: displayBounds.minX + nb.minX * displayBounds.width,
                    y: displayBounds.minY + nb.minY * displayBounds.height,
                    width: nb.width * displayBounds.width,
                    height: nb.height * displayBounds.height
                )
                let pdfRect = displayRect.applying(invTx).standardized
                results.append(OCRWord(text: fullString, bounds: pdfRect, lineIndex: lineIdx))
            }
        }
        return results
    }
}
