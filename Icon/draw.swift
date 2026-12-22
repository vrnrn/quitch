import AppKit

// Draws the app icon: a notch with a search caret, and two windows with one picked.
//   swift Icon/draw.swift <output.iconset>
func draw(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
    func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }
    func gradient(_ a: CGColor, _ b: CGColor, _ from: CGFloat, _ to: CGFloat) {
        let g = CGGradient(colorsSpace: nil, colors: [a, b] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: from), end: CGPoint(x: 512, y: to), options: [])
    }
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: color(0, 0, 0, 0.35))
    ctx.addPath(rounded(tile, 186)); ctx.setFillColor(color(0.1, 0.3, 0.9)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(rounded(tile, 186)); ctx.clip()
    gradient(color(0.35, 0.68, 1), color(0.08, 0.22, 0.85), 924, 100)

    // Back window
    ctx.addPath(rounded(CGRect(x: 450, y: 330, width: 350, height: 250), 40)); ctx.setFillColor(color(1, 1, 1, 0.38)); ctx.fillPath()
    // Picked window and its ring
    let front = CGRect(x: 244, y: 220, width: 400, height: 280)
    ctx.setShadow(offset: CGSize(width: 0, height: -8 * CGFloat(px) / 1024), blur: 40 * CGFloat(px) / 1024, color: color(0, 0.05, 0.3, 0.45))
    ctx.addPath(rounded(front, 44)); ctx.setFillColor(color(1, 1, 1)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(rounded(front.insetBy(dx: -30, dy: -30), 70)); ctx.setStrokeColor(color(1, 1, 1)); ctx.setLineWidth(20); ctx.strokePath()

    // Notch
    let left: CGFloat = 262, right: CGFloat = 762, bottom: CGFloat = 716, top: CGFloat = 924, ear: CGFloat = 40, r: CGFloat = 84
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: left - ear, y: top))
    notch.addQuadCurve(to: CGPoint(x: left, y: top - ear), control: CGPoint(x: left, y: top))
    notch.addLine(to: CGPoint(x: left, y: bottom + r))
    notch.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + r, y: bottom), radius: r)
    notch.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom + r), radius: r)
    notch.addLine(to: CGPoint(x: right, y: top - ear))
    notch.addQuadCurve(to: CGPoint(x: right + ear, y: top), control: CGPoint(x: right, y: top))
    notch.closeSubpath()
    ctx.addPath(notch); ctx.setFillColor(color(0.02, 0.02, 0.04)); ctx.fillPath()
    // Search caret and text
    ctx.addPath(rounded(CGRect(x: 340, y: 772, width: 20, height: 92), 10)); ctx.setFillColor(color(0.35, 0.68, 1)); ctx.fillPath()
    ctx.addPath(rounded(CGRect(x: 392, y: 800, width: 220, height: 36), 18)); ctx.setFillColor(color(1, 1, 1, 0.55)); ctx.fillPath()
    ctx.restoreGState()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
