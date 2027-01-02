import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        buildMainMenu()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func newWindowForTab(_ sender: Any?) {
        NSDocumentController.shared.openDocument(nil)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        DispatchQueue.main.async {
            if NSDocumentController.shared.documents.isEmpty {
                NSDocumentController.shared.openDocument(nil)
            }
        }
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && NSDocumentController.shared.documents.isEmpty {
            NSDocumentController.shared.openDocument(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        for doc in NSDocumentController.shared.documents {
            guard let pdfDoc = doc as? PDFDoc else { continue }
            for wc in pdfDoc.windowControllers {
                (wc as? DocumentWindowController)?.annotatingPDFView.commitPendingEditsBeforeClose()
            }
            pdfDoc.flushAutosaveImmediately()
        }
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About MacPDF", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide MacPDF", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit MacPDF", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File menu
        let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileItem.submenu = fileMenu
        fileMenu.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        fileMenu.addItem(withTitle: "Open in New Tab…", action: #selector(NSResponder.newWindowForTab(_:)), keyEquivalent: "t")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAs = NSMenuItem(title: "Save As…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)
        fileMenu.addItem(withTitle: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        fileMenu.addItem(.separator())
        let extractItem = NSMenuItem(
            title: "Extract Pages…",
            action: #selector(DocumentWindowController.extractSelectedPagesAction(_:)),
            keyEquivalent: "e"
        )
        extractItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(extractItem)
        let flattenItem = NSMenuItem(
            title: "Export Flattened PDF (For Sharing)…",
            action: #selector(DocumentWindowController.exportFlattenedPDFAction(_:)),
            keyEquivalent: "e"
        )
        flattenItem.keyEquivalentModifierMask = [.command, .shift, .option]
        fileMenu.addItem(flattenItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Print…", action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")

        // Edit menu
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // Tools menu
        let toolsItem = NSMenuItem(title: "Tools", action: nil, keyEquivalent: "")
        mainMenu.addItem(toolsItem)
        let toolsMenu = NSMenu(title: "Tools")
        toolsItem.submenu = toolsMenu
        for tool in Tool.toolbarTools {
            let item = NSMenuItem(
                title: tool.title,
                action: #selector(DocumentWindowController.selectToolFromMenu(_:)),
                keyEquivalent: tool.shortcutKey ?? ""
            )
            item.tag = tool.rawValue
            item.target = nil
            toolsMenu.addItem(item)
        }
        toolsMenu.addItem(.separator())
        toolsMenu.addItem(withTitle: "Deselect Tool (Mouse Mode)", action: #selector(DocumentWindowController.deselectToolAction(_:)), keyEquivalent: "")

        // View menu
        let viewItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(DocumentWindowController.zoomInAction(_:)), keyEquivalent: "=")
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(DocumentWindowController.zoomOutAction(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Fit", action: #selector(DocumentWindowController.zoomFitAction(_:)), keyEquivalent: "0")
        viewMenu.addItem(.separator())
        let sidebar = NSMenuItem(title: "Toggle Sidebar", action: #selector(DocumentWindowController.toggleSidebarAction(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(sidebar)
        let toggleToolbar = NSMenuItem(title: "Hide Toolbar", action: #selector(DocumentWindowController.toggleToolbarAction(_:)), keyEquivalent: "t")
        toggleToolbar.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(toggleToolbar)
        let pageGrid = NSMenuItem(title: "Page Grid & Extract", action: #selector(DocumentWindowController.togglePageOverviewAction(_:)), keyEquivalent: "g")
        pageGrid.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(pageGrid)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Next Page", action: #selector(DocumentWindowController.nextPageAction(_:)), keyEquivalent: String(UnicodeScalar(NSRightArrowFunctionKey)!))
        viewMenu.addItem(withTitle: "Previous Page", action: #selector(DocumentWindowController.prevPageAction(_:)), keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!))

        // Window menu
        let winItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "Window")
        winItem.submenu = winMenu
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winMenu.addItem(.separator())
        winMenu.addItem(withTitle: "Show Tab Bar", action: #selector(NSWindow.toggleTabBar(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "Show All Tabs", action: #selector(NSWindow.toggleTabOverview(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "Select Next Tab", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "Select Previous Tab", action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "Move Tab to New Window", action: #selector(NSWindow.moveTabToNewWindow(_:)), keyEquivalent: "")
        winMenu.addItem(withTitle: "Merge All Windows", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = mainMenu
    }
}
