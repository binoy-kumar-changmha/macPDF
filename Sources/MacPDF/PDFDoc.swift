import AppKit
import PDFKit

@objc(PDFDoc)
final class PDFDoc: NSDocument {
    var pdf: PDFDocument?

    override class var autosavesInPlace: Bool { false }

    override func makeWindowControllers() {
        let wc = DocumentWindowController()
        addWindowController(wc)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let document = PDFDocument(data: data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "The file could not be opened as a PDF document."
            ])
        }
        document.delegate = PDFDocAnnotationDelegate.shared
        self.pdf = document
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let data = pdf?.dataRepresentation() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: "Failed to serialize PDF data."
            ])
        }
        return data
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let pdf = pdf,
              let op = pdf.printOperation(for: printInfo, scalingMode: .pageScaleToFit, autoRotate: true) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: "Unable to create print operation."
            ])
        }
        return op
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        for wc in windowControllers {
            (wc as? DocumentWindowController)?.reloadDocument()
        }
    }
}
