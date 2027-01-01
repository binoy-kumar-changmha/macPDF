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
    private var cleanBasePDFData: Data?
    private var isAutosaveInFlight = false
    private var needsFollowUpFlush = false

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
        if let decoded = PDFDualLayerCodec.decode(data: data),
           let document = PDFDocument(data: decoded.cleanBaseData) {
            document.delegate = PDFDocAnnotationDelegate.shared
            for (pageIndex, anns) in decoded.annotationsByPage {
                guard let page = document.page(at: pageIndex) else { continue }
                for ann in anns {
                    page.addAnnotation(ann)
                }
            }
            self.cleanBasePDFData = decoded.cleanBaseData
            self.pdf = document
            return
        }

        guard let document = PDFDocument(data: data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "The file could not be opened as a PDF document."
            ])
        }
        document.delegate = PDFDocAnnotationDelegate.shared
        self.cleanBasePDFData = nil
        self.pdf = document
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let pdf = pdf else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: "Failed to serialize PDF data."
            ])
        }
        if let encoded = PDFDualLayerCodec.encode(
            document: pdf,
            cachedCleanBase: cleanBasePDFData,
            includeEditableState: true
        ) {
            self.cleanBasePDFData = encoded.cleanBaseData
            return encoded.data
        }
        guard let data = PDFSavePipeline.serialize(pdf, flattened: false) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: "Failed to serialize PDF data."
            ])
        }
        return data
    }

    func exportFlattenedPDF(to url: URL) -> Bool {
        guard let pdf = pdf, !pdf.isLocked else { return false }
        let encodedData: Data?
        if let encoded = PDFDualLayerCodec.encode(
            document: pdf,
            cachedCleanBase: cleanBasePDFData,
            includeEditableState: false
        ) {
            self.cleanBasePDFData = encoded.cleanBaseData
            encodedData = encoded.data
        } else {
            encodedData = PDFSavePipeline.serialize(pdf, flattened: true)
        }
        guard let data = encodedData else { return false }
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
        if isAutosaveInFlight {
            needsFollowUpFlush = true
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
            guard !isAutosaveInFlight else {
                needsFollowUpFlush = true
                return
            }
            isAutosaveInFlight = true
            // Coordinate through NSDocument so fileModificationDate and conflict detection stay in sync
            autosave(withImplicitCancellability: false) { [weak self] err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isAutosaveInFlight = false
                    if err == nil {
                        self.markSavedIndicator()
                    } else {
                        self.onSaveStateChanged?(.idle)
                    }
                    if self.needsFollowUpFlush {
                        self.needsFollowUpFlush = false
                        if self.isDocumentEdited {
                            self.performAutosaveNow(synchronous: true)
                        }
                    }
                }
            }
            return
        }

        // Synchronous coordinated flush for app-switch / close / quit
        let syncData: Data?
        if let encoded = PDFDualLayerCodec.encode(
            document: pdf,
            cachedCleanBase: cleanBasePDFData,
            includeEditableState: true
        ) {
            self.cleanBasePDFData = encoded.cleanBaseData
            syncData = encoded.data
        } else {
            syncData = PDFSavePipeline.serialize(pdf, flattened: false)
        }
        guard let data = syncData else {
            onSaveStateChanged?(.idle)
            return
        }
        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: self)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { targetURL in
            do {
                try data.write(to: targetURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if coordError == nil && writeError == nil {
            if let modDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date {
                fileModificationDate = modDate
            }
            updateChangeCount(.changeCleared)
            markSavedIndicator()
        } else {
            isAutosaveInFlight = true
            autosave(withImplicitCancellability: false) { [weak self] err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isAutosaveInFlight = false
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
        try super.revert(toContentsOf: url, ofType: typeName)
        autosaveWorkItem?.cancel()
        autosaveWorkItem = nil
        needsFollowUpFlush = false
        for wc in windowControllers {
            (wc as? DocumentWindowController)?.reloadDocument()
        }
    }
}
