// Draws EditIt's app icon (warm mango squircle, a page of text and a caret) and writes every
// size the asset catalog needs.  Usage: swift scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appendingPathComponent("EditIt/Resources/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func draw(size: Int) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // Squircle on Apple's grid: 824 pt body inside 1024, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.28))
    ctx.addPath(shape); ctx.setFillColor(color(0xF5862A)); ctx.fillPath()
    ctx.restoreGState()

    // Mango gradient: golden top-left to deep orange bottom-right.
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(0xFFC94D), color(0xFF9A2E), color(0xEC5B1C)] as CFArray,
                              locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 940), end: CGPoint(x: 860, y: 90), options: [])
    // A soft highlight across the top, like the skin of the fruit.
    let shine = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(shine, startCenter: CGPoint(x: 360, y: 820), startRadius: 0,
                           endCenter: CGPoint(x: 360, y: 820), endRadius: 520, options: [])
    ctx.restoreGState()

    // The page, with a folded corner.
    let page = CGRect(x: 262, y: 214, width: 500, height: 600)
    let fold: CGFloat = 120
    let pagePath = CGMutablePath()
    pagePath.move(to: CGPoint(x: page.minX + 36, y: page.minY))
    pagePath.addLine(to: CGPoint(x: page.maxX - 36, y: page.minY))
    pagePath.addQuadCurve(to: CGPoint(x: page.maxX, y: page.minY + 36), control: CGPoint(x: page.maxX, y: page.minY))
    pagePath.addLine(to: CGPoint(x: page.maxX, y: page.maxY - fold))
    pagePath.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY))
    pagePath.addLine(to: CGPoint(x: page.minX + 36, y: page.maxY))
    pagePath.addQuadCurve(to: CGPoint(x: page.minX, y: page.maxY - 36), control: CGPoint(x: page.minX, y: page.maxY))
    pagePath.addLine(to: CGPoint(x: page.minX, y: page.minY + 36))
    pagePath.addQuadCurve(to: CGPoint(x: page.minX + 36, y: page.minY), control: CGPoint(x: page.minX, y: page.minY))
    pagePath.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x7A2E00, 0.35))
    ctx.addPath(pagePath); ctx.setFillColor(color(0xFFFBF5)); ctx.fillPath()
    ctx.restoreGState()
    let corner = CGMutablePath()
    corner.move(to: CGPoint(x: page.maxX, y: page.maxY - fold))
    corner.addLine(to: CGPoint(x: page.maxX - fold + 18, y: page.maxY - fold))
    corner.addQuadCurve(to: CGPoint(x: page.maxX - fold, y: page.maxY - fold + 18), control: CGPoint(x: page.maxX - fold, y: page.maxY - fold))
    corner.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY))
    corner.closeSubpath()
    ctx.addPath(corner); ctx.setFillColor(color(0xFFD9A8)); ctx.fillPath()

    // Lines of text: left-aligned code on top, right-aligned (RTL) lines below.
    func line(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ c: CGColor) {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil))
        ctx.setFillColor(c); ctx.fillPath()
    }
    let left = page.minX + 60, right = page.maxX - 60
    line(left, 668, 170, color(0xEC5B1C))
    line(left + 190, 668, 90, color(0xF5A623))
    line(left + 56, 600, 230, color(0x3B2A20, 0.75))
    line(left + 56, 532, 150, color(0xF5A623))
    line(left + 226, 532, 100, color(0x3B2A20, 0.75))
    line(right - 300, 432, 300, color(0x3B2A20, 0.55))
    line(right - 220, 364, 220, color(0x3B2A20, 0.55))
    line(right - 120, 296, 120, color(0xEC5B1C, 0.85))

    // The caret.
    ctx.addPath(CGPath(roundedRect: CGRect(x: right - 160, y: 276, width: 16, height: 74), cornerWidth: 8, cornerHeight: 8, transform: nil))
    ctx.setFillColor(color(0x2B1A10)); ctx.fillPath()
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
}

try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        write(draw(size: pixels), name)
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: iconset.appendingPathComponent("Contents.json"))
write(draw(size: 1024), "../../../../docs/icon.png")
print("Wrote \(iconset.path)")
