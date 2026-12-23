import SwiftUI
import THCore

enum Theme {
    static func menuBarIcon(_ variant: IconVariant, warning: Bool) -> NSImage {
        let name = warning ? "exclamationmark.triangle.fill" : variant == .monochrome ? "terminal" : "terminal.fill"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "TerminalHistory") ?? NSImage()
        let color: NSColor
        switch variant {
        case .auto, .monochrome:
            image.isTemplate = true     // the system picks the colour
            return image
        case .light: color = .white
        case .dark: color = .black
        }
        let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
        tinted.isTemplate = false
        return tinted
    }
}

extension Color {
    /// `system` or `#rrggbb`.
    init(hex: String) {
        guard hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { self = .accentColor; return }
        self = Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
