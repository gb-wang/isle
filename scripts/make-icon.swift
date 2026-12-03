// Draws the app icon and writes Isle/Assets.xcassets/AppIcon.appiconset.
// Run from the repo root: swift scripts/make-icon.swift
import AppKit

let canvas: CGFloat = 1024

func drawIcon(in context: CGContext) {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
        )
    }

    // Body on the macOS icon grid: 824 pt square, centered, continuous-ish corners.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    context.addPath(bodyPath)
    context.setFillColor(color(0x15171C))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    let background = CGGradient(colorsSpace: colorSpace, colors: [color(0x2B3040), color(0x0C0D11)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A soft warm glow under the island, like light from the artwork.
    let glow = CGGradient(colorsSpace: colorSpace, colors: [color(0xFF7A59, 0.35), color(0xFF7A59, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0,
                               endCenter: CGPoint(x: 512, y: 560), endRadius: 420, options: [])
    context.restoreGState()

    // Hairline highlight around the body.
    context.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.setStrokeColor(color(0xFFFFFF, 0.10))
    context.setLineWidth(3)
    context.strokePath()

    // The island.
    let island = CGRect(x: 232, y: 500, width: 560, height: 150)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x000000, 0.6))
    context.addPath(CGPath(roundedRect: island, cornerWidth: 75, cornerHeight: 75, transform: nil))
    context.setFillColor(color(0x000000))
    context.fillPath()
    context.restoreGState()

    let accent = CGGradient(colorsSpace: colorSpace, colors: [color(0xFFB347), color(0xFF5E7E)] as CFArray, locations: [0, 1])!

    // Artwork square on the left.
    let art = CGRect(x: island.minX + 38, y: island.midY - 37, width: 74, height: 74)
    context.saveGState()
    context.addPath(CGPath(roundedRect: art, cornerWidth: 18, cornerHeight: 18, transform: nil))
    context.clip()
    context.drawLinearGradient(accent, start: CGPoint(x: art.minX, y: art.maxY), end: CGPoint(x: art.maxX, y: art.minY), options: [])
    context.restoreGState()

    // Level bars on the right.
    let heights: [CGFloat] = [46, 82, 60, 96]
    let barWidth: CGFloat = 16
    let spacing: CGFloat = 12
    let barsWidth = barWidth * CGFloat(heights.count) + spacing * CGFloat(heights.count - 1)
    var x = island.maxX - 44 - barsWidth
    context.saveGState()
    for height in heights {
        let bar = CGRect(x: x, y: island.midY - height / 2, width: barWidth, height: height)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        x += barWidth + spacing
    }
    context.clip()
    context.drawLinearGradient(accent, start: CGPoint(x: island.maxX - 44 - barsWidth, y: island.maxY),
                               end: CGPoint(x: island.maxX - 44, y: island.minY), options: [])
    context.restoreGState()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    let context = graphics.cgContext
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    drawIcon(in: context)
    graphics.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: "Isle/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try Data(#"{ "info" : { "author" : "xcode", "version" : 1 } }"#.utf8)
    .write(to: folder.deletingLastPathComponent().appendingPathComponent("Contents.json"))

var images: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(size: points * scale).write(to: folder.appendingPathComponent(name))
        images.append(#"{ "idiom" : "mac", "size" : "\#(points)x\#(points)", "scale" : "\#(scale)x", "filename" : "\#(name)" }"#)
    }
}
let contents = "{\n  \"images\" : [\n    " + images.joined(separator: ",\n    ") + "\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try Data(contents.utf8).write(to: folder.appendingPathComponent("Contents.json"))
print("Wrote \(folder.path)")
