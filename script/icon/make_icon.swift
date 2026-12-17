// Renders the safari3000 app icon (1024×1024 PNG).
// Usage: swift script/icon/make_icon.swift <output.png>
import AppKit
import CoreImage

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ci = CIContext(options: [.workingColorSpace: cs])

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
                                         CGFloat(hex & 0xFF) / 255, a])!
}
func makeContext() -> CGContext {
    CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func rounded(_ r: CGRect, _ radius: CGFloat, _ t: CGAffineTransform = .identity) -> CGPath {
    var t = t
    return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: &t)
}

// Full-bleed body: the rounded square fills the whole canvas, no margin.
let body = CGRect(x: 0, y: 0, width: size, height: size)
let bodyPath = rounded(body, 230)

// 1. Background: one calm hue, light at the top, deep at the bottom, plus soft light for the glass to refract.
let bgCtx = makeContext()
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x4FB0FF), rgb(0x1A6BFF), rgb(0x0A2FB8)] as CFArray,
                    locations: [0, 0.55, 1])!
bgCtx.drawLinearGradient(bg, start: CGPoint(x: 512, y: size), end: CGPoint(x: 512, y: 0),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
for (c, p, r) in [(rgb(0x9FE0FF, 0.55), CGPoint(x: 260, y: 880), 460.0),
                  (rgb(0x062080, 0.5), CGPoint(x: 860, y: 140), 440.0)] {
    let g = CGGradient(colorsSpace: cs, colors: [c, c.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    bgCtx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
}
let bgImage = bgCtx.makeImage()!

// Frosted, slightly magnified copy of the background: what you see through the glass.
func frosted(zoom: CGFloat, around c: CGPoint) -> CGImage {
    let src = CIImage(cgImage: bgImage)
    let z = CGAffineTransform(translationX: -c.x, y: -c.y).scaledBy(x: zoom, y: zoom).translatedBy(x: c.x / zoom, y: c.y / zoom)
    let img = src.clampedToExtent().transformed(by: CGAffineTransform(translationX: -c.x, y: -c.y)
        .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
        .concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
        .applyingGaussianBlur(sigma: 34)
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1, kCIInputBrightnessKey: 0.08])
        .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    _ = z
    return ci.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: cs)!
}

let ctx = makeContext()
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
ctx.draw(bgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

// 2. A liquid-glass slab.
func glass(_ path: CGPath, center: CGPoint, lightAngleTopLeft: Bool = true) {
    // Soft shadow under the slab.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 60, color: rgb(0x001050, 0.4))
    ctx.addPath(path); ctx.setFillColor(rgb(0xFFFFFF, 0.01)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    ctx.draw(frosted(zoom: 1.12, around: center), in: CGRect(x: 0, y: 0, width: size, height: size))
    ctx.setFillColor(rgb(0xFFFFFF, 0.16)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    // Top sheen.
    let box = path.boundingBox
    let sheen = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF, 0.42), rgb(0xFFFFFF, 0.0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.midX, y: box.midY), options: [])
    ctx.restoreGState()

    // Rim: bright top-left edge fading to a faint bottom-right edge.
    ctx.saveGState()
    ctx.addPath(path.copy(strokingWithWidth: 9, lineCap: .round, lineJoin: .round, miterLimit: 1)); ctx.clip()
    let rim = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF, 0.95), rgb(0xFFFFFF, 0.15), rgb(0xFFFFFF, 0.6)] as CFArray,
                         locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(rim, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
    ctx.restoreGState()
}

// Back slab (the next tab group) and the front slab being swiped.
let backCenter = CGPoint(x: 790, y: 540)
glass(rounded(CGRect(x: -320, y: -380, width: 640, height: 760), 140,
              CGAffineTransform(translationX: backCenter.x, y: backCenter.y).rotated(by: -10 * .pi / 180)),
      center: backCenter)
let frontCenter = CGPoint(x: 420, y: 490)
glass(rounded(CGRect(x: -350, y: -410, width: 700, height: 820), 150,
              CGAffineTransform(translationX: frontCenter.x, y: frontCenter.y).rotated(by: 6 * .pi / 180)),
      center: frontCenter)

// 3. Bold white chevron on the front slab.
let config = NSImage.SymbolConfiguration(pointSize: 470, weight: .black)
let symbol = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
var rect = CGRect(origin: .zero, size: symbol.size)
let cg = symbol.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
let symSize = CGSize(width: symbol.size.width * 1.0, height: symbol.size.height * 1.0)
ctx.saveGState()
ctx.translateBy(x: frontCenter.x - 6, y: frontCenter.y)
ctx.rotate(by: 6 * .pi / 180)
let symRect = CGRect(x: -symSize.width / 2, y: -symSize.height / 2, width: symSize.width, height: symSize.height)
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: rgb(0x00205A, 0.4))
ctx.clip(to: symRect, mask: cg)
ctx.setFillColor(rgb(0xFFFFFF)); ctx.fill(symRect)
ctx.restoreGState()

ctx.restoreGState()
// Thin light edge around the whole icon.
ctx.addPath(rounded(body.insetBy(dx: 2, dy: 2), 228))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.22)); ctx.setLineWidth(4); ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
