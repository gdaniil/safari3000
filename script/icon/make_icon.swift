// Renders the safari3000 app icon (1024×1024 PNG).
// Matches the badge in OnboardingWindow.swift: `rectangle.stack` on a blue gradient.
// Usage: swift script/icon/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// Full-bleed rounded square; same 15/64 corner ratio as the onboarding badge.
let body = CGRect(x: 0, y: 0, width: size, height: size)
let bodyPath = CGPath(roundedRect: body, cornerWidth: size * 15 / 64, cornerHeight: size * 15 / 64, transform: nil)

ctx.addPath(bodyPath); ctx.clip()
let gradient = CGGradient(colorsSpace: cs, colors: [color(0.35, 0.62, 1.0), color(0.0, 0.38, 0.95)] as CFArray,
                          locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: .zero, options: [])

// `rectangle.stack`, medium weight, 30/64 of the badge size.
let config = NSImage.SymbolConfiguration(pointSize: size * 30 / 64, weight: .medium)
let symbol = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
var proposed = CGRect(origin: .zero, size: symbol.size)
let mask = symbol.cgImage(forProposedRect: &proposed, context: nil, hints: nil)!
let symRect = CGRect(x: (size - symbol.size.width) / 2, y: (size - symbol.size.height) / 2,
                     width: symbol.size.width, height: symbol.size.height)
ctx.clip(to: symRect, mask: mask)
ctx.setFillColor(color(1, 1, 1)); ctx.fill(symRect)

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
