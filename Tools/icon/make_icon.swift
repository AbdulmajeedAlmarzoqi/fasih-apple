// Renders Fasih's app icon: the word فصيح in Thuluth calligraphy over a deep green-teal
// gradient, with sound waves rising from it.  usage: swift make_icon.swift OUT_DIR
import AppKit
import CoreText
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments[1])

func render(size: Int, dark: Bool, rounded: Bool) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rect = CGRect(x: 0, y: 0, width: s, height: s)
    if rounded {
        // macOS icons carry their own rounded square with a margin
        let inset = s * 0.1
        let r = rect.insetBy(dx: inset, dy: inset)
        let path = CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.width * 0.225, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path); ctx.clip()
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: r.width / s, y: r.height / s)
    }
    let top = dark ? CGColor(srgbRed: 0.02, green: 0.13, blue: 0.16, alpha: 1) : CGColor(srgbRed: 0.03, green: 0.20, blue: 0.25, alpha: 1)
    let bottom = dark ? CGColor(srgbRed: 0.05, green: 0.36, blue: 0.32, alpha: 1) : CGColor(srgbRed: 0.04, green: 0.55, blue: 0.47, alpha: 1)
    let grad = CGGradient(colorsSpace: cs, colors: [bottom, top] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: s * 0.2, y: 0), end: CGPoint(x: s * 0.8, y: s), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // soft glow behind the word
    let glow = CGGradient(colorsSpace: cs, colors: [CGColor(srgbRed: 0.55, green: 0.95, blue: 0.85, alpha: dark ? 0.18 : 0.28),
                                                     CGColor(srgbRed: 0.55, green: 0.95, blue: 0.85, alpha: 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: s * 0.5, y: s * 0.46), startRadius: 0,
                           endCenter: CGPoint(x: s * 0.5, y: s * 0.46), endRadius: s * 0.48, options: [])
    // sound waves
    ctx.setLineCap(.round)
    for k in 0..<3 {
        let radius = s * (0.27 + CGFloat(k) * 0.075)
        ctx.setStrokeColor(CGColor(srgbRed: 0.75, green: 1, blue: 0.93, alpha: 0.5 - CGFloat(k) * 0.13))
        ctx.setLineWidth(s * 0.022)
        ctx.addArc(center: CGPoint(x: s * 0.5, y: s * 0.36), radius: radius, startAngle: .pi * 0.30, endAngle: .pi * 0.70, clockwise: false)
        ctx.strokePath()
    }
    // the word
    let fontName = "DiwanThuluth" as CFString
    var font = CTFontCreateWithName(fontName, s * 0.36, nil)
    if (CTFontCopyFamilyName(font) as String).lowercased().contains("lastresort") { font = CTFontCreateWithName("GeezaPro-Bold" as CFString, s * 0.28, nil) }
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "فصيح", attributes: attrs))
    let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.02, color: CGColor(gray: 0, alpha: 0.35))
    ctx.textPosition = CGPoint(x: (s - b.width) / 2 - b.minX, y: s * 0.36 - b.midY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    return rep.representation(using: .png, properties: [:])!
}

try render(size: 1024, dark: false, rounded: false).write(to: out.appendingPathComponent("icon-1024.png"))
try render(size: 1024, dark: true, rounded: false).write(to: out.appendingPathComponent("icon-1024-dark.png"))
for n in [16, 32, 64, 128, 256, 512, 1024] {
    try render(size: n, dark: false, rounded: true).write(to: out.appendingPathComponent("mac-\(n).png"))
}
print("icons written")
