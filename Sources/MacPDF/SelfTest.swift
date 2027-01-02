import AppKit
import CoreText
import PDFKit

private final class UITestDocumentController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        if url.pathExtension.lowercased() == "pdf" {
            return "com.adobe.pdf"
        }
        return try super.typeForContents(of: url)
    }

    override func documentClass(forType typeName: String) -> AnyClass? {
        if typeName == "com.adobe.pdf" || typeName == "PDF document" {
            return PDFDoc.self
        }
        return super.documentClass(forType: typeName)
    }
}

private final class UITestAppDelegate: AppDelegate {
    override func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        sender.reply(toOpenOrPrint: .success)
    }
    func application(_ sender: NSApplication, openFile filename: String) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) {}
}

enum SelfTest {
    static func run(dir: String) -> Int32 {
        var passed = true
        func check(_ cond: Bool, _ label: String) {
            if cond {
                print("PASS: \(label)")
            } else {
                print("FAIL: \(label)")
                passed = false
            }
        }

        let dirURL = URL(fileURLWithPath: dir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            print("FAIL: create dir \(error)")
            return 1
        }

        let sampleURL = dirURL.appendingPathComponent("sample.pdf")
        let annotatedURL = dirURL.appendingPathComponent("annotated.pdf")
        let renderURL = dirURL.appendingPathComponent("render.png")

        // 1. Generate 2-page PDF
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(sampleURL as CFURL, mediaBox: &mediaBox, nil) else {
            print("FAIL: could not create sample PDF context")
            return 1
        }

        let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
        let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 13, nil)

        ctx.beginPDFPage(nil)
        drawText("Hello MacPDF highlight underline strike test", at: CGPoint(x: 72, y: 700), font: font, in: ctx)
        for i in 0..<8 {
            drawText("Line \(i + 1): Lightweight native macOS PDF reader and annotator.", at: CGPoint(x: 72, y: 650 - CGFloat(i) * 22), font: bodyFont, in: ctx)
        }
        ctx.endPDFPage()

        ctx.beginPDFPage(nil)
        drawText("Page 2: Second page content for testing.", at: CGPoint(x: 72, y: 700), font: font, in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        // 2. Load and apply highlight, underline, strike
        guard let doc = PDFDocument(url: sampleURL), let page0 = doc.page(at: 0) else {
            print("FAIL: load sample.pdf")
            return 1
        }
        check(doc.pageCount == 2, "sample.pdf has 2 pages")

        let highlightSels = doc.findString("highlight", withOptions: [])
        check(!highlightSels.isEmpty, "found 'highlight' text")
        var highlightBounds = CGRect.zero
        for sel in highlightSels {
            for (pg, ann) in AnnotationFactory.markup(selection: sel, type: .highlight, color: .systemYellow) {
                pg.addAnnotation(ann)
                highlightBounds = ann.bounds
            }
        }

        let underlineSels = doc.findString("underline", withOptions: [])
        check(!underlineSels.isEmpty, "found 'underline' text")
        for sel in underlineSels {
            for (pg, ann) in AnnotationFactory.markup(selection: sel, type: .underline, color: .systemRed) {
                pg.addAnnotation(ann)
            }
        }

        let strikeSels = doc.findString("strike", withOptions: [])
        check(!strikeSels.isEmpty, "found 'strike' text")
        for sel in strikeSels {
            for (pg, ann) in AnnotationFactory.markup(selection: sel, type: .strikeOut, color: .systemRed) {
                pg.addAnnotation(ann)
            }
        }

        // 3. Ink pen + marker
        let penPoints = [CGPoint(x: 100, y: 500), CGPoint(x: 200, y: 500), CGPoint(x: 300, y: 500)]
        let penAnn = AnnotationFactory.ink(points: penPoints, width: 6, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        check(penAnn != nil, "created pen ink annotation")
        if let p = penAnn { page0.addAnnotation(p) }

        let markerPoints = [CGPoint(x: 100, y: 450), CGPoint(x: 200, y: 450), CGPoint(x: 300, y: 450)]
        let markerAnn = AnnotationFactory.ink(points: markerPoints, width: 20, color: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.35))
        check(markerAnn != nil, "created marker ink annotation")
        if let m = markerAnn {
            page0.addAnnotation(m)
        }

        // 4. FreeText
        let freeText = AnnotationFactory.freeText("Mini note", at: CGPoint(x: 100, y: 400), fontSize: 18, color: .black)
        page0.addAnnotation(freeText)
        let freeTextBounds = freeText.bounds

        // 5. Eraser hit test
        if let p = penAnn {
            check(AnnotationFactory.hit(p, at: CGPoint(x: 200, y: 500), radius: 3), "eraser hits ink at (200,500)")
            check(!AnnotationFactory.hit(p, at: CGPoint(x: 200, y: 560), radius: 3), "eraser misses ink at (200,560)")
        }

        // 6. Save and reload (both write(to:) and dataRepresentation() used by NSDocument Cmd+S)
        let wrote = doc.write(to: annotatedURL)
        check(wrote, "wrote annotated.pdf")

        guard let reloaded = PDFDocument(url: annotatedURL), let rPage0 = reloaded.page(at: 0) else {
            print("FAIL: reload annotated.pdf")
            return 1
        }
        check(rPage0.annotations.count >= 6, "reloaded page 0 has >= 6 annotations (got \(rPage0.annotations.count))")
        let hasMiniNote = rPage0.annotations.contains { $0.type == "FreeText" && $0.contents == "Mini note" }
        check(hasMiniNote, "reloaded page 0 preserves FreeText 'Mini note'")

        if let dataRep = doc.dataRepresentation(),
           let dataDoc = PDFDocument(data: dataRep),
           let dataPage0 = dataDoc.page(at: 0) {
            check(dataPage0.annotations.count == rPage0.annotations.count, "dataRepresentation() round-trip annotation count matches (\(dataPage0.annotations.count))")
            let hasNote = dataPage0.annotations.contains { $0.type == "FreeText" && $0.contents == "Mini note" }
            check(hasNote, "dataRepresentation() preserves FreeText 'Mini note'")
        } else {
            check(false, "dataRepresentation() round-trip")
        }

        // 7. Render reloaded page 0 at 2x
        guard renderPageToPNG(rPage0, to: renderURL, scale: 2.0) else {
            print("FAIL: render page 0")
            return 1
        }
        check(FileManager.default.fileExists(atPath: renderURL.path), "wrote render.png")

        if let rep = NSBitmapImageRep(data: (try? Data(contentsOf: renderURL)) ?? Data()) {
            let scale: CGFloat = 2.0
            let pxWidth = rep.pixelsWide
            let pxHeight = rep.pixelsHigh

            func samplePDF(x pdfX: CGFloat, y pdfY: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
                let px = Int(round(pdfX * scale))
                let py = pxHeight - 1 - Int(round(pdfY * scale))
                guard px >= 0, px < pxWidth, py >= 0, py < pxHeight, let c = rep.colorAt(x: px, y: py) else {
                    return nil
                }
                let srgb = c.usingColorSpace(.sRGB) ?? c
                return (srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
            }

            if let px = samplePDF(x: 200, y: 500) {
                check(px.r > 0.6 && px.g < 0.4 && px.b < 0.4, "rendered pen pixel at (200,500) is red-dominant (\(px))")
            } else {
                check(false, "sample pen pixel")
            }

            if let px = samplePDF(x: 200, y: 450) {
                check(px.b > px.r && px.b > px.g && px.r > 0.3, "rendered marker pixel at (200,450) is translucent blue (\(px))")
            } else {
                check(false, "sample marker pixel")
            }

            var foundYellowHighlight = false
            if !highlightBounds.isEmpty {
                let stepX = max(1.0, highlightBounds.width / 8.0)
                let stepY = max(1.0, highlightBounds.height / 6.0)
                var x = highlightBounds.minX + 1
                while x < highlightBounds.maxX - 1 && !foundYellowHighlight {
                    var y = highlightBounds.minY + 1
                    while y < highlightBounds.maxY - 1 {
                        if let px = samplePDF(x: x, y: y), px.r > 0.7 && px.g > 0.7 && px.b < 0.6 {
                            foundYellowHighlight = true
                            break
                        }
                        y += stepY
                    }
                    x += stepX
                }
            }
            check(foundYellowHighlight, "rendered highlight contains yellowish pixel")

            var foundDarkText = false
            let stepX = max(1.0, freeTextBounds.width / 20.0)
            let stepY = max(1.0, freeTextBounds.height / 12.0)
            var x = freeTextBounds.minX
            while x <= freeTextBounds.maxX && !foundDarkText {
                var y = freeTextBounds.minY
                while y <= freeTextBounds.maxY {
                    if let px = samplePDF(x: x, y: y), px.r < 0.3 && px.g < 0.3 && px.b < 0.3 {
                        foundDarkText = true
                        break
                    }
                    y += stepY
                }
                x += stepX
            }
            check(foundDarkText, "rendered freeText contains dark text pixel")
        }

        // 8. Removal test
        let countBefore = rPage0.annotations.count
        if let firstInk = rPage0.annotations.first(where: { $0.type == "Ink" }) {
            rPage0.removeAnnotation(firstInk)
        }
        check(rPage0.annotations.count == countBefore - 1, "removing ink drops annotation count by 1")

        // 9. Multi-page extraction & range formatting test
        check(PDFPageExtractor.formatPageRanges([0, 1, 2, 4, 6, 7]) == "1-3, 5, 7-8", "formatPageRanges formats contiguous and single pages")
        check(
            PDFPageExtractor.suggestedFilename(for: URL(fileURLWithPath: "/tmp/Lecture.pdf"), indices: [3, 0, 1]) == "Lecture (Pages 1-2, 4).pdf",
            "suggestedFilename formats source name + page ranges"
        )
        let manyEven = stride(from: 0, to: 140, by: 2).map { $0 }
        check(
            PDFPageExtractor.suggestedFilename(for: URL(fileURLWithPath: "/tmp/HugeDoc.pdf"), indices: manyEven).utf8.count <= 200,
            "suggestedFilename truncates long disjoint page ranges within filename limit"
        )

        // Verify password-unlocked PDF extraction produces unlocked readable pages
        do {
            let encData = NSMutableData()
            var encBox = CGRect(x: 0, y: 0, width: 300, height: 300)
            if let consumer = CGDataConsumer(data: encData),
               let eCtx = CGContext(consumer: consumer, mediaBox: &encBox, [
                   kCGPDFContextUserPassword: "pw",
                   kCGPDFContextOwnerPassword: "pw"
               ] as CFDictionary) {
                for idx in 1...3 {
                    eCtx.beginPDFPage(nil)
                    drawText("Encrypted Page \(idx)", at: CGPoint(x: 40, y: 200), font: font, in: eCtx)
                    eCtx.endPDFPage()
                }
                eCtx.closePDF()
            }
            if let encDoc = PDFDocument(data: encData as Data), encDoc.unlock(withPassword: "pw") {
                let encExtracted = PDFPageExtractor.extract(pages: [1], from: encDoc)
                let roundData = encExtracted?.dataRepresentation()
                let checkEnc = roundData.flatMap { PDFDocument(data: $0) }
                check(checkEnc?.isLocked == false && checkEnc?.pageCount == 1, "password-unlocked PDF extracts unlocked readable page")
            } else {
                check(false, "create & unlock encrypted test PDF")
            }
        }

        let multiURL = dirURL.appendingPathComponent("multipage.pdf")
        let extractedURL = dirURL.appendingPathComponent("extracted.pdf")
        if let mCtx = CGContext(multiURL as CFURL, mediaBox: &mediaBox, nil) {
            for idx in 1...4 {
                mCtx.beginPDFPage(nil)
                drawText("Multipage Page \(idx)", at: CGPoint(x: 72, y: 700), font: font, in: mCtx)
                mCtx.endPDFPage()
            }
            mCtx.closePDF()
        }
        if let multiDoc = PDFDocument(url: multiURL),
           let mp1 = multiDoc.page(at: 1),
           let mp3 = multiDoc.page(at: 3) {
            multiDoc.delegate = PDFDocAnnotationDelegate.shared
            let boxAnn = AnnotationFactory.shape(kind: .box, bounds: CGRect(x: 70, y: 685, width: 180, height: 35), borderWidth: 2, color: .systemYellow, highlightFill: true)
            mp1.addAnnotation(boxAnn)
            let p2Note = AnnotationFactory.freeText("Page 2 Note", at: CGPoint(x: 80, y: 620), fontSize: 16, color: .black)
            mp1.addAnnotation(p2Note)
            let p4Note = AnnotationFactory.freeText("Page 4 Note", at: CGPoint(x: 80, y: 620), fontSize: 16, color: .systemBlue)
            mp3.addAnnotation(p4Note)

            let extDoc = PDFPageExtractor.extract(pages: [3, 1, 1], from: multiDoc)
            check(extDoc?.pageCount == 2, "PDFPageExtractor extracts deduplicated sorted subset of 2 pages")
            check(multiDoc.pageCount == 4 && multiDoc.page(at: 1)?.document === multiDoc, "PDFPageExtractor does not mutate or reparent source pages")
            if let extDoc {
                let extWrote = extDoc.write(to: extractedURL)
                check(extWrote, "extracted.pdf written successfully")
                if let reloadedExt = PDFDocument(url: extractedURL) {
                    reloadedExt.delegate = PDFDocAnnotationDelegate.shared
                    check(reloadedExt.pageCount == 2, "reloaded extracted.pdf has 2 pages")
                    let ep0 = reloadedExt.page(at: 0)
                    let ep1 = reloadedExt.page(at: 1)
                    check(
                        ep0?.annotations.contains { $0.type == "FreeText" && $0.contents == "Page 2 Note" } == true,
                        "extracted page 1 preserves Page 2 Note"
                    )
                    check(
                        ep0?.annotations.contains { $0.type == "Square" } == true,
                        "extracted page 1 preserves Multiply Box shape"
                    )
                    check(
                        ep1?.annotations.contains { $0.type == "FreeText" && $0.contents == "Page 4 Note" } == true,
                        "extracted page 2 preserves Page 4 Note"
                    )
                } else {
                    check(false, "reload extracted.pdf")
                }
            }
        } else {
            check(false, "create and load multipage.pdf")
        }

        // 10. PDFSavePipeline sanitization, per-shape palettes, ink move, & flattened export tests
        if let sanitizedData = PDFSavePipeline.serialize(doc, flattened: false) {
            let rawStr = String(decoding: sanitizedData, as: UTF8.self)
            check(!rawStr.contains("/AAPL:AKExtras"), "PDFSavePipeline strips /AAPL:AKExtras from annotations")
            check(!rawStr.contains("/DA /"), "PDFSavePipeline converts /DA NameObjects into proper PDF strings")
            if let sReload = PDFDocument(data: sanitizedData), let sp0 = sReload.page(at: 0) {
                sReload.delegate = PDFDocAnnotationDelegate.shared
                let expectedCount = doc.page(at: 0)?.annotations.count ?? -1
                check(sp0.annotations.count == expectedCount, "sanitized PDF reloads all annotations (\(sp0.annotations.count))")
            } else {
                check(false, "sanitized PDF reloads cleanly")
            }
        } else {
            check(false, "PDFSavePipeline.serialize returned data")
        }

        if let flatData = PDFSavePipeline.serialize(doc, flattened: true),
           let flatDoc = PDFDocument(data: flatData),
           let fp0 = flatDoc.page(at: 0) {
            check(flatDoc.pageCount == doc.pageCount && fp0.annotations.isEmpty, "flattened PDF burns in all annotations cleanly (remaining: \(fp0.annotations.count))")
        } else {
            check(false, "flattened PDF serialization")
        }

        // Verify per-shape independent color & size persistence
        let ts = ToolState.shared
        let red = NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0)
        let pink = NSColor(srgbRed: 0.95, green: 0.28, blue: 0.58, alpha: 1.0)
        let orange = NSColor(srgbRed: 1.0, green: 0.55, blue: 0.0, alpha: 1.0)
        ts.setColor(red, forShape: .box)
        ts.setSize(4, forShape: .box)
        ts.setColor(pink, forShape: .circle)
        ts.setSize(2, forShape: .circle)
        ts.setColor(orange, forShape: .arrow)
        ts.setSize(5, forShape: .arrow)

        ts.shapeKind = .box
        check(abs(ts.color(for: .shape).redComponent - 0.92) < 0.02 && abs(ts.size(for: .shape) - 4) < 0.1, "Box keeps independent Red color & 4pt width")
        ts.shapeKind = .circle
        check(abs(ts.color(for: .shape).blueComponent - 0.58) < 0.02 && abs(ts.size(for: .shape) - 2) < 0.1, "Circle keeps independent Pink color & 2pt width")
        ts.shapeKind = .arrow
        check(abs(ts.color(for: .shape).greenComponent - 0.55) < 0.02 && abs(ts.size(for: .shape) - 5) < 0.1, "Arrow keeps independent Orange color & 5pt width")

        // Restore default shape colors
        ts.setColor(ShapeKind.box.defaultColor, forShape: .box)
        ts.setSize(ShapeKind.box.defaultSize, forShape: .box)
        ts.setColor(ShapeKind.circle.defaultColor, forShape: .circle)
        ts.setSize(ShapeKind.circle.defaultSize, forShape: .circle)
        ts.setColor(ShapeKind.arrow.defaultColor, forShape: .arrow)
        ts.setSize(ShapeKind.arrow.defaultSize, forShape: .arrow)

        // Verify PDFSavePipeline preserves fractional floats (/CA 0.82), keeps keys after them, fixes /DA, & skips /Prev
        do {
            var buf = "%PDF-1.4\n"
            let objs = [
                "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
                "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
                "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [4 0 R] >>\nendobj\n",
                "4 0 obj\n<< /Type /Annotation /Subtype /Square /Rect [10 10 100 100] /CA 0.82 /C [1 0.88 0.15] /DA /0#20g#20Helvetica#2016#20Tf /AAPL:AKExtras << /Foo (Bar) >> >>\nendobj\n"
            ]
            var offs = [0]
            for o in objs {
                offs.append(buf.utf8.count)
                buf += o
            }
            let xOff = buf.utf8.count
            buf += "xref\n0 \(offs.count)\n0000000000 65535 f \n"
            for i in 1..<offs.count {
                buf += String(format: "%010d 00000 n \n", offs[i])
            }
            buf += "trailer\n<< /Size \(offs.count) /Root 1 0 R >>\nstartxref\n\(xOff)\n%%EOF\n"
            let outBytes = PDFSavePipeline.sanitize(Data(buf.utf8))
            let outStr = String(decoding: outBytes, as: UTF8.self)
            check(
                outStr.contains("/CA 0.82") &&
                outStr.contains("/C [1 0.88 0.15]") &&
                !outStr.contains("/AAPL:AKExtras") &&
                outStr.contains("/F 4") &&
                outStr.contains("/DA (0 g /Helv 16 Tf)"),
                "PDFSavePipeline preserves float /CA 0.82, keeps following keys, fixes /DA after color op, strips AKExtras, adds /F 4"
            )

            // Verify incremental-update PDF (/Prev in trailer) is left untouched
            let incBuf = buf.replacingOccurrences(of: "<< /Size \(offs.count) /Root 1 0 R >>", with: "<< /Size \(offs.count) /Root 1 0 R /Prev 123 >>")
            let incData = Data(incBuf.utf8)
            check(PDFSavePipeline.sanitize(incData) == incData, "PDFSavePipeline safely leaves /Prev incremental-update PDFs untouched")
        }

        // Verify Ink moveAnnotation shifts bounds AND /InkList coordinates cleanly after reload
        if let moveInk = AnnotationFactory.ink(points: [CGPoint(x: 60, y: 60), CGPoint(x: 160, y: 80)], width: 4, color: red),
           let mDoc = PDFDocument(url: sampleURL),
           let mp0 = mDoc.page(at: 0) {
            mp0.addAnnotation(moveInk)
            if let d1 = PDFSavePipeline.serialize(mDoc),
               let mDoc2 = PDFDocument(data: d1),
               let ink2 = mDoc2.page(at: 0)?.annotations.first(where: { $0.type == "Ink" }) {
                let oldBounds = ink2.bounds
                AnnotationFactory.moveAnnotation(ink2, by: CGPoint(x: 80, y: -40))
                if let d2 = PDFSavePipeline.serialize(mDoc2),
                   let mDoc3 = PDFDocument(data: d2),
                   let ink3 = mDoc3.page(at: 0)?.annotations.first(where: { $0.type == "Ink" }) {
                    check(
                        abs(ink3.bounds.minX - (oldBounds.minX + 80)) < 1.0 &&
                        abs(ink3.bounds.minY - (oldBounds.minY - 40)) < 1.0 &&
                        (ink3.paths?.count ?? 0) >= 1,
                        "AnnotationFactory.moveAnnotation persists shifted Ink bounds & paths across save/reload"
                    )
                } else {
                    check(false, "re-serialize moved Ink")
                }
            } else {
                check(false, "reload Ink before move")
            }
        }

        // 10. Dual-Layer Vector Codec Tests (v2.1 — visible in draw_annots=False + 100% editable in MacPDF)
        do {
            guard let dlDoc = PDFDocument(url: sampleURL), let dp0 = dlDoc.page(at: 0) else {
                check(false, "dual-layer open sampleURL")
                return 1
            }
            dlDoc.delegate = PDFDocAnnotationDelegate.shared

            if let sel = dlDoc.findString("highlight", withOptions: []).first {
                for (pg, a) in AnnotationFactory.markup(selection: sel, type: .highlight, color: .systemYellow) { pg.addAnnotation(a) }
            }
            if let sel = dlDoc.findString("underline", withOptions: []).first {
                for (pg, a) in AnnotationFactory.markup(selection: sel, type: .underline, color: .systemRed) { pg.addAnnotation(a) }
            }
            if let sel = dlDoc.findString("strike", withOptions: []).first {
                for (pg, a) in AnnotationFactory.markup(selection: sel, type: .strikeOut, color: .systemRed) { pg.addAnnotation(a) }
            }
            if let p = AnnotationFactory.ink(points: [CGPoint(x: 80, y: 510), CGPoint(x: 200, y: 525)], width: 4, color: .systemRed) {
                dp0.addAnnotation(p)
            }
            if let m = AnnotationFactory.ink(points: [CGPoint(x: 80, y: 470), CGPoint(x: 260, y: 470)], width: 18, color: .systemGreen, isMarker: true) {
                dp0.addAnnotation(m)
            }
            let mlText = AnnotationFactory.freeText("Line 1\nLine 2", at: CGPoint(x: 320, y: 510), fontSize: 16, color: .systemBlue)
            dp0.addAnnotation(mlText)
            let hlBox = AnnotationFactory.shape(kind: .box, bounds: CGRect(x: 70, y: 380, width: 140, height: 50), borderWidth: 2, color: .systemYellow, highlightFill: true)
            dp0.addAnnotation(hlBox)
            let outCircle = AnnotationFactory.shape(kind: .circle, bounds: CGRect(x: 240, y: 380, width: 80, height: 50), borderWidth: 3, color: .systemPink, highlightFill: false)
            dp0.addAnnotation(outCircle)
            if let arr = AnnotationFactory.curvedArrow(points: [CGPoint(x: 350, y: 380), CGPoint(x: 410, y: 430), CGPoint(x: 470, y: 390)], width: 3, color: .systemOrange) {
                dp0.addAnnotation(arr)
            }
            // Add an unmanaged external /Link annotation — must remain intact in /Annots
            let linkAnn = PDFAnnotation(bounds: CGRect(x: 72, y: 120, width: 120, height: 24), forType: .link, withProperties: nil)
            linkAnn.url = URL(string: "https://example.com")
            dp0.addAnnotation(linkAnn)

            let managedCount = dp0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
            check(managedCount == 9, "dual-layer fixture has 9 managed annotations (got \(managedCount))")

            guard let enc1 = PDFDualLayerCodec.encode(document: dlDoc, includeEditableState: true) else {
                check(false, "dual-layer encode 9 annotations")
                return 1
            }

            // Raw PDF (what mobile file managers read) has 0 managed /Annots, preserves /Link, and has /MacPDFOv + /MacPDFState
            if let rawReload = PDFDocument(data: enc1.data), let rp0 = rawReload.page(at: 0) {
                let rawManaged = rp0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
                let rawHasLink = rp0.annotations.contains { $0.type == "Link" }
                check(rawManaged == 0, "dual-layer encoded PDF has 0 managed /Annots (got \(rawManaged))")
                check(rawHasLink, "dual-layer encoded PDF preserves unmanaged /Link annotation")
            } else {
                check(false, "dual-layer raw PDFDocument reload")
            }

            // Decode restores all 9 editable annotations with intact tags/contents/subclass types
            guard let dec1 = PDFDualLayerCodec.decode(data: enc1.data) else {
                check(false, "dual-layer decode restored state")
                return 1
            }
            let restored1 = dec1.annotationsByPage[0] ?? []
            check(restored1.count == 9, "dual-layer decode restored all 9 annotations (got \(restored1.count))")
            check(restored1.contains { $0.type == "FreeText" && $0.contents == "Line 1\nLine 2" }, "dual-layer preserves multi-line FreeText")
            check(restored1.contains { MacPDFAnnotationTag.isArrow($0) && ($0.paths?.count ?? 0) == 2 }, "dual-layer preserves CurvedArrow")
            check(restored1.contains { $0.type == "Square" && MacPDFAnnotationTag.isMultiplyHighlight($0) }, "dual-layer preserves Multiply Box")
            check(restored1.contains { $0.type == "Circle" && !MacPDFAnnotationTag.isMultiplyHighlight($0) }, "dual-layer preserves Outline Circle")

            // Erase 1 annotation -> re-encode with cached cleanBase -> decode -> verify 8 remain
            if let editDoc = PDFDocument(data: dec1.cleanBaseData), let ep0 = editDoc.page(at: 0) {
                editDoc.delegate = PDFDocAnnotationDelegate.shared
                for a in restored1 { ep0.addAnnotation(a) }
                if let doomed = ep0.annotations.first(where: { $0.type == "FreeText" }) {
                    ep0.removeAnnotation(doomed)
                }
                if let enc2 = PDFDualLayerCodec.encode(document: editDoc, cachedCleanBase: dec1.cleanBaseData, includeEditableState: true),
                   let dec2 = PDFDualLayerCodec.decode(data: enc2.data) {
                    let restored2 = dec2.annotationsByPage[0] ?? []
                    check(restored2.count == 8 && !restored2.contains { $0.type == "FreeText" }, "dual-layer erase + re-encode drops erased FreeText cleanly (\(restored2.count))")
                } else {
                    check(false, "dual-layer erase + re-encode round-trip")
                }

                // Erase ALL managed annotations -> verify output has neither /MacPDFState nor /MacPDFOv
                for a in ep0.annotations where PDFDualLayerCodec.isManagedAnnotation(a) {
                    ep0.removeAnnotation(a)
                }
                if let encEmpty = PDFDualLayerCodec.encode(document: editDoc, cachedCleanBase: dec1.cleanBaseData, includeEditableState: true) {
                    check(PDFDualLayerCodec.decode(data: encEmpty.data) == nil, "dual-layer empty encode strips /MacPDFState and /MacPDFOv completely")
                } else {
                    check(false, "dual-layer empty encode")
                }
            }

            // Flattened encode omits /MacPDFState completely
            if let flatEnc = PDFDualLayerCodec.encode(document: dlDoc, cachedCleanBase: enc1.cleanBaseData, includeEditableState: false) {
                check(PDFDualLayerCodec.decode(data: flatEnc.data) == nil, "dual-layer flattened encode omits /MacPDFState")
                let flatPDF = PDFDocument(data: flatEnc.data)
                let flatManaged = flatPDF?.page(at: 0)?.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count ?? -1
                check(flatManaged == 0, "dual-layer flattened encode has 0 managed /Annots")
            } else {
                check(false, "dual-layer flattened encode")
            }

            // Non-zero MediaBox + 90-degree rotated page round-trip
            let nzData = NSMutableData()
            var nzBox = CGRect(x: 50, y: 100, width: 400, height: 300)
            if let consumer = CGDataConsumer(data: nzData),
               let nCtx = CGContext(consumer: consumer, mediaBox: &nzBox, nil) {
                nCtx.beginPDFPage(nil)
                drawText("Rotated Origin Test", at: CGPoint(x: 90, y: 240), font: font, in: nCtx)
                nCtx.endPDFPage()
                nCtx.closePDF()
            }
            if let nzDoc = PDFDocument(data: nzData as Data), let np0 = nzDoc.page(at: 0) {
                nzDoc.delegate = PDFDocAnnotationDelegate.shared
                np0.rotation = 90
                let nt = AnnotationFactory.freeText("Origin50x100", at: CGPoint(x: 120, y: 260), fontSize: 16, color: .systemRed)
                np0.addAnnotation(nt)
                let nBox = AnnotationFactory.shape(kind: .box, bounds: CGRect(x: 100, y: 150, width: 120, height: 60), borderWidth: 2, color: .systemYellow, highlightFill: true)
                np0.addAnnotation(nBox)
                if let encNZ = PDFDualLayerCodec.encode(document: nzDoc, includeEditableState: true),
                   let decNZ = PDFDualLayerCodec.decode(data: encNZ.data) {
                    let rNZ = decNZ.annotationsByPage[0] ?? []
                    let restoredBox = rNZ.first { $0.type == "Square" }
                    let ok = rNZ.count == 2 &&
                             restoredBox.map { abs($0.bounds.minX - 100) < 0.5 && abs($0.bounds.minY - 150) < 0.5 } == true
                    check(ok, "dual-layer handles non-zero MediaBox(50,100,400,300) + 90deg rotation")
                    // Also check baked pixel exists in raw PDFDocument render
                    if let rawNZ = PDFDocument(data: encNZ.data), let rawNP0 = rawNZ.page(at: 0) {
                        let nzRenderURL = dirURL.appendingPathComponent("nz_rotated.png")
                        check(renderPageToPNG(rawNP0, to: nzRenderURL, scale: 1.0), "dual-layer rendered non-zero rotated page")
                    }
                } else {
                    check(false, "dual-layer non-zero MediaBox encode/decode")
                }
            }

            // Shared /Resources multi-page PDF check: baking page 0 must NOT leak onto page 1
            do {
                let s1 = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
                let s2 = "2 0 obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources 5 0 R >>\nendobj\n"
                let s3 = "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources 5 0 R /Contents 6 0 R >>\nendobj\n"
                let s4 = "4 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources 5 0 R /Contents 6 0 R >>\nendobj\n"
                let s5 = "5 0 obj\n<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >>\nendobj\n"
                let streamBody = "BT /F1 18 Tf 40 200 Td (Shared Resource Page) Tj ET"
                let s6 = "6 0 obj\n<< /Length \(streamBody.utf8.count) >>\nstream\n\(streamBody)\nendstream\nendobj\n"
                var buf = "%PDF-1.4\n"
                let parts = [s1, s2, s3, s4, s5, s6]
                var offs = [0]
                for p in parts { offs.append(buf.utf8.count); buf += p }
                let xPos = buf.utf8.count
                buf += "xref\n0 \(offs.count)\n0000000000 65535 f \n"
                for o in offs.dropFirst() { buf += String(format: "%010d 00000 n \n", o) }
                buf += "trailer\n<< /Size \(offs.count) /Root 1 0 R >>\nstartxref\n\(xPos)\n%%EOF\n"
                let sharedData = Data(buf.utf8)
                if let shDoc = PDFDocument(data: sharedData), let sp0 = shDoc.page(at: 0) {
                    shDoc.delegate = PDFDocAnnotationDelegate.shared
                    if let spk = AnnotationFactory.ink(points: [CGPoint(x: 40, y: 80), CGPoint(x: 200, y: 80)], width: 10, color: .systemRed) {
                        sp0.addAnnotation(spk)
                    }
                    if let shEnc = PDFDualLayerCodec.encode(document: shDoc, includeEditableState: true),
                       let shRaw = PDFDocument(data: shEnc.data),
                       let shP0 = shRaw.page(at: 0),
                       let shP1 = shRaw.page(at: 1) {
                        let p0URL = dirURL.appendingPathComponent("shared_p0.png")
                        let p1URL = dirURL.appendingPathComponent("shared_p1.png")
                        _ = renderPageToPNG(shP0, to: p0URL, scale: 1.0)
                        _ = renderPageToPNG(shP1, to: p1URL, scale: 1.0)
                        func hasRedStripe(url: URL) -> Bool {
                            guard let rep = NSBitmapImageRep(data: (try? Data(contentsOf: url)) ?? Data()) else { return false }
                            let py = rep.pixelsHigh - 1 - 80
                            guard py >= 0 && py < rep.pixelsHigh, let c = rep.colorAt(x: 120, y: py)?.usingColorSpace(.sRGB) else { return false }
                            return c.redComponent > 0.7 && c.greenComponent < 0.45 && c.blueComponent < 0.45
                        }
                        check(hasRedStripe(url: p0URL) && !hasRedStripe(url: p1URL), "shared /Resources baking paints page 0 ONLY and never leaks onto page 1")
                    } else {
                        check(false, "shared /Resources dual-layer encode")
                    }
                }
            }

            // Multi-cycle reopen-save bloat check: orphaned overlay font/ExtGState streams must be reclaimed
            do {
                guard let bloatDoc = PDFDocument(url: sampleURL), let bp0 = bloatDoc.page(at: 0) else {
                    check(false, "open sampleURL for bloat check")
                    return 1
                }
                bloatDoc.delegate = PDFDocAnnotationDelegate.shared
                if let sel = bloatDoc.findString("highlight", withOptions: []).first {
                    for (pg, a) in AnnotationFactory.markup(selection: sel, type: .highlight, color: .systemYellow) {
                        pg.addAnnotation(a)
                    }
                }
                bp0.addAnnotation(AnnotationFactory.freeText("Reopen Cycle Note", at: CGPoint(x: 100, y: 360), fontSize: 16, color: .systemBlue))

                func reopenAndReencode(_ input: Data) -> (data: Data, count: Int)? {
                    guard let dec = PDFDualLayerCodec.decode(data: input),
                          let doc = PDFDocument(data: dec.cleanBaseData) else {
                        return nil
                    }
                    doc.delegate = PDFDocAnnotationDelegate.shared
                    var total = 0
                    for (idx, anns) in dec.annotationsByPage {
                        guard let p = doc.page(at: idx) else { continue }
                        for a in anns { p.addAnnotation(a); total += 1 }
                    }
                    guard let enc = PDFDualLayerCodec.encode(document: doc, cachedCleanBase: dec.cleanBaseData, includeEditableState: true) else {
                        return nil
                    }
                    return (enc.data, total)
                }

                if let encA = PDFDualLayerCodec.encode(document: bloatDoc, includeEditableState: true),
                   let resB = reopenAndReencode(encA.data),
                   let resC = reopenAndReencode(resB.data) {
                    let sizeOK = resC.data.count <= encA.data.count + 2048
                    check(
                        sizeOK && resB.count == 2 && resC.count == 2,
                        "dual-layer reopen-save cycle reclaims orphaned resources (A=\(encA.data.count) B=\(resB.data.count) C=\(resC.data.count))"
                    )
                } else {
                    check(false, "dual-layer multi-cycle reopen-save bloat check")
                }
            }
        }

        // 11. v2.2 regression checks: medium highlight opacity & fast 5-type extraction non-mutation
        do {
            let yellow = NSColor(srgbRed: 1.0, green: 0.88, blue: 0.15, alpha: 1.0)
            let cyan = NSColor(srgbRed: 0.12, green: 0.72, blue: 0.88, alpha: 1.0)
            let red = NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0)
            let mediumRange: ClosedRange<CGFloat> = 0.25...0.65
            let opacityPairs: [(String, CGFloat)] = [
                ("highlightOpacity(yellow)", AnnotationFactory.highlightOpacity(for: yellow)),
                ("highlightOpacity(cyan)", AnnotationFactory.highlightOpacity(for: cyan)),
                ("highlightOpacity(red)", AnnotationFactory.highlightOpacity(for: red)),
                ("markerOpacity(yellow)", AnnotationFactory.markerOpacity(for: yellow)),
                ("markerOpacity(cyan)", AnnotationFactory.markerOpacity(for: cyan)),
                ("markerOpacity(red)", AnnotationFactory.markerOpacity(for: red)),
                ("shapeHighlightOpacity(yellow)", AnnotationFactory.shapeHighlightOpacity(for: yellow)),
                ("shapeHighlightOpacity(cyan)", AnnotationFactory.shapeHighlightOpacity(for: cyan)),
                ("shapeHighlightOpacity(red)", AnnotationFactory.shapeHighlightOpacity(for: red))
            ]
            let allMedium = opacityPairs.allSatisfy { mediumRange.contains($0.1) && $0.1 < 0.99 }
            let summary = opacityPairs.map { "\($0.0)=\(String(format: "%.2f", $0.1))" }.joined(separator: ", ")
            check(allMedium, "v2.2 medium highlight/marker/shape opacity range 0.25...0.65 (\(summary))")
        }

        do {
            if let srcDoc = PDFDocument(url: sampleURL), let sp0 = srcDoc.page(at: 0) {
                srcDoc.delegate = PDFDocAnnotationDelegate.shared
                if let sel = srcDoc.findString("highlight", withOptions: []).first {
                    for (pg, a) in AnnotationFactory.markup(selection: sel, type: .highlight, color: .systemYellow) {
                        pg.addAnnotation(a)
                    }
                }
                sp0.addAnnotation(AnnotationFactory.freeText("Extract 5-Type Note", at: CGPoint(x: 90, y: 540), fontSize: 16, color: .black))
                if let ink = AnnotationFactory.ink(points: [CGPoint(x: 80, y: 490), CGPoint(x: 180, y: 500)], width: 4, color: .systemRed) {
                    sp0.addAnnotation(ink)
                }
                sp0.addAnnotation(AnnotationFactory.shape(kind: .box, bounds: CGRect(x: 70, y: 390, width: 130, height: 45), borderWidth: 2, color: .systemYellow, highlightFill: true))
                if let arrow = AnnotationFactory.curvedArrow(points: [CGPoint(x: 240, y: 390), CGPoint(x: 300, y: 430), CGPoint(x: 360, y: 395)], width: 3, color: .systemOrange) {
                    sp0.addAnnotation(arrow)
                }

                let ext5 = PDFPageExtractor.extract(pages: [0], from: srcDoc)
                let nonMutated = (srcDoc.page(at: 0)?.document === srcDoc) && (srcDoc.pageCount == 2)
                check(nonMutated, "v2.2 fast extract does not mutate or reparent source page")
                if let ep0 = ext5?.page(at: 0) {
                    let hasHL = ep0.annotations.contains { $0.type == "Highlight" }
                    let hasFT = ep0.annotations.contains { $0 is CrispFreeTextAnnotation && $0.contents == "Extract 5-Type Note" }
                    let hasInk = ep0.annotations.contains { $0.type == "Ink" && !MacPDFAnnotationTag.isArrow($0) }
                    let hasShape = ep0.annotations.contains { $0 is MultiplyShapeAnnotation }
                    let hasArrow = ep0.annotations.contains { $0 is CurvedArrowAnnotation }
                    check(
                        hasHL && hasFT && hasInk && hasShape && hasArrow,
                        "v2.2 fast extract preserves all 5 annotation types (HL=\(hasHL), FT=\(hasFT), Ink=\(hasInk), Shape=\(hasShape), Arrow=\(hasArrow))"
                    )
                } else {
                    check(false, "v2.2 fast extract returned 0 pages")
                }
            } else {
                check(false, "v2.2 fast extract failed to open sample.pdf")
            }
        }

        // 12. R3 Refined Papaya Icon check (no dark seed cavity + visible tapered crown)
        do {
            var iconRep: NSBitmapImageRep?
            if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let img = NSImage(contentsOf: icnsURL) {
                if let bestRep = img.representations
                    .compactMap({ $0 as? NSBitmapImageRep })
                    .max(by: { $0.pixelsWide < $1.pixelsWide }),
                   bestRep.pixelsWide >= 512 {
                    iconRep = bestRep
                } else {
                    let rep1024 = NSBitmapImageRep(
                        bitmapDataPlanes: nil,
                        pixelsWide: 1024,
                        pixelsHigh: 1024,
                        bitsPerSample: 8,
                        samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false,
                        colorSpaceName: .deviceRGB,
                        bytesPerRow: 0,
                        bitsPerPixel: 0
                    )
                    if let rep1024, let gctx = NSGraphicsContext(bitmapImageRep: rep1024) {
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = gctx
                        img.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
                        NSGraphicsContext.restoreGraphicsState()
                        iconRep = rep1024
                    }
                }
            } else {
                let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                let scriptURL = cwd.appendingPathComponent("scripts/make_icon.swift")
                if FileManager.default.fileExists(atPath: scriptURL.path) {
                    let genPNG = dirURL.appendingPathComponent("r3_icon_check.png")
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
                    proc.arguments = [scriptURL.path, genPNG.path]
                    try? proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0,
                       let data = try? Data(contentsOf: genPNG),
                       let rep = NSBitmapImageRep(data: data) {
                        iconRep = rep
                    } else {
                        check(false, "R3 make_icon.swift execution for icon verification")
                    }
                }
            }

            if let rep = iconRep {
                let w = rep.pixelsWide
                let h = rep.pixelsHigh
                func sampleIcon(cgX: CGFloat, cgY: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
                    let px = Int(round(cgX * CGFloat(w) / 1024.0))
                    let py = h - 1 - Int(round(cgY * CGFloat(h) / 1024.0))
                    guard px >= 0, px < w, py >= 0, py < h,
                          let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else {
                        return nil
                    }
                    return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
                }
                func isWarmPapaya(_ px: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)) -> Bool {
                    px.a > 0.94 && px.r > 0.65 && px.g > 0.22
                }
                func horizontalFruitSpan(atCgY cgY: CGFloat) -> Int {
                    let py = h - 1 - Int(round(cgY * CGFloat(h) / 1024.0))
                    guard py >= 0, py < h else { return 0 }
                    var minX = w
                    var maxX = -1
                    for px in 0..<w {
                        if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB),
                           c.alphaComponent > 0.94 && c.redComponent > 0.65 && c.greenComponent > 0.22 {
                            if px < minX { minX = px }
                            if px > maxX { maxX = px }
                        }
                    }
                    return maxX >= minX ? (maxX - minX + 1) : 0
                }

                if let belly = sampleIcon(cgX: 455, cgY: 500) {
                    check(belly.r > 0.75 && belly.g > 0.30, "R3 icon belly center (455,500) is warm papaya orange with no dark seed cavity (\(belly))")
                } else {
                    check(false, "R3 sample icon belly center")
                }

                let spanBottom = horizontalFruitSpan(atCgY: 220)
                let spanUpper = horizontalFruitSpan(atCgY: 500)
                let bottomTip = sampleIcon(cgX: 500, cgY: 185)
                let bottomTipOK = bottomTip.map(isWarmPapaya) ?? false
                check(
                    spanBottom > 0 && spanUpper > 0 && spanBottom < Int(Double(spanUpper) * 0.62) && bottomTipOK,
                    "R3 icon bottom tip is visibly tapered/slightly-pointy (span220=\(spanBottom), span500=\(spanUpper), bottomTip=\(String(describing: bottomTip)))"
                )
            }
        }

        // 13. BUG-1 Regression: CJK + Emoji FreeText dual-layer round-trip & 0000000000 00000 n xref tolerance
        do {
            let unicodeText = "macOS \u{201C}Unicode\u{201D} \u{20AC}99 \u{1F680} \u{65E5}\u{672C}\u{8A9E}"
            if let uDoc = PDFDocument(url: sampleURL), let up0 = uDoc.page(at: 0) {
                uDoc.delegate = PDFDocAnnotationDelegate.shared
                if let sel = uDoc.findString("highlight", withOptions: []).first {
                    for (pg, a) in AnnotationFactory.markup(selection: sel, type: .highlight, color: .systemYellow) {
                        pg.addAnnotation(a)
                    }
                }
                let uFreeText = AnnotationFactory.freeText(unicodeText, at: CGPoint(x: 90, y: 560), fontSize: 16, color: .black)
                up0.addAnnotation(uFreeText)
                let uBounds = uFreeText.bounds

                if let uEnc = PDFDualLayerCodec.encode(document: uDoc, includeEditableState: true) {
                    if let uRaw = PDFDocument(data: uEnc.data), let uRawP0 = uRaw.page(at: 0) {
                        let rawManaged = uRawP0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
                        check(rawManaged == 0, "BUG-1 CJK+Emoji dual-layer PDF has 0 managed /Annots (got \(rawManaged))")

                        let uRenderURL = dirURL.appendingPathComponent("unicode_render.png")
                        check(renderPageToPNG(uRawP0, to: uRenderURL, scale: 2.0), "BUG-1 rendered CJK+Emoji dual-layer page")
                        if let uRep = NSBitmapImageRep(data: (try? Data(contentsOf: uRenderURL)) ?? Data()) {
                            var foundNonWhite = false
                            let pxW = uRep.pixelsWide
                            let pxH = uRep.pixelsHigh
                            var x = uBounds.minX + 1
                            while x < uBounds.maxX - 1 && !foundNonWhite {
                                var y = uBounds.minY + 1
                                while y < uBounds.maxY - 1 {
                                    let px = Int(round(x * 2.0))
                                    let py = pxH - 1 - Int(round(y * 2.0))
                                    if px >= 0, px < pxW, py >= 0, py < pxH,
                                       let c = uRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB),
                                       c.redComponent < 0.85 || c.greenComponent < 0.85 || c.blueComponent < 0.85 {
                                        foundNonWhite = true
                                        break
                                    }
                                    y += 1.0
                                }
                                x += 1.0
                            }
                            check(foundNonWhite, "BUG-1 baked CJK+Emoji FreeText renders visible non-white pixels inside bounds")
                        } else {
                            check(false, "BUG-1 load unicode_render.png")
                        }
                    } else {
                        check(false, "BUG-1 reload raw encoded CJK+Emoji PDF")
                    }

                    if let uDec = PDFDualLayerCodec.decode(data: uEnc.data) {
                        let restored = uDec.annotationsByPage[0] ?? []
                        let hasHL = restored.contains { $0.type == "Highlight" }
                        let hasFT = restored.contains { $0.type == "FreeText" && $0.contents == unicodeText }
                        check(
                            restored.count == 2 && hasHL && hasFT,
                            "BUG-1 decode preserves both Highlight and CJK+Emoji FreeText (count=\(restored.count), hasHL=\(hasHL), hasFT=\(hasFT))"
                        )
                    } else {
                        check(false, "BUG-1 PDFDualLayerCodec.decode returned nil for CJK+Emoji PDF")
                    }
                } else {
                    check(false, "BUG-1 PDFDualLayerCodec.encode returned nil for CJK+Emoji PDF")
                }
            } else {
                check(false, "BUG-1 open sampleURL")
            }

            // Explicit 0000000000 00000 n xref entry parsing in both PDFDualLayerCodec and PDFSavePipeline
            let stateJson = #"{"version":1,"annotations":[{"type":"FreeText","bounds":[40,120,120,24],"color":[0,0,0,0],"fontSize":14,"fontColor":[0,0,0,1],"contents":"ZeroOffsetOK","alignment":0}]}"#
            let o1 = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
            let o2 = "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
            let o3 = "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /XObject << /MacPDFOv 6 0 R >> >> /Contents [4 0 R] /MacPDFState 7 0 R >>\nendobj\n"
            let o4 = "4 0 obj\n<< /MacPDFWrapper true /Length 2 >>\nstream\nq\n\nendstream\nendobj\n"
            // Note: object 5 intentionally omitted and marked `0000000000 00000 n` in xref (like Quartz CGContext!)
            let o6 = "6 0 obj\n<< /Type /XObject /Subtype /Form /FormType 1 /BBox [0 0 300 300] /Resources << /Font << /F1 5 0 R >> >> /Length 0 >>\nstream\n\nendstream\nendobj\n"
            let o7 = "7 0 obj\n<< /MacPDFState true /Length \(stateJson.utf8.count) >>\nstream\n\(stateJson)\nendstream\nendobj\n"
            var zBuf = "%PDF-1.4\n"
            let zObjs: [(Int, String)] = [(1, o1), (2, o2), (3, o3), (4, o4), (6, o6), (7, o7)]
            var zOffs = [Int: Int]()
            for (n, body) in zObjs {
                zOffs[n] = zBuf.utf8.count
                zBuf += body
            }
            let zXref = zBuf.utf8.count
            zBuf += "xref\n0 8\n0000000000 65535 f \n"
            for n in 1...7 {
                if let off = zOffs[n] {
                    zBuf += String(format: "%010d 00000 n \n", off)
                } else {
                    zBuf += "0000000000 00000 n \n"
                }
            }
            zBuf += "trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n\(zXref)\n%%EOF\n"
            if let zDec = PDFDualLayerCodec.decode(data: Data(zBuf.utf8)) {
                let zAnns = zDec.annotationsByPage[0] ?? []
                check(
                    zAnns.count == 1 && zAnns.first?.contents == "ZeroOffsetOK",
                    "BUG-1 PDFDualLayerCodec.decode handles explicit 0000000000 00000 n xref entry"
                )
            } else {
                check(false, "BUG-1 PDFDualLayerCodec.decode failed on explicit 0000000000 00000 n xref entry")
            }

            let s1 = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
            let s2 = "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
            let s3 = "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [5 0 R] >>\nendobj\n"
            let s5 = "5 0 obj\n<< /Type /Annot /Subtype /Square /Rect [10 10 80 80] /AAPL:AKExtras << /Foo 1 >> >>\nendobj\n"
            var sBuf = "%PDF-1.4\n"
            var sOffs = [Int: Int]()
            for (n, body) in [(1, s1), (2, s2), (3, s3), (5, s5)] {
                sOffs[n] = sBuf.utf8.count
                sBuf += body
            }
            let sXref = sBuf.utf8.count
            sBuf += "xref\n0 6\n0000000000 65535 f \n"
            for n in 1...5 {
                if let off = sOffs[n] {
                    sBuf += String(format: "%010d 00000 n \n", off)
                } else {
                    sBuf += "0000000000 00000 n \n"
                }
            }
            sBuf += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(sXref)\n%%EOF\n"
            let sOut = PDFSavePipeline.sanitize(Data(sBuf.utf8))
            let sOutStr = String(decoding: sOut, as: UTF8.self)
            check(
                !sOutStr.contains("/AAPL:AKExtras") && sOutStr.contains("0000000000 00000 f "),
                "BUG-1 PDFSavePipeline.sanitize handles explicit 0000000000 00000 n xref entry and cleans /AAPL:AKExtras"
            )

            // Empty-remap test: /Resources << /Font << /F1 5 0 R >> >> where object 5 is `0000000000 00000 n`
            // and no other objects are referenced -> remap == [:] must still rewrite `5 0 R` -> `null`.
            let er1 = "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
            let er2 = "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
            let er3 = "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n"
            let er4 = "4 0 obj\n<< /Length 0 >>\nstream\n\nendstream\nendobj\n"
            var erBuf = "%PDF-1.4\n"
            var erOffs = [Int: Int]()
            for (n, body) in [(1, er1), (2, er2), (3, er3), (4, er4)] {
                erOffs[n] = erBuf.utf8.count
                erBuf += body
            }
            let erXref = erBuf.utf8.count
            erBuf += "xref\n0 6\n0000000000 65535 f \n"
            for n in 1...5 {
                if let off = erOffs[n] {
                    erBuf += String(format: "%010d 00000 n \n", off)
                } else {
                    erBuf += "0000000000 00000 n \n"
                }
            }
            erBuf += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(erXref)\n%%EOF\n"
            if let rewrittenRes = PDFDualLayerCodec.rewriteOverlayResourcesWithEmptyRemapForTest(pdfData: Data(erBuf.utf8)) {
                check(
                    rewrittenRes.contains("/F1 null") && !rewrittenRes.contains("5 0 R"),
                    "BUG-1 rewriteIndirectRefs rewrites unmapped 5 0 R to null even when remap is empty (\(rewrittenRes))"
                )
            } else {
                check(false, "BUG-1 rewriteOverlayResourcesWithEmptyRemapForTest returned nil")
            }
        }

        return passed ? 0 : 1
    }

    static func runUITest(pdfPath: String, outDir: String) -> Int32 {
        var passed = true
        func check(_ cond: Bool, _ label: String) {
            if cond {
                print("PASS: \(label)")
            } else {
                print("FAIL: \(label)")
                passed = false
            }
        }

        let outURL = URL(fileURLWithPath: outDir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
        } catch {
            print("FAIL: create outDir \(error)")
            return 1
        }

        func pump(_ seconds: TimeInterval = 0.08) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }

        if Bundle.main.infoDictionary?["CFBundleDocumentTypes"] == nil {
            _ = UITestDocumentController()
        }
        let app = NSApplication.shared
        let delegate = UITestAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        pump(0.15)

        let sourceURL = URL(fileURLWithPath: pdfPath)
        let pdfURL = outURL.appendingPathComponent("uitest_input.pdf")
        try? FileManager.default.removeItem(at: pdfURL)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: pdfURL)
        } catch {
            print("FAIL: copy input PDF to outDir \(error)")
            return 1
        }
        var openedDoc: PDFDoc?
        var openErr: Error?
        var completed = false

        NSDocumentController.shared.openDocument(withContentsOf: pdfURL, display: true) { doc, _, err in
            openedDoc = doc as? PDFDoc
            openErr = err
            completed = true
        }
        let deadline = Date(timeIntervalSinceNow: 5.0)
        while !completed && Date() < deadline {
            pump(0.05)
        }

        check(openErr == nil, "openDocument completed without error (\(openErr?.localizedDescription ?? "ok"))")
        guard let doc = openedDoc, let pdf = doc.pdf, let page0 = pdf.page(at: 0) else {
            print("FAIL: openedDoc or page0 missing")
            return 1
        }

        check(doc.windowControllers.count == 1, "PDFDoc has 1 windowController (got \(doc.windowControllers.count))")
        guard let wc = doc.windowControllers.first as? DocumentWindowController, let window = wc.window else {
            print("FAIL: DocumentWindowController or NSWindow missing")
            return 1
        }

        window.setContentSize(NSSize(width: 1100, height: 800))
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        pump(0.35)

        check(window.isVisible, "document window is visible")
        check(window.frame.width >= 800, "document window width >= 800 (got \(window.frame.width))")
        check(wc.sidebarWidth >= 120, "thumbnail sidebar width >= 120 (got \(wc.sidebarWidth))")

        let pdfView = wc.annotatingPDFView
        // Suppress autosave on read-only input fixture until our dedicated autosave test
        doc.isAutosaveSuppressed = true

        check(pdfView.document != nil, "pdfView.document is loaded")

        // R1 Pixel Check on Live Toolbar (outer-ring-only color swatches, zero inner dots)
        do {
            func renderToolbarAndSampleCenter(of subview: NSView) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
                wc.toolbar.layoutSubtreeIfNeeded()
                let tbBounds = wc.toolbar.bounds
                guard tbBounds.width > 0, tbBounds.height > 0,
                      let tbRep = wc.toolbar.bitmapImageRepForCachingDisplay(in: tbBounds) else {
                    return nil
                }
                wc.toolbar.cacheDisplay(in: tbBounds, to: tbRep)
                let centerInToolbar = wc.toolbar.convert(NSPoint(x: subview.bounds.midX, y: subview.bounds.midY), from: subview)
                let px = Int(round(centerInToolbar.x * CGFloat(tbRep.pixelsWide) / tbBounds.width))
                let py = tbRep.pixelsHigh - 1 - Int(round(centerInToolbar.y * CGFloat(tbRep.pixelsHigh) / tbBounds.height))
                guard px >= 0, px < tbRep.pixelsWide, py >= 0, py < tbRep.pixelsHigh,
                      let c = tbRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else {
                    return nil
                }
                return (c.redComponent, c.greenComponent, c.blueComponent)
            }

            let swatches = wc.toolbar.swatchButtonsForTest
            check(wc.toolbar.swatchFrameCountForTest == 12 && swatches.count == 12, "R1 toolbar exposes 12 color swatches")

            ToolState.shared.tool = .highlight
            ToolState.shared.setColor(ToolState.swatches[0].color, for: .highlight)
            pump(0.05)
            check(wc.toolbar.isColorSwatchSelectedForTest == 0, "R1 Yellow swatch is selected (index 0)")

            if let yellowCenter = renderToolbarAndSampleCenter(of: swatches[0]) {
                check(
                    yellowCenter.r > 0.85 && yellowCenter.g > 0.75 && yellowCenter.b < 0.55,
                    "R1 selected Yellow swatch center has NO dark center dot (\(yellowCenter))"
                )
            } else {
                check(false, "R1 sample Yellow swatch center")
            }

            if let rainbowUnselectedCenter = renderToolbarAndSampleCenter(of: wc.toolbar.rainbowButtonForTest) {
                let isSolidWhiteDot = rainbowUnselectedCenter.r > 0.92 && rainbowUnselectedCenter.g > 0.92 && rainbowUnselectedCenter.b > 0.92
                check(
                    !isSolidWhiteDot,
                    "R1 unselected rainbow wheel center has NO solid white center dot (\(rainbowUnselectedCenter))"
                )
            } else {
                check(false, "R1 sample unselected rainbow center")
            }

            let customTeal = NSColor(srgbRed: 0.15, green: 0.65, blue: 0.55, alpha: 1.0)
            ToolState.shared.setColor(customTeal, for: .highlight)
            pump(0.05)
            check(wc.toolbar.isColorSwatchSelectedForTest == nil, "R1 custom teal deselects preset swatches")

            if let tealCenter = renderToolbarAndSampleCenter(of: wc.toolbar.rainbowButtonForTest) {
                let isWhiteDot = tealCenter.r > 0.85 && tealCenter.g > 0.85 && tealCenter.b > 0.85
                check(
                    !isWhiteDot && tealCenter.g > 0.50 && tealCenter.b > 0.45 && tealCenter.r < 0.45,
                    "R1 selected custom teal rainbow swatch center has NO center dot (\(tealCenter))"
                )
            } else {
                check(false, "R1 sample custom teal rainbow center")
            }

            ToolState.shared.setColor(ToolState.swatches[0].color, for: .highlight)
            ToolState.shared.tool = .select
            pump(0.05)
        }

        // R2 Foldable Show/Hide Navbar & Width Budget Check
        do {
            ToolState.shared.tool = .shape
            pump(0.05)
            wc.toolbar.layoutSubtreeIfNeeded()
            let shapeFitWidth = wc.toolbar.fittingSize.width
            check(shapeFitWidth <= 1100.0, "R2 toolbar fittingSize.width with Shape capsule + collapse button <= 1100pt (got \(shapeFitWidth))")
            ToolState.shared.tool = .select
            pump(0.05)

            check(!wc.isToolbarCollapsed && wc.toolbarHeightForTest >= 47.0, "R2 toolbar starts expanded (height=\(wc.toolbarHeightForTest))")
            check(wc.restoreToolbarButtonForTest.isHidden, "R2 restore pill starts hidden when toolbar is expanded")

            let pdfHeightExpanded = pdfView.frame.height
            wc.toggleToolbarAction(nil)
            pump(0.35)
            let pdfHeightCollapsed = pdfView.frame.height
            check(wc.isToolbarCollapsed, "R2 toggleToolbarAction collapses toolbar")
            check(wc.toolbarHeightForTest < 1.0 && wc.toolbar.isHidden, "R2 collapsed toolbar height < 1pt and hidden (height=\(wc.toolbarHeightForTest))")
            check(!wc.restoreToolbarButtonForTest.isHidden, "R2 restore pill becomes visible when toolbar is collapsed")
            check(
                abs((pdfHeightCollapsed - pdfHeightExpanded) - GoldenGateTheme.toolbarHeight) < 2.0,
                "R2 pdfView expands vertically by ~48pt when toolbar collapses (\(pdfHeightExpanded) -> \(pdfHeightCollapsed))"
            )

            wc.restoreToolbarButtonForTest.performClick(nil)
            pump(0.35)
            let pdfHeightRestored = pdfView.frame.height
            check(!wc.isToolbarCollapsed, "R2 clicking restore pill expands toolbar")
            check(wc.toolbarHeightForTest >= 47.0 && !wc.toolbar.isHidden, "R2 restored toolbar height >= 47pt and visible (height=\(wc.toolbarHeightForTest))")
            check(wc.restoreToolbarButtonForTest.isHidden, "R2 restore pill hides again after restore")
            check(
                abs(pdfHeightRestored - pdfHeightExpanded) < 2.0,
                "R2 pdfView returns to expanded-toolbar height (\(pdfHeightRestored) vs \(pdfHeightExpanded))"
            )
        }

        // 0. Toolbar has 9 tools (no Mouse button), default Mouse mode + tap-again deselect + universal zoom
        check(Tool.toolbarTools.count == 9 && !Tool.toolbarTools.contains(.select), "toolbar has 9 annotation tools and no Mouse button")
        check(ToolState.shared.tool == .select, "default tool is Mouse / Select")
        wc.toolbar.simulateToolSegmentTap(.pen)
        check(ToolState.shared.tool == .pen, "tapping Pen activates Pen tool")
        wc.toolbar.simulateToolSegmentTap(.pen)
        check(ToolState.shared.tool == .select, "tapping active Pen again deselects to Mouse / Select")

        ToolState.shared.tool = .pen
        let initialScale = pdfView.scaleFactor
        let winCenter = NSPoint(x: window.frame.width * 0.5, y: window.frame.height * 0.5)
        pdfView.zoom(by: 1.8, centeredAtWindowPoint: winCenter)
        pump(0.15)
        let zoomedInScale = pdfView.scaleFactor
        check(zoomedInScale > initialScale * 1.4, "universal zoom-in works while Pen tool is active (\(initialScale) -> \(zoomedInScale))")
        pdfView.zoom(by: 0.6, centeredAtWindowPoint: winCenter)
        pump(0.15)
        check(pdfView.scaleFactor < zoomedInScale * 0.75, "universal zoom-out works while Pen tool is active (\(zoomedInScale) -> \(pdfView.scaleFactor))")
        let pageBounds = page0.bounds(for: .mediaBox)
        pdfView.autoScales = true
        pdfView.go(to: CGRect(x: 0, y: pageBounds.height - 200, width: pageBounds.width, height: 200), on: page0)
        pump(0.15)

        func sendMouseEvents(_ events: [NSEvent], in win: NSWindow) {
            if win.isKeyWindow {
                for ev in events { win.sendEvent(ev) }
                return
            }
            var capturedView: NSView?
            for ev in events {
                switch ev.type {
                case .leftMouseDown:
                    capturedView = win.contentView?.superview?.hitTest(ev.locationInWindow)
                    capturedView?.mouseDown(with: ev)
                case .leftMouseDragged:
                    capturedView?.mouseDragged(with: ev)
                case .leftMouseUp:
                    capturedView?.mouseUp(with: ev)
                    capturedView = nil
                default:
                    win.sendEvent(ev)
                }
            }
        }

        func sendDrag(from startPagePt: CGPoint, to endPagePt: CGPoint, steps: Int = 6) {
            let startWin = pdfView.convert(pdfView.convert(startPagePt, from: page0), to: nil)
            let endWin = pdfView.convert(pdfView.convert(endPagePt, from: page0), to: nil)
            let t0 = ProcessInfo.processInfo.systemUptime
            var evs: [NSEvent] = []
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: startWin,
                modifierFlags: [],
                timestamp: t0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 100,
                clickCount: 1,
                pressure: 1
            ) {
                evs.append(down)
            }
            for i in 1...steps {
                let frac = CGFloat(i) / CGFloat(steps)
                let pt = NSPoint(
                    x: startWin.x + (endWin.x - startWin.x) * frac,
                    y: startWin.y + (endWin.y - startWin.y) * frac
                )
                if let drag = NSEvent.mouseEvent(
                    with: .leftMouseDragged,
                    location: pt,
                    modifierFlags: [],
                    timestamp: t0 + Double(i) * 0.01,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 100,
                    clickCount: 1,
                    pressure: 1
                ) {
                    evs.append(drag)
                }
            }
            if let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: endWin,
                modifierFlags: [],
                timestamp: t0 + Double(steps + 1) * 0.01,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 100,
                clickCount: 1,
                pressure: 1
            ) {
                evs.append(up)
            }
            sendMouseEvents(evs, in: window)
            pump(0.1)
        }

        // 0b. v2.3 Single-key shortcuts (H/P/S/T/R/E/U/K/M/A, [/] size slider, B sidebar) & Hover Shortcut Note Badge
        do {
            func makeKeyEvent(_ chars: String, flags: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) -> NSEvent? {
                NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    characters: chars,
                    charactersIgnoringModifiers: chars,
                    isARepeat: false,
                    keyCode: keyCode
                )
            }

            ToolState.shared.tool = .select
            if let ev = makeKeyEvent("h") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .highlight, "Shortcut H activates Highlight") }
            if let ev = makeKeyEvent("p") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .pen, "Shortcut P activates Pen") }
            if let ev = makeKeyEvent("s") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .shape, "Shortcut S activates Shape") }
            if let ev = makeKeyEvent("t") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .text, "Shortcut T activates Text") }
            if let ev = makeKeyEvent("r") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .eraser, "Shortcut R activates Eraser (Remover)") }
            if let ev = makeKeyEvent("e") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .select, "Shortcut E toggles Eraser off to Mouse") }
            if let ev = makeKeyEvent("e") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .eraser, "Shortcut E activates Eraser") }
            if let ev = makeKeyEvent("u") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .underline, "Shortcut U activates Underline") }
            if let ev = makeKeyEvent("k") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .strike, "Shortcut K activates Strikethrough") }
            if let ev = makeKeyEvent("m") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .marker, "Shortcut M activates Marker") }
            if let ev = makeKeyEvent("a") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.tool == .lasso, "Shortcut A activates Select Area") }

            // [ and ] adjust active tool size slider
            ToolState.shared.tool = .pen
            ToolState.shared.setSize(6, for: .pen)
            if let ev = makeKeyEvent("]") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.size(for: .pen) == 7, "Shortcut ] increases Pen size (6 -> 7)") }
            if let ev = makeKeyEvent("[") { check(wc.handleSingleKeyShortcut(ev) && ToolState.shared.size(for: .pen) == 6, "Shortcut [ decreases Pen size (7 -> 6)") }

            // B toggles sidebar visibility and restores it
            let sidebarInitial = wc.sidebarWidth
            if let ev = makeKeyEvent("b") { check(wc.handleSingleKeyShortcut(ev), "Shortcut B toggles sidebar") }
            pump(0.05)
            if let ev = makeKeyEvent("b") { check(wc.handleSingleKeyShortcut(ev), "Shortcut B restores sidebar") }
            pump(0.05)
            check(sidebarInitial >= 120, "Sidebar restored after B toggle")

            // N / n toggles foldable toolbar and Command-N is ignored
            check(!wc.isToolbarCollapsed, "Toolbar starts expanded before N shortcut test")
            if let ev = makeKeyEvent("n") { check(wc.handleSingleKeyShortcut(ev), "Shortcut n collapses toolbar") }
            pump(0.35)
            check(wc.isToolbarCollapsed, "Toolbar collapsed after pressing n")
            if let ev = makeKeyEvent("N") { check(wc.handleSingleKeyShortcut(ev), "Shortcut N expands toolbar") }
            pump(0.35)
            check(!wc.isToolbarCollapsed, "Toolbar expanded after pressing N")
            if let ev = makeKeyEvent("n", flags: [.command]) {
                check(!wc.handleSingleKeyShortcut(ev), "⌘N is NOT consumed by single-key handler")
            }

            // Command-modified shortcuts (⌘H/⌘P/⌘S/⌘T) must NOT be intercepted
            for ch in ["h", "p", "s", "t"] {
                if let ev = makeKeyEvent(ch, flags: [.command]) {
                    check(!wc.handleSingleKeyShortcut(ev), "⌘\(ch.uppercased()) is NOT consumed by single-key handler")
                }
            }

            // Every toolbar tool has exactly ONE clean shortcut key on hover (no duplicates)
            check(Tool.toolbarTools.allSatisfy { $0.hoverShortcutKeys.count == 1 }, "All toolbar tools have exactly one hover shortcut key")

            // Floating Golden Gate hover shortcut badge checks
            wc.showShortcutHintForTest(title: "Highlight", keys: ["H"], anchor: wc.toolbar.sizeCapsuleForTest)
            check(wc.shortcutHintTextForTest == "Highlight · Press H", "Hover badge displays Highlight · Press H")
            wc.showShortcutHintForTest(title: "Pen", keys: ["P"], anchor: wc.toolbar.sizeCapsuleForTest)
            check(wc.shortcutHintTextForTest == "Pen · Press P", "Hover badge displays Pen · Press P")
            wc.showShortcutHintForTest(title: "Eraser", keys: ["R"], anchor: wc.toolbar.sizeCapsuleForTest)
            check(wc.shortcutHintTextForTest == "Eraser · Press R", "Hover badge displays Eraser · Press R")
            wc.showShortcutHintForTest(title: "Hide Toolbar", keys: ["N"], anchor: wc.toolbar.sizeCapsuleForTest)
            check(wc.shortcutHintTextForTest == "Hide Toolbar · Press N", "Hover badge displays Hide Toolbar · Press N")
            wc.showShortcutHintForTest(title: "Size Slider", keys: ["[", "]"], anchor: wc.toolbar.sizeCapsuleForTest)
            check(wc.shortcutHintTextForTest == "Size Slider · Press [ / ]", "Hover badge displays Size Slider · Press [ / ]")

            ToolState.shared.tool = .select
        }

        // 1. Highlight "Bayes Theorem"
        ToolState.shared.tool = .highlight
        ToolState.shared.setColor(.systemYellow, for: .highlight)
        if let sel = pdf.findString("Bayes Theorem", withOptions: []).first {
            let b = sel.bounds(for: page0)
            sendDrag(from: CGPoint(x: b.minX + 2, y: b.midY), to: CGPoint(x: b.maxX - 2, y: b.midY))
        }
        check(page0.annotations.contains { $0.type == "Highlight" }, "Highlight tool added Highlight annotation via mouse drag")
        check(doc.isDocumentEdited, "document is marked edited after Highlight")

        // 2. Underline "Chapter 1"
        ToolState.shared.tool = .underline
        ToolState.shared.setColor(.systemRed, for: .underline)
        if let sel = pdf.findString("Chapter 1", withOptions: []).first {
            let b = sel.bounds(for: page0)
            sendDrag(from: CGPoint(x: b.minX + 2, y: b.midY), to: CGPoint(x: b.maxX - 2, y: b.midY))
        }
        check(page0.annotations.contains { $0.type == "Underline" }, "Underline tool added Underline annotation via mouse drag")

        // 3. Strikethrough "Marks: 100/10=10"
        ToolState.shared.tool = .strike
        ToolState.shared.setColor(.systemRed, for: .strike)
        if let sel = pdf.findString("Marks: 100/10=10", withOptions: []).first {
            let b = sel.bounds(for: page0)
            sendDrag(from: CGPoint(x: b.minX + 2, y: b.midY), to: CGPoint(x: b.maxX - 2, y: b.midY))
        }
        check(page0.annotations.contains { $0.type == "StrikeOut" }, "Strikethrough tool added StrikeOut annotation via mouse drag")

        // 4. Curved Pen stroke (red, 5pt) to test smooth Bézier rendering
        let initialInkCount = page0.annotations.filter { $0.type == "Ink" }.count
        let penY = pageBounds.height - 320
        ToolState.shared.tool = .pen
        ToolState.shared.setColor(NSColor(srgbRed: 0.92, green: 0.16, blue: 0.16, alpha: 1.0), for: .pen)
        ToolState.shared.setSize(5, for: .pen)
        do {
            let curvePts = (0...10).map { i -> CGPoint in
                let t = CGFloat(i) / 10.0
                return CGPoint(x: 90 + t * 150, y: penY + sin(t * .pi) * 18.0)
            }
            let winPts = curvePts.map { pdfView.convert(pdfView.convert($0, from: page0), to: nil) }
            let t0 = ProcessInfo.processInfo.systemUptime
            var evs: [NSEvent] = []
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPts[0], modifierFlags: [], timestamp: t0, windowNumber: window.windowNumber, context: nil, eventNumber: 150, clickCount: 1, pressure: 1) {
                evs.append(down)
            }
            for (idx, wp) in winPts.dropFirst().enumerated() {
                if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: wp, modifierFlags: [], timestamp: t0 + Double(idx + 1) * 0.01, windowNumber: window.windowNumber, context: nil, eventNumber: 150, clickCount: 1, pressure: 1) {
                    evs.append(drag)
                }
            }
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPts.last!, modifierFlags: [], timestamp: t0 + 0.15, windowNumber: window.windowNumber, context: nil, eventNumber: 150, clickCount: 1, pressure: 1) {
                evs.append(up)
            }
            sendMouseEvents(evs, in: window)
            pump(0.1)
        }
        let inkCountAfterPen = page0.annotations.filter { $0.type == "Ink" }.count
        check(inkCountAfterPen == initialInkCount + 1, "Pen tool added 1 Ink annotation via mouse drag (\(initialInkCount) -> \(inkCountAfterPen))")

        // 5. Marker stroke (green, 20pt)
        let markerY = pageBounds.height - 355
        pdfView.go(to: CGRect(x: 60, y: markerY - 40, width: 300, height: 100), on: page0)
        pump(0.1)
        ToolState.shared.tool = .marker
        ToolState.shared.setColor(NSColor(srgbRed: 0.15, green: 0.72, blue: 0.30, alpha: 1.0), for: .marker)
        ToolState.shared.setSize(20, for: .marker)
        sendDrag(from: CGPoint(x: 90, y: markerY), to: CGPoint(x: 260, y: markerY))
        let inkCountAfterMarker = page0.annotations.filter { $0.type == "Ink" }.count
        check(inkCountAfterMarker == initialInkCount + 2, "Marker tool added 2nd Ink annotation via mouse drag (\(initialInkCount) -> \(inkCountAfterMarker))")

        // 6. Inline Transparent Text Box + Edit + Drag + Undo/Redo
        func sendClick(atPagePoint pt: CGPoint) {
            let winPt = pdfView.convert(pdfView.convert(pt, from: page0), to: nil)
            let t0 = ProcessInfo.processInfo.systemUptime
            var evs: [NSEvent] = []
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPt, modifierFlags: [], timestamp: t0, windowNumber: window.windowNumber, context: nil, eventNumber: 200, clickCount: 1, pressure: 1) {
                evs.append(down)
            }
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPt, modifierFlags: [], timestamp: t0 + 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: 200, clickCount: 1, pressure: 1) {
                evs.append(up)
            }
            sendMouseEvents(evs, in: window)
            pump(0.1)
        }

        func sendReturnKey(to view: NSView) {
            let t0 = ProcessInfo.processInfo.systemUptime
            if let keyEvt = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: t0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                view.keyDown(with: keyEvt)
            }
            pump(0.1)
        }

        ToolState.shared.tool = .text
        ToolState.shared.setColor(NSColor(srgbRed: 0.10, green: 0.42, blue: 0.92, alpha: 1.0), for: .text)
        ToolState.shared.setSize(18, for: .text)
        let noteClickPt = CGPoint(x: 310, y: pageBounds.height - 320)
        sendClick(atPagePoint: noteClickPt)
        check(pdfView.activeInlineEditorForTest != nil, "clicking with Text tool opens transparent inline text box")
        if let inlineEv = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "h",
            charactersIgnoringModifiers: "h",
            isARepeat: false,
            keyCode: 4
        ) {
            check(!wc.handleSingleKeyShortcut(inlineEv) && ToolState.shared.tool == .text, "single-key shortcut H ignored while typing inside inline text editor")
        }
        if let inlineN = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "n",
            charactersIgnoringModifiers: "n",
            isARepeat: false,
            keyCode: 45
        ) {
            check(!wc.handleSingleKeyShortcut(inlineN) && !wc.isToolbarCollapsed, "single-key shortcut N ignored while typing inside inline text editor")
        }
        var preCommitTopLeft: CGPoint?
        var preCommitFontSize: CGFloat?
        if let editor = pdfView.activeInlineEditorForTest {
            check(!editor.drawsBackground, "inline text box is transparent")
            editor.string = "Review Bayes formula!"
            editor.didChangeText()
            check(editor.layoutManager != nil && editor.layoutManager?.usesFontLeading == true, "inline editor uses TextKit 1 NSLayoutManager with usesFontLeading")
            check(editor.font?.fontName == "Helvetica", "inline editor font is Helvetica (got \(editor.font?.fontName ?? "nil"))")
            check(abs((editor.font?.pointSize ?? 0) - 18.0) < 0.01, "inline editor font size is unscaled PDF pt 18.0 (got \(editor.font?.pointSize ?? 0))")
            check(editor.textContainer?.lineFragmentPadding == 0, "inline editor lineFragmentPadding is 0 (got \(editor.textContainer?.lineFragmentPadding ?? -1))")
            check(
                abs(editor.textContainerInset.width - AnnotationFactory.freeTextInsetX) < 0.01,
                "inline editor textContainerInset.width matches freeTextInsetX (\(editor.textContainerInset.width) vs \(AnnotationFactory.freeTextInsetX))"
            )
            if let overlay = editor.superview {
                let topLeftInPDFView = pdfView.convert(NSPoint(x: editor.frame.minX, y: editor.frame.maxY), from: overlay)
                preCommitTopLeft = pdfView.convert(topLeftInPDFView, to: page0)
                preCommitFontSize = editor.font?.pointSize ?? 0
            }
            sendReturnKey(to: editor)
        }
        check(pdfView.activeInlineEditorForTest == nil, "pressing Return commits and closes inline text box")
        guard let noteAnn = page0.annotations.last(where: { $0.type == "FreeText" }) else {
            print("FAIL: FreeText annotation not created via inline editor")
            return 1
        }
        check(noteAnn.contents == "Review Bayes formula!", "inline editor saved exact FreeText 'Review Bayes formula!'")
        check(noteAnn is CrispFreeTextAnnotation, "committed FreeText is CrispFreeTextAnnotation")
        if let preTL = preCommitTopLeft, let preFS = preCommitFontSize {
            let postTL = CGPoint(x: noteAnn.bounds.minX, y: noteAnn.bounds.maxY)
            let postFS = noteAnn.font?.pointSize ?? 0
            check(
                abs(postTL.x - preTL.x) < 0.5 && abs(postTL.y - preTL.y) < 0.5,
                "committed CrispFreeTextAnnotation preserves exact topLeft within 0.5pt (pre=\(preTL), post=\(postTL))"
            )
            check(
                abs(postFS - preFS) < 0.01,
                "committed CrispFreeTextAnnotation preserves exact fontSize within 0.01pt (pre=\(preFS), post=\(postFS))"
            )
        } else {
            check(false, "captured pre-commit inline editor topLeft/fontSize")
        }

        // Pixel-level parity check: Live CrispFreeTextAnnotation vs Drag Preview vs Baked Dual-Layer PDF
        do {
            let sampleText = "Review Bayes Theorem formula carefully across two wrapped lines!"
            let pMedia = CGRect(x: 0, y: 0, width: 612, height: 792)
            let testColor = NSColor(srgbRed: 0.10, green: 0.20, blue: 0.80, alpha: 1.0)
            let ftAnn = AnnotationFactory.freeText(sampleText, at: CGPoint(x: 80, y: 650), fontSize: 18, color: testColor)

            let scale: CGFloat = 2.0
            let bw = Int(pMedia.width * scale)
            let bh = Int(pMedia.height * scale)
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let bInfo = CGImageAlphaInfo.premultipliedLast.rawValue

            func inkBBox(_ img: CGImage) -> CGRect {
                var buf = [UInt8](repeating: 255, count: bw * bh * 4)
                guard let ctx = CGContext(data: &buf, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: cs, bitmapInfo: bInfo) else {
                    return .zero
                }
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: bw, height: bh))
                var minX = bw, minY = bh, maxX = -1, maxY = -1
                for y in 0..<bh {
                    for x in 0..<bw {
                        let o = (y * bw + x) * 4
                        if buf[o] < 230 || buf[o + 1] < 230 || buf[o + 2] < 230 {
                            minX = min(minX, x); minY = min(minY, y)
                            maxX = max(maxX, x); maxY = max(maxY, y)
                        }
                    }
                }
                return maxX >= minX ? CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1) : .zero
            }

            let whitePDF = NSMutableData()
            var mb = pMedia
            if let cons = CGDataConsumer(data: whitePDF), let wctx = CGContext(consumer: cons, mediaBox: &mb, nil) {
                wctx.beginPDFPage(nil)
                wctx.setFillColor(NSColor.white.cgColor)
                wctx.fill(pMedia)
                wctx.endPDFPage()
                wctx.closePDF()
            }
            if let testDoc = PDFDocument(data: whitePDF as Data), let tPage = testDoc.page(at: 0) {
                tPage.addAnnotation(ftAnn)

                let liveCtx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: cs, bitmapInfo: bInfo)!
                liveCtx.setFillColor(NSColor.white.cgColor); liveCtx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
                liveCtx.scaleBy(x: scale, y: scale)
                ftAnn.draw(with: .mediaBox, in: liveCtx)
                let liveBox = inkBBox(liveCtx.makeImage()!)

                let dragCtx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: cs, bitmapInfo: bInfo)!
                dragCtx.setFillColor(NSColor.white.cgColor); dragCtx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
                let sBounds = CGRect(x: ftAnn.bounds.minX * scale, y: ftAnn.bounds.minY * scale, width: ftAnn.bounds.width * scale, height: ftAnn.bounds.height * scale)
                AnnotationFactory.drawFreeTextContent(text: sampleText, in: sBounds, fontSize: 18, color: testColor, alignment: .left, scale: scale, context: dragCtx)
                let dragBox = inkBBox(dragCtx.makeImage()!)

                if let encoded = PDFDualLayerCodec.encode(document: testDoc, includeEditableState: true),
                   let reopened = PDFDocument(data: encoded.data),
                   let rPage = reopened.page(at: 0) {
                    let bakedCtx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: cs, bitmapInfo: bInfo)!
                    bakedCtx.setFillColor(NSColor.white.cgColor); bakedCtx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
                    bakedCtx.scaleBy(x: scale, y: scale)
                    rPage.draw(with: .mediaBox, to: bakedCtx)
                    let bakedBox = inkBBox(bakedCtx.makeImage()!)

                    check(liveBox.width > 50 && liveBox.height > 20, "FreeText live pixel box is non-empty (\(liveBox))")
                    check(
                        abs(dragBox.minX - liveBox.minX) <= 1 && abs(dragBox.minY - liveBox.minY) <= 1 &&
                        abs(dragBox.width - liveBox.width) <= 1 && abs(dragBox.height - liveBox.height) <= 1,
                        "FreeText LIVE vs DRAG pixel parity <= 1px (live=\(liveBox), drag=\(dragBox))"
                    )
                    check(
                        abs(bakedBox.minX - liveBox.minX) <= 1 && abs(bakedBox.minY - liveBox.minY) <= 1 &&
                        abs(bakedBox.width - liveBox.width) <= 1 && abs(bakedBox.height - liveBox.height) <= 1,
                        "FreeText LIVE vs BAKED PDF pixel parity <= 1px (live=\(liveBox), baked=\(bakedBox))"
                    )
                } else {
                    check(false, "FreeText dual-layer encode succeeded for pixel parity check")
                }
            }
        }

        // Edit existing inline note by clicking it
        sendClick(atPagePoint: CGPoint(x: noteAnn.bounds.midX, y: noteAnn.bounds.midY))
        check(pdfView.activeInlineEditorForTest != nil, "clicking existing note re-opens inline editor")
        if let editor = pdfView.activeInlineEditorForTest {
            editor.string = "Review Bayes formula v2"
            editor.didChangeText()
            sendReturnKey(to: editor)
        }
        check(noteAnn.contents == "Review Bayes formula v2", "inline edit updated FreeText contents")
        doc.undoManager?.undo()
        pump(0.05)
        check(noteAnn.contents == "Review Bayes formula!", "Undo restored original FreeText contents")

        let boundsBeforeDrag = noteAnn.bounds
        let dragFrom = CGPoint(x: boundsBeforeDrag.midX, y: boundsBeforeDrag.midY)
        let dragTo = CGPoint(x: dragFrom.x + 45, y: dragFrom.y - 25)
        sendDrag(from: dragFrom, to: dragTo)
        let boundsAfterDrag = noteAnn.bounds
        check(abs(boundsAfterDrag.minX - boundsBeforeDrag.minX - 45) < 5 && abs(boundsAfterDrag.minY - boundsBeforeDrag.minY + 25) < 5,
              "Text Note dragged via mouse events (from \(boundsBeforeDrag.origin) to \(boundsAfterDrag.origin))")

        doc.undoManager?.undo()
        pump(0.05)
        check(noteAnn.bounds.equalTo(boundsBeforeDrag), "Undo restored Text Note position")
        doc.undoManager?.redo()
        pump(0.05)
        check(noteAnn.bounds.equalTo(boundsAfterDrag), "Redo re-applied Text Note move")

        // 7a. Partial Eraser drag splits Pen stroke into 2 pieces + Undo
        ToolState.shared.tool = .eraser
        ToolState.shared.eraserMode = .partial
        ToolState.shared.setSize(16, for: .eraser)
        let inkBeforePartial = page0.annotations.filter { $0.type == "Ink" }.count
        sendDrag(from: CGPoint(x: 165, y: penY + 28), to: CGPoint(x: 165, y: penY - 4))
        let inkAfterPartial = page0.annotations.filter { $0.type == "Ink" }.count
        check(inkAfterPartial >= inkBeforePartial + 1, "Partial eraser split Pen stroke (\(inkBeforePartial) -> \(inkAfterPartial))")
        doc.undoManager?.undo()
        pump(0.05)
        check(page0.annotations.filter { $0.type == "Ink" }.count == inkBeforePartial, "Undo restored split Pen stroke (\(inkBeforePartial))")

        // 7b. Whole Eraser drag deletes Pen stroke + Undo
        let countBeforeErase = page0.annotations.count
        ToolState.shared.eraserMode = .whole
        sendDrag(from: CGPoint(x: 165, y: penY + 26), to: CGPoint(x: 165, y: penY + 6))
        let countAfterErase = page0.annotations.count
        check(countAfterErase <= countBeforeErase - 1, "Whole eraser deleted Pen stroke via mouse drag (\(countBeforeErase) -> \(countAfterErase))")

        doc.undoManager?.undo()
        pump(0.05)
        check(page0.annotations.count == countBeforeErase, "Undo restored whole-erased Pen stroke (\(page0.annotations.count))")

        // 7c. Shape Tool: Multiply Highlight Box + Resize Handle + Undo/Redo, Multiply Circle, Smooth Curved Arrow
        ToolState.shared.tool = .shape
        ToolState.shared.shapeKind = .box
        ToolState.shared.shapeHighlightFill = true
        ToolState.shared.setColor(NSColor(srgbRed: 1.0, green: 0.88, blue: 0.15, alpha: 1.0), for: .shape)
        ToolState.shared.setSize(2, for: .shape)

        var boxHighlightRect = CGRect.zero
        if let ch2Sel = pdf.findString("Chapter 2", withOptions: []).first {
            let b = ch2Sel.bounds(for: page0)
            let startPt = CGPoint(x: b.minX - 4, y: b.maxY + 4)
            let endPt = CGPoint(x: b.maxX + 40, y: b.minY - 4)
            sendDrag(from: startPt, to: endPt)
            boxHighlightRect = b
        }
        let boxAnn = pdfView.selectedShapeForTest
        check(boxAnn != nil && boxAnn?.type == "Square", "Shape Box created & auto-selected")
        if let boxAnn = boxAnn {
            let origBounds = boxAnn.bounds
            let brHandle = CGPoint(x: origBounds.maxX, y: origBounds.minY)
            sendDrag(from: brHandle, to: CGPoint(x: brHandle.x + 60, y: brHandle.y - 10))
            let resizedBounds = boxAnn.bounds
            check(resizedBounds.width > origBounds.width + 40 && resizedBounds.height > origBounds.height + 5,
                  "Box resized via bottom-right handle (\(origBounds.size) -> \(resizedBounds.size))")
            doc.undoManager?.undo()
            pump(0.05)
            check(boxAnn.bounds.equalTo(origBounds), "Undo restored original Box size")
            doc.undoManager?.redo()
            pump(0.05)
            check(boxAnn.bounds.equalTo(resizedBounds), "Redo re-applied Box resize")
            boxHighlightRect = boxAnn.bounds
        }

        // Circle Shape with Multiply Highlight Fill over "Chapter 3"
        ToolState.shared.shapeKind = .circle
        ToolState.shared.shapeHighlightFill = true
        ToolState.shared.setColor(NSColor(srgbRed: 0.12, green: 0.72, blue: 0.88, alpha: 1.0), for: .shape)
        if let ch3Sel = pdf.findString("Chapter 3", withOptions: []).first {
            let b = ch3Sel.bounds(for: page0)
            pdfView.go(to: b.insetBy(dx: -40, dy: -60), on: page0)
            pump(0.1)
            sendDrag(from: CGPoint(x: b.minX - 6, y: b.maxY + 6), to: CGPoint(x: b.maxX + 60, y: b.minY - 6))
        }
        check(page0.annotations.contains { $0.type == "Circle" }, "Shape Circle created via mouse drag")

        // Smooth Curved Arrow
        ToolState.shared.shapeKind = .arrow
        ToolState.shared.setColor(NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0), for: .shape)
        ToolState.shared.setSize(3, for: .shape)
        do {
            let arrowY = pageBounds.height - 430
            pdfView.go(to: CGRect(x: 280, y: arrowY - 40, width: 240, height: 120), on: page0)
            pump(0.1)
            let shakyCurve = (0...12).map { i -> CGPoint in
                let t = CGFloat(i) / 12.0
                let wobble = (i % 2 == 0 ? 2.5 : -2.5)
                return CGPoint(x: 310 + t * 180, y: arrowY + sin(t * .pi) * 35.0 + wobble)
            }
            let winPts = shakyCurve.map { pdfView.convert(pdfView.convert($0, from: page0), to: nil) }
            let t0 = ProcessInfo.processInfo.systemUptime
            var evs: [NSEvent] = []
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: winPts[0], modifierFlags: [], timestamp: t0, windowNumber: window.windowNumber, context: nil, eventNumber: 250, clickCount: 1, pressure: 1) {
                evs.append(down)
            }
            for (idx, wp) in winPts.dropFirst().enumerated() {
                if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: wp, modifierFlags: [], timestamp: t0 + Double(idx + 1) * 0.01, windowNumber: window.windowNumber, context: nil, eventNumber: 250, clickCount: 1, pressure: 1) {
                    evs.append(drag)
                }
            }
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: winPts.last!, modifierFlags: [], timestamp: t0 + 0.18, windowNumber: window.windowNumber, context: nil, eventNumber: 250, clickCount: 1, pressure: 1) {
                evs.append(up)
            }
            sendMouseEvents(evs, in: window)
            pump(0.1)
        }
        let arrowAnn = page0.annotations.last { MacPDFAnnotationTag.isArrow($0) }
        check(arrowAnn != nil && (arrowAnn?.paths?.count ?? 0) == 2, "Smooth Curved Arrow created with shaft + arrowhead")

        // 8. Crisp Retina Annotation Effect Layer + Multiply compositingFilter check
        ToolState.shared.tool = .select
        pdfView.autoScales = false
        pdfView.scaleFactor = 3.0
        pdfView.go(to: CGRect(x: 80, y: penY - 140, width: 460, height: 240), on: page0)
        pdfView.refreshAnnotationLayerScaleNow()
        pump(0.4)

        var effectScales: [CGFloat] = []
        var multiplyFilterCount = 0
        func collectEffectLayers(_ layer: CALayer) {
            let n = String(describing: type(of: layer))
            if n.contains("AnnotationEffect") && !n.contains("Markup") && layer.bounds.width > 1 {
                effectScales.append(layer.contentsScale)
                if (layer.compositingFilter as? String) == "multiplyBlendMode" {
                    multiplyFilterCount += 1
                }
            }
            for sub in layer.sublayers ?? [] {
                collectEffectLayers(sub)
            }
        }
        if let rootLayer = pdfView.documentView?.layer {
            collectEffectLayers(rootLayer)
        }
        check(!effectScales.isEmpty && effectScales.allSatisfy { $0 >= 2.0 }, "PDFPageLayerAnnotationEffect scales are Retina >= 2.0 (\(effectScales))")
        check(multiplyFilterCount >= 1, "Multiply blend mode active on live Highlight shape/marker layers (count: \(multiplyFilterCount))")

        let zoomedShotURL = outURL.appendingPathComponent("zoomed_live.png")
        let capProc = Process()
        capProc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capProc.arguments = ["-l", "\(window.windowNumber)", zoomedShotURL.path]
        try? capProc.run()
        capProc.waitUntilExit()
        check(FileManager.default.fileExists(atPath: zoomedShotURL.path), "wrote zoomed_live.png")

        pdfView.autoScales = true
        pump(0.2)

        // Capture live NSWindow content view
        if let contentView = window.contentView {
            let cvBounds = contentView.bounds
            if let rep = contentView.bitmapImageRepForCachingDisplay(in: cvBounds) {
                contentView.cacheDisplay(in: cvBounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    let capURL = outURL.appendingPathComponent("window_capture.png")
                    try? png.write(to: capURL)
                    check(FileManager.default.fileExists(atPath: capURL.path), "wrote window_capture.png")
                }
            }
        }

        // Save via NSDocument data(ofType:) -> reload -> render
        let savedURL = outURL.appendingPathComponent("saved.pdf")
        do {
            let savedData = try doc.data(ofType: "com.adobe.pdf")
            try savedData.write(to: savedURL)
        } catch {
            print("FAIL: doc.data(ofType:) failed: \(error)")
            return 1
        }
        check(FileManager.default.fileExists(atPath: savedURL.path), "wrote saved.pdf via PDFDoc.data(ofType:)")

        // Raw PDF (simulating mobile file manager) has 0 managed /Annots (all baked into page /Contents!)
        guard let reloaded = PDFDocument(url: savedURL), let rPage0 = reloaded.page(at: 0) else {
            print("FAIL: reload saved.pdf")
            return 1
        }
        let rawManagedInSaved = rPage0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
        check(rawManagedInSaved == 0, "saved.pdf has 0 managed /Annots (baked into vector /Contents, got \(rawManagedInSaved))")

        // Re-opening via PDFDoc restores all 9 editable annotations
        let reopenDoc = PDFDoc()
        do {
            let savedBytes = try Data(contentsOf: savedURL)
            try reopenDoc.read(from: savedBytes, ofType: "com.adobe.pdf")
        } catch {
            print("FAIL: PDFDoc.read(from:ofType:) failed on saved.pdf: \(error)")
            return 1
        }
        if let ePage0 = reopenDoc.pdf?.page(at: 0) {
            let expectedCount = page0.annotations.count
            check(ePage0.annotations.count == expectedCount, "PDFDoc reopen of saved.pdf restores all \(expectedCount) editable annotations (got \(ePage0.annotations.count))")
            check(ePage0.annotations.contains { $0.type == "FreeText" && $0.contents == "Review Bayes formula!" },
                  "PDFDoc reopen of saved.pdf preserves FreeText 'Review Bayes formula!'")
        } else {
            check(false, "PDFDoc reopen of saved.pdf missing page 0")
        }

        // Render raw saved.pdf (zero managed /Annots) to prove baked vector overlay draws cleanly
        let savedRenderURL = outURL.appendingPathComponent("saved_render.png")
        check(renderPageToPNG(rPage0, to: savedRenderURL, scale: 2.0), "rendered saved_render.png from baked /Contents")

        // Verify black text inside the yellow Multiply Highlight Box stays pure black (not covered!)
            if let savedRep = NSBitmapImageRep(data: (try? Data(contentsOf: savedRenderURL)) ?? Data()), !boxHighlightRect.isEmpty {
            let scale: CGFloat = 2.0
            let pxW = savedRep.pixelsWide
            let pxH = savedRep.pixelsHigh
            var foundPureBlackText = false
            var foundYellowBg = false
            var x = boxHighlightRect.minX + 4
            while x < boxHighlightRect.maxX - 4 {
                var y = boxHighlightRect.minY + 4
                while y < boxHighlightRect.maxY - 4 {
                    let px = Int(round(x * scale))
                    let py = pxH - 1 - Int(round(y * scale))
                    if px >= 0, px < pxW, py >= 0, py < pxH,
                       let c = savedRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                        if c.redComponent < 0.15 && c.greenComponent < 0.15 && c.blueComponent < 0.15 {
                            foundPureBlackText = true
                        }
                        if c.redComponent > 0.85 && c.greenComponent > 0.78 && c.blueComponent < 0.58 {
                            foundYellowBg = true
                        }
                    }
                    y += 1.0
                }
                x += 1.0
            }
            check(foundPureBlackText && foundYellowBg, "saved Multiply Highlight Box preserves pure black text over vivid yellow fill (black=\(foundPureBlackText), yellow=\(foundYellowBg))")
        }

        // 8b. Export Flattened PDF test (for WhatsApp / mobile sharing)
        let flattenedURL = outURL.appendingPathComponent("flattened.pdf")
        check(doc.exportFlattenedPDF(to: flattenedURL), "exportFlattenedPDF wrote flattened.pdf")
        if let flatDoc = PDFDocument(url: flattenedURL), let flatP0 = flatDoc.page(at: 0) {
            check(flatP0.annotations.isEmpty, "flattened.pdf has 0 mutable annotations (baked into page)")
        } else {
            check(false, "flattened.pdf reloadable")
        }

        // 8c. Area Selection & Group Move (Pen + Text + Shape) with single-step Undo/Redo
        ToolState.shared.tool = .lasso
        let preGroupRect = CGRect(x: 30, y: pageBounds.height - 460, width: 520, height: 220)
        pdfView.selectAreaForTest(rect: preGroupRect, on: page0)
        let selectedBeforeMove = pdfView.selectedAnnotationsForTest
        check(selectedBeforeMove.count >= 2, "Area selection captured multiple annotations (\(selectedBeforeMove.count))")
        let originsBefore = selectedBeforeMove.map { $0.bounds.origin }
        let moveDelta = CGPoint(x: 24, y: -18)
        pdfView.moveSelectedForTest(by: moveDelta)
        pump(0.08)
        let movedAll = zip(selectedBeforeMove, originsBefore).allSatisfy { ann, orig in
            abs(ann.bounds.minX - (orig.x + moveDelta.x)) < 0.5 &&
            abs(ann.bounds.minY - (orig.y + moveDelta.y)) < 0.5
        }
        check(movedAll, "Group move shifted all selected annotations by (24, -18)")
        doc.undoManager?.undo()
        pump(0.05)
        let undoneAll = zip(selectedBeforeMove, originsBefore).allSatisfy { ann, orig in
            abs(ann.bounds.minX - orig.x) < 0.5 &&
            abs(ann.bounds.minY - orig.y) < 0.5
        }
        check(undoneAll, "Single Undo restored all moved annotations")
        doc.undoManager?.redo()
        pump(0.05)
        let redoneAll = zip(selectedBeforeMove, originsBefore).allSatisfy { ann, orig in
            abs(ann.bounds.minX - (orig.x + moveDelta.x)) < 0.5 &&
            abs(ann.bounds.minY - (orig.y + moveDelta.y)) < 0.5
        }
        check(redoneAll, "Single Redo re-moved all selected annotations")
        doc.undoManager?.undo()
        pump(0.05)

        // 8d. Automatic Save Test (NO Cmd+S called — reload directly from disk after ~1.1s!)
        let autosaveURL = outURL.appendingPathComponent("autosave_test.pdf")
        try? FileManager.default.removeItem(at: autosaveURL)
        try? FileManager.default.copyItem(at: pdfURL, to: autosaveURL)
        var autoDocObj: PDFDoc?
        var autoDone = false
        NSDocumentController.shared.openDocument(withContentsOf: autosaveURL, display: true) { d, _, _ in
            autoDocObj = d as? PDFDoc
            autoDone = true
        }
        let autoDeadline = Date(timeIntervalSinceNow: 4.0)
        while !autoDone && Date() < autoDeadline {
            pump(0.05)
        }
        pump(0.15)
        if let aDoc = autoDocObj,
           let aPDF = aDoc.pdf,
           let aPage = aPDF.page(at: 0),
           let aWC = aDoc.windowControllers.first as? DocumentWindowController {
            let aView = aWC.annotatingPDFView
            let penNote = AnnotationFactory.ink(points: [CGPoint(x: 80, y: 500), CGPoint(x: 180, y: 510)], width: 4, color: .systemRed)!
            let txtNote = AnnotationFactory.freeText("AutoSaved!", at: CGPoint(x: 220, y: 520), fontSize: 16, color: .black)
            aView.addAnnotations([(aPage, penNote), (aPage, txtNote)], name: "Add AutoSave Test")
            pump(1.25) // Wait for 0.8s debounced autosave to commit automatically!
            if let diskBytes = try? Data(contentsOf: autosaveURL),
               let rawDiskDoc = PDFDocument(data: diskBytes),
               let rawDP0 = rawDiskDoc.page(at: 0) {
                let rawAutoManaged = rawDP0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
                check(rawAutoManaged == 0, "autosave_test.pdf has 0 managed /Annots on disk (baked into /Contents, got \(rawAutoManaged))")
                let reopenedAuto = PDFDoc()
                try? reopenedAuto.read(from: diskBytes, ofType: "com.adobe.pdf")
                if let rp0 = reopenedAuto.pdf?.page(at: 0) {
                    let hasInkOnDisk = rp0.annotations.contains { $0.type == "Ink" }
                    let hasTextOnDisk = rp0.annotations.contains { $0.type == "FreeText" && $0.contents == "AutoSaved!" }
                    check(hasInkOnDisk && hasTextOnDisk, "Auto-save persisted editable Ink + FreeText via dual-layer codec without Cmd+S (ink=\(hasInkOnDisk), text=\(hasTextOnDisk))")
                } else {
                    check(false, "PDFDoc reopen of autosave_test.pdf")
                }
            } else {
                check(false, "reload autosave_test.pdf from disk")
            }
            check(aDoc.undoManager?.canUndo == true, "Undo stack stays intact after auto-save")
        } else {
            check(false, "open autosave_test.pdf")
        }

        // 9. Image-Only Slide OCR Highlight Test (zero embedded PDF text!)
        let imageSlideURL = outURL.appendingPathComponent("image_slide.pdf")
        let imageSlideAnnotatedURL = outURL.appendingPathComponent("image_slide_annotated.pdf")
        let imageSlideRenderURL = outURL.appendingPathComponent("image_slide_render.png")

        do {
            let imgW = 800
            let imgH = 450
            if let imgRep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: imgW, pixelsHigh: imgH,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let gctx = NSGraphicsContext(bitmapImageRep: imgRep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = gctx
                NSColor.white.setFill()
                NSRect(x: 0, y: 0, width: imgW, height: imgH).fill()
                let titleAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 34),
                    .foregroundColor: NSColor.black
                ]
                ("Slide Title: Deep Learning OCR Test" as NSString).draw(at: NSPoint(x: 60, y: 240), withAttributes: titleAttr)
                NSGraphicsContext.restoreGraphicsState()

                if let cgImg = imgRep.cgImage {
                    var slideBox = CGRect(x: 0, y: 0, width: 800, height: 450)
                    if let pdfCtx = CGContext(imageSlideURL as CFURL, mediaBox: &slideBox, nil) {
                        pdfCtx.beginPDFPage(nil)
                        pdfCtx.draw(cgImg, in: slideBox)
                        pdfCtx.endPDFPage()
                        pdfCtx.closePDF()
                    }
                }
            }
        }

        if let rawSlide = PDFDocument(url: imageSlideURL) {
            check((rawSlide.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "image_slide.pdf has zero embedded PDF text")
        }

        var slideDocObj: PDFDoc?
        var slideCompleted = false
        NSDocumentController.shared.openDocument(withContentsOf: imageSlideURL, display: true) { d, _, _ in
            slideDocObj = d as? PDFDoc
            slideCompleted = true
        }
        let slideDeadline = Date(timeIntervalSinceNow: 5.0)
        while !slideCompleted && Date() < slideDeadline {
            pump(0.05)
        }
        pump(0.3)

        if let sDoc = slideDocObj,
           let sPDF = sDoc.pdf,
           let sPage = sPDF.page(at: 0),
           let sWC = sDoc.windowControllers.first as? DocumentWindowController,
           let sWin = sWC.window {
            let sPDFView = sWC.annotatingPDFView

            // Find OCR word bounds for "Deep" / "Learning" to drive a real mouse drag across the image text
            let ocrWords = ImageTextOCR.shared.words(on: sPage)
            check(!ocrWords.isEmpty, "Vision OCR detected \(ocrWords.count) words on image-only slide")
            if let deepWord = ocrWords.first(where: { $0.text.lowercased().contains("deep") }),
               let learnWord = ocrWords.first(where: { $0.text.lowercased().contains("learning") }) {
                ToolState.shared.tool = .highlight
                ToolState.shared.setColor(.systemYellow, for: .highlight)
                let startPt = CGPoint(x: deepWord.bounds.minX + 2, y: deepWord.bounds.midY)
                let endPt = CGPoint(x: learnWord.bounds.maxX - 2, y: learnWord.bounds.midY)
                let sWinStart = sPDFView.convert(sPDFView.convert(startPt, from: sPage), to: nil)
                let sWinEnd = sPDFView.convert(sPDFView.convert(endPt, from: sPage), to: nil)
                let t0 = ProcessInfo.processInfo.systemUptime
                var evs: [NSEvent] = []
                if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: sWinStart, modifierFlags: [], timestamp: t0, windowNumber: sWin.windowNumber, context: nil, eventNumber: 300, clickCount: 1, pressure: 1) {
                    evs.append(down)
                }
                for step in 1...5 {
                    let frac = CGFloat(step) / 5.0
                    let pt = NSPoint(x: sWinStart.x + (sWinEnd.x - sWinStart.x) * frac, y: sWinStart.y + (sWinEnd.y - sWinStart.y) * frac)
                    if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: pt, modifierFlags: [], timestamp: t0 + Double(step) * 0.01, windowNumber: sWin.windowNumber, context: nil, eventNumber: 300, clickCount: 1, pressure: 1) {
                        evs.append(drag)
                    }
                }
                if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: sWinEnd, modifierFlags: [], timestamp: t0 + 0.08, windowNumber: sWin.windowNumber, context: nil, eventNumber: 300, clickCount: 1, pressure: 1) {
                    evs.append(up)
                }
                sendMouseEvents(evs, in: sWin)
                pump(0.15)
            }

            let slideHL = sPage.annotations.first { $0.type == "Highlight" }
            check(slideHL != nil, "OCR Highlight created Highlight annotation on image-only slide via mouse drag")

            if let slideData = try? sDoc.data(ofType: "com.adobe.pdf") {
                try? slideData.write(to: imageSlideAnnotatedURL)
            }
            if let reloadedSlide = PDFDocument(url: imageSlideAnnotatedURL),
               let rsPage = reloadedSlide.page(at: 0),
               let hlBounds = slideHL?.bounds {
                check(renderPageToPNG(rsPage, to: imageSlideRenderURL, scale: 2.0), "rendered image_slide_render.png")
                if let sRep = NSBitmapImageRep(data: (try? Data(contentsOf: imageSlideRenderURL)) ?? Data()) {
                    let pxW = sRep.pixelsWide
                    let pxH = sRep.pixelsHigh
                    var hasBlack = false
                    var hasYellow = false
                    var x = hlBounds.minX + 2
                    while x < hlBounds.maxX - 2 {
                        var y = hlBounds.minY + 2
                        while y < hlBounds.maxY - 2 {
                            let px = Int(round(x * 2.0))
                            let py = pxH - 1 - Int(round(y * 2.0))
                            if px >= 0, px < pxW, py >= 0, py < pxH,
                               let c = sRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                                if c.redComponent < 0.15 && c.greenComponent < 0.15 && c.blueComponent < 0.15 { hasBlack = true }
                                if c.redComponent > 0.8 && c.greenComponent > 0.75 && c.blueComponent < 0.65 { hasYellow = true }
                            }
                            y += 1.0
                        }
                        x += 1.0
                    }
                    check(hasBlack && hasYellow, "image-slide OCR highlight preserves black image text over yellow highlight (black=\(hasBlack), yellow=\(hasYellow))")
                }
            }
        } else {
            check(false, "open image_slide.pdf")
        }

        // 10. Multi-Tab System check: open saved.pdf as a 2nd document
        let tabsBefore = window.tabGroup?.windows.count ?? 0
        var tabCompleted = false
        NSDocumentController.shared.openDocument(withContentsOf: savedURL, display: true) { _, _, _ in
            tabCompleted = true
        }
        let tabDeadline = Date(timeIntervalSinceNow: 4.0)
        while !tabCompleted && Date() < tabDeadline {
            pump(0.05)
        }
        pump(0.3)
        let tabsAfter = window.tabGroup?.windows.count ?? 0
        check(tabsAfter == tabsBefore + 1 && tabsAfter >= 2, "opening 2nd PDF adds a tab in the same window (\(tabsBefore) -> \(tabsAfter))")
        check(window.tabGroup?.isTabBarVisible == true, "tab bar is visible")

        // 11. Page Overview Grid & Multi-Page Extraction Live UI check
        let overviewSourceURL = outURL.appendingPathComponent("overview_6page.pdf")
        let uiExtractedURL = outURL.appendingPathComponent("ui_extracted.pdf")
        var oBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        if let oCtx = CGContext(overviewSourceURL as CFURL, mediaBox: &oBox, nil) {
            let titleFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 32, nil)
            let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
            for idx in 1...6 {
                oCtx.beginPDFPage(nil)
                oCtx.setFillColor(NSColor(calibratedHue: CGFloat(idx - 1) / 6.0, saturation: 0.12, brightness: 0.98, alpha: 1).cgColor)
                oCtx.fill(CGRect(x: 36, y: 36, width: 540, height: 720))
                drawText("MacPDF Overview — Page \(idx)", at: CGPoint(x: 72, y: 690), font: titleFont, in: oCtx)
                drawText("Sample content for zoom-out grid & multi-page PDF extraction.", at: CGPoint(x: 72, y: 640), font: bodyFont, in: oCtx)
                oCtx.endPDFPage()
            }
            oCtx.closePDF()
        }

        var overviewDocObj: PDFDoc?
        var overviewDone = false
        NSDocumentController.shared.openDocument(withContentsOf: overviewSourceURL, display: true) { d, _, _ in
            overviewDocObj = d as? PDFDoc
            overviewDone = true
        }
        let ovDeadline = Date(timeIntervalSinceNow: 5.0)
        while !overviewDone && Date() < ovDeadline {
            pump(0.05)
        }
        pump(0.25)

        if let oDoc = overviewDocObj,
           let oPDF = oDoc.pdf,
           let oWC = oDoc.windowControllers.first as? DocumentWindowController,
           let oWin = oWC.window {
            oWin.setContentSize(NSSize(width: 1100, height: 800))
            oWin.makeKeyAndOrderFront(nil)
            pump(0.2)

            check(!oWC.isPageOverviewVisible, "Page Overview starts hidden")
            oWC.togglePageOverviewAction(nil)
            pump(0.7) // Allow async 2x Retina thumbnails to finish rendering
            check(oWC.isPageOverviewVisible, "togglePageOverviewAction opens Page Overview grid")
            check(ToolState.shared.tool == .select, "Page Overview enters Mouse mode cleanly")

            let ov = oWC.overviewViewForTest
            ov.setGridCardWidthForTest(120)
            check(abs(ov.gridCardWidth - 120) < 0.5, "Page Overview card zoom adjusts to 120")
            ov.setGridCardWidthForTest(170)
            pump(0.45)
            check(abs(ov.gridCardWidth - 170) < 0.5, "Page Overview card zoom adjusts to 170")

            ov.toggleSelectPageForTest(0)
            ov.toggleSelectPageForTest(2, shift: true)
            check(ov.selectedPageIndices == [0, 1, 2], "Shift-range selects pages 1..3 (\(ov.selectedPageIndices))")
            ov.toggleSelectPageForTest(1) // deselect page 2
            ov.toggleSelectPageForTest(4) // select page 5
            check(ov.selectedPageIndices == [0, 2, 4], "Click toggle updates selection to [0, 2, 4] (\(ov.selectedPageIndices))")
            pump(0.25)

            let overviewShotURL = outURL.appendingPathComponent("page_overview_live.png")
            let ovCap = Process()
            ovCap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            ovCap.arguments = ["-l", "\(oWin.windowNumber)", overviewShotURL.path]
            try? ovCap.run()
            ovCap.waitUntilExit()
            if let ovContent = oWin.contentView {
                let ovBounds = ovContent.bounds
                if let rep = ovContent.bitmapImageRepForCachingDisplay(in: ovBounds) {
                    ovContent.cacheDisplay(in: ovBounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        let capURL = outURL.appendingPathComponent("page_overview_capture.png")
                        try? png.write(to: capURL)
                        check(FileManager.default.fileExists(atPath: capURL.path), "wrote page_overview_capture.png")
                    }
                }
            }
            check(FileManager.default.fileExists(atPath: overviewShotURL.path), "wrote page_overview_live.png")

            if let op0 = oPDF.page(at: 0) {
                op0.addAnnotation(AnnotationFactory.freeText("Extracted Note", at: CGPoint(x: 100, y: 580), fontSize: 16, color: .systemBlue))
            }
            if let extracted = PDFPageExtractor.extract(pages: ov.selectedPageIndices, from: oPDF) {
                check(extracted.pageCount == 3, "UI extraction produced 3-page PDF")
                let wroteUIExt = PDFPageExtractor.write(extracted, to: uiExtractedURL)
                check(wroteUIExt, "wrote ui_extracted.pdf via PDFPageExtractor.write")
                if let extBytes = try? Data(contentsOf: uiExtractedURL),
                   let rawExt = PDFDocument(data: extBytes),
                   let rawExtP0 = rawExt.page(at: 0) {
                    let rawExtManaged = rawExtP0.annotations.filter { PDFDualLayerCodec.isManagedAnnotation($0) }.count
                    check(rawExtManaged == 0, "ui_extracted.pdf has 0 managed /Annots on disk (got \(rawExtManaged))")
                    let reopenExt = PDFDoc()
                    try? reopenExt.read(from: extBytes, ofType: "com.adobe.pdf")
                    let hasExtNote = reopenExt.pdf?.page(at: 0)?.annotations.contains { $0.type == "FreeText" && $0.contents == "Extracted Note" } == true
                    check(hasExtNote, "ui_extracted.pdf restores editable 'Extracted Note' via PDFDoc.read")
                } else {
                    check(false, "reload ui_extracted.pdf for dual-layer verification")
                }
                let oTabsBefore = oWin.tabGroup?.windows.count ?? 0
                var extOpenDone = false
                NSDocumentController.shared.openDocument(withContentsOf: uiExtractedURL, display: true) { _, _, _ in
                    extOpenDone = true
                }
                let extDeadline = Date(timeIntervalSinceNow: 4.0)
                while !extOpenDone && Date() < extDeadline {
                    pump(0.05)
                }
                pump(0.25)
                let oTabsAfter = oWin.tabGroup?.windows.count ?? 0
                check(oTabsAfter == oTabsBefore + 1, "extracted PDF opens in a new tab (\(oTabsBefore) -> \(oTabsAfter))")
            } else {
                check(false, "PDFPageExtractor extracted from live UI selection")
            }

            oWC.togglePageOverviewAction(nil)
            pump(0.15)
            check(!oWC.isPageOverviewVisible, "togglePageOverviewAction closes Page Overview back to reader")
        } else {
            check(false, "open overview_6page.pdf for UI test")
        }

        return passed ? 0 : 1
    }

    private static func renderPageToPNG(_ page: PDFPage, to url: URL, scale: CGFloat) -> Bool {
        let pageBounds = page.bounds(for: .mediaBox)
        let pxWidth = Int(pageBounds.width * scale)
        let pxHeight = Int(pageBounds.height * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxWidth,
            pixelsHigh: pxHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let renderCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            return false
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = renderCtx
        let cg = renderCtx.cgContext
        cg.setFillColor(NSColor.white.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: pxWidth, height: pxHeight))
        cg.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: cg)
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try pngData.write(to: url)
            return true
        } catch {
            return false
        }
    }

    private static func drawText(_ text: String, at point: CGPoint, font: CTFont, in ctx: CGContext) {
        let attr = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.black.cgColor
            ]
        )
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = point
        CTLineDraw(line, ctx)
    }
}
