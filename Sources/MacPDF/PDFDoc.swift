import AppKit
import PDFKit

@objc(PDFDoc)
final class PDFDoc: NSDocument {
    enum SaveStatus: Equatable {
        case idle
        case saving
        case saved
    }

    var pdf: PDFDocument?
    var onSaveStateChanged: ((SaveStatus) -> Void)?
    var isAutosaveSuppressed = false
    var isInteractionActive: (() -> Bool)?

    private var autosaveWorkItem: DispatchWorkItem?
    private var savedBannerClearItem: DispatchWorkItem?

    override class var autosavesInPlace: Bool { true }

    deinit {
        autosaveWorkItem?.cancel()
        savedBannerClearItem?.cancel()
    }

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
        guard let pdf = pdf, let data = PDFSavePipeline.serialize(pdf, flattened: false) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: "Failed to serialize PDF data."
            ])
        }
        return data
    }

    func exportFlattenedPDF(to url: URL) -> Bool {
        guard let pdf = pdf, !pdf.isLocked,
              let data = PDFSavePipeline.serialize(pdf, flattened: true) else {
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func scheduleAutosave(delay: TimeInterval = 0.8) {
        autosaveWorkItem?.cancel()
        savedBannerClearItem?.cancel()
        guard !isAutosaveSuppressed, fileURL != nil, let pdf = pdf, !pdf.isLocked else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.autosaveWorkItem = nil
            guard !self.isAutosaveSuppressed, self.fileURL != nil else { return }
            if self.isInteractionActive?() == true {
                self.scheduleAutosave(delay: 0.5)
                return
            }
            guard self.isDocumentEdited else { return }
            self.performAutosaveNow(synchronous: false)
        }
        autosaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func flushAutosaveImmediately() {
        autosaveWorkItem?.cancel()
        autosaveWorkItem = nil
        guard !isAutosaveSuppressed, fileURL != nil, isDocumentEdited, let pdf = pdf, !pdf.isLocked else {
            return
        }
        performAutosaveNow(synchronous: true)
    }

    private func markSavedIndicator() {
        savedBannerClearItem?.cancel()
        onSaveStateChanged?(.saved)
        let clear = DispatchWorkItem { [weak self] in
            self?.onSaveStateChanged?(.idle)
        }
        savedBannerClearItem = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: clear)
    }

    private func performAutosaveNow(synchronous: Bool) {
        guard let url = fileURL, let pdf = pdf, !pdf.isLocked else { return }
        onSaveStateChanged?(.saving)

        if !synchronous {
            // Coordinate through NSDocument so fileModificationDate and conflict detection stay in sync
            autosave(withImplicitCancellability: false) { [weak self] err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if err == nil {
                        self.markSavedIndicator()
                    } else {
                        self.onSaveStateChanged?(.idle)
                    }
                }
            }
            return
        }

        // Synchronous flush for app-switch / close / quit
        guard let data = PDFSavePipeline.serialize(pdf, flattened: false) else {
            onSaveStateChanged?(.idle)
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            if let modDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date {
                fileModificationDate = modDate
            }
            updateChangeCount(.changeCleared)
            markSavedIndicator()
        } catch {
            autosave(withImplicitCancellability: false) { [weak self] err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if err == nil {
                        self.markSavedIndicator()
                    } else {
                        self.onSaveStateChanged?(.idle)
                    }
                }
            }
        }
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
        autosaveWorkItem?.cancel()
        try super.revert(toContentsOf: url, ofType: typeName)
        for wc in windowControllers {
            (wc as? DocumentWindowController)?.reloadDocument()
        }
    }
}
