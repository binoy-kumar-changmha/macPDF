import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outPath = CommandLine.arguments[1]
let size = 1024
let rect = NSRect(x: 0, y: 0, width: size, height: size)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create bitmap context\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx

// Rounded rect background with red-to-orange gradient
let bgRect = rect.insetBy(dx: 32, dy: 32)
let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 225, yRadius: 225)
let gradient = NSGradient(
    starting: NSColor(srgbRed: 0.90, green: 0.16, blue: 0.22, alpha: 1.0),
    ending: NSColor(srgbRed: 0.99, green: 0.48, blue: 0.14, alpha: 1.0)
)
gradient?.draw(in: bgPath, angle: -45)

// White document page shape
let pageRect = NSRect(x: 242, y: 170, width: 540, height: 684)
let pagePath = NSBezierPath()
let corner: CGFloat = 44
let fold: CGFloat = 124
pagePath.move(to: NSPoint(x: pageRect.minX + corner, y: pageRect.minY))
pagePath.line(to: NSPoint(x: pageRect.maxX - corner, y: pageRect.minY))
pagePath.curve(to: NSPoint(x: pageRect.maxX, y: pageRect.minY + corner),
               controlPoint1: NSPoint(x: pageRect.maxX, y: pageRect.minY),
               controlPoint2: NSPoint(x: pageRect.maxX, y: pageRect.minY))
pagePath.line(to: NSPoint(x: pageRect.maxX, y: pageRect.maxY - fold))
pagePath.line(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY))
pagePath.line(to: NSPoint(x: pageRect.minX + corner, y: pageRect.maxY))
pagePath.curve(to: NSPoint(x: pageRect.minX, y: pageRect.maxY - corner),
               controlPoint1: NSPoint(x: pageRect.minX, y: pageRect.maxY),
               controlPoint2: NSPoint(x: pageRect.minX, y: pageRect.maxY))
pagePath.line(to: NSPoint(x: pageRect.minX, y: pageRect.minY + corner))
pagePath.curve(to: NSPoint(x: pageRect.minX + corner, y: pageRect.minY),
               controlPoint1: NSPoint(x: pageRect.minX, y: pageRect.minY),
               controlPoint2: NSPoint(x: pageRect.minX, y: pageRect.minY))
pagePath.close()

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.shadowBlurRadius = 28
shadow.set()
NSColor.white.setFill()
pagePath.fill()
NSGraphicsContext.restoreGraphicsState()

// Folded corner flap
let flap = NSBezierPath()
flap.move(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY))
flap.line(to: NSPoint(x: pageRect.maxX - fold, y: pageRect.maxY - fold))
flap.line(to: NSPoint(x: pageRect.maxX, y: pageRect.maxY - fold))
flap.close()
NSColor(white: 0.90, alpha: 1.0).setFill()
flap.fill()

// Yellow highlighter stripe across middle
let stripeRect = NSRect(x: pageRect.minX + 56, y: 420, width: pageRect.width - 112, height: 64)
let stripePath = NSBezierPath(roundedRect: stripeRect, xRadius: 16, yRadius: 16)
NSColor(srgbRed: 1.0, green: 0.88, blue: 0.16, alpha: 0.85).setFill()
stripePath.fill()

// Subtle ink lines
NSColor(white: 0.78, alpha: 1.0).setFill()
NSBezierPath(roundedRect: NSRect(x: pageRect.minX + 56, y: 540, width: 280, height: 22), xRadius: 11, yRadius: 11).fill()
NSBezierPath(roundedRect: NSRect(x: pageRect.minX + 56, y: 340, width: 340, height: 22), xRadius: 11, yRadius: 11).fill()
NSBezierPath(roundedRect: NSRect(x: pageRect.minX + 56, y: 290, width: 240, height: 22), xRadius: 11, yRadius: 11).fill()

// Bold "PDF" text
let pdfText = "PDF" as NSString
let textFont = NSFont.systemFont(ofSize: 132, weight: .heavy)
let textAttrs: [NSAttributedString.Key: Any] = [
    .font: textFont,
    .foregroundColor: NSColor(srgbRed: 0.88, green: 0.18, blue: 0.18, alpha: 1.0)
]
let textSize = pdfText.size(withAttributes: textAttrs)
let textPoint = NSPoint(
    x: pageRect.midX - textSize.width / 2,
    y: 590
)
pdfText.draw(at: textPoint, withAttributes: textAttrs)

NSGraphicsContext.restoreGraphicsState()

let outURL = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outURL)
print("Generated icon at \(outPath)")
