import SwiftUI
import THCore

enum Theme {
    static func menuBarIcon(_ variant: IconVariant, warning: Bool) -> NSImage {
        let symbol = warning ? "exclamationmark.triangle.fill" : variant == .monochrome ? "terminal" : nil
        guard let symbol else { return glyph(variant) }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "TerminalHistory") ?? NSImage()
        let color: NSColor
        switch variant {
        case .auto, .monochrome:
            image.isTemplate = true
            return image
        case .light: color = .white
        case .dark: color = .black
        }
        let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
        tinted.isTemplate = false
        return tinted
    }

    /// The app icon as a line drawing: a prompt inside a rewind arrow.
    private static func glyph(_ variant: IconVariant) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let color: NSColor = variant == .light ? .white : .black
            color.set()
            let centre = NSPoint(x: 9.3, y: 9), radius: CGFloat = 7
            let ring = NSBezierPath()
            ring.appendArc(withCenter: centre, radius: radius, startAngle: 218, endAngle: 515)
            ring.lineWidth = 1.5
            ring.lineCapStyle = .round
            ring.stroke()
            let head = NSBezierPath()
            head.move(to: NSPoint(x: 0.9, y: 12.9))
            head.line(to: NSPoint(x: 5, y: 11))
            head.line(to: NSPoint(x: 1.6, y: 8.9))
            head.close()
            head.fill()
            let prompt = NSBezierPath()
            prompt.move(to: NSPoint(x: 7.4, y: 11.4))
            prompt.line(to: NSPoint(x: 9.8, y: 9))
            prompt.line(to: NSPoint(x: 7.4, y: 6.6))
            prompt.move(to: NSPoint(x: 11, y: 6.6))
            prompt.line(to: NSPoint(x: 12.9, y: 6.6))
            prompt.lineWidth = 1.5
            prompt.lineCapStyle = .round
            prompt.lineJoinStyle = .round
            prompt.stroke()
            return true
        }
        image.isTemplate = variant == .auto     // the system picks the colour
        image.accessibilityDescription = "TerminalHistory"
        return image
    }
}

extension Color {
    /// `system` or `#rrggbb`.
    init(hex: String) {
        guard hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { self = .accentColor; return }
        self = Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
