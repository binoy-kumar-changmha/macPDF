import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outPath = CommandLine.arguments[1]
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

/// Smooth, iconic papaya body silhouette — softly rounded top neck, sleek gentle waist,
/// and plump bottom belly. Centered optically inside the 1024x1024 tile.
func makePapayaBodyPath() -> NSBezierPath {
    let p = NSBezierPath()
    // Top apex (fuller, softly rounded papaya crown — not overly pointy like a pear)
    p.move(to: NSPoint(x: 498, y: 742))

    // Left upper crown -> subtle graceful neck -> generous plump belly -> smooth bottom
    p.curve(
        to: NSPoint(x: 344, y: 582),
        controlPoint1: NSPoint(x: 422, y: 746),
        controlPoint2: NSPoint(x: 368, y: 676)
    )
    p.curve(
        to: NSPoint(x: 288, y: 392),
        controlPoint1: NSPoint(x: 314, y: 498),
        controlPoint2: NSPoint(x: 284, y: 460)
    )
    p.curve(
        to: NSPoint(x: 502, y: 186),
        controlPoint1: NSPoint(x: 292, y: 266),
        controlPoint2: NSPoint(x: 386, y: 186)
    )

    // Smooth bottom -> plump right hip -> graceful right neck -> crown
    p.curve(
        to: NSPoint(x: 716, y: 392),
        controlPoint1: NSPoint(x: 618, y: 186),
        controlPoint2: NSPoint(x: 716, y: 268)
    )
    p.curve(
        to: NSPoint(x: 652, y: 582),
        controlPoint1: NSPoint(x: 716, y: 462),
        controlPoint2: NSPoint(x: 682, y: 502)
    )
    p.curve(
        to: NSPoint(x: 498, y: 742),
        controlPoint1: NSPoint(x: 622, y: 676),
        controlPoint2: NSPoint(x: 572, y: 746)
    )
    p.close()
    return p
}

/// Delicate almond-oval seed cavity positioned cleanly inside the center-left belly,
/// balanced away from the right-side circular bite.
func makeCavityPath() -> NSBezierPath {
    let p = NSBezierPath()
    let cx: CGFloat = 450
    let topY: CGFloat = 536
    let botY: CGFloat = 290

    p.move(to: NSPoint(x: cx + 2, y: topY))
    p.curve(
        to: NSPoint(x: cx - 66, y: 406),
        controlPoint1: NSPoint(x: cx - 34, y: topY - 4),
        controlPoint2: NSPoint(x: cx - 66, y: 472)
    )
    p.curve(
        to: NSPoint(x: cx, y: botY),
        controlPoint1: NSPoint(x: cx - 66, y: 334),
        controlPoint2: NSPoint(x: cx - 36, y: botY)
    )
    p.curve(
        to: NSPoint(x: cx + 66, y: 406),
        controlPoint1: NSPoint(x: cx + 36, y: botY),
        controlPoint2: NSPoint(x: cx + 66, y: 334)
    )
    p.curve(
        to: NSPoint(x: cx + 2, y: topY),
        controlPoint1: NSPoint(x: cx + 66, y: 472),
        controlPoint2: NSPoint(x: cx + 38, y: topY - 4)
    )
    p.close()
    return p
}

/// Short, sturdy curved papaya stem rising smoothly from the crown.
func makeStemPath() -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 484, y: 724))
    p.curve(
        to: NSPoint(x: 492, y: 794),
        controlPoint1: NSPoint(x: 486, y: 754),
        controlPoint2: NSPoint(x: 487, y: 778)
    )
    p.curve(
        to: NSPoint(x: 514, y: 796),
        controlPoint1: NSPoint(x: 496, y: 806),
        controlPoint2: NSPoint(x: 510, y: 806)
    )
    p.curve(
        to: NSPoint(x: 514, y: 724),
        controlPoint1: NSPoint(x: 507, y: 768),
        controlPoint2: NSPoint(x: 510, y: 746)
    )
    p.close()
    return p
}

/// Detached minimalist tilted leaf floating cleanly above-right of the stem.
func makeLeafPath() -> NSBezierPath {
    let p = NSBezierPath()
    let base = NSPoint(x: 540, y: 774)
    let tip = NSPoint(x: 696, y: 888)
    p.move(to: base)
    // Upper arched edge
    p.curve(
        to: tip,
        controlPoint1: NSPoint(x: 536, y: 858),
        controlPoint2: NSPoint(x: 616, y: 904)
    )
    // Lower tucked edge
    p.curve(
        to: base,
        controlPoint1: NSPoint(x: 696, y: 808),
        controlPoint2: NSPoint(x: 618, y: 756)
    )
    p.close()
    return p
}

// MARK: - 1. Render eaten papaya body + cavity + seeds onto an isolated layer
// Punching the bite AFTER restoring the body clip eliminates any sub-pixel fringe!

let (fruitRep, fruitCtx) = makeBitmap(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = fruitCtx
let fcg = fruitCtx.cgContext

let bodyPath = makePapayaBodyPath()
let biteCenter = NSPoint(x: 696, y: 528)
let biteRadius: CGFloat = 128
let biteRect = NSRect(
    x: biteCenter.x - biteRadius,
    y: biteCenter.y - biteRadius,
    width: biteRadius * 2,
    height: biteRadius * 2
)
let bitePath = NSBezierPath(ovalIn: biteRect)

// Clip to papaya silhouette for body shading, cavity, seeds, and subtle directional rim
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
        from: NSPoint(x: 344, y: 720),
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
        from: NSPoint(x: 290, y: 720),
        to: NSPoint(x: 680, y: 240),
        options: []
    )
}
fcg.restoreGState()

// Delicate recessed inner seed cavity (rich warm terracotta-plum for crisp seed contrast)
let cavityPath = makeCavityPath()
fcg.saveGState()
fcg.addPath(cavityPath.cgPath)
fcg.clip()

if let cavGrad = NSGradient(
    colorsAndLocations:
        (srgb(0x9C2D1C), 0.0),
        (srgb(0x6D1B16), 0.56),
        (srgb(0x471012), 1.0)
) {
    cavGrad.draw(
        from: NSPoint(x: 416, y: 526),
        to: NSPoint(x: 492, y: 294),
        options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
    )
}

// Subtle inner recess shadow along upper-left cavity lip
fcg.saveGState()
let innerShadowPath = cavityPath.copy() as! NSBezierPath
innerShadowPath.transform(using: AffineTransform(translationByX: 4, byY: -6))
innerShadowPath.lineWidth = 14
srgb(0x28080A, alpha: 0.34).setStroke()
innerShadowPath.stroke()
fcg.restoreGState()
fcg.restoreGState() // end cavity clip

// Subtle warm rim catchlight along lower-right cavity lip
fcg.saveGState()
let lipStroke = cavityPath.cgPath.copy(
    strokingWithWidth: 4.5,
    lineCap: .round,
    lineJoin: .round,
    miterLimit: 1.0
)
fcg.addPath(lipStroke)
fcg.clip()
if let lipGrad = NSGradient(
    colorsAndLocations:
        (srgb(0xFFB86E, alpha: 0.0), 0.0),
        (srgb(0xFFD08C, alpha: 0.38), 0.85),
        (srgb(0xFFD08C, alpha: 0.16), 1.0)
) {
    lipGrad.draw(
        from: NSPoint(x: 386, y: 520),
        to: NSPoint(x: 520, y: 310),
        options: []
    )
}
fcg.restoreGState()

// 5 clean, balanced geometric dark-espresso papaya seeds with clear breathing room
let seeds: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
    (450, 480, 15.0),  // top center
    (422, 424, 15.8),  // upper-mid left
    (478, 422, 15.8),  // upper-mid right
    (426, 360, 15.2),  // lower-mid left
    (474, 358, 15.2)   // lower-mid right
]

for seed in seeds {
    let seedRect = NSRect(
        x: seed.x - seed.r,
        y: seed.y - seed.r,
        width: seed.r * 2,
        height: seed.r * 2
    )
    let seedPath = NSBezierPath(ovalIn: seedRect)

    // Crisp contact shadow beneath each seed
    fcg.saveGState()
    let sh = NSShadow()
    sh.shadowColor = NSColor.black.withAlphaComponent(0.38)
    sh.shadowOffset = NSSize(width: 0, height: -3)
    sh.shadowBlurRadius = 5
    sh.set()
    srgb(0x1C0C0E).setFill()
    seedPath.fill()
    fcg.restoreGState()

    // Subtle espresso radial depth
    if let seedGrad = NSGradient(
        starting: srgb(0x452826),
        ending: srgb(0x16090B)
    ) {
        seedGrad.draw(
            in: seedPath,
            relativeCenterPosition: NSPoint(x: -0.28, y: 0.30)
        )
    }

    // Minimalist specular glint dot
    let gR = seed.r * 0.28
    let gRect = NSRect(
        x: seed.x - seed.r * 0.35 - gR,
        y: seed.y + seed.r * 0.31 - gR,
        width: gR * 2,
        height: gR * 2
    )
    srgb(0xFFE8C4, alpha: 0.52).setFill()
    NSBezierPath(ovalIn: gRect).fill()
}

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

// MARK: - 2. Render full 1024x1024 macOS app icon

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

// Subtle top inner specular rim highlight on the squircle glass tile
let innerRimRect = bgRect.insetBy(dx: 2.0, dy: 2.0)
let innerRimPath = NSBezierPath(roundedRect: innerRimRect, xRadius: 223, yRadius: 223)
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
        from: NSPoint(x: 512, y: bgRect.maxY),
        to: NSPoint(x: 512, y: bgRect.minY),
        options: []
    )
}
cg.restoreGState()

// Draw stem behind top of papaya body (with soft shadow)
let stemPath = makeStemPath()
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
let leafPath = makeLeafPath()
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
veinPath.move(to: NSPoint(x: 540, y: 774))
veinPath.curve(
    to: NSPoint(x: 696, y: 888),
    controlPoint1: NSPoint(x: 598, y: 812),
    controlPoint2: NSPoint(x: 650, y: 848)
)
veinPath.lineWidth = 3.5
veinPath.lineCapStyle = .round
srgb(0xE8F8B8, alpha: 0.34).setStroke()
veinPath.stroke()

// Subtle darker lower-half tint for crisp geometric dimensionality
let leafLower = NSBezierPath()
leafLower.move(to: NSPoint(x: 540, y: 774))
leafLower.curve(
    to: NSPoint(x: 696, y: 888),
    controlPoint1: NSPoint(x: 598, y: 812),
    controlPoint2: NSPoint(x: 650, y: 848)
)
leafLower.curve(
    to: NSPoint(x: 540, y: 774),
    controlPoint1: NSPoint(x: 696, y: 808),
    controlPoint2: NSPoint(x: 618, y: 756)
)
leafLower.close()
srgb(0x1E5434, alpha: 0.16).setFill()
leafLower.fill()
cg.restoreGState()

cg.restoreGState() // end bgPath clip

// Ultra-fine crisp outer squircle hairline for dark-on-dark dock separation
cg.saveGState()
bgPath.lineWidth = 1.5
srgb(0xFFFFFF, alpha: 0.08).setStroke()
bgPath.stroke()
cg.restoreGState()

NSGraphicsContext.restoreGraphicsState()

let outURL = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(
    at: outURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outURL)
print("Generated icon at \(outPath)")
