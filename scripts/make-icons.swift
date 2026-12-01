// Usage: swift scripts/make-icons.swift
// Draws the Banana Intelligence logo (a banana with a bite taken out) and writes every icon asset.
import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

/// Peeled banana with a bite, in a 1024 x 1024 space (origin bottom-left).
struct Banana {
    var flesh: CGPath
    var peel: CGPath
    var sideFlaps: CGPath
    var frontFlap: CGPath

    var silhouette: CGPath { flesh.union(peel).union(sideFlaps).union(frontFlap) }

    func applying(_ transform: CGAffineTransform) -> Banana {
        var t = transform
        return Banana(
            flesh: flesh.copy(using: &t)!, peel: peel.copy(using: &t)!,
            sideFlaps: sideFlaps.copy(using: &t)!, frontFlap: frontFlap.copy(using: &t)!)
    }
}

func banana() -> Banana {
    // Exposed fruit: a rounded column with a bite out of the top-right.
    let column = CGPath(roundedRect: CGRect(x: 430, y: 420, width: 164, height: 450), cornerWidth: 82, cornerHeight: 82, transform: nil)
    let bite = CGPath(ellipseIn: CGRect(x: 536, y: 680, width: 184, height: 184), transform: nil)
    let nibble = CGPath(ellipseIn: CGRect(x: 548, y: 812, width: 96, height: 96), transform: nil)
    let flesh = column.subtracting(bite).subtracting(nibble)

    // Unpeeled lower part, tapering to the stem tip.
    let peel = CGMutablePath()
    peel.move(to: CGPoint(x: 414, y: 520))
    peel.addCurve(to: CGPoint(x: 486, y: 178), control1: CGPoint(x: 410, y: 380), control2: CGPoint(x: 440, y: 240))
    peel.addQuadCurve(to: CGPoint(x: 538, y: 178), control: CGPoint(x: 512, y: 150))
    peel.addCurve(to: CGPoint(x: 610, y: 520), control1: CGPoint(x: 584, y: 240), control2: CGPoint(x: 614, y: 380))
    peel.closeSubpath()

    // Peel strips folded outward on both sides.
    let flaps = CGMutablePath()
    flaps.move(to: CGPoint(x: 418, y: 540))
    flaps.addCurve(to: CGPoint(x: 196, y: 372), control1: CGPoint(x: 330, y: 560), control2: CGPoint(x: 236, y: 500))
    flaps.addCurve(to: CGPoint(x: 440, y: 400), control1: CGPoint(x: 290, y: 400), control2: CGPoint(x: 360, y: 440))
    flaps.closeSubpath()
    flaps.move(to: CGPoint(x: 606, y: 540))
    flaps.addCurve(to: CGPoint(x: 828, y: 372), control1: CGPoint(x: 694, y: 560), control2: CGPoint(x: 788, y: 500))
    flaps.addCurve(to: CGPoint(x: 584, y: 400), control1: CGPoint(x: 734, y: 400), control2: CGPoint(x: 664, y: 440))
    flaps.closeSubpath()

    // Front strip hanging down over the peel.
    let front = CGMutablePath()
    front.move(to: CGPoint(x: 440, y: 548))
    front.addQuadCurve(to: CGPoint(x: 584, y: 548), control: CGPoint(x: 512, y: 572))
    front.addCurve(to: CGPoint(x: 512, y: 300), control1: CGPoint(x: 590, y: 440), control2: CGPoint(x: 556, y: 340))
    front.addCurve(to: CGPoint(x: 440, y: 548), control1: CGPoint(x: 468, y: 340), control2: CGPoint(x: 434, y: 440))
    front.closeSubpath()

    let tilt = CGAffineTransform(translationX: 512, y: 512).rotated(by: -0.16).translatedBy(x: -512, y: -524)
    return Banana(flesh: flesh, peel: peel, sideFlaps: flaps, frontFlap: front).applying(tilt)
}

func makeContext(_ size: Int) -> CGContext {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    return context
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
}

/// Full-color app icon: soft light tile, yellow banana.
func appIcon(_ size: Int) -> CGImage {
    let context = makeContext(size)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, alpha: 0.28))
    context.addPath(tile)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.drawLinearGradient(
        gradient([color(0xFFFFFF), color(0xF1F1F4)]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    let fruit = banana().applying(
        CGAffineTransform(translationX: 512, y: 512).scaledBy(x: 0.84, y: 0.84).translatedBy(x: -512, y: -512))
    func fill(_ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint, shadow: CGColor? = nil) {
        if let shadow {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: shadow)
            context.addPath(path)
            context.setFillColor(colors[0])
            context.fillPath()
            context.restoreGState()
        }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient(colors), start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
    let top = CGPoint(x: 512, y: 860), bottom = CGPoint(x: 512, y: 200)
    fill(fruit.sideFlaps, [color(0xFFC400), color(0xF5A800)], from: top, to: bottom, shadow: color(0xB07800, alpha: 0.30))
    fill(fruit.flesh, [color(0xFFF2C2), color(0xFFE08A)], from: top, to: CGPoint(x: 512, y: 480), shadow: color(0xB07800, alpha: 0.22))
    fill(fruit.peel, [color(0xFFD60A), color(0xFFBE00)], from: CGPoint(x: 512, y: 560), to: bottom, shadow: color(0xB07800, alpha: 0.30))
    fill(fruit.frontFlap, [color(0xFFE45C), color(0xFFD015)], from: CGPoint(x: 512, y: 570), to: CGPoint(x: 512, y: 300), shadow: color(0x9A6800, alpha: 0.35))
    return context.makeImage()!
}

/// Monochrome glyph; `padding` is the empty margin as a fraction of the canvas.
func glyph(_ size: Int, fill: CGColor, padding: CGFloat) -> CGImage {
    let context = makeContext(size)
    let scale = 1.3 * (1 - padding * 2)
    let fruit = banana().applying(
        CGAffineTransform(translationX: 512, y: 512).scaledBy(x: scale, y: scale).translatedBy(x: -512, y: -512))
    // Peel is solid, the exposed fruit is an outline, so the glyph still reads as "peeled" in one color.
    context.setFillColor(fill)
    context.addPath(fruit.peel.union(fruit.sideFlaps).union(fruit.frontFlap))
    context.fillPath()
    context.addPath(fruit.flesh.subtracting(fruit.peel).subtracting(fruit.frontFlap))
    context.setStrokeColor(fill)
    context.setLineWidth(46)
    context.setLineJoin(.round)
    context.strokePath()
    return context.makeImage()!
}

func write(_ image: CGImage, _ path: String) {
    let url = root.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

func writeJSON(_ object: Any, _ path: String) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: root.appendingPathComponent(path))
}

// App icon set.
let iconDir = "App/Resources/Assets.xcassets/AppIcon.appiconset"
var images: [[String: String]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    write(appIcon(points * scale), "\(iconDir)/\(name)")
    images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
}
writeJSON(["images": images, "info": ["author": "xcode", "version": 1]], "\(iconDir)/Contents.json")

// Menu bar template image.
let menuDir = "App/Resources/Assets.xcassets/MenuBarIcon.imageset"
for scale in [1, 2, 3] {
    write(glyph(18 * scale, fill: color(0x000000), padding: 0.04), "\(menuDir)/menubar\(scale == 1 ? "" : "@\(scale)x").png")
}
writeJSON(
    [
        "images": [1, 2, 3].map { ["filename": "menubar\($0 == 1 ? "" : "@\($0)x").png", "idiom": "universal", "scale": "\($0)x"] },
        "info": ["author": "xcode", "version": 1],
        "properties": ["template-rendering-intent": "template"],
    ], "\(menuDir)/Contents.json")
writeJSON(["info": ["author": "xcode", "version": 1]], "App/Resources/Assets.xcassets/Contents.json")

// Browser extension icons (full color) and toolbar glyphs.
for size in [16, 32, 48, 96, 128, 256, 512] { write(appIcon(size), "WebExtension/icons/icon-\(size).png") }
for size in [16, 19, 32, 38, 48, 72] { write(glyph(size, fill: color(0x5F6368), padding: 0.02), "WebExtension/icons/toolbar-\(size).png") }

// Preview for docs / README.
write(appIcon(1024), "docs/logo.png")
print("icons written")
