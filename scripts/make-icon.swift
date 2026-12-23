// Draws the app icon in every size the asset catalog needs, plus docs/images/icon.png.
// Run from the repository root: swift scripts/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

/// Everything is laid out on a 1024-point canvas, with the margin macOS icons have.
func draw(_ c: CGContext, pixels: Int) {
    let small = pixels <= 32        // thicker lines, or they vanish
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024), blur: 24 * CGFloat(pixels) / 1024, color: color(0x000000, 0.35))
    c.addPath(tile); c.setFillColor(color(0x141a3c)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(gradient([(0, color(0x2b3a86)), (0.55, color(0x181f4d)), (1, color(0x0c1029))]),
                         start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.drawRadialGradient(gradient([(0, color(0x4f7bff, 0.38)), (1, color(0x4f7bff, 0))]),
                         startCenter: CGPoint(x: 512, y: 512), startRadius: 0, endCenter: CGPoint(x: 512, y: 512), endRadius: 430, options: [])
    c.restoreGState()
    if !small {
        c.saveGState()
        c.addPath(tile); c.clip()
        c.addPath(tile); c.setLineWidth(8); c.setStrokeColor(color(0xffffff, 0.16)); c.strokePath()
        c.restoreGState()
    }

    // The rewind arrow: runs anticlockwise and brightens towards its head.
    let centre = CGPoint(x: 512, y: 512), radius: CGFloat = 268, width: CGFloat = small ? 84 : 56
    let tail = 222 * CGFloat.pi / 180, head = (360 + 160) * CGFloat.pi / 180
    let arc = CGMutablePath()
    arc.addArc(center: centre, radius: radius, startAngle: tail, endAngle: head, clockwise: false)
    let shape = CGMutablePath()
    shape.addPath(arc.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10))
    let tip = CGPoint(x: centre.x + radius * cos(head), y: centre.y + radius * sin(head))
    let forward = CGPoint(x: -sin(head), y: cos(head)), outward = CGPoint(x: cos(head), y: sin(head))
    let half: CGFloat = small ? 104 : 74, length: CGFloat = small ? 124 : 100
    func at(_ f: CGFloat, _ o: CGFloat) -> CGPoint { CGPoint(x: tip.x + forward.x * f + outward.x * o, y: tip.y + forward.y * f + outward.y * o) }
    let arrow = CGMutablePath()
    arrow.addLines(between: [at(0, -half), at(length, 0), at(0, half)]); arrow.closeSubpath()
    shape.addPath(arrow)
    shape.addPath(arrow.copy(strokingWithWidth: 26, lineCap: .round, lineJoin: .round, miterLimit: 10))
    c.saveGState()
    c.addPath(shape); c.clip(using: .winding)
    // Colours around the circle, painted as thin wedges. Starts in the gap, so that the seam is never seen.
    let stops: [(at: CGFloat, rgb: [CGFloat])] = [(0, [68, 70, 170]), (0.35, [122, 92, 255]), (0.7, [63, 140, 255]), (0.88, [53, 224, 230]), (1, [53, 224, 230])]
    let steps = 720
    for i in 0..<steps {
        let t = CGFloat(i) / CGFloat(steps), n = stops.lastIndex { $0.at <= t }!
        let mix = (t - stops[n].at) / (stops[n + 1].at - stops[n].at)
        let rgb = zip(stops[n].rgb, stops[n + 1].rgb).map { ($0 + ($1 - $0) * mix) / 255 }
        let from = (205 + 360 * t) * .pi / 180
        c.setFillColor(CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1))
        c.move(to: centre)
        c.addArc(center: centre, radius: 500, startAngle: from, endAngle: from + (i < steps - 4 ? 0.03 : 0.0088), clockwise: false)
        c.fillPath()
    }
    c.restoreGState()

    // The prompt.
    c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(small ? 80 : 58)
    c.setStrokeColor(color(0xffffff))
    c.addLines(between: [CGPoint(x: 432, y: 604), CGPoint(x: 524, y: 512), CGPoint(x: 432, y: 420)]); c.strokePath()
    c.setStrokeColor(color(0x35e0e6))
    c.addLines(between: [CGPoint(x: 572, y: 420), CGPoint(x: 646, y: 420)]); c.strokePath()
}

func png(_ pixels: Int) -> Data {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c, pixels: pixels)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: "App/TerminalHistory/Assets.xcassets/AppIcon.appiconset")
for pixels in [16, 32, 64, 128, 256, 512, 1024] { try png(pixels).write(to: set.appendingPathComponent("icon-\(pixels).png")) }
let images = [16, 32, 128, 256, 512].flatMap { size in
    [1, 2].map { ["idiom": "mac", "scale": "\($0)x", "size": "\(size)x\(size)", "filename": "icon-\(size * $0).png"] }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: set.appendingPathComponent("Contents.json"))
try png(256).write(to: URL(fileURLWithPath: "docs/images/icon.png"))
