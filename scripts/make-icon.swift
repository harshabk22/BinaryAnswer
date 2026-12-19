// Renders Resources/AppIcon.icns: a minimal dark macOS-grid tile with a
// crisp geometric "0/1" symbol. Run: scripts/make-icon.sh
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

    // Subtle drop shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 28 * u,
                  color: CGColor(gray: 0, alpha: 0.38))
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Tile background gradient.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let grad = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1),
        CGColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    // Fine inner rim for crisp edge separation on dark wallpapers.
    ctx.addPath(tilePath)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
    ctx.setLineWidth(6 * u)
    ctx.strokePath()

    // Geometric "0/1" symbol, optically centered on the tile.
    let stroke = 54 * u
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(stroke)

    let white = CGColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1)
    let green = CGColor(red: 0.55, green: 0.93, blue: 0.64, alpha: 1)

    let midY = tile.midY
    let h = 290 * u
    let bottomY = midY - h / 2
    let topY = midY + h / 2

    // "0": balanced rounded oval on the left.
    let zeroRect = CGRect(x: 283 * u, y: bottomY, width: 170 * u, height: h)
    let zeroPath = CGPath(roundedRect: zeroRect, cornerWidth: 85 * u, cornerHeight: 85 * u, transform: nil)
    ctx.setStrokeColor(white)
    ctx.addPath(zeroPath)
    ctx.strokePath()

    // "/": diagonal accent stroke in HUD high-confidence green.
    ctx.setStrokeColor(green)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 507 * u, y: bottomY - 22 * u))
    ctx.addLine(to: CGPoint(x: 597 * u, y: topY + 22 * u))
    ctx.strokePath()

    // "1": crisp geometric stem with subtle top flag.
    ctx.setStrokeColor(white)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 677 * u, y: topY - 62 * u))
    ctx.addLine(to: CGPoint(x: 741 * u, y: topY))
    ctx.addLine(to: CGPoint(x: 741 * u, y: bottomY))
    ctx.strokePath()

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
