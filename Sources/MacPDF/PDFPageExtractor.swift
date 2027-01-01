import Foundation
import PDFKit

enum PDFPageExtractor {
    /// Extracts the 0-based `indices` from `source` into a brand-new `PDFDocument`
    /// without mutating or reparenting pages in `source`.
    ///
    /// Uses an O(selected pages) `PDFPage.copy()` fast path first (preserving annotations,
    /// custom annotation subclasses, and password-unlocked PDFs without re-serializing the
    /// whole document). Falls back lazily to a single whole-document snapshot only if a page
    /// fails to copy cleanly or drops/alters annotations.
    static func extract(pages indices: [Int], from source: PDFDocument) -> PDFDocument? {
        guard !source.isLocked else { return nil }
        let valid = Array(Set(indices))
            .filter { $0 >= 0 && $0 < source.pageCount }
            .sorted()
        guard !valid.isEmpty else { return nil }

        let out = PDFDocument()
        out.delegate = PDFDocAnnotationDelegate.shared

        var snapshot: PDFDocument?
        var didAttemptSnapshot = false

        func lazySnapshot() -> PDFDocument? {
            if !didAttemptSnapshot {
                didAttemptSnapshot = true
                if let data = source.dataRepresentation(),
                   let doc = PDFDocument(data: data),
                   !doc.isLocked {
                    doc.delegate = PDFDocAnnotationDelegate.shared
                    snapshot = doc
                }
            }
            return snapshot
        }

        for pageIndex in valid {
            guard let sourcePage = source.page(at: pageIndex) else { continue }

            let copied = sourcePage.copy() as? PDFPage
            if let copied, annotationsPreserved(from: sourcePage, to: copied) {
                out.insert(copied, at: out.pageCount)
                continue
            }

            if let snapPage = lazySnapshot()?.page(at: pageIndex) {
                out.insert(snapPage, at: out.pageCount)
            } else if let copied {
                // Handles password-unlocked source PDFs whose dataRepresentation stays encrypted
                out.insert(copied, at: out.pageCount)
            }
        }

        guard out.pageCount > 0 else { return nil }
        // Prepare annotations ONLY on the extracted subset, never scanning all pages of `source`.
        PDFSavePipeline.prepareAnnotationsForSave(in: out)
        return out
    }

    private static func annotationsPreserved(from source: PDFPage, to copied: PDFPage) -> Bool {
        let srcAnns = source.annotations
        let dstAnns = copied.annotations
        guard srcAnns.count == dstAnns.count else { return false }
        for i in 0..<srcAnns.count {
            let s = srcAnns[i]
            let d = dstAnns[i]
            if s.type != d.type { return false }
            if MacPDFAnnotationTag.tag(s) != MacPDFAnnotationTag.tag(d) { return false }
        }
        return true
    }

    /// Writes a PDFDocument to disk using reversible dual-layer vector baking so edits are
    /// visible in mobile file managers (`draw_annots=False`) and editable when reopened in MacPDF.
    static func write(_ document: PDFDocument, to url: URL) -> Bool {
        let data = PDFDualLayerCodec.encode(
            document: document,
            cachedCleanBase: nil,
            includeEditableState: true
        )?.data ?? PDFSavePipeline.serialize(document, flattened: false)
        guard let data else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Formats 0-based page indices as 1-based range strings such as "1-3, 5, 8-10".
    static func formatPageRanges(_ indices: [Int]) -> String {
        let oneBased = Array(Set(indices.filter { $0 >= 0 })).map { $0 + 1 }.sorted()
        guard !oneBased.isEmpty else { return "" }

        var ranges: [String] = []
        var start = oneBased[0]
        var end = oneBased[0]

        for val in oneBased.dropFirst() {
            if val == end + 1 {
                end = val
            } else {
                ranges.append(start == end ? "\(start)" : "\(start)-\(end)")
                start = val
                end = val
            }
        }
        ranges.append(start == end ? "\(start)" : "\(start)-\(end)")
        return ranges.joined(separator: ", ")
    }

    /// Builds a clean default filename for an extracted PDF within macOS filename length limits.
    static func suggestedFilename(for sourceURL: URL?, indices: [Int]) -> String {
        let baseName: String = {
            if let stem = sourceURL?.deletingPathExtension().lastPathComponent, !stem.isEmpty {
                return stem
            }
            return "Document"
        }()
        let validCount = Set(indices.filter { $0 >= 0 }).count
        let ranges = formatPageRanges(indices)
        let suffix = ranges.isEmpty ? "Extracted" : "Pages \(ranges)"
        let candidate = "\(baseName) (\(suffix)).pdf"
        if candidate.utf8.count <= 200 {
            return candidate
        }
        let compact = "\(baseName) (\(validCount) Pages).pdf"
        if compact.utf8.count <= 200 {
            return compact
        }
        return "Extracted (\(validCount) Pages).pdf"
    }
}
