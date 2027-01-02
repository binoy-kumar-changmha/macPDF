import AppKit
import CoreGraphics
import Foundation

struct CLIOptions {
    let macOutputPath: String
    let androidResDir: String?
}

func parseArgs() -> CLIOptions {
    let args = Array(CommandLine.arguments.dropFirst())
    var macOut: String?
    var androidRes: String?
    var i = 0
    while i < args.count {
        let arg = args[i]
        if arg == "--android-res" {
            guard i + 1 < args.count else {
                fputs("Error: --android-res requires a directory path\n", stderr)
                exit(1)
            }
            androidRes = args[i + 1]
            i += 2
        } else if arg.hasPrefix("-") {
            fputs("Error: Unknown option '\(arg)'\n", stderr)
            fputs("Usage: make_icon.swift <output_png_path> [--android-res <android_res_dir>]\n", stderr)
            exit(1)
        } else if macOut == nil {
            macOut = arg
            i += 1
        } else {
            fputs("Error: Unexpected argument '\(arg)'\n", stderr)
            fputs("Usage: make_icon.swift <output_png_path> [--android-res <android_res_dir>]\n", stderr)
            exit(1)
        }
    }
    guard let out = macOut else {
        fputs("Usage: make_icon.swift <output_png_path> [--android-res <android_res_dir>]\n", stderr)
        exit(1)
    }
    return CLIOptions(macOutputPath: out, androidResDir: androidRes)
}

let options = parseArgs()
let outPath = options.macOutputPath
let size = 1024
let canvasSize = CGFloat(size)
let rect = NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)

func srgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func makeBitmap(width: Int, height: Int) -> (NSBitmapImageRep, NSGraphicsContext) {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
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
    return (rep, ctx)
}

/// Smooth, iconic hanging papaya body silhouette — full softly rounded top shoulder,
/// plump upper-mid belly, and a visibly tapered, slightly-pointy BOTTOM tip (no inner hole).
/// Centered optically inside the 1024x1024 Golden Gate tile.
func makePapayaBodyPath() -> NSBezierPath {
    let p = NSBezierPath()
    // Start at left side of the softly rounded top shoulder (stem crown centered around x=500, y=754)
    p.move(to: NSPoint(x: 498, y: 754))

    // Left shoulder -> full upper-mid belly -> organic fruit taper -> slightly-pointy rounded bottom tip
    p.curve(
        to: NSPoint(x: 312, y: 562),
        controlPoint1: NSPoint(x: 410, y: 754),
        controlPoint2: NSPoint(x: 320, y: 676)
    )
    p.curve(
        to: NSPoint(x: 342, y: 346),
        controlPoint1: NSPoint(x: 300, y: 472),
        controlPoint2: NSPoint(x: 306, y: 412)
    )
    p.curve(
        to: NSPoint(x: 468, y: 192),
        controlPoint1: NSPoint(x: 378, y: 278),
        controlPoint2: NSPoint(x: 424, y: 224)
    )
    // Softly rounded, slightly-pointy organic papaya bottom peaking at (500, 174)
    p.curve(
        to: NSPoint(x: 532, y: 192),
        controlPoint1: NSPoint(x: 486, y: 170),
        controlPoint2: NSPoint(x: 514, y: 170)
    )
    // Right bottom taper -> plump right belly -> full rounded right shoulder
    p.curve(
        to: NSPoint(x: 662, y: 346),
        controlPoint1: NSPoint(x: 576, y: 224),
        controlPoint2: NSPoint(x: 626, y: 278)
    )
    p.curve(
        to: NSPoint(x: 692, y: 562),
        controlPoint1: NSPoint(x: 698, y: 412),
        controlPoint2: NSPoint(x: 704, y: 472)
    )
    p.curve(
        to: NSPoint(x: 498, y: 754),
        controlPoint1: NSPoint(x: 682, y: 676),
        controlPoint2: NSPoint(x: 588, y: 754)
    )
    p.close()
    return p
}

/// Short, sturdy curved papaya stem rising smoothly from the rounded top shoulder.
func makeStemPath() -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 484, y: 734))
    p.curve(
        to: NSPoint(x: 492, y: 806),
        controlPoint1: NSPoint(x: 486, y: 764),
        controlPoint2: NSPoint(x: 488, y: 792)
    )
    p.curve(
        to: NSPoint(x: 512, y: 807),
        controlPoint1: NSPoint(x: 496, y: 816),
        controlPoint2: NSPoint(x: 508, y: 816)
    )
    p.curve(
        to: NSPoint(x: 511, y: 734),
        controlPoint1: NSPoint(x: 506, y: 780),
        controlPoint2: NSPoint(x: 508, y: 756)
    )
    p.close()
    return p
}

let leafBase = NSPoint(x: 538, y: 786)
let leafTip = NSPoint(x: 696, y: 894)

/// Detached minimalist tilted leaf floating cleanly above-right of the stem.
func makeLeafPath() -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: leafBase)
    // Upper arched edge
    p.curve(
        to: leafTip,
        controlPoint1: NSPoint(x: 534, y: 868),
        controlPoint2: NSPoint(x: 616, y: 912)
    )
    // Lower tucked edge
    p.curve(
        to: leafBase,
        controlPoint1: NSPoint(x: 696, y: 816),
        controlPoint2: NSPoint(x: 616, y: 766)
    )
    p.close()
    return p
}

// MARK: - 1. Render eaten papaya body (holeless) onto an isolated layer
// Punching the bite AFTER restoring the body clip eliminates any sub-pixel fringe!

let (fruitRep, fruitCtx) = makeBitmap(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = fruitCtx
let fcg = fruitCtx.cgContext

let bodyPath = makePapayaBodyPath()
let biteCenter = NSPoint(x: 702, y: 532)
let biteRadius: CGFloat = 128
let biteRect = NSRect(
    x: biteCenter.x - biteRadius,
    y: biteCenter.y - biteRadius,
    width: biteRadius * 2,
    height: biteRadius * 2
)
let bitePath = NSBezierPath(ovalIn: biteRect)

// Clip to papaya silhouette for clean body shading and directional rim
fcg.saveGState()
fcg.addPath(bodyPath.cgPath)
fcg.clip()

// Luminous warm papaya-gold -> coral-orange -> Golden Gate vermilion gradient
if let bodyGrad = NSGradient(
    colorsAndLocations:
        (srgb(0xFFDF85), 0.0),
        (srgb(0xFFA040), 0.34),
        (srgb(0xF15B2E), 0.72),
        (srgb(0xC6331F), 1.0)
) {
    bodyGrad.draw(
        from: NSPoint(x: 344, y: 745),
        to: NSPoint(x: 668, y: 205),
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
    )
}

// Soft sunlit cheek warmth on upper-left curve
if let cheekGlow = NSGradient(
    starting: srgb(0xFFF3C4, alpha: 0.44),
    ending: srgb(0xFFAE4A, alpha: 0.0)
) {
    cheekGlow.draw(
        fromCenter: NSPoint(x: 406, y: 560),
        radius: 0,
        toCenter: NSPoint(x: 406, y: 560),
        radius: 265,
        options: []
    )
}

// Subtle bottom ambient bounce (warm Golden Gate amber reflection)
if let bounceGlow = NSGradient(
    starting: srgb(0xFF8442, alpha: 0.24),
    ending: srgb(0xFF8442, alpha: 0.0)
) {
    bounceGlow.draw(
        fromCenter: NSPoint(x: 500, y: 196),
        radius: 0,
        toCenter: NSPoint(x: 500, y: 196),
        radius: 180,
        options: []
    )
}

// Directional inner rim highlight (strong upper-left sunlit edge, fading smoothly to zero)
fcg.saveGState()
let rimStrokePath = bodyPath.cgPath.copy(
    strokingWithWidth: 10.0,
    lineCap: .round,
    lineJoin: .round,
    miterLimit: 1.0
)
fcg.addPath(rimStrokePath)
fcg.clip()
if let rimGrad = NSGradient(
    colorsAndLocations:
        (srgb(0xFFF1CE, alpha: 0.46), 0.0),
        (srgb(0xFFE0A3, alpha: 0.14), 0.45),
        (srgb(0xFFE0A3, alpha: 0.0), 0.78)
) {
    rimGrad.draw(
        from: NSPoint(x: 290, y: 745),
        to: NSPoint(x: 680, y: 240),
        options: []
    )
}
fcg.restoreGState()

// Subtle warm inner-flesh bevel hint hugging the bite edge (still inside body clip)
fcg.saveGState()
bitePath.lineWidth = 10
srgb(0xFFE6B0, alpha: 0.32).setStroke()
bitePath.stroke()
fcg.restoreGState()

// End body clip BEFORE punching out the circular bite (zero ghost edge pixels!)
fcg.restoreGState()

// Punch razor-clean circular bite out of the entire isolated fruit layer
fcg.saveGState()
fcg.setBlendMode(.clear)
fcg.addPath(bitePath.cgPath)
fcg.fillPath()
fcg.restoreGState()

NSGraphicsContext.restoreGraphicsState()

// MARK: - 2. Shared Drawing Helpers

let stemPath = makeStemPath()
let leafPath = makeLeafPath()

func drawTwilightBackground(in cg: CGContext, containerRect: NSRect, cornerRadius: CGFloat?) {
    cg.saveGState()
    if let cornerRadius {
        let clipPath = NSBezierPath(roundedRect: containerRect, xRadius: cornerRadius, yRadius: cornerRadius)
        cg.addPath(clipPath.cgPath)
        cg.clip()
    }

    // Base Golden Gate twilight obsidian-to-dusk gradient
    if let bgGrad = NSGradient(
        colorsAndLocations:
            (srgb(0x281F23), 0.0),   // twilight slate-charcoal top
            (srgb(0x1A1215), 0.48),  // deep warm obsidian mid
            (srgb(0x361816), 0.84),  // dusk mahogany
            (srgb(0x4F1E17), 1.0)    // warm Golden Gate horizon ember
    ) {
        bgGrad.draw(
            from: NSPoint(x: 240, y: 1000),
            to: NSPoint(x: 780, y: 32),
            options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
        )
    }

    // Warm Golden Gate International Orange sunset glow behind the papaya
    if let sunsetGlow = NSGradient(
        colorsAndLocations:
            (srgb(0xF0643C, alpha: 0.36), 0.0),
            (srgb(0xD94E2A, alpha: 0.14), 0.48),
            (srgb(0xD94E2A, alpha: 0.0), 1.0)
    ) {
        sunsetGlow.draw(
            fromCenter: NSPoint(x: 476, y: 320),
            radius: 0,
            toCenter: NSPoint(x: 476, y: 320),
            radius: 475,
            options: []
        )
    }

    // Subtle cool bay-fog atmospheric sheen top-right
    if let fogGlow = NSGradient(
        starting: srgb(0x5B4A54, alpha: 0.16),
        ending: srgb(0x5B4A54, alpha: 0.0)
    ) {
        fogGlow.draw(
            fromCenter: NSPoint(x: 820, y: 860),
            radius: 0,
            toCenter: NSPoint(x: 820, y: 860),
            radius: 420,
            options: []
        )
    }

    // Subtle top inner specular rim highlight when clipped to a container shape
    if let cornerRadius {
        let innerRimRect = containerRect.insetBy(dx: 2.0, dy: 2.0)
        let innerRimPath = NSBezierPath(
            roundedRect: innerRimRect,
            xRadius: max(0, cornerRadius - 2.0),
            yRadius: max(0, cornerRadius - 2.0)
        )
        cg.saveGState()
        if let rimStrokeGrad = NSGradient(
            colorsAndLocations:
                (srgb(0xFFEBD6, alpha: 0.30), 0.0),
                (srgb(0xFFCAA8, alpha: 0.06), 0.35),
                (srgb(0x000000, alpha: 0.0), 0.72),
                (srgb(0xF28A57, alpha: 0.14), 1.0)
        ) {
            let stroked = innerRimPath.cgPath.copy(
                strokingWithWidth: 4.0,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 1.0
            )
            cg.addPath(stroked)
            cg.clip()
            rimStrokeGrad.draw(
                from: NSPoint(x: containerRect.midX, y: containerRect.maxY),
                to: NSPoint(x: containerRect.midX, y: containerRect.minY),
                options: []
            )
        }
        cg.restoreGState()
    }

    cg.restoreGState()
}

func drawForegroundPapayaComposite(in cg: CGContext) {
    // Draw stem behind top of papaya body (with soft shadow)
    cg.saveGState()
    let stemShadow = NSShadow()
    stemShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    stemShadow.shadowOffset = NSSize(width: 0, height: -10)
    stemShadow.shadowBlurRadius = 18
    stemShadow.set()
    if let stemGrad = NSGradient(
        starting: srgb(0x734835),
        ending: srgb(0x3D211B)
    ) {
        stemGrad.draw(in: stemPath, angle: -25)
    }
    cg.restoreGState()

    // Draw eaten papaya body image with soft grounded drop shadow (respecting the bite!)
    if let fruitCG = fruitRep.cgImage {
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -22),
            blur: 42,
            color: srgb(0x0D0506, alpha: 0.62).cgColor
        )
        cg.draw(fruitCG, in: rect)
        cg.restoreGState()
    }

    // Draw crisp detached floating leaf above-right of the stem
    cg.saveGState()
    let leafShadow = NSShadow()
    leafShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    leafShadow.shadowOffset = NSSize(width: 0, height: -14)
    leafShadow.shadowBlurRadius = 26
    leafShadow.set()
    if let leafGrad = NSGradient(
        colorsAndLocations:
            (srgb(0xB8E272), 0.0),
            (srgb(0x79BD5E), 0.48),
            (srgb(0x3F854D), 1.0)
    ) {
        leafGrad.draw(in: leafPath, angle: -135)
    }
    cg.restoreGState()

    // Subtle minimalist midrib split sheen on the leaf
    cg.saveGState()
    cg.addPath(leafPath.cgPath)
    cg.clip()
    let veinPath = NSBezierPath()
    veinPath.move(to: leafBase)
    veinPath.curve(
        to: leafTip,
        controlPoint1: NSPoint(x: 594, y: 826),
        controlPoint2: NSPoint(x: 646, y: 860)
    )
    veinPath.lineWidth = 3.5
    veinPath.lineCapStyle = .round
    srgb(0xE8F8B8, alpha: 0.34).setStroke()
    veinPath.stroke()

    // Subtle darker lower-half tint for crisp geometric dimensionality
    let leafLower = NSBezierPath()
    leafLower.move(to: leafBase)
    leafLower.curve(
        to: leafTip,
        controlPoint1: NSPoint(x: 594, y: 826),
        controlPoint2: NSPoint(x: 646, y: 860)
    )
    leafLower.curve(
        to: leafBase,
        controlPoint1: NSPoint(x: 692, y: 820),
        controlPoint2: NSPoint(x: 614, y: 770)
    )
    leafLower.close()
    srgb(0x1E5434, alpha: 0.16).setFill()
    leafLower.fill()
    cg.restoreGState()
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG for \(url.path)\n", stderr)
        exit(1)
    }
    try pngData.write(to: url)
}

func resizeBitmap(_ sourceRep: NSBitmapImageRep, to pixelSize: Int) -> NSBitmapImageRep {
    let (dstRep, dstCtx) = makeBitmap(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = dstCtx
    dstCtx.imageInterpolation = .high
    let dstCG = dstCtx.cgContext
    dstCG.interpolationQuality = .high
    if let srcCG = sourceRep.cgImage {
        dstCG.draw(srcCG, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    }
    NSGraphicsContext.restoreGraphicsState()
    return dstRep
}

// MARK: - 3. Render full 1024x1024 macOS app icon

let (rep, ctx) = makeBitmap(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// Squircle tile (standard macOS inset & radius)
let bgRect = rect.insetBy(dx: 32, dy: 32)
let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 225, yRadius: 225)

cg.saveGState()
cg.addPath(bgPath.cgPath)
cg.clip()

drawTwilightBackground(in: cg, containerRect: bgRect, cornerRadius: 225)
drawForegroundPapayaComposite(in: cg)

cg.restoreGState() // end bgPath clip

// Ultra-fine crisp outer squircle hairline for dark-on-dark dock separation
cg.saveGState()
bgPath.lineWidth = 1.5
srgb(0xFFFFFF, alpha: 0.08).setStroke()
bgPath.stroke()
cg.restoreGState()

NSGraphicsContext.restoreGraphicsState()

let outURL = URL(fileURLWithPath: outPath)
try savePNG(rep, to: outURL)
print("Generated icon at \(outPath)")

// MARK: - 4. Optional Android adaptive & legacy mipmap generation

if let androidResDir = options.androidResDir {
    let resURL = URL(fileURLWithPath: androidResDir, isDirectory: true)
    let fm = FileManager.default

    // 4a. Adaptive icon XMLs (mipmap-anydpi-v26)
    let anydpiDir = resURL.appendingPathComponent("mipmap-anydpi-v26", isDirectory: true)
    try fm.createDirectory(at: anydpiDir, withIntermediateDirectories: true)
    let adaptiveXML = """
    <?xml version="1.0" encoding="utf-8"?>
    <adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
        <background android:drawable="@mipmap/ic_launcher_background" />
        <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    </adaptive-icon>
    """ + "\n"
    try adaptiveXML.write(
        to: anydpiDir.appendingPathComponent("ic_launcher.xml"),
        atomically: true,
        encoding: .utf8
    )
    try adaptiveXML.write(
        to: anydpiDir.appendingPathComponent("ic_launcher_round.xml"),
        atomically: true,
        encoding: .utf8
    )

    // 4b. Unscaled 1024x1024 foreground composite on transparent canvas
    let (fgRawRep, fgRawCtx) = makeBitmap(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = fgRawCtx
    drawForegroundPapayaComposite(in: fgRawCtx.cgContext)
    NSGraphicsContext.restoreGraphicsState()

    // Re-center composite geometric bounding box around (512, 512) BEFORE scaling
    // so both the leaf tip and bottom belly sit comfortably inside Android's 66dp/108dp safe circle.
    let compositeBounds = bodyPath.bounds
        .union(stemPath.bounds)
        .union(leafPath.bounds)

    func makeCenteredScaledForeground(scale: CGFloat) -> NSBitmapImageRep {
        let (outFgRep, outFgCtx) = makeBitmap(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = outFgCtx
        outFgCtx.imageInterpolation = .high
        let outCG = outFgCtx.cgContext
        outCG.interpolationQuality = .high
        if let rawCG = fgRawRep.cgImage {
            let dx = 512.0 - compositeBounds.midX * scale
            let dy = 512.0 - compositeBounds.midY * scale
            outCG.draw(rawCG, in: CGRect(x: dx, y: dy, width: canvasSize * scale, height: canvasSize * scale))
        }
        NSGraphicsContext.restoreGraphicsState()
        return outFgRep
    }

    let fgAdaptiveMaster = makeCenteredScaledForeground(scale: 0.72)

    // 4c. Full-bleed 1024x1024 adaptive background (no rounded corners / no hairline)
    let (bgMasterRep, bgMasterCtx) = makeBitmap(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = bgMasterCtx
    drawTwilightBackground(in: bgMasterCtx.cgContext, containerRect: rect, cornerRadius: nil)
    NSGraphicsContext.restoreGraphicsState()

    // 4d. Legacy round master (circular tile matching Golden Gate twilight + re-centered papaya)
    let (roundMasterRep, roundMasterCtx) = makeBitmap(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = roundMasterCtx
    let rcg = roundMasterCtx.cgContext
    let roundRect = rect.insetBy(dx: 36, dy: 36)
    let roundRadius = roundRect.width / 2.0
    let roundPath = NSBezierPath(ovalIn: roundRect)
    rcg.saveGState()
    rcg.addPath(roundPath.cgPath)
    rcg.clip()
    drawTwilightBackground(in: rcg, containerRect: roundRect, cornerRadius: roundRadius)
    let fgRoundMaster = makeCenteredScaledForeground(scale: 0.76)
    if let fgRoundCG = fgRoundMaster.cgImage {
        rcg.draw(fgRoundCG, in: rect)
    }
    rcg.restoreGState()
    rcg.saveGState()
    roundPath.lineWidth = 1.5
    srgb(0xFFFFFF, alpha: 0.08).setStroke()
    roundPath.stroke()
    rcg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    // 4e. Emit mdpi..xxxhdpi adaptive & legacy PNGs
    let densities: [(bucket: String, adaptivePx: Int, legacyPx: Int)] = [
        ("mdpi", 108, 48),
        ("hdpi", 162, 72),
        ("xhdpi", 216, 96),
        ("xxhdpi", 324, 144),
        ("xxxhdpi", 432, 192)
    ]

    for entry in densities {
        let dir = resURL.appendingPathComponent("mipmap-\(entry.bucket)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        try savePNG(
            resizeBitmap(fgAdaptiveMaster, to: entry.adaptivePx),
            to: dir.appendingPathComponent("ic_launcher_foreground.png")
        )
        try savePNG(
            resizeBitmap(bgMasterRep, to: entry.adaptivePx),
            to: dir.appendingPathComponent("ic_launcher_background.png")
        )
        try savePNG(
            resizeBitmap(rep, to: entry.legacyPx),
            to: dir.appendingPathComponent("ic_launcher.png")
        )
        try savePNG(
            resizeBitmap(roundMasterRep, to: entry.legacyPx),
            to: dir.appendingPathComponent("ic_launcher_round.png")
        )
    }

    print("Generated Android mipmap assets at \(androidResDir)")
}
