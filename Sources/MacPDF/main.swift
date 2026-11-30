import AppKit

if let idx = CommandLine.arguments.firstIndex(of: "--selftest") {
    let dir = (idx + 1 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 1] : "/tmp/macpdf_selftest"
    let code = SelfTest.run(dir: dir)
    exit(code)
}

if let idx = CommandLine.arguments.firstIndex(of: "--uitest") {
    let pdfPath = (idx + 1 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 1] : "/tmp/Assignment.pdf"
    let outDir = (idx + 2 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 2] : "/tmp/macpdf_uitest"
    let code = SelfTest.runUITest(pdfPath: pdfPath, outDir: outDir)
    exit(code)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
