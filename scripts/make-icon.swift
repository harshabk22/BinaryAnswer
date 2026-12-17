// Renders Resources/AppIcon.icns: a dark macOS-grid tile, the notch, and the
// answer pill (white dot + "TRUE"). Run: scripts/make-icon.sh
import AppKit
import CoreGraphics

let out = CommandLine.arguments[1]   // .iconset directory

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let u = s / 1024                              // design units: 1024 grid
    // macOS icon grid: 824pt tile inset 100pt, corner ~185pt.
    let tile = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)

    // Drop shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 28 * u,
                  color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(tilePath); ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()

    // Tile gradient.
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let grad = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 0.20, green: 0.22, blue: 0.27, alpha: 1),
        CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    // Notch: black, hanging from the top edge.
    let notch = CGRect(x: 340 * u, y: tile.maxY - 150 * u, width: 344 * u, height: 190 * u)
    ctx.addPath(CGPath(roundedRect: notch, cornerWidth: 60 * u, cornerHeight: 60 * u, transform: nil))
    ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()

    // Answer pill under the notch.
    let pill = CGRect(x: 262 * u, y: 420 * u, width: 500 * u, height: 150 * u)
    let pillPath = CGPath(roundedRect: pill, cornerWidth: 75 * u, cornerHeight: 75 * u, transform: nil)
    ctx.addPath(pillPath); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
    ctx.addPath(pillPath); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
    ctx.setLineWidth(6 * u); ctx.strokePath()

    // White dot.
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: 318 * u, y: pill.midY - 26 * u, width: 52 * u, height: 52 * u))

    // "TRUE" in the system font, soft green, regular weight (matches the HUD).
    if px >= 64 {
        let font = NSFont.systemFont(ofSize: 92 * u, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 0.55, green: 0.93, blue: 0.64, alpha: 1)]
        let text = NSAttributedString(string: "TRUE", attributes: attrs)
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.textPosition = CGPoint(x: 410 * u, y: pill.midY - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, ctx)
    }
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! render(base * scale).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
