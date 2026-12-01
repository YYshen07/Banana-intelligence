// Usage: swift scripts/make-icons.swift
// Draws the Banana Intelligence logo (a banana with a bite taken out) and writes every icon asset.
import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

/// Banana silhouette in a 1024 x 1024 space (origin bottom-left).
func bananaPath() -> CGPath {
    let outer = CGPath(ellipseIn: CGRect(x: 512 - 400, y: 560 - 400, width: 800, height: 800), transform: nil)
    let inner = CGPath(ellipseIn: CGRect(x: 512 - 430, y: 800 - 430, width: 860, height: 860), transform: nil)
    var body = outer.subtracting(inner)
    // Blunt the two tips so they read as banana ends rather than a moon.
    let trim = CGPath(ellipseIn: CGRect(x: 512 - 372, y: 520 - 372, width: 744, height: 744), transform: nil)
    body = body.intersection(trim)
    // Stem on the right end.
    var stemTransform = CGAffineTransform(translationX: 858, y: 578).rotated(by: -0.62)
    let stem = CGPath(roundedRect: CGRect(x: -27, y: -30, width: 54, height: 118), cornerWidth: 15, cornerHeight: 15, transform: &stemTransform)
    body = body.union(stem)
    // The bite, taken out of the inner curve.
    let bite = CGPath(ellipseIn: CGRect(x: 340 - 84, y: 432 - 84, width: 168, height: 168), transform: nil)
    body = body.subtracting(bite)
    // Tilt for a livelier pose and re-center.
    var tilt = CGAffineTransform(translationX: 512, y: 512).rotated(by: 0.20).translatedBy(x: -512, y: -470)
    return body.copy(using: &tilt) ?? body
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

    var fit = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: 0.74, y: 0.74).translatedBy(x: -512, y: -512)
    let banana = bananaPath().copy(using: &fit)!
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: color(0xC98A00, alpha: 0.35))
    context.addPath(banana)
    context.setFillColor(color(0xFFD60A))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(banana)
    context.clip()
    context.drawLinearGradient(
        gradient([color(0xFFE766), color(0xFFD60A), color(0xFFB800)]), start: CGPoint(x: 300, y: 780), end: CGPoint(x: 700, y: 240), options: [])
    context.restoreGState()
    return context.makeImage()!
}

/// Monochrome glyph; `padding` is the empty margin as a fraction of the canvas.
func glyph(_ size: Int, fill: CGColor, padding: CGFloat) -> CGImage {
    let context = makeContext(size)
    let scale = 1.22 * (1 - padding * 2)
    var fit = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: scale, y: scale).translatedBy(x: -512, y: -512)
    context.addPath(bananaPath().copy(using: &fit)!)
    context.setFillColor(fill)
    context.fillPath()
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
