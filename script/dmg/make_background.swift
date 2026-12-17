// Renders the DMG window background (660×570 pt) at a given scale.
// Icon slots: safari3000.app centered at (170, 165), Applications at (490, 165),
// and "Terminal command.txt" at (330, 470), in Finder's top-left coordinates;
// package_release.sh places the icons there.
// Usage: swift script/dmg/make_background.swift <output.png> [scale]
import AppKit

let W: CGFloat = 660, H: CGFloat = 570
let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "background.png"
let scale = args.count > 2 ? CGFloat(Double(args[2]) ?? 1) : 1

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let cg = NSGraphicsContext.current!.cgContext
// Work in top-left coordinates, like Finder.
cg.translateBy(x: 0, y: H); cg.scaleBy(x: 1, y: -1)
let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
NSGraphicsContext.current = flipped

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
}
func text(_ s: String, _ font: NSFont, _ color: NSColor, centerX: CGFloat, y: CGFloat, kern: CGFloat = 0) {
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    a.draw(at: NSPoint(x: centerX - a.size().width / 2, y: y))
}

// Background: soft sky-to-cream gradient with a faint dot grid.
NSGradient(colors: [rgb(0xE9F1FF), rgb(0xFBF8F1)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
rgb(0x2F6FEB, 0.07).setFill()
for gx in stride(from: CGFloat(12), to: W, by: 22) {
    for gy in stride(from: CGFloat(12), to: H, by: 22) {
        NSBezierPath(ovalIn: NSRect(x: gx - 1, y: gy - 1, width: 2, height: 2)).fill()
    }
}

// Floating "tab group" stacks, echoing the app icon, tilted as if mid-swipe.
func stack(at c: CGPoint, size: CGFloat, angle: CGFloat, color: NSColor) {
    cg.saveGState()
    cg.translateBy(x: c.x, y: c.y); cg.rotate(by: angle * .pi / 180)
    let w = size, h = size * 0.72, r = size * 0.16
    for i in (0..<3).reversed() {
        let inset = CGFloat(i) * size * 0.1, lift = CGFloat(i) * size * 0.13
        let rect = NSRect(x: -w / 2 + inset, y: -h / 2 - lift, width: w - inset * 2, height: h)
        color.withAlphaComponent(i == 0 ? 1 : (i == 1 ? 0.6 : 0.35)).setFill()
        NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
    }
    cg.restoreGState()
}
stack(at: CGPoint(x: 52, y: 70), size: 46, angle: -14, color: rgb(0xFF8FB1, 0.55))
stack(at: CGPoint(x: 612, y: 58), size: 38, angle: 12, color: rgb(0xFFC94D, 0.6))
stack(at: CGPoint(x: 618, y: 214), size: 30, angle: -8, color: rgb(0x5ED6A0, 0.55))
stack(at: CGPoint(x: 40, y: 206), size: 26, angle: 18, color: rgb(0x8C7CFF, 0.5))

// Little four-point sparkles.
func sparkle(_ c: CGPoint, _ r: CGFloat, _ color: NSColor) {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: c.x, y: c.y - r))
    p.curve(to: NSPoint(x: c.x + r, y: c.y), controlPoint1: NSPoint(x: c.x + r * 0.12, y: c.y - r * 0.12), controlPoint2: NSPoint(x: c.x + r * 0.12, y: c.y - r * 0.12))
    p.curve(to: NSPoint(x: c.x, y: c.y + r), controlPoint1: NSPoint(x: c.x + r * 0.12, y: c.y + r * 0.12), controlPoint2: NSPoint(x: c.x + r * 0.12, y: c.y + r * 0.12))
    p.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - r * 0.12, y: c.y + r * 0.12), controlPoint2: NSPoint(x: c.x - r * 0.12, y: c.y + r * 0.12))
    p.curve(to: NSPoint(x: c.x, y: c.y - r), controlPoint1: NSPoint(x: c.x - r * 0.12, y: c.y - r * 0.12), controlPoint2: NSPoint(x: c.x - r * 0.12, y: c.y - r * 0.12))
    color.setFill(); p.fill()
}
sparkle(CGPoint(x: 140, y: 40), 7, rgb(0xFFB800, 0.8))
sparkle(CGPoint(x: 520, y: 98), 5, rgb(0x2F6FEB, 0.5))
sparkle(CGPoint(x: 560, y: 34), 4, rgb(0xFF5C8A, 0.6))
sparkle(CGPoint(x: 92, y: 118), 4, rgb(0x2F6FEB, 0.4))

// Title and subtitle.
let titleFont = rounded(27, .heavy)
let t1 = NSAttributedString(string: "Install ", attributes: [.font: titleFont, .foregroundColor: rgb(0x1B2235)])
let t2 = NSAttributedString(string: "safari", attributes: [.font: titleFont, .foregroundColor: rgb(0x1B2235)])
let t3 = NSAttributedString(string: "3000", attributes: [.font: titleFont, .foregroundColor: rgb(0x0A66F0)])
let titleW = t1.size().width + t2.size().width + t3.size().width
var tx = W / 2 - titleW / 2
for part in [t1, t2, t3] { part.draw(at: NSPoint(x: tx, y: 26)); tx += part.size().width }
text("Drag the app onto Applications — and swipe away", rounded(13.5, .medium), rgb(0x5B6478), centerX: W / 2, y: 64)

// Curved dashed arrow from the app slot to the Applications slot.
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 254, y: 165))
arrow.curve(to: NSPoint(x: 398, y: 165), controlPoint1: NSPoint(x: 290, y: 115), controlPoint2: NSPoint(x: 362, y: 115))
arrow.lineWidth = 4.5; arrow.lineCapStyle = .round
arrow.setLineDash([0.1, 10], count: 2, phase: 0)
rgb(0x0A66F0).setStroke(); arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 405, y: 175))
head.line(to: NSPoint(x: 388.5, y: 166.5))
head.line(to: NSPoint(x: 401.5, y: 157))
head.close()
head.lineJoinStyle = .round; head.lineWidth = 3
rgb(0x0A66F0).setFill(); rgb(0x0A66F0).setStroke(); head.fill(); head.stroke()

// Terminal card with the quarantine command.
let card = NSRect(x: 40, y: 272, width: W - 80, height: 128)
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: 6), blur: 18, color: rgb(0x0B1A3A, 0.25).cgColor)
rgb(0x1A1D26).setFill()
NSBezierPath(roundedRect: card, xRadius: 14, yRadius: 14).fill()
cg.restoreGState()
for (i, c) in [rgb(0xFF5F57), rgb(0xFEBC2E), rgb(0x28C840)].enumerated() {
    c.setFill()
    NSBezierPath(ovalIn: NSRect(x: card.minX + 16 + CGFloat(i) * 17, y: card.minY + 13, width: 11, height: 11)).fill()
}
let label = NSAttributedString(string: "Mac says it can't open the app?", attributes: [
    .font: rounded(12, .semibold), .foregroundColor: rgb(0xC9D1E3)])
label.draw(at: NSPoint(x: card.minX + 76, y: card.minY + 10))

let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
let cmd = NSMutableAttributedString()
for (s, c) in [("$ ", 0x28C840), ("xattr ", 0x7FB4FF), ("-dr ", 0xFFC94D), ("com.apple.quarantine ", 0xF0F3FA),
               ("/Applications/safari3000.app", 0xFF8FB1)] as [(String, UInt32)] {
    cmd.append(NSAttributedString(string: s, attributes: [.font: mono, .foregroundColor: rgb(c)]))
}
let cmdBox = NSRect(x: card.minX + 16, y: card.minY + 36, width: card.width - 32, height: 30)
rgb(0xFFFFFF, 0.06).setFill()
NSBezierPath(roundedRect: cmdBox, xRadius: 8, yRadius: 8).fill()
cmd.draw(at: NSPoint(x: cmdBox.minX + 12, y: cmdBox.midY - cmd.size().height / 2))

let note = NSMutableParagraphStyle(); note.lineSpacing = 2
NSAttributedString(string: "Run this once in Terminal after copying the app. It only removes the “downloaded from the internet” tag from safari3000 — nothing else on your Mac changes.",
                   attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: rgb(0x9AA3B8), .paragraphStyle: note])
    .draw(in: NSRect(x: card.minX + 18, y: card.minY + 76, width: card.width - 36, height: 44))


// Hint pointing at the "Terminal command.txt" file below the card.
let hintFont = rounded(13, .bold)
let hint = NSAttributedString(string: "copy it from here", attributes: [.font: hintFont, .foregroundColor: rgb(0x0A66F0)])
hint.draw(at: NSPoint(x: 410, y: 440))
let hintArrow = NSBezierPath()
hintArrow.move(to: NSPoint(x: 432, y: 462))
hintArrow.curve(to: NSPoint(x: 396, y: 478), controlPoint1: NSPoint(x: 428, y: 476), controlPoint2: NSPoint(x: 414, y: 480))
hintArrow.lineWidth = 2.5; hintArrow.lineCapStyle = .round
rgb(0x0A66F0).setStroke(); hintArrow.stroke()
let hintHead = NSBezierPath()
hintHead.move(to: NSPoint(x: 390, y: 478))
hintHead.line(to: NSPoint(x: 399, y: 471))
hintHead.line(to: NSPoint(x: 398, y: 485))
hintHead.close(); hintHead.lineJoinStyle = .round; hintHead.lineWidth = 2
rgb(0x0A66F0).setFill(); hintHead.fill(); hintHead.stroke()
sparkle(CGPoint(x: 560, y: 452), 6, rgb(0xFFB800, 0.8))
sparkle(CGPoint(x: 120, y: 500), 5, rgb(0xFF5C8A, 0.55))
stack(at: CGPoint(x: 80, y: 456), size: 34, angle: 10, color: rgb(0x7FB4FF, 0.55))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
